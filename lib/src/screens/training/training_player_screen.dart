import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../models/training_history.dart';
import '../../models/training_insights.dart';
import '../../models/training_plan.dart';
import '../../models/training_session.dart';
import '../../services/rest_alert_guard.dart';
import '../../services/rest_alert_plan.dart';
import '../../services/rest_alerts.dart';
import '../../services/screen_awake.dart';
import '../../services/training_session_controller.dart';
import '../../theme/app_tokens.dart';
import '../../training/exercise_catalog.dart';
import '../../widgets/common/app_snack.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import 'exercise_demo.dart';
import 'player/player_exercise_card.dart';
import 'player/puls.dart';
import 'player/puls_sheets.dart';
import 'training_actual_fields.dart' show formatTrainingWeight;
import 'player/player_finish_sheet.dart';
import 'player/player_header.dart';
import 'player/player_rest_bar.dart';
import 'player/player_set_row.dart';

enum _SaveIntent { checkpoint, leave, clear, complete }

enum _UnstoredChoice { finish, leave, stay }

/// Owner of the player's keep-awake hold ([ScreenAwake]).
const String trainingPlayerAwakeOwner = 'training-player';

/// Debounce of durable writes after field edits (spec A7).
const Duration _editDebounce = Duration(milliseconds: 600);

/// One step of the rest bar's −15 s / +15 s.
const Duration _restStep = Duration(seconds: 15);

/// Below this the rest bar could not show one of its controls.
const double _restBarMinHeight = kMinInteractiveDimension + 16;

/// The active workout. The caller provides account-pinned
/// durable storage, rest alerts and the permission gate.
class TrainingPlayerScreen extends StatelessWidget {
  const TrainingPlayerScreen({
    super.key,
    this.plan,
    this.workoutIndex = 0,
    this.initialSnapshot,
    required this.onPersist,
    this.onComplete,
    this.history = const [],
    this.restAlerts = const NoopRestAlertScheduler(),
    this.alertPermission,
    this.screenAwake = const MethodChannelScreenAwake(),
    this.openAlertSettings = openNotificationSettings,
    this.monotonicNow,
  }) : assert((plan == null) != (initialSnapshot == null));

  final TrainingPlan? plan;
  final int workoutIndex;
  final TrainingSessionSnapshot? initialSnapshot;

  /// Stores the checkpoint (null clears it). True only once it is stored;
  /// false when it was refused (the source plan changed). Failures throw.
  final Future<bool> Function(TrainingSessionSnapshot?) onPersist;
  final Future<void> Function(TrainingHistoryEntry)? onComplete;
  final List<TrainingHistoryEntry> history;
  final RestAlertScheduler restAlerts;

  /// Null where notifications are unavailable: no explainer, no chip.
  final RestAlertPermissionGate? alertPermission;
  final ScreenAwake screenAwake;
  final Future<void> Function() openAlertSettings;
  @visibleForTesting
  final Duration Function()? monotonicNow;

  @override
  Widget build(BuildContext context) => PulsScope(child: _WorkoutPlayer(this));
}

class _WorkoutPlayer extends StatefulWidget {
  const _WorkoutPlayer(this.config);
  final TrainingPlayerScreen config;
  @override
  State<_WorkoutPlayer> createState() => _TrainingPlayerScreenState();
}

class _TrainingPlayerScreenState extends State<_WorkoutPlayer>
    with WidgetsBindingObserver {
  TrainingPlayerScreen get _config => widget.config;
  final _demoSession = ExerciseDemoSession();
  bool _pauseOpen = false;
  late final TrainingSessionController _session;
  late final List<List<TrainingSetActual>> _lastTime;
  late final List<TrainingProgression?> _progression;
  late final List<ExerciseMove?> _demos;
  late final int _alertId;
  late final int _followUpId;
  late final int _cueId;
  final ScrollController _scroll = ScrollController();
  final _interval = GlobalKey();
  final TextEditingController _note = TextEditingController();
  final Map<TrainingSetReference, GlobalKey> _rowKeys = {};
  final Set<int> _expanded = {};
  final Set<int> _notesOpen = {};
  // Every (set, 'reps' | 'weight') field holding an invalid value.
  final Set<(TrainingSetReference, String)> _invalid = {};
  // Copy last time taps: forces the active row's fields to adopt the copy.
  int _copyRevision = 0;
  Future<void> _writes = Future<void>.value();
  Timer? _debounce;
  final _elapsedSeconds = ValueNotifier<int?>(null);
  Timer? _elapsedTimer;
  Animation<double>? _coverAnimation;
  ModalRoute<dynamic>? _route;
  bool _routeCurrent = true;
  bool _covered = false;
  bool _allowPop = false;
  bool _leaving = false;
  bool _dialogOpen = false;
  bool _sheetOpen = false;
  bool _hasSaved = false;
  bool _notStored = false;
  bool _saveFailed = false;
  bool _restExpanded = false;
  // Null until the gate answers: no chip, and nothing planned yet.
  RestAlertPermission? _alertPermission;
  bool _askedAlerts = false;
  bool _alertsChipBusy = false;
  bool _awake = false;
  int _pendingWrites = 0;
  _SaveIntent _retryIntent = _SaveIntent.checkpoint;
  _SaveIntent? _terminalIntent;
  TrainingHistoryEntry? _pendingCompletion;
  PlannedRestAlert? _scheduledAlert;
  DateTime? _scheduledFollowUp;
  String _identity = '';
  TrainingSetReference? _shownActive;
  int _shownCompleted = 0;
  int _shownPhaseEnds = 0;
  TrainingSessionPhase _shownPhase = TrainingSessionPhase.exercise;

  bool get _enabled => !_leaving && _pendingCompletion == null;

  @override
  void initState() {
    super.initState();
    if ((_config.plan == null) == (_config.initialSnapshot == null)) {
      throw ArgumentError('Provide a training plan or recovery snapshot');
    }
    final snapshot = _config.initialSnapshot;
    final plan = snapshot?.plan ?? _config.plan!;
    final index = snapshot?.workoutIndex ?? _config.workoutIndex;
    final exercises = index >= 0 && index < plan.workouts.length
        ? plan.workouts[index].exercises
        : const <TrainingExercise>[];
    // Spec A2: computed once per route, not per tick.
    _demos = [for (final exercise in exercises) exerciseForName(exercise.name)];
    _lastTime = [
      for (final exercise in exercises)
        lastTrainingPerformanceFor(
          _config.history,
          planId: plan.id,
          exercise: exercise,
        ),
    ];
    final weighted = [
      for (final exercise in exercises)
        lastWeightedTrainingPerformanceFor(
          _config.history,
          planId: plan.id,
          exercise: exercise,
        ),
    ];
    double? lastWeight(int exercise, int set) =>
        lastTimeWeightForSet(weighted[exercise], set);
    bool canAutoLog(TrainingSetReference reference) =>
        !_invalid.any((cell) => cell.$1 == reference);
    final now = clock.now();
    _progression = [
      for (final exercise in exercises)
        trainingProgressionFor(
          _config.history,
          planId: plan.id,
          exercise: exercise,
          now: now,
        ),
    ];
    _session = snapshot == null
        ? TrainingSessionController(
            plan: plan,
            workoutIndex: index,
            monotonicNow: _config.monotonicNow,
            canRun: _visible,
            canAutoLog: canAutoLog,
            lastWeight: lastWeight,
          )
        : TrainingSessionController.fromSnapshot(
            snapshot,
            monotonicNow: _config.monotonicNow,
            canRun: _visible,
            canAutoLog: canAutoLog,
            lastWeight: lastWeight,
          );
    _alertId = restAlertIdForSession(_session.sessionId);
    _followUpId = restAlertFollowUpIdForSession(_session.sessionId);
    _cueId = restAlertCueIdForSession(_session.sessionId);
    _note.text = snapshot?.recoveryNote ?? '';
    if (snapshot?.pendingCompletionAt != null) {
      _pendingCompletion = TrainingHistoryEntry.fromRecovery(snapshot!);
      _note.text = _pendingCompletion!.note;
      _saveFailed = true;
      _retryIntent = _SaveIntent.complete;
      _terminalIntent = _SaveIntent.complete;
    }
    _remember();
    _session.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openAlerts();
      if (!_leaving) unawaited(_persist());
      _syncAwake();
      _scrollToActive();
      if (_session.phase == TrainingSessionPhase.review) {
        unawaited(_openFinishSheet());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final animation = _route?.secondaryAnimation;
    if (animation != _coverAnimation) {
      _coverAnimation?.removeListener(_routeCoverageChanged);
      _coverAnimation = animation;
      animation?.addListener(_routeCoverageChanged);
    }
    // A sheet, dialog or menu on top drives no cover animation, yet the
    // player is no longer on top (spec A6): re-evaluate once it settles.
    final current = _route?.isCurrent ?? true;
    if (current != _routeCurrent) {
      _routeCurrent = current;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_visible()) _session.catchUp();
        _syncAwake();
      });
    }
  }

  /// Shown and in front: the only state that may start the next timed set
  /// on its own (spec A4) or keep the display awake (A6).
  bool _visible() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        !_leaving &&
        !_dialogOpen &&
        !_sheetOpen &&
        (_route?.isCurrent ?? true) &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  void _routeCoverageChanged() {
    final covered = (_coverAnimation?.value ?? 0) > 0;
    if (covered != _covered) {
      _covered = covered;
      // A cover never pauses; it only flushes edits (spec A7).
      if (covered && !_leaving) unawaited(_persist());
      if (!covered && _visible()) _session.catchUp();
      _syncAwake();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The finish sheet promises the set count it opened with. Catch up
      // when the player itself returns, never behind that choice.
      if (_visible()) _session.catchUp();
      _readAlertPermission();
      _scrollToActive();
    } else if (!_leaving) {
      unawaited(_persist());
    }
    _syncAwake();
  }

  String get _currentIdentity =>
      '${_session.exerciseIndex}:${_session.setIndex}:${_session.phase.name}'
      ':${_session.completedSetCount}:${_session.skippedSets.length}'
      ':${_session.phaseEndsAt?.microsecondsSinceEpoch ?? _session.remaining.inMicroseconds}';

  void _remember() {
    // Both visible clocks must agree even while the summary is open.
    // Read the controller's clock so a delayed tick never loses time.
    _elapsedSeconds.value = _session.elapsed?.inSeconds;
    if (_elapsedSeconds.value == null) {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
    } else {
      _elapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_pauseOpen) _elapsedSeconds.value = _session.elapsed?.inSeconds;
      });
    }
    _identity = _currentIdentity;
    _shownActive = _session.activeSet;
    _shownCompleted = _session.completedSetCount;
    _shownPhaseEnds = _session.phaseEnds;
    _shownPhase = _session.phase;
  }

  void _sessionChanged() {
    if (!mounted) return;
    final structural = _identity != _currentIdentity;
    if (structural) {
      final previousActive = _shownActive;
      final previousCompleted = _shownCompleted;
      final previousPhase = _shownPhase;
      final seenEnd =
          _session.phaseEnds != _shownPhaseEnds && _session.lastPhaseEndSeen;
      _remember();
      _invalid.removeWhere(
        (cell) =>
            cell.$1 != _session.activeSet && !_session.isCompleted(cell.$1),
      );
      if (seenEnd) _cuePhaseEnd(previousPhase);
      _announce(previousCompleted, previousPhase);
      if (_session.phase != TrainingSessionPhase.rest) _restExpanded = false;
      final restEnded =
          previousPhase == TrainingSessionPhase.rest &&
          _session.phase != previousPhase;
      if (_session.phase == TrainingSessionPhase.exercise &&
          _session.isRunning &&
          (_session.activeExercise?.isTimed ?? false)) {
        _revealInterval();
      } else if (_session.activeSet != previousActive || restEnded) {
        _scrollToActive(
          newExercise:
              restEnded ||
              previousActive?.exerciseIndex !=
                  _session.activeSet?.exerciseIndex,
        );
      }
      if (!_leaving) unawaited(_persist());
      if (_session.phase == TrainingSessionPhase.review &&
          previousPhase != TrainingSessionPhase.review) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openFinishSheet());
        });
      }
    }
    _syncAlert();
    _syncAwake();
    setState(() {});
  }

  /// Set done, rest start and rest over (spec A7), never per second.
  void _announce(int previousCompleted, TrainingSessionPhase previousPhase) {
    final l = context.l10n;
    final parts = <String>[];
    final last = _session.lastCompleted;
    if (_session.completedSetCount > previousCompleted && last != null) {
      parts.add(
        l.trainingTimerAnnounceSetDone(
          _session.workout.exercises[last.exerciseIndex].name,
          last.setIndex + 1,
        ),
      );
    }
    final active = _session.activeSet;
    if (_session.phase == TrainingSessionPhase.rest &&
        previousPhase != TrainingSessionPhase.rest) {
      parts.add(l.trainingTimerAnnounceRest(_session.displaySeconds));
    } else if (previousPhase == TrainingSessionPhase.rest &&
        _session.phase == TrainingSessionPhase.exercise &&
        active != null) {
      parts.add(
        l.trainingTimerAnnounceRestOver(
          _session.workout.exercises[active.exerciseIndex].name,
          active.setIndex + 1,
        ),
      );
    }
    if (parts.isEmpty) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        parts.join(' '),
        Directionality.of(context),
      ),
    );
  }

  // --- Alerts (spec A5) -----------------------------------------------------

  /// Opening or resuming: drop whatever an earlier process planned, then
  /// schedule only what the current phase needs.
  void _openAlerts() {
    unawaited(_quiet(_config.restAlerts.cancelRestAlert(_alertId)));
    unawaited(_quiet(_config.restAlerts.cancelRestAlert(_followUpId)));
    _scheduledAlert = null;
    _scheduledFollowUp = null;
    _syncAlert();
    _readAlertPermission();
  }

  /// Also on every resume: alerts turned on in the settings meanwhile plan
  /// the running phase at once. A gate that cannot answer leaves it to the
  /// OS, as without a gate.
  void _readAlertPermission() {
    final gate = _config.alertPermission;
    if (gate == null) return;
    unawaited(
      _quiet(
        gate.state().then(
          _setAlertPermission,
          onError: (Object _) =>
              _setAlertPermission(RestAlertPermission.granted),
        ),
      ),
    );
  }

  void _setAlertPermission(RestAlertPermission state) {
    if (!mounted || state == _alertPermission) return;
    setState(() => _alertPermission = state);
    _syncAlert();
  }

  bool get _alertsOff =>
      _alertPermission != null &&
      _alertPermission != RestAlertPermission.granted;

  /// Alerts are planned only with a grant: iOS rejects a request while this
  /// app's notifications are off, each time as a reported error.
  bool get _alertsAllowed =>
      _config.alertPermission == null ||
      _alertPermission == RestAlertPermission.granted;

  void _syncAlert() {
    final ends = _session.phaseEndsAt;
    final running = ends != null && _terminalIntent == null;
    if (running && !_askedAlerts && _config.alertPermission != null) {
      _askedAlerts = true;
      unawaited(_explainAlerts());
    }
    // The store re-plans a restored checkpoint by the same rules.
    final planned = ends == null || !running || !_alertsAllowed
        ? null
        : planRestAlerts(
            sessionId: _session.sessionId,
            phaseEndsAt: ends,
            phase: _session.phase,
            workout: _session.workout,
            restSeconds: _session.restSecondsFor(_session.exerciseIndex),
            exerciseIndex: _session.exerciseIndex,
            setIndex: _session.setIndex,
            l10n: context.l10n,
          );
    final want = planned?.phase;
    final followUp = planned?.followUp;
    if (want != _scheduledAlert) {
      _scheduledAlert = want;
      unawaited(
        _quiet(
          planned == null
              ? _config.restAlerts.cancelRestAlert(_alertId)
              : _scheduleAlert(planned.phase),
        ),
      );
    }
    if (followUp?.at != _scheduledFollowUp) {
      _scheduledFollowUp = followUp?.at;
      unawaited(
        _quiet(
          followUp == null
              ? _config.restAlerts.cancelRestAlert(_followUpId)
              : _scheduleAlert(followUp),
        ),
      );
    }
  }

  Future<void> _scheduleAlert(PlannedRestAlert alert) =>
      _config.restAlerts.scheduleRestAlert(
        id: alert.id,
        at: alert.at,
        title: alert.title,
        body: alert.body,
      );

  /// A phase end seen in the foreground: a haptic, plus the cue where the
  /// scheduler offers one (Android, whose inexact alert would come late
  /// and is cancelled at the deadline anyway).
  void _cuePhaseEnd(TrainingSessionPhase ended) {
    unawaited(HapticFeedback.vibrate());
    final cue = switch (_config.restAlerts) {
      final RestAlertCue cue => cue,
      _ => null,
    };
    if (cue == null || !_alertsAllowed || _terminalIntent != null) return;
    final l = context.l10n;
    final rest = ended == TrainingSessionPhase.rest;
    unawaited(
      _quiet(
        cue.cueRestAlert(
          id: _cueId,
          title: rest ? l.trainingRestAlertTitle : l.trainingIntervalAlertTitle,
          body: rest
              ? l.trainingRestAlertBody
              : _session.phase == TrainingSessionPhase.rest
              ? l.trainingIntervalAlertBody
              : l.trainingTimerAlertSetDoneBody,
        ),
      ),
    );
  }

  /// One in-context explainer before the system prompt, at the first phase
  /// that would alert, only if this device never asked (spec A5) and never
  /// showed it ([RestAlertExplainerMemory]).
  Future<void> _explainAlerts() async {
    final gate = _config.alertPermission!;
    final memory = switch (gate) {
      final RestAlertExplainerMemory memory => memory,
      _ => null,
    };
    RestAlertPermission state;
    bool shown;
    try {
      state = await gate.state();
      shown =
          state == RestAlertPermission.notAsked &&
          (await memory?.explainerShown() ?? false);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    _setAlertPermission(state);
    // Permission and device memory can resolve after Finish covered us.
    if (state != RestAlertPermission.notAsked || shown || !_visible()) {
      return;
    }
    final l = context.l10n;
    _dialogOpen = true;
    // Shown once per device: "Not now" (or a dismissal) leaves the chip,
    // which can still ask the system.
    if (memory != null) unawaited(_quiet(memory.markExplainerShown()));
    final allow = await showEatovaDialog<bool>(
      context: context,
      builder: (context) => EatovaDialog(
        title: l.trainingTimerAlertsTitle,
        content: Text(l.trainingTimerAlertsBody),
        icon: AppIcons.notificationsActive,
        actions: [
          EatovaDialogAction(
            buttonKey: const ValueKey('training-alerts-allow'),
            label: l.trainingTimerAlertsAllow,
            onPressed: () => Navigator.pop(context, true),
          ),
          EatovaDialogAction(
            buttonKey: const ValueKey('training-alerts-later'),
            label: l.trainingTimerAlertsLater,
            onPressed: () => Navigator.pop(context, false),
            secondary: true,
            quiet: true,
            // Keyboard focus starts on the answer that asks nothing.
            autofocus: true,
          ),
        ],
      ),
    );
    _dialogOpen = false;
    if (!mounted) return;
    if (_visible()) _session.catchUp();
    _syncAwake();
    if (allow == true) await _requestAlerts(gate);
  }

  /// The system prompt; once granted the running phase is planned.
  Future<void> _requestAlerts(RestAlertPermissionGate gate) async {
    bool granted;
    try {
      granted = await gate.request();
    } catch (_) {
      granted = false;
    }
    _setAlertPermission(
      granted ? RestAlertPermission.granted : RestAlertPermission.denied,
    );
  }

  /// The "Alerts off" chip: the system prompt while this device never
  /// requested it (iOS shows no notification switch in Settings before a
  /// request), the notification settings after a real request or denial.
  Future<void> _alertsOffTapped() async {
    final gate = _config.alertPermission;
    if (gate == null || _alertsChipBusy) return;
    _alertsChipBusy = true;
    try {
      RestAlertPermission state;
      try {
        state = await gate.state();
      } catch (_) {
        state = RestAlertPermission.denied;
      }
      if (!mounted) return;
      switch (state) {
        case RestAlertPermission.notAsked:
          await _requestAlerts(gate);
        case RestAlertPermission.denied:
          _setAlertPermission(state);
          await _quiet(_config.openAlertSettings());
        case RestAlertPermission.granted:
          // Turned on elsewhere meanwhile: no chip, and plan with the grant.
          _setAlertPermission(state);
      }
    } finally {
      _alertsChipBusy = false;
    }
  }

  // --- Keep awake (spec A6) -------------------------------------------------

  void _syncAwake() {
    final active = _session.activeExercise;
    final want =
        _visible() &&
        _session.isRunning &&
        active != null &&
        active.isTimed &&
        _terminalIntent == null;
    if (want == _awake) return;
    _awake = want;
    unawaited(
      _quiet(
        _config.screenAwake.setKeepAwake(want, owner: trainingPlayerAwakeOwner),
      ),
    );
  }

  // --- Persistence (spec A7) ------------------------------------------------

  TrainingSessionSnapshot _recoverySnapshot() =>
      _pendingCompletion?.recoverySnapshot() ??
      TrainingSessionSnapshot.fromJson({
        ..._session.snapshot().toJson(),
        if (_note.text.isNotEmpty) 'recovery_note': _note.text,
      });

  /// Field edits reach the controller at once; the durable write waits.
  void _persistSoon() {
    if (!_enabled) return;
    if (_terminalIntent != null) {
      _abandonExit();
      _syncAlert();
    }
    _debounce?.cancel();
    _debounce = Timer(_editDebounce, () {
      _debounce = null;
      if (mounted && !_leaving) unawaited(_persist());
    });
  }

  Future<void> _persist([_SaveIntent intent = _SaveIntent.checkpoint]) {
    _debounce?.cancel();
    _debounce = null;
    if ((_leaving || _terminalIntent != null) &&
        intent == _SaveIntent.checkpoint) {
      return Future<void>.value();
    }
    TrainingSessionSnapshot? snapshot;
    Object? validationError;
    try {
      snapshot = intent == _SaveIntent.clear ? null : _recoverySnapshot();
    } catch (error) {
      validationError = error;
    }
    // Capture the account-pinned callback alongside its immutable value.
    final persist = _config.onPersist;
    if (intent != _SaveIntent.checkpoint) {
      _terminalIntent = intent;
      _leaving = true;
      // Finish freezes the workout: no deadline may complete a set while
      // the entry is written or awaits its retry (spec A1).
      if (intent == _SaveIntent.complete) _session.pause();
      _syncAlert();
      _syncAwake();
    }
    _pendingWrites++;
    if (mounted) setState(() {});
    final operation = _writes.then((_) async {
      try {
        if (validationError != null) throw validationError;
        var stored = true;
        if (intent == _SaveIntent.complete) {
          final complete = _config.onComplete;
          if (complete == null) {
            throw StateError('Training history unavailable');
          }
          _pendingCompletion ??= _session.completion(note: _note.text);
          await complete(_pendingCompletion!);
        } else {
          stored = await persist(snapshot);
        }
        if (!mounted) return;
        _saveFailed = false;
        if (intent == _SaveIntent.checkpoint) {
          _hasSaved = stored;
          _notStored = !stored;
          return;
        }
        if (intent == _SaveIntent.leave && !stored) {
          // The place was refused: never close as if it were kept (spec A7).
          // Stay and offer Finish, which still saves the workout.
          _hasSaved = false;
          _notStored = true;
          _leaving = false;
          if (_pendingCompletion != null) {
            // A failed completion still awaits its retry: keep Retry visible.
            _saveFailed = true;
            _retryIntent = _SaveIntent.complete;
            _terminalIntent = _SaveIntent.complete;
          } else {
            _terminalIntent = null;
          }
          _syncAwake();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_leaveUnstored());
          });
          return;
        }
        _close();
      } on TrainingCompletionDeleted {
        if (!mounted) return;
        showAppSnack(
          context,
          context.l10n.trainingHistoryAlreadyDeleted,
          tone: SnackTone.warning,
        );
        _close();
      } on TrainingCompletionSourceRetired {
        if (!mounted) return;
        showAppSnack(
          context,
          context.l10n.trainingHistorySourceChanged,
          tone: SnackTone.warning,
        );
        _close();
      } catch (_) {
        if (!mounted) return;
        // An older checkpoint cannot unlock or replace a newer terminal intent.
        if (intent == _SaveIntent.checkpoint && _terminalIntent != null) return;
        _saveFailed = true;
        _retryIntent = intent;
        _leaving = false;
      } finally {
        _pendingWrites--;
        if (mounted) setState(() {});
      }
    });
    _writes = operation;
    return operation;
  }

  void _close() {
    setState(() => _allowPop = true);
    // PopScope must rebuild before the programmatic pop.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A reminder may have opened above the player during the write.
      if (mounted) finishOwnRoute(context);
    });
  }

  /// New work supersedes a failed exit. Even a retry before the next
  /// debounced checkpoint must never discard those edits.
  void _abandonExit() {
    _terminalIntent = null;
    _retryIntent = _SaveIntent.checkpoint;
  }

  void _act(VoidCallback action) {
    if (!_enabled) return;
    _abandonExit();
    action();
  }

  // --- Dialogs and the finish sheet -----------------------------------------

  Future<bool> _confirm({required bool discard}) async {
    if (_dialogOpen || _leaving) return false;
    _dialogOpen = true;
    final l = context.l10n;
    final confirmed = await showEatovaDialog<bool>(
      context: context,
      builder: (context) => EatovaConfirmDialog(
        title: discard
            ? l.trainingTimerDiscardTitle
            : l.trainingTimerLeaveTitle,
        body: discard ? l.trainingTimerDiscardBody : l.trainingTimerLeaveBody,
        icon: discard ? AppIcons.delete : AppIcons.pause,
        destructive: discard,
        cancelLabel: l.trainingTimerStay,
        onCancel: () => Navigator.pop(context, false),
        confirmKey: const ValueKey('training-timer-confirm-exit'),
        confirmLabel: discard
            ? l.trainingTimerDiscard
            : l.trainingTimerSaveLeave,
        onConfirm: () => Navigator.pop(context, true),
      ),
    );
    _dialogOpen = false;
    if (mounted) {
      _session.catchUp();
      _syncAwake();
    }
    return mounted && confirmed == true;
  }

  Future<void> _leave() async {
    // A refused checkpoint cannot keep the place; never promise it.
    if (_notStored && !_leaving) return _leaveUnstored();
    if (!await _confirm(discard: false)) return;
    // Leaving is an explicit pause: no timer runs while the player is gone.
    _session.pause();
    await _persist(_SaveIntent.leave);
  }

  /// Leaving when the place cannot be stored (spec A7): say so and offer
  /// Finish, which still saves the workout with its frozen plan copy. It
  /// also works while a failed completion awaits its retry, so a refused
  /// place never leaves the player without an exit.
  Future<void> _leaveUnstored() async {
    if (_dialogOpen || _sheetOpen || _leaving || !mounted) return;
    _dialogOpen = true;
    final l = context.l10n;
    final canFinish =
        _pendingCompletion != null || _session.completedSetCount > 0;
    final choice = await showEatovaDialog<_UnstoredChoice>(
      context: context,
      builder: (context) => EatovaDialog(
        title: l.trainingTimerLeaveUnstoredTitle,
        content: Text(
          canFinish
              ? l.trainingTimerLeaveUnstoredBody
              : l.trainingTimerLeaveUnstoredBodyEmpty,
        ),
        icon: AppIcons.cloudOff,
        actions: [
          if (canFinish)
            EatovaDialogAction(
              buttonKey: const ValueKey('training-timer-unstored-finish'),
              label: l.trainingTimerFinishShort,
              onPressed: () => Navigator.pop(context, _UnstoredChoice.finish),
            ),
          EatovaDialogAction(
            buttonKey: const ValueKey('training-timer-unstored-leave'),
            label: l.trainingTimerLeaveUnstored,
            onPressed: () => Navigator.pop(context, _UnstoredChoice.leave),
            // Next to Finish it is the soft danger alternative, alone the
            // filled danger action.
            secondary: canFinish,
            destructive: true,
          ),
          EatovaDialogAction(
            buttonKey: const ValueKey('training-timer-unstored-stay'),
            label: l.trainingTimerStay,
            onPressed: () => Navigator.pop(context, _UnstoredChoice.stay),
            secondary: true,
            quiet: true,
            // Keyboard focus starts on the safe way out.
            autofocus: true,
          ),
        ],
      ),
    );
    _dialogOpen = false;
    if (!mounted || _leaving) return;
    _session.catchUp();
    _syncAwake();
    switch (choice) {
      case _UnstoredChoice.finish when _pendingCompletion != null:
        // The sheet is locked behind the pending entry; retry that entry.
        await _persist(_SaveIntent.complete);
      case _UnstoredChoice.finish:
        await _openFinishSheet();
      case _UnstoredChoice.leave:
        _leaveWithoutSaving();
      case _UnstoredChoice.stay || null:
        break;
    }
  }

  /// Closes without a write: the store refused this place, and the dispose
  /// checkpoint must not try again.
  void _leaveWithoutSaving() {
    if (_leaving) return;
    _terminalIntent = _SaveIntent.leave;
    _leaving = true;
    _syncAlert();
    _syncAwake();
    _close();
  }

  Future<void> _discard() async {
    if (!await _confirm(discard: true)) return;
    await _persist(_SaveIntent.clear);
  }

  Future<void> _editRest() async {
    final target = _session.activeSet;
    if (!_enabled ||
        !_visible() ||
        target == null ||
        _session.phase != TrainingSessionPhase.exercise) {
      return;
    }
    _sheetOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    _syncAwake();
    int? chosen;
    try {
      chosen = await showEatovaSheet<int>(
        context,
        PulsRestEditor(initial: _session.restSecondsFor(target.exerciseIndex)),
      );
    } finally {
      _sheetOpen = false;
      if (mounted) {
        if (_visible()) _session.catchUp();
        _syncAwake();
      }
    }
    if (!mounted ||
        !_enabled ||
        chosen == null ||
        target != _session.activeSet ||
        _session.phase != TrainingSessionPhase.exercise) {
      return;
    }
    _abandonExit();
    _session.setExerciseRest(target, chosen);
    await _persist();
  }

  Future<void> _overview() async {
    if (!_enabled || !_visible()) return;
    _sheetOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    _syncAwake();
    try {
      await showEatovaSheet<void>(
        context,
        PulsOverview(session: _session, moves: _demos),
      );
    } finally {
      _sheetOpen = false;
      if (mounted) {
        if (_visible()) _session.catchUp();
        _syncAwake();
      }
    }
  }

  Future<void> _pauseWorkout() async {
    if (!_visible() || !_enabled) return;
    _session.catchUp();
    if (_session.phase == TrainingSessionPhase.review) return;
    final running = _session.isRunning;
    final target = _session.activeSet;
    final phase = _session.phase;
    _sheetOpen = true;
    _pauseOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    _act(_session.holdWorkout);
    _syncAwake();
    PulsPauseChoice? choice;
    try {
      choice = await showEatovaSheet<PulsPauseChoice>(
        context,
        PulsPauseSheet(
          elapsed: _session.elapsed?.inSeconds ?? 0,
          completed: _session.completedSetCount,
          total: _session.totalSets,
        ),
      );
    } finally {
      _sheetOpen = false;
      _pauseOpen = false;
      if (mounted) {
        _session.releaseWorkout();
        _syncAwake();
        if (_enabled && !_leaving) unawaited(_persist());
      }
    }
    if (!mounted || !_enabled) return;
    if (choice == PulsPauseChoice.finish) await _openFinishSheet();
    if (!mounted ||
        !_enabled ||
        !_visible() ||
        !running ||
        _session.activeSet != target ||
        _session.phase != phase) {
      return;
    }
    _act(
      phase == TrainingSessionPhase.rest
          ? _session.start
          : _session.startActiveSet,
    );
  }

  Future<void> _openFinishSheet() async {
    if (_sheetOpen || _dialogOpen || !_enabled || !mounted) return;
    _sheetOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    final choice = await showPlayerFinishSheet(
      context,
      workoutTitle: _session.workout.title,
      elapsed: _elapsedSeconds,
      completed: _session.completedSetCount,
      skipped: _session.skippedSets.length,
      open: _session.openSetCount,
      total: _session.totalSets,
      valuesValid: _completionValuesValid,
      activeValid: _activeValid,
      note: _note,
      onNoteChanged: _persistSoon,
      records: sessionPersonalRecords(
        history: _config.history,
        workout: _session.workout,
        sets: _session.completedSets
            .map(_session.actualFor)
            .whereType<TrainingSetActual>(),
        sessionId: _session.sessionId,
      ),
    );
    _sheetOpen = false;
    if (!mounted || !_enabled) return;
    switch (choice) {
      case PlayerFinishChoice.save:
        await _persist(_SaveIntent.complete);
      case PlayerFinishChoice.logRest:
        // Checked before recording: once logged, the active row's stale
        // draft would already be in the ledger.
        if (!_activeValid || !_completionValuesValid) return;
        _act(_session.completeOpenSetsAsShown);
        await _persist(_SaveIntent.complete);
      case PlayerFinishChoice.discard:
        await _discard();
      case PlayerFinishChoice.keepTraining:
        // Skipped to the end: keep training reopens those skips.
        if (_session.phase == TrainingSessionPhase.review) {
          _act(_session.reopenTrailingSkips);
        }
      case null:
        break;
    }
  }

  bool get _completionValuesValid =>
      _invalid.every((cell) => !_session.isCompleted(cell.$1)) &&
      _session.completedSets.every((reference) {
        final actual = _session.actualFor(reference);
        return actual != null &&
            (_session.workout.exercises[reference.exerciseIndex].isTimed ||
                actual.reps != null);
      });

  // --- List -----------------------------------------------------------------

  VoidCallback? _demoFor(int index) {
    final move = _demos[index];
    return move == null ? null : () => unawaited(_openDemo(move));
  }

  Future<void> _openDemo(ExerciseMove move) async {
    if (!_enabled || !_visible()) return;
    _sheetOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_debounce != null) unawaited(_persist());
    _syncAwake();
    try {
      await showExerciseDemo(context, move, session: _demoSession);
    } finally {
      _sheetOpen = false;
      // Apply any elapsed deadline as unseen before a foreground tick can
      // start the next interval. An explicit pause stays paused.
      if (mounted && _visible()) {
        _session.catchUp();
        _syncAwake();
      }
    }
  }

  GlobalKey _rowKey(TrainingSetReference reference) =>
      _rowKeys.putIfAbsent(reference, GlobalKey.new);

  /// On a short screen the user may have scrolled beyond the timer to
  /// reach Start. Bring it and as much of the demonstration back as fits.
  void _revealInterval() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          !_session.isRunning ||
          _session.phase != TrainingSessionPhase.exercise) {
        return;
      }
      final timer = _interval.currentContext?.findRenderObject();
      final area = _scroll.position.context.notificationContext
          ?.findRenderObject();
      if (timer is! RenderBox ||
          area is! RenderBox ||
          !timer.attached ||
          !area.attached) {
        return;
      }
      final end =
          timer.localToGlobal(Offset(0, timer.size.height)).dy -
          area.localToGlobal(Offset.zero).dy +
          _scroll.offset;
      final y = (end + kSpace8 - _scroll.position.viewportDimension).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if ((_scroll.offset - y).abs() < 1) return;
      if (reducedMotion(context)) {
        _scroll.jumpTo(y);
        return;
      }
      unawaited(
        _scroll.animateTo(
          y,
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  /// Start each exercise at its demonstration. Only adjust subsequent sets
  /// if the actual input row is obscured by the keyboard or the rest bar.
  void _scrollToActive({bool newExercise = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final active = _session.activeSet;
      if (active == null) return;
      final target = _rowKeys[active]?.currentContext;
      if (target == null) return;
      final row = target.findRenderObject();
      final area = _scroll.position.context.notificationContext
          ?.findRenderObject();
      if (row is! RenderBox ||
          area is! RenderBox ||
          !row.attached ||
          !area.attached) {
        return;
      }
      final top =
          row.localToGlobal(Offset.zero).dy -
          area.localToGlobal(Offset.zero).dy;
      final bottom = top + row.size.height;
      final viewport = _scroll.position.viewportDimension;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      if (!keyboard &&
          ((newExercise && active.setIndex == 0) ||
              bottom + _scroll.offset <= viewport)) {
        if (_scroll.offset != 0) _scroll.jumpTo(0);
        return;
      }
      if (top >= 0 && bottom <= viewport) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: bottom > viewport ? .95 : .05,
          duration: motionDuration(context, const Duration(milliseconds: 190)),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  PlayerActions get _actions => PlayerActions(
    complete: () {
      FocusManager.instance.primaryFocus?.unfocus();
      _act(_session.completeActiveSet);
    },
    start: () {
      if (!_activeValid) return;
      FocusManager.instance.primaryFocus?.unfocus();
      _act(_session.startActiveSet);
    },
    undo: () => _act(_session.undoLastCompleted),
    skipSet: () => _act(_session.skipActiveSet),
    skipExercise: () => _act(_session.nextExercise),
    completeRemaining: () => _act(_session.completeRemainingAsPlanned),
    editActive: (reps, weightKg) {
      if (!_enabled) return;
      _session.setCurrentActual(reps: reps, weightKg: weightKg);
      setState(() {});
      _persistSoon();
    },
    editCompleted: (reference, reps, weightKg) {
      if (!_enabled) return;
      _session.setCompletedActual(reference, reps: reps, weightKg: weightKg);
      _persistSoon();
    },
    validity: (reference, cell, valid) {
      final changed = valid
          ? _invalid.remove((reference, cell))
          : _invalid.add((reference, cell));
      if (!changed || !mounted) return;
      // The timer can log a set while its field is still focused, including
      // after a chained rest. An invalid optional weight must never commit
      // the last valid partial input or a previous workout's prefill.
      if (!valid &&
          cell == 'weight' &&
          reference == _session.activeSet &&
          (_session.activeExercise?.isTimed ?? false)) {
        _session.setCurrentActual();
        _persistSoon();
      }
      // An unmounting field reports while the tree is locked; the set is
      // current at once (a finish sheet opening after this frame reads it).
      if (WidgetsBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      } else {
        setState(() {});
      }
    },
    copyLast: (last) {
      if (!_enabled) return;
      // A focused field keeps its text; let it show the copied values.
      FocusManager.instance.primaryFocus?.unfocus();
      final timed = _session.activeExercise?.isTimed ?? true;
      _session.setCurrentActual(
        reps: timed ? null : last.reps ?? _session.actualReps,
        weightKg: last.weightKg,
      );
      setState(() => _copyRevision++);
      _persistSoon();
    },
  );

  /// The progression chip's tap: the suggestion becomes the active draft,
  /// like Copy last time; nothing changes without it (T3).
  void _applySuggestion(TrainingProgression suggestion) {
    if (!_enabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _session.setCurrentActual(
      reps: suggestion.reps ?? _session.actualReps,
      weightKg: suggestion.weightKg ?? _session.actualWeightKg,
    );
    setState(() => _copyRevision++);
    _persistSoon();
  }

  bool get _activeValid {
    final active = _session.activeSet;
    return active == null || !_invalid.any((cell) => cell.$1 == active);
  }

  String _nextValues(TrainingSetReference active) {
    final l = context.l10n;
    final ex = _session.workout.exercises[active.exerciseIndex];
    final weight = _session.shownWeight(active);
    final duration = ex.durationSeconds;
    if (duration != null) {
      return [
        l.trainingHistorySetSeconds(duration),
        if (weight != null)
          l.trainingHistoryWeightValue(formatTrainingWeight(weight, l)),
      ].join(' · ');
    }
    final reps = _session.shownReps(active) ?? ex.reps!;
    return weight == null
        ? l.trainingHistoryRepsValue(reps)
        : l.trainingHistorySetRepsWeight(reps, formatTrainingWeight(weight, l));
  }

  PlayerRestState? _restState() {
    final active = _session.activeSet;
    if (_session.phase != TrainingSessionPhase.rest || active == null) {
      return null;
    }
    return PlayerRestState(
      seconds: _session.displaySeconds,
      plannedSeconds: _session.phaseDuration.inSeconds,
      nextMove: _demos[active.exerciseIndex],
      running: _session.isRunning,
      nextExercise: _session.workout.exercises[active.exerciseIndex].name,
      nextSet: active.setIndex + 1,
      nextValues: _nextValues(active),
      onPause: () => _act(_session.pause),
      onUndo: _session.lastCompleted == null
          ? null
          : () => _act(_session.undoLastCompleted),
      onShowDemo: _demoFor(active.exerciseIndex),
      alertsOff: _alertsOff,
      enabled: _enabled,
      onShorter: () => _act(() => _session.adjustRest(-_restStep)),
      onLonger: _session.canAdjustRest(_restStep)
          ? () => _act(() => _session.adjustRest(_restStep))
          : null,
      onSkip: () => _act(_session.continueAfterRest),
      onResume: () => _act(_session.start),
      alertsAsk: _alertPermission == RestAlertPermission.notAsked,
      onAlertsOff: () => unawaited(_alertsOffTapped()),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _elapsedTimer?.cancel();
    _elapsedSeconds.dispose();
    _demoSession.dispose();
    _coverAnimation?.removeListener(_routeCoverageChanged);
    _debounce?.cancel();
    _session.removeListener(_sessionChanged);
    // External route removal cannot await a save. Retain queue order and never
    // enqueue behind a terminal clear. Root rejects writes after account
    // changes. A running rest keeps its deadline in this checkpoint.
    if (!_leaving && _terminalIntent == null) {
      try {
        final snapshot = _recoverySnapshot();
        final persist = _config.onPersist;
        _writes = _writes
            .then((_) => persist(snapshot))
            .catchError((Object _) => false);
      } catch (_) {
        // Retain the last valid checkpoint if an external edit is invalid.
      }
    }
    // A player never leaves an alert behind (account switch, sign-out).
    unawaited(_quiet(_config.restAlerts.cancelRestAlert(_alertId)));
    unawaited(_quiet(_config.restAlerts.cancelRestAlert(_followUpId)));
    if (_awake) {
      unawaited(
        _quiet(
          _config.screenAwake.setKeepAwake(
            false,
            owner: trainingPlayerAwakeOwner,
          ),
        ),
      );
    }
    _session.dispose();
    _scroll.dispose();
    _note.dispose();
    super.dispose();
  }

  // Only the presentation order follows the current exercise. The stored
  // ledger, target references and field keys remain in their original order.
  Widget _sequence(BuildContext context, double available) {
    final t = context.t;
    final l = context.l10n;
    final active = _session.activeSet?.exerciseIndex;
    final length = _session.workout.exercises.length;
    final next = active == null ? length : active + 1;
    final past = active ?? length;
    final actions = _actions;
    Widget card(int e) => PlayerExerciseCard(
      key: ValueKey('training-player-exercise-$e'),
      session: _session,
      exerciseIndex: e,
      move: _demos[e],
      viewportHeight: available,
      restSeconds: _session.restSecondsFor(e),
      onOverview: () => unawaited(_overview()),
      onTimerChanged: (seconds) {
        if (!_enabled || !_visible()) return;
        final target = _session.activeSet;
        if (target == null || target.exerciseIndex != e) return;
        _act(() => _session.setExerciseTimer(target, seconds));
      },
      onRestTap: _session.phase == TrainingSessionPhase.exercise
          ? () => unawaited(_editRest())
          : null,
      motionActive: _enabled && !_restExpanded && _routeCurrent,
      intervalKey: _interval,
      onShowDemo: _demoFor(e),
      lastTime: e < _lastTime.length ? _lastTime[e] : const [],
      progression: e < _progression.length ? _progression[e] : null,
      onApplyProgression: _applySuggestion,
      actions: actions,
      expanded: _expanded.contains(e),
      onToggleExpanded: () => setState(
        () => _expanded.contains(e) ? _expanded.remove(e) : _expanded.add(e),
      ),
      notesOpen: _notesOpen.contains(e),
      onToggleNotes: () => setState(
        () => _notesOpen.contains(e) ? _notesOpen.remove(e) : _notesOpen.add(e),
      ),
      rowKey: _rowKey,
      activeValid: _activeValid,
      enabled: _enabled,
      copyRevision: _copyRevision,
    );
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 22, 4, 0),
      child: HeadingSemantics(
        level: 2,
        child: Text(title, style: AppType.section(t.ink)),
      ),
    );
    return SingleChildScrollView(
      key: const ValueKey('training-player-list'),
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active != null) card(active),
          if (next < length) ...[
            section(l.trainingPlayerNext),
            for (var e = next; e < length; e++) ...[
              if (e != next) Divider(color: t.line, height: 1),
              card(e),
            ],
          ],
          if (past > 0) ...[
            section(l.trainingPlayerEarlier),
            for (var e = past - 1; e >= 0; e--) ...[
              if (e < past - 1) Divider(height: 1, color: t.line),
              card(e),
            ],
          ],
          const SizedBox(height: 12),
          if (!_completionValuesValid) ...[
            SignalNote(
              l.trainingActualMissing,
              tone: t.warning,
              icon: AppIcons.warning,
              boxed: true,
            ),
            const SizedBox(height: 10),
          ],
          // Spoken only when the place is not kept: "saving / saved" after
          // every ✓ and edit would talk over the set and rest announcements
          // (a failed save speaks through its own error row).
          Semantics(
            liveRegion: _notStored && !_saveFailed,
            child: Text(
              _saveFailed
                  ? l.trainingTimerNotSaved
                  : _notStored
                  ? l.trainingTimerNotStored
                  : _pendingWrites > 0
                  ? l.trainingTimerSaving
                  : _hasSaved
                  ? l.trainingTimerSaved
                  : l.trainingTimerNotSaved,
              key: const ValueKey('training-timer-save-status'),
              textAlign: TextAlign.center,
              style: AppType.ui(13, color: _notStored ? t.warning : t.ink2),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final rest = _restState();
    final running = _session.isRunning;
    final canResume =
        !running &&
        _session.phase != TrainingSessionPhase.review &&
        _session.remaining > Duration.zero &&
        (_session.phase == TrainingSessionPhase.rest ||
            (_session.exercise.isTimed &&
                _session.remaining < _session.phaseDuration));

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlayerHeader(
          title: _session.workout.title,
          done: _session.completedSetCount,
          total: _session.totalSets,
          elapsed: _elapsedSeconds,
          enabled: _enabled,
          backEnabled: !_leaving,
          onBack: () => unawaited(_leave()),
          onFinish: () => unawaited(_openFinishSheet()),
          onDiscard: () => unawaited(_discard()),
          onPauseWorkout: () => unawaited(_pauseWorkout()),
          onPause: running ? () => _act(_session.pause) : null,
          onResume: canResume
              ? () => _act(
                  _session.phase == TrainingSessionPhase.rest
                      ? _session.start
                      : _session.startActiveSet,
                )
              : null,
        ),
        if (_saveFailed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SignalNote(
              l.trainingTimerSaveFailed,
              key: const ValueKey('training-timer-save-error'),
              tone: t.danger,
              icon: AppIcons.error,
              boxed: true,
              liveRegion: true,
              action: SoftPillButton(
                key: const ValueKey('training-timer-retry'),
                onTap: _pendingWrites > 0
                    ? null
                    : () => unawaited(_persist(_retryIntent)),
                icon: AppIcons.refresh,
                label: l.trainingTimerRetry,
              ),
            ),
          ),
      ],
    );
    final rowHeight = MediaQuery.textScalerOf(context).scale(40) + 32;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final body = LayoutBuilder(
      builder: (context, constraints) {
        // The bar never takes the list's active row: the
        // keyboard shrinks the body while the next weight
        // is typed. Without room for one of its controls
        // it waits for the keyboard to close.
        final room = constraints.maxHeight - rowHeight;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => _sequence(context, box.maxHeight),
              ),
            ),
            if (rest != null && !_restExpanded && room >= _restBarMinHeight)
              ConstrainedBox(
                // Large text: the bar scrolls instead of
                // eating the list (the full view is one
                // tap away).
                constraints: BoxConstraints(
                  maxHeight: math.min(
                    MediaQuery.sizeOf(context).height * 0.4,
                    room,
                  ),
                ),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(
                    begin: reducedMotion(context) ? 1.0 : .65,
                    end: 1.0,
                  ),
                  duration: motionDuration(
                    context,
                    const Duration(milliseconds: 170),
                  ),
                  curve: Curves.easeOutCubic,
                  builder: (_, value, child) =>
                      Opacity(opacity: value, child: child),
                  child: PlayerRestBar(
                    rest: rest,
                    onExpand: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      setState(() => _restExpanded = true);
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );

    return ExerciseDemoScope(
      session: _demoSession,
      child: PopScope(
        canPop: _allowPop,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (_restExpanded) {
            setState(() => _restExpanded = false);
          } else if (!_leaving) {
            unawaited(_leave());
          }
        },
        child: Scaffold(
          backgroundColor: t.bg,
          body: DecoratedBox(
            decoration: const BoxDecoration(gradient: Puls.background),
            child: SafeArea(
              child: ReadableWidth(
                child: Stack(
                  children: [
                    ExcludeFocus(
                      excluding: _restExpanded,
                      child: ExcludeSemantics(
                        excluding: _restExpanded,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // A long title and a failed checkpoint can exceed the
                            // entire space above the keyboard. Keep Retry in view
                            // and leave a usable row below, even during a rest.
                            final reserve =
                                rowHeight +
                                (rest != null && !keyboard
                                    ? _restBarMinHeight
                                    : 0);
                            final height = constraints.maxHeight;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight:
                                        height -
                                        math.min(height * 0.6, reserve),
                                  ),
                                  child: SingleChildScrollView(
                                    primary: false,
                                    reverse: _saveFailed,
                                    child: header,
                                  ),
                                ),
                                Expanded(child: body),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    if (rest != null && _restExpanded)
                      Positioned.fill(
                        child: PlayerRestView(
                          rest: rest,
                          onCollapse: () =>
                              setState(() => _restExpanded = false),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Alerts, the display flag and settings links never break the workout.
Future<void> _quiet(Future<void> future) => future.catchError((Object _) {});
