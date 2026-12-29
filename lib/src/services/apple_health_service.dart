import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:health/health.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'crash_reporter.dart';
import 'health_service.dart';

/// Raw signals of one HealthKit access — deliberately plugin-free (numbers
/// and bools only) so [HealthAuthVerifier] stays testable without the
/// MethodChannel.
class HealthAuthEvidence {
  const HealthAuthEvidence({
    required this.writeGrant,
    this.steps,
    this.latestWeightKg,
  });

  /// Truthful WRITE status for weight.
  ///
  /// The only honest permission signal iOS passes through:
  /// `hasPermission(type:access:)` returns `nil` for READ and READ_WRITE and
  /// only reports `sharingAuthorized` for WRITE. Apple obfuscates the READ
  /// status; the share status is real.
  ///
  /// `null` = unknown (plugin/platform delivered nothing).
  final bool? writeGrant;

  /// Steps today. `0` proves NOTHING: without read access
  /// `getTotalStepsInInterval` sums an empty collection without error, so it
  /// yields 0, never null. A day without any step sample yet is 0 as well.
  final int? steps;

  /// Most recent weight read (kg), if any.
  final double? latestWeightKg;

  /// Positive READ signal: some datum actually arrived.
  ///
  /// A disjunction over both sources on purpose — a rest day with 0 steps is
  /// real, but "0 steps AND no weight" is the fingerprint of missing read
  /// access. Sleep is no longer a source: the SLEEP scope is not requested
  /// any more (see [AppleHealthService._types]).
  bool get hasReadEvidence => (steps ?? 0) > 0 || (latestWeightKg ?? 0) > 0;
}

/// Derives [HealthAuthState] from [HealthAuthEvidence] and keeps the
/// verification sticky (rest-day tolerance + expiry).
///
/// Needed because Apple's `requestAuthorization(toShare:read:)` reports
/// `success == true` as soon as the sheet was SHOWN without error. Without
/// this a user who grants nothing would still see a green "synced" while 0
/// steps feed `burnedKcal` and `adjustedGoal`.
class HealthAuthVerifier {
  HealthAuthVerifier({this.evidenceTtl = const Duration(days: 3)});

  /// How long read evidence carries without fresh evidence. Covers rest days
  /// without masking a real revocation forever. Applies even with WRITE
  /// granted: the share status says nothing about the read path.
  final Duration evidenceTtl;

  DateTime? _lastReadEvidenceAt;
  bool _writeGrantSeen = false;
  HealthAuthState _state = HealthAuthState.unknown;

  HealthAuthState get state => _state;

  /// When real health data last arrived (null = never in this run).
  DateTime? get lastReadEvidenceAt => _lastReadEvidenceAt;

  /// Evaluates one access. The rule order is the statement:
  ///  1. real read data beats everything,
  ///  2. a truthfully REVOKED write is the only hard proof of
  ///     [HealthAuthState.denied],
  ///  3. fresh evidence carries over rest days,
  ///  4. otherwise [HealthAuthState.unverified].
  ///
  /// Granted WRITE alone never yields [HealthAuthState.granted]: the sheet
  /// lists reading and writing separately, so a write-only grant would mean
  /// permanent 0 steps under a green "synced". `writeWeight` gates on the
  /// share status itself, not on this derived state.
  HealthAuthState resolve(HealthAuthEvidence e, {required DateTime now}) {
    final write = e.writeGrant;
    if (write == true) _writeGrantSeen = true;

    // 1) Real data arrived — the read path is proven, whatever the sheet or
    //    the share status claim.
    if (e.hasReadEvidence) {
      _lastReadEvidenceAt = now;
      return _state = HealthAuthState.granted;
    }

    // 2) WRITE was confirmed once and is gone now: switched off in iOS
    //    settings. The only path where `denied` can truthfully arise on iOS,
    //    so old evidence expires immediately.
    if (_writeGrantSeen && write == false) {
      _lastReadEvidenceAt = null;
      return _state = HealthAuthState.denied;
    }

    // 3) Rest-day tolerance: a single empty day does not flip the
    //    verification. No exception for WRITE == true, otherwise a leftover
    //    write switch would keep `granted` alive forever after read access
    //    was revoked.
    final last = _lastReadEvidenceAt;
    if (last != null) {
      if (now.difference(last) <= evidenceTtl) {
        return _state = HealthAuthState.granted;
      }
      // TTL over: the evidence expires and the state falls back.
      _lastReadEvidenceAt = null;
    }

    // 4) Nothing indicates a working access — a shown sheet is no proof, and
    //    neither is a write-only grant.
    return _state = HealthAuthState.unverified;
  }

  /// Evaluates [e] and builds a snapshot ONLY if the state is verified. An
  /// unverified access must never yield `stepsToday: 0`, otherwise the food
  /// tab silently computes `burnedKcal = 0`.
  HealthSnapshot? verifiedSnapshot(
    HealthAuthEvidence e, {
    required DateTime now,
  }) {
    // A failed/missing step query is not a measured zero, even when earlier
    // read evidence still verifies the connection.
    if (e.steps == null) return null;
    if (resolve(e, now: now) != HealthAuthState.granted) return null;
    return HealthSnapshot(stepsToday: e.steps!, fetchedAt: now);
  }

  /// Resets the verification (logout / account switch).
  void reset() {
    _lastReadEvidenceAt = null;
    _writeGrantSeen = false;
    _state = HealthAuthState.unknown;
  }
}

class AppleHealthService
    implements HealthService, HealthWeightCorrection, HealthWeightSource {
  /// [health] and [debugIsIOS] are test seams: otherwise the plugin hangs off
  /// the MethodChannel and the platform gate off the runner OS, leaving the
  /// error branches of [requestAuthorization] untestable. [ownSourceId]
  /// names the samples this app wrote (its bundle id).
  AppleHealthService({
    HealthAuthVerifier? verifier,
    Health? health,
    bool? debugIsIOS,
    Future<void> Function(Duration duration)? retryDelay,
    Future<String?> Function()? ownSourceId,
  }) : _verifier = verifier ?? HealthAuthVerifier(),
       _health = health ?? Health(),
       _isIOS = debugIsIOS ?? Platform.isIOS,
       _retryDelay = retryDelay ?? Future<void>.delayed,
       _ownSourceId = ownSourceId ?? _bundleId;

  final Health _health;
  final Future<String?> Function() _ownSourceId;

  static Future<String?> _bundleId() async =>
      (await PackageInfo.fromPlatform()).packageName;
  final Future<void> Function(Duration duration) _retryDelay;

  /// Right after an unlock HealthKit's protected store can be briefly not
  /// readable, and the plugin reports that like any other read error
  /// (STEPS_ERROR / HEALTH_ERROR, the reason only in the message). Today's
  /// required queries wait this long and try once more before the error
  /// counts.
  static const Duration transientRetryDelay = Duration(seconds: 1);
  final bool _isIOS;
  final HealthAuthVerifier _verifier;
  bool _configured = false;
  int _generation = 0;
  HealthAuthState _authState = HealthAuthState.unknown;

  // Types and per-type permissions are PARALLEL lists (package:health expects
  // permissions[i] to match types[i]), so never remove one entry alone —
  // authorization would silently shift. Steps are READ-only, weight is
  // READ_WRITE (import prefill + write-back after a weigh-in).
  //
  // This list is the basis for the purpose strings in `ios/Runner/Info.plist`
  // (NSHealthShareUsageDescription / NSHealthUpdateUsageDescription). Adding a
  // scope means updating those AND shipping a feature that uses it; Apple
  // rejects unused scopes and over-promising purpose strings (guideline
  // 5.1.1). WORKOUT and SLEEP_ASLEEP are out for exactly that reason.
  static const List<HealthDataType> _types = [
    HealthDataType.STEPS,
    HealthDataType.WEIGHT,
  ];
  static const List<HealthDataAccess> _permissions = [
    HealthDataAccess.READ,
    HealthDataAccess.READ_WRITE,
  ];

  Future<void> _ensureConfigured() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Read only while active. A short-lived observer also detects a background
  /// round trip while a native query is pending; checking only the final state
  /// would miss it. Resume normally retries through the shell. If that resume
  /// already happened while the store was busy, retry once here instead.
  Future<T?> _read<T>(Future<T?> Function(_HealthReadSession) action) async {
    if (!_isIOS || !_foreground) return null;
    final generation = _generation;
    for (var attempt = 0; attempt < 2; attempt++) {
      final session = _HealthReadSession(
        () => generation == _generation,
        allowRetry: attempt == 0,
      );
      try {
        await _query(session, 'configure', _ensureConfigured);
        final result = await action(session);
        session.check();
        return result;
      } on _HealthReadDeferred {
        // Preserve the last observation and permission state until a real read.
      } finally {
        session.dispose();
      }
      if (!_foreground || generation != _generation) break;
      if (session.interrupted) continue;
      if (!session.retryAfterWait) break;
      await _retryDelay(transientRetryDelay);
      if (!_foreground || generation != _generation) break;
    }
    return null;
  }

  /// [optional] queries (the weight) report a failure at once: the read
  /// keeps its other results, so a retry would only repeat them. [retry]
  /// false skips the wait (best-effort reads). [empty] tells a generic error
  /// on an interval WITHOUT samples apart from a real failure: HealthKit's
  /// statistics query reports "no data" as an error, not as a zero sum
  /// (Sentry FLUTTER-H, FLUTTER-K). Such an interval is an answer, not a
  /// failure: it yields `empty.value`, unreported and without a retry, so the
  /// rest of the read (the weight) still runs.
  Future<T> _query<T>(
    _HealthReadSession session,
    String operation,
    Future<T> Function() query, {
    bool optional = false,
    bool retry = true,
    ({Future<bool> Function() confirm, T value})? empty,
  }) async {
    session.check();
    late T result;
    try {
      result = await query();
    } catch (e, st) {
      // The plugin discards the native HKError code. Suppress these generic
      // read errors for an observed lifecycle interruption, and hold the
      // first one of a required query back for one retry after a short wait
      // ([transientRetryDelay]); a failure that persists is reported.
      final generic =
          e is PlatformException &&
          (e.code == 'HEALTH_ERROR' || e.code == 'STEPS_ERROR');
      // Before the retry: a store that is briefly unreadable fails the sample
      // query too, so only a real "no samples" ends here.
      if (generic &&
          empty != null &&
          !session.interrupted &&
          session.isCurrent() &&
          await empty.confirm()) {
        session.check();
        return empty.value;
      }
      final interruptedRead = session.interrupted && generic;
      final retrying =
          generic &&
          !optional &&
          retry &&
          session.allowRetry &&
          !session.interrupted;
      if (retrying) session.retryAfterWait = true;
      if (session.isCurrent() && !interruptedRead && !retrying) {
        _reportError(operation, e, st);
      }
      throw const _HealthReadDeferred();
    }
    session.check();
    return result;
  }

  /// HealthKit errors stay silent for the user (callers return fallbacks) but
  /// go to dev.log + CrashReporter instead of vanishing.
  static void _reportError(String operation, Object e, StackTrace st) {
    dev.log(
      'health.$operation failed',
      error: e,
      stackTrace: st,
      name: 'health',
    );
    unawaited(CrashReporter.capture(e, st, context: 'health.$operation'));
  }

  @override
  HealthAuthState get authState => _authState;

  /// Adopts a freshly derived state into the cache and returns it. The only
  /// write path to [_authState].
  HealthAuthState _adopt(HealthAuthState state) => _authState = state;

  /// Clears both surviving states — verifier AND cache. `refreshHealthSteps`
  /// reads [authState], so a verifier-only reset would leave user B seeing
  /// A's "synced". [HealthAuthState.unknown], not `denied`: nothing is known
  /// about the next user, and the first refresh re-verifies anyway.
  @override
  void reset() {
    _generation++;
    _verifier.reset();
    _adopt(HealthAuthState.unknown);
  }

  /// Queries the ONLY truthful permission bool iOS passes through: the share
  /// status for weight.
  ///
  /// `hasPermissions` maps `HealthDataAccess.index` onto the native `access`
  /// int, and WRITE has index 1 — the one case that natively reports
  /// `sharingAuthorized`. With the full type list the result is always null.
  Future<bool?> _readWriteGrant() async {
    try {
      return await _health.hasPermissions(
        const [HealthDataType.WEIGHT],
        permissions: const [HealthDataAccess.WRITE],
      );
    } catch (e, st) {
      _reportError('writeGrant', e, st);
      return null;
    }
  }

  /// Collects all signals of one access in a single pass. No auth gate: the
  /// signals are what the auth state is derived from, so a gate would be
  /// circular.
  Future<HealthAuthEvidence> _gatherEvidence(
    DateTime now,
    _HealthReadSession session,
  ) async {
    final writeGrant = await _query(session, 'writeGrant', _readWriteGrant);
    final startOfDay = DateTime(now.year, now.month, now.day);
    // No step sample since midnight is a measured 0 (early morning), and the
    // weight below may still prove the read access.
    final steps = await _query(
      session,
      'readSteps',
      () => _health.getTotalStepsInInterval(startOfDay, now),
      empty: (confirm: () => _noStepSamples(startOfDay, now), value: 0),
    );

    WeightSample? latestWeight;
    try {
      final weights = await _query(
        session,
        'readSnapshot.weight',
        () => _rawWeightSamples(
          from: now.subtract(const Duration(days: 90)),
          to: now,
        ),
        optional: true,
      );
      if (weights.isNotEmpty) latestWeight = weights.last;
    } on _HealthReadDeferred {
      // Weight is optional, but a lifecycle/account change invalidates the
      // entire snapshot, including the previously returned step count.
      session.check();
    }

    return HealthAuthEvidence(
      writeGrant: writeGrant,
      steps: steps,
      latestWeightKg: latestWeight?.kg,
    );
  }

  @override
  Future<HealthAuthState> requestAuthorization() async {
    // Defense in depth: HealthKit is iOS-only. The Apple-vs-noop choice
    // happens at construction, but no-op hard instead of crashing.
    if (!_isIOS) return _adopt(HealthAuthState.unsupported);
    if (!_foreground) return _authState;
    final generation = _generation;
    try {
      await _ensureConfigured();
      if (generation != _generation || !_foreground) return _authState;

      // hasPermissions over the full type list is useless on iOS (READ and
      // READ_WRITE return `nil` natively), so always ask. Harmless: HealthKit
      // shows the sheet once and is a silent no-op afterwards, which also
      // makes this usable as the "check" action after a settings trip.
      final sheetShown = await _health.requestAuthorization(
        _types,
        permissions: _permissions,
      );
      if (generation != _generation) return _authState;
      if (!sheetShown) {
        // Apple's `success == false` means the request itself failed
        // (HealthKit unavailable / error), not a user "no". An error is not
        // an answer: unknown, never denied.
        return _adopt(HealthAuthState.unknown);
      }

      // `sheetShown` only proves the sheet ran without error; the state comes
      // from real signals.
      final evidence = await _read((session) async {
        final now = clock.now();
        final signals = await _gatherEvidence(now, session);
        session.check();
        return _verifier.resolve(signals, now: now);
      });
      if (generation != _generation) return _authState;
      // A completed sheet with a deferred read remains eligible for the
      // shell's next foreground refresh, without claiming a read grant.
      return _adopt(
        evidence ??
            (_authState == HealthAuthState.unknown
                ? HealthAuthState.unverified
                : _authState),
      );
    } catch (e, st) {
      if (generation != _generation) return _authState;
      _reportError('requestAuthorization', e, st);
      // `unsupported` is reserved for the real platform fact above: the card
      // hides the connect button on it, which would be a dead end until
      // restart. An error is `unknown`; the reason goes to CrashReporter.
      return _adopt(HealthAuthState.unknown);
    }
  }

  @override
  Future<HealthSnapshot?> readSnapshot() => _read((session) async {
    final now = clock.now();
    final evidence = await _gatherEvidence(now, session);
    session.check();
    // Re-verified on EVERY refresh. Unverified => null, so the store never
    // sets dailySteps/healthLastFetch to a bogus value.
    final snap = _verifier.verifiedSnapshot(evidence, now: now);
    _adopt(_verifier.state);
    return snap;
  });

  @override
  Future<int?> readStepsOnDay(DateTime day) => _read((session) async {
    final start = DateTime(day.year, day.month, day.day);
    // Calendar arithmetic instead of Duration(days: 1): across a DST edge a
    // day is not 24 h. Dart normalises the day overflow itself.
    var end = DateTime(day.year, day.month, day.day + 1);
    final now = clock.now();
    if (!start.isBefore(now)) return null;
    if (end.isAfter(now)) end = now;
    // Best effort: no retry wait (the backfill walks 21 days, and a day
    // before the step data begins fails every time); a failed day keeps its
    // stored value and is read again next session.
    final steps = await _query(
      session,
      'readStepsOnDay',
      () => _health.getTotalStepsInInterval(start, end),
      retry: false,
      empty: (confirm: () => _noStepSamples(start, end), value: 0),
    );
    // 0 proves nothing (see HealthAuthEvidence.steps). Store positives only.
    return (steps ?? 0) > 0 ? steps : null;
  });

  /// Whether HealthKit holds no step samples between [from] and [to]: the
  /// sample query answers an empty interval with an empty list, where the
  /// statistics query fails. Unknown (an error here too) counts as "has
  /// data", so a real failure is still reported.
  Future<bool> _noStepSamples(DateTime from, DateTime to) async {
    try {
      final points = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.STEPS],
        startTime: from,
        endTime: to,
      );
      return points.isEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> writeWeight(double kg, DateTime when) async {
    if (!_isIOS) return false;
    if (kg <= 0) return false;
    final generation = _generation;
    try {
      await _ensureConfigured();
      if (generation != _generation) return false;
      // Gate on the truthful share status, not the (possibly unverified)
      // overall state: a write-only grant may still write.
      if (await _readWriteGrant() != true || generation != _generation) {
        return false;
      }
      return await _health.writeHealthData(
        value: kg,
        type: HealthDataType.WEIGHT,
        startTime: when,
        endTime: when,
        recordingMethod: RecordingMethod.manual,
      );
    } catch (e, st) {
      _reportError('writeWeight', e, st);
      return false;
    }
  }

  /// Deletes the weight samples Eatova wrote at [when] by their UUID. The
  /// sample written for a weigh-in sits exactly at its time; samples of
  /// other sources in the same second (a scale's reading that was imported)
  /// stay, and HealthKit would refuse to delete them anyway.
  @override
  Future<bool> deleteOwnWeight(DateTime when) async {
    if (!_isIOS) return false;
    final generation = _generation;
    try {
      await _ensureConfigured();
      if (generation != _generation) return false;
      final own = await _ownSourceId();
      if (generation != _generation || own == null || own.isEmpty) return false;
      final points = await _health.getHealthDataFromTypes(
        types: const [HealthDataType.WEIGHT],
        startTime: when.subtract(const Duration(seconds: 1)),
        endTime: when.add(const Duration(seconds: 1)),
      );
      var deleted = false;
      for (final p in points) {
        if (generation != _generation) return false;
        if (p.sourceId != own || p.uuid.isEmpty) continue;
        if (p.dateFrom.difference(when).abs() > const Duration(seconds: 1)) {
          continue;
        }
        if (await _health.deleteByUUID(
          uuid: p.uuid,
          type: HealthDataType.WEIGHT,
        )) {
          deleted = true;
        }
      }
      return deleted;
    } catch (e, st) {
      _reportError('deleteOwnWeight', e, st);
      return false;
    }
  }

  /// Weigh-ins of other sources (a scale, another app) for the scale import:
  /// Eatova's own write-backs are left out. Foreground only, like every
  /// read; a failure is null, not an empty history.
  @override
  Future<List<WeightSample>?> readWeightSamples(DateTime from, DateTime to) =>
      _read((session) async {
        String? own;
        try {
          own = await _ownSourceId();
        } catch (_) {
          // Unknown: the store's de-duplication against the log still
          // catches Eatova's own samples.
        }
        final points = await _query(
          session,
          'readWeightSamples',
          () => _health.getHealthDataFromTypes(
            types: const [HealthDataType.WEIGHT],
            startTime: from,
            endTime: to,
          ),
          optional: true,
        );
        final samples = <WeightSample>[
          for (final p in points)
            if ((own == null || p.sourceId != own) &&
                p.value is NumericHealthValue)
              WeightSample(
                kg: (p.value as NumericHealthValue).numericValue.toDouble(),
                measuredAt: p.dateTo,
              ),
        ]..sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
        return samples;
      });

  /// Weight is read with the grant Today's connect asked for.
  @override
  Future<bool> ensureWeightAccess() async => _isIOS;

  /// Ungated weight read path of [_gatherEvidence], where an auth gate would
  /// be circular.
  Future<List<WeightSample>> _rawWeightSamples({
    required DateTime from,
    required DateTime to,
  }) async {
    final points = await _health.getHealthDataFromTypes(
      types: const [HealthDataType.WEIGHT],
      startTime: from,
      endTime: to,
    );
    final samples = <WeightSample>[];
    for (final p in points) {
      final v = p.value;
      if (v is NumericHealthValue) {
        samples.add(
          WeightSample(kg: v.numericValue.toDouble(), measuredAt: p.dateTo),
        );
      }
    }
    samples.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
    return samples;
  }
}

class _HealthReadDeferred implements Exception {
  const _HealthReadDeferred();
}

/// Scoped to one read, so no observer survives a completed request or logout.
class _HealthReadSession with WidgetsBindingObserver {
  _HealthReadSession(this.isCurrent, {required this.allowRetry}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final bool Function() isCurrent;

  /// Only the first attempt may hold a generic error back for a retry.
  final bool allowRetry;
  bool interrupted = false;

  /// A required query hit a generic HealthKit error and asked for a retry.
  bool retryAfterWait = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) interrupted = true;
  }

  void check() {
    if (!isCurrent() ||
        interrupted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      throw const _HealthReadDeferred();
    }
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}
