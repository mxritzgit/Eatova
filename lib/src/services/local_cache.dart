import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:isolate';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ai_consent.dart';
import '../models/favorite_meal.dart';
import '../models/fitness_recipe.dart';
import '../models/lifetime_stats.dart';
import '../models/logged_meal.dart';
import '../models/planned_meal.dart';
import '../models/reminder_time.dart';
import '../models/training_plan.dart';
import '../models/training_plan_head.dart';
import '../models/training_history.dart';
import '../models/training_session.dart';
import '../models/user_profile.dart';
import '../models/weight_log.dart';
import 'crash_reporter.dart';
import 'durable_cache_store.dart';
import 'key_value_store.dart';
import 'local_day.dart';
import 'secure_cache_store.dart';
import 'sync_outbox.dart';
import 'sync_operation_payload.dart';
import 'training_session_source.dart';
import 'uuid.dart';

export 'key_value_store.dart';

part 'local_cache_mutations.dart';

/// Legacy adapter for migration and tests. Production uses SQLite through
/// [LocalCache.create]; preferences cannot acknowledge a durable transaction.
class SharedPreferencesStore implements KeyValueStore {
  SharedPreferencesStore(this._prefs);

  final SharedPreferences _prefs;

  static Future<SharedPreferencesStore> create() async {
    final prefs = await SharedPreferences.getInstance();
    return SharedPreferencesStore(prefs);
  }

  @override
  Future<String?> getString(String key) async => _prefs.getString(key);

  @override
  Future<void> setString(String key, String value) async {
    if (!await _prefs.setString(key, value)) {
      throw StateError('Preferences write was not acknowledged');
    }
  }

  @override
  Future<void> remove(String key) async {
    if (!await _prefs.remove(key)) {
      throw StateError('Preferences removal was not acknowledged');
    }
  }
}

/// Encrypted, transactional cache for one user's data (DATA-3).
///
/// An offline cold start must not show the bare ctor defaults, and a following
/// save must not overwrite the real server row with them. HomePage hydrates
/// from this cache first, then from the network; every persisted mutation
/// writes here too.
///
/// Keyed per user. Hydration reads are defensive; authoritative mutation
/// snapshots reject unreadable data instead of treating it as empty.
class LocalCache {
  LocalCache(this._store, this._userId) {
    _open.add(this);
  }

  final KeyValueStore _store;
  final String _userId;

  /// Every instance not yet closed, so a purge from OUTSIDE the store (the
  /// AuthGate builds its own instance on session loss) can silence the
  /// store's instance first — see [closeInstancesFor]. Instances are few
  /// (one per session) and leave the set on [close].
  static final Set<LocalCache> _open = <LocalCache>{};

  /// Lifecycle fence (review 2026-08-27, F1-02): once set, EVERY write path
  /// is a no-op. Reads keep working. Set by
  /// [clear] and [close]; never reset — a purged namespace is not reused by
  /// this instance.
  bool _closed = false;

  bool get isClosed => _closed;

  /// Closes this instance: turns every later write into a no-op. Idempotent.
  /// [clear] calls it first, so a straggling write (running snapshot, late
  /// live-op callback) cannot put PII back into a purged slot.
  void close() {
    _closed = true;
    _open.remove(this);
  }

  /// Closes every open instance of [userId] AND waits for the writes already
  /// inside the store — the AuthGate purge runs on a SECOND instance and must
  /// silence the store's own one, else its late callbacks write after the
  /// purge.
  ///
  /// P3-01: closing alone is not enough. The [_closed] fence only stops writes
  /// that have not STARTED; a blob already handed to the encryption isolate is
  /// past it and lands 200-400 ms later. The purge
  /// removes through the SECOND instance's own [EncryptedKeyValueStore], whose
  /// write queue serialises per key AND per instance, so that `remove` does not
  /// queue behind the running `setString` — the PII slot came back after the
  /// purge and survived the logout on the device. Waiting orders the two.
  ///
  /// Same reasoning as `HomeStore._clearCache`, which waits for a running
  /// snapshot; this is the AuthGate half of that protection. Bounded by
  /// [settleBudget] and never throws, so a hung store cannot block the auth
  /// transition — [_writeJson]'s own cleanup then takes over.
  static Future<void> closeInstancesFor(String userId) async {
    final betroffen =
        _open.where((cache) => cache._userId == userId).toList(growable: false);
    for (final cache in betroffen) {
      cache.close();
    }
    await Future.wait(betroffen.map((cache) => cache.settle()));
  }

  /// Upper bound for [settle]: local IO plus one isolate hop. Anything longer
  /// is a hung plugin, and a purge must not stall the auth transition behind
  /// it. Same value as `kCacheSnapshotWaitBudget` for the sibling wait.
  static const Duration settleBudget = Duration(seconds: 3);

  /// Writes that passed the [_closed] fence and are still running. Holds
  /// error-swallowing copies: [settle] only WAITS, the originating caller
  /// keeps its own error handling.
  final Set<Future<void>> _inFlightWrites = <Future<void>>{};

  /// Waits until every write that passed the fence has finished, at most
  /// [settleBudget]. Never throws.
  ///
  /// Needed by every purge that runs on a DIFFERENT instance, because only the
  /// store's per-key queue can order a `remove` behind a `setString` — and
  /// that queue is per instance ([closeInstancesFor]).
  Future<void> settle() {
    if (_inFlightWrites.isEmpty) return Future<void>.value();
    return _settleWrites().timeout(settleBudget, onTimeout: () {});
  }

  Future<void> _settleWrites() async {
    // A landing write can release the next one (a caller may chain writes),
    // so loop instead of waiting once.
    while (_inFlightWrites.isNotEmpty) {
      await Future.wait(_inFlightWrites.toList(growable: false));
    }
  }

  /// Registers [write] for [settle] and returns it UNCHANGED, so the caller
  /// still sees its result and its errors.
  Future<T> _trackWrite<T>(Future<T> write) {
    final Future<void> tracked =
        write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _inFlightWrites.add(tracked);
    unawaited(tracked.whenComplete(() => _inFlightWrites.remove(tracked)));
    return write;
  }

  /// Builds the production cache on transactional SQLite, encrypted with the OS
  /// keystore DEK (SEC-1, secure_cache_store.dart). Returns null on plugin
  /// error or when the DEK is neither readable nor creatable, so the caller
  /// runs on without a cache. No plaintext fallback — no cache beats an
  /// unencrypted one.
  ///
  /// The decorator is added only here; the public constructor still takes a
  /// bare [KeyValueStore] so tests can drive plaintext values.
  static Future<LocalCache?> create(String userId, {bool background = false}) async {
    try {
      final connection = await DurableCacheStore.acquire(
        databasePath: debugDatabasePath, background: background,
      );
      if (connection == null) return null;
      final cache = LocalCache(connection.store, userId)
        .._releaseStorage = connection.release;
      return cache;
    } on LegacyStorageConflict {
      rethrow;
    } catch (e, s) {
      dev.log('LocalCache.create failed', error: e, stackTrace: s,
          name: 'local_cache');
      return null;
    }
  }

  /// File-backed production wiring tests use an isolated temporary directory.
  static String? debugDatabasePath;

  Future<void> Function()? _releaseStorage;
  Future<void>? _storageRelease;

  /// Headless task completion releases only this handle. Another foreground
  /// owner keeps the shared database open. In-memory test stores need no IO.
  Future<void> releaseStorage() => _storageRelease ??= _releaseStorageNow();

  Future<void> _releaseStorageNow() async {
    close();
    // Physical teardown waits for accepted IO even after its UI wait expires.
    await _settleWrites();
    final release = _releaseStorage;
    _releaseStorage = null;
    await release?.call();
  }

  // Version prefix allows later schema migrations without crashing on old
  // entries (unknown keys are ignored).
  String get _profileKey => 'eatova.v1.profile.$_userId';

  /// Legacy slot of the former Today tab (daily_logs snapshot incl. mood
  /// note). No longer read or written, but still cleared in [clear] so old
  /// installs keep no PII after logout (M-1).
  String get _legacyDailyKey => 'eatova.v1.daily.$_userId';
  String get _statsKey => 'eatova.v1.stats.$_userId';
  String get _notificationsKey => 'eatova.v1.notifications_enabled.$_userId';
  String get _healthConnectKey => 'eatova.v1.health_connect_enabled.$_userId';

  /// [since] is when this account first connected: Health Connect answers
  /// back to 30 days before the first grant (2026-10-22).
  Future<void> writeHealthConnectEnabled(bool enabled, {DateTime? since}) =>
      _writeJson(_healthConnectKey, {
        'enabled': enabled,
        if (since != null) 'since': since.toUtc().toIso8601String(),
      });

  /// Only an intact boolean opt-in permits a silent Android reconnect.
  Future<bool> readHealthConnectEnabled() async =>
      (await _readJson(_healthConnectKey))?['enabled'] == true;

  /// When this account first connected Health Connect; null for an opt-in
  /// an older build stored.
  Future<DateTime?> readHealthConnectSince() async => DateTime.tryParse(
    '${(await _readJson(_healthConnectKey))?['since'] ?? ''}',
  );

  /// Today's Apple Health intro card for this account (2026-10-19):
  /// `pending`, `connected` or `dismissed`; missing for accounts onboarded
  /// by an older build. Cleared in [clear].
  String get _healthPromptKey => 'eatova.v1.health_prompt.$_userId';

  Future<void> writeHealthPrompt(String state) =>
      _writeJson(_healthPromptKey, <String, dynamic>{'state': state});

  Future<String?> readHealthPrompt() async {
    final state = (await _readJson(_healthPromptKey))?['state'];
    return state is String ? state : null;
  }

  /// This account's scale import (2026-10-22): `mode` (`auto` or `off`,
  /// missing until answered), `since` (the newest weigh-in a read returned)
  /// and `seen` (keys of imported samples, so a deleted import does not come
  /// back). Health data like the steps: cleared in [clear].
  String get _healthWeightImportKey =>
      'eatova.v1.health_weight_import.$_userId';

  Future<void> writeHealthWeightImport(Map<String, dynamic> state) =>
      _writeJson(_healthWeightImportKey, state);

  Future<Map<String, dynamic>?> readHealthWeightImport() =>
      _readJson(_healthWeightImportKey);

  // DATA-7 offline persistence: diary, favorites and weight log are mirrored
  // so an offline cold start does not begin with an empty diary. Plus the
  // write outbox and the pending lifetime-stats deltas, both of which must
  // survive an app kill. All slots are PII and are cleared in [clear].
  String get _loggedMealsKey => 'eatova.v1.logged_meals.$_userId';
  String get _favoritesKey => 'eatova.v1.favorites.$_userId';
  String get _weightLogKey => 'eatova.v1.weight_log.$_userId';
  String get _outboxKey => 'eatova.v1.outbox.$_userId';
  String get _pendingStatsKey => 'eatova.v1.pending_stats.$_userId';

  /// Gap A: user-created recipes, previously the only user collection with a
  /// single safety net (the outbox). Now the same write-through as diary and
  /// favorites. PII (ingredients, amounts) -> cleared in [clear].
  String get _userRecipesKey => 'eatova.v1.user_recipes.$_userId';
  String get _mealPlansKey => 'eatova.v1.meal_plans.$_userId';

  String get _trainingHistoryKey => 'eatova.v1.training_history.$_userId';
  String get _trainingHistoryDeletionsKey => 'eatova.v1.training_history_deletions.$_userId';
  String get _trainingPlansKey => 'eatova.v1.training_plans.$_userId';
  String get _trainingSelectionKey => 'eatova.v1.training_selection.$_userId';
  String get _trainingSessionKey => 'eatova.v1.training_session.$_userId';

  /// Daily activity: steps plus estimated burned kcal per local calendar day
  /// (blob key: YYYY-MM-DD, see local_day.dart). Health data, so PII ->
  /// cleared in [clear]. Local only, no Supabase table: a server sync would
  /// upload health data that is never needed there.
  String get _dailyActivityKey => 'eatova.v1.daily_activity.$_userId';

  // ---- Reminders (PROD-1) -------------------------------------------------
  // Opt-in flag for the local retention nudges, persisted per user so a cold
  // start only re-schedules them if the user opted in. Reuses the JSON slot
  // instead of a bool channel to keep the wire path uniform and defensive.

  /// Writes the reminder opt-in flag. No-op on plugin error (see _writeJson).
  Future<void> writeNotificationsEnabled(bool enabled) =>
      _writeJson(_notificationsKey, <String, dynamic>{'enabled': enabled});

  /// Reads the opt-in flag. Missing or corrupt -> null; the caller picks its
  /// default (in the app: off until the user opts in).
  Future<bool?> readNotificationsEnabled() async {
    final json = await _readJson(_notificationsKey);
    if (json == null) return null;
    final v = json['enabled'];
    return v is bool ? v : null;
  }

  // C4: the chosen reminder time and the answer to Today's one-time reminder
  // card. Same lifecycle as the opt-in: per account, cleared in [clear].
  String get _reminderTimeKey => 'eatova.v1.reminder_time.$_userId';
  String get _reminderPromptKey => 'eatova.v1.reminder_prompt.$_userId';

  Future<void> writeReminderTime(ReminderTime time) => _writeJson(
    _reminderTimeKey,
    <String, dynamic>{'hour': time.hour, 'minute': time.minute},
  );

  /// Missing or corrupt -> null; the caller falls back to 20:00.
  Future<ReminderTime?> readReminderTime() async {
    final json = await _readJson(_reminderTimeKey);
    if (json == null) return null;
    return ReminderTime.tryParse(json['hour'], json['minute']);
  }

  /// Records that the reminder card was answered (or made moot by a choice
  /// elsewhere), so it never shows again for this account.
  Future<void> writeReminderPromptAnswered() =>
      _writeJson(_reminderPromptKey, <String, dynamic>{'answered': true});

  Future<bool> readReminderPromptAnswered() async =>
      (await _readJson(_reminderPromptKey))?['answered'] == true;

  // The weekly check's result card on Today (2026-10-22): the day
  // "Verstanden" hid it, so it stays away for the rest of the week. Per
  // account, cleared in [clear].
  String get _weeklyResultSeenKey => 'eatova.v1.weekly_result_seen.$_userId';

  Future<void> writeWeeklyResultSeen(DateTime day) => _writeJson(
    _weeklyResultSeenKey,
    <String, dynamic>{'day': localDayKey(day)},
  );

  /// Missing or corrupt -> null: the card shows.
  Future<DateTime?> readWeeklyResultSeen() async =>
      parseLocalDayKey((await _readJson(_weeklyResultSeenKey))?['day']);

  // The weigh-in reminder's opt-in (review 2026-10-22). Same lifecycle as the
  // evening reminder's: per account, true only while the OS delivered.
  String get _weighInReminderKey => 'eatova.v1.weigh_in_reminder.$_userId';

  Future<void> writeWeighInReminderEnabled(bool enabled) =>
      _writeJson(_weighInReminderKey, <String, dynamic>{'enabled': enabled});

  /// Missing or corrupt -> false: the reminder is opt-in.
  Future<bool> readWeighInReminderEnabled() async =>
      (await _readJson(_weighInReminderKey))?['enabled'] == true;

  // ---- AI consent (2026-10-19) ---------------------------------------------
  // The account's latest AI consent decision, cached so the AI entry points
  // need no round trip. Only an unlogged withdrawal is durable sync state.
  String get _aiConsentKey => 'eatova.v1.ai_consent.$_userId';
  // This slot only ever holds a withdrawal. Logout can preserve it even
  // when the keystore is temporarily unable to decrypt the grant slot.
  String get _withdrawalKey => 'eatova.v1.pending_ai_withdrawal.$_userId';

  Future<void> writeAiConsent(Map<String, dynamic> record) {
    if (_closed) return Future<void>.value();
    final value = Map<String, dynamic>.of(record);
    return _trackWrite(_queueSlot(_aiConsentKey, () async {
      final pending = _pendingWithdrawal(value);
      final storage = _store;
      if (storage is AtomicKeyValueStore) {
        final encoded = jsonEncode(value);
        await storage.writeBatch({
          _withdrawalKey: pending ? encoded : null,
          _aiConsentKey: pending || _closed ? null : encoded,
        });
      } else if (pending) {
        // The withdrawal takes precedence even if removing an old grant fails.
        if (await _writeDurableNow(_withdrawalKey, 'pending_ai_withdrawal', value)) {
          await storage.remove(_aiConsentKey);
        }
      } else {
        await _writeJsonNow(_aiConsentKey, value);
        await storage.remove(_withdrawalKey);
      }
    }));
  }

  static bool _pendingWithdrawal(Map<String, dynamic>? value) {
    final record = AiConsentRecord.fromJson(value);
    return record != null && record.pendingUpload &&
        value!.length == record.toJson().length;
  }

  // An older installation may still have the pending record in ai_consent.
  Future<({bool keep, Map<String, int> versions})> _consentForLogout() async {
    try {
      final storage = _store;
      final snapshot = storage is AtomicKeyValueStore
          ? await storage.readSnapshot([_aiConsentKey])
          : null;
      final raw = snapshot == null
          ? await storage.getString(_aiConsentKey)
          : snapshot.values[_aiConsentKey];
      return (
        keep: _pendingWithdrawal(LocalCacheMutations._decode(raw)),
        versions: snapshot?.versions ?? const <String, int>{},
      );
    } on FormatException {
      // Broken content cannot hold a usable decision.
      return (keep: false, versions: const <String, int>{});
    } catch (_) {
      // Older versions used this same encrypted slot for withdrawals.
      // Defer its classification when storage is temporarily unavailable.
      // The session-guarded purge still removes the other account data.
      return (keep: true, versions: const <String, int>{});
    }
  }

  Future<Map<String, dynamic>?> readAiConsent() =>
      _queueSlot(_aiConsentKey, () async {
        final storage = _store;
        final raw = storage is AtomicKeyValueStore
            ? (await storage.readSnapshot([_withdrawalKey])).values[_withdrawalKey]
            : await storage.getString(_withdrawalKey);
        if (raw != null) {
          final pending = LocalCacheMutations._decode(raw);
          if (!_pendingWithdrawal(pending)) {
            throw const FormatException('Invalid pending withdrawal');
          }
          return pending;
        }
        // Do not turn a temporary read failure into "no local withdrawal".
        try {
          final legacy = storage is AtomicKeyValueStore
              ? (await storage.readSnapshot([_aiConsentKey])).values[_aiConsentKey]
              : await storage.getString(_aiConsentKey);
          return LocalCacheMutations._decode(legacy);
        } on FormatException {
          return null;
        }
      });

  // ---- Coach quota (2026-10-22) -------------------------------------------
  // The account's last known Coach quota (server-named daily limit, questions
  // used, UTC day), so a cold start knows the limit and a used-up day before
  // the server answers. No message content; cleared with the other slots.
  String get _coachQuotaKey => 'eatova.v1.coach_quota.$_userId';

  Future<void> writeCoachQuota(Map<String, dynamic> record) =>
      _writeJson(_coachQuotaKey, record);

  /// Missing or corrupt -> null (nothing remembered).
  Future<Map<String, dynamic>?> readCoachQuota() => _readJson(_coachQuotaKey);

  // ---- Premium (2026-10-25) ------------------------------------------------
  // The account's last plan snapshot (`get_my_plan`: tier, limits, today's
  // usage, the subscription without any store key), the onboarding paywall's
  // answer, the `legacy_until` whose notice was dismissed, and the UTC day
  // each "Mehr mit Premium" was last offered. The server is the record for
  // the plan; all four are cleared with the other account slots.
  String get _planStatusKey => 'eatova.v1.plan_status.$_userId';
  String get _paywallPromptKey => 'eatova.v1.paywall_prompt.$_userId';
  String get _legacyNoticeKey => 'eatova.v1.legacy_notice.$_userId';
  String get _upsellShownKey => 'eatova.v1.upsell_shown.$_userId';

  Future<void> writePlanStatus(Map<String, dynamic> snapshot) =>
      _writeJson(_planStatusKey, snapshot);

  /// Missing or corrupt -> null (the plan is not known yet).
  Future<Map<String, dynamic>?> readPlanStatus() => _readJson(_planStatusKey);

  /// `pending` or `answered`.
  Future<void> writePaywallPrompt(String state) =>
      _writeJson(_paywallPromptKey, <String, dynamic>{'state': state});

  /// Missing or corrupt -> null: no paywall is waiting.
  Future<String?> readPaywallPrompt() async {
    final state = (await _readJson(_paywallPromptKey))?['state'];
    return state is String ? state : null;
  }

  Future<void> writeLegacyNotice(DateTime until) => _writeJson(
    _legacyNoticeKey,
    <String, dynamic>{'until': until.toUtc().toIso8601String()},
  );

  /// Missing or corrupt -> null: no notice was dismissed.
  Future<DateTime?> readLegacyNotice() async {
    final until = (await _readJson(_legacyNoticeKey))?['until'];
    return until is String ? DateTime.tryParse(until)?.toUtc() : null;
  }

  /// Feature wire name (`coach`, `meal_analysis`, `recipe_import`) to the
  /// ISO UTC day its upgrade hint was last offered.
  Future<void> writeUpsellShown(Map<String, String> days) =>
      _writeJson(_upsellShownKey, days);

  /// Missing or corrupt -> empty: no hint was offered.
  Future<Map<String, String>> readUpsellShown() async {
    final json = await _readJson(_upsellShownKey) ?? const <String, dynamic>{};
    return <String, String>{
      for (final MapEntry(:key, :value) in json.entries)
        if (value is String) key: value,
    };
  }

  // ---- Profile ------------------------------------------------------------

  // The wire format (userProfileToJson/-FromJson) lives in sync_outbox.dart:
  // the profile has two persistence paths (this slot and the outbox op), and
  // two copies of the same mapping is exactly what the completeness test in
  // local_cache_test guards against.
  Future<void> writeProfile(UserProfile profile) =>
      _writeJson(_profileKey, userProfileToJson(profile));

  Future<UserProfile?> readProfile() async {
    final json = await _readJson(_profileKey);
    if (json == null) return null;
    try {
      final profile = userProfileFromJson(json);
      if (profile == null) {
        dev.log(
            'LocalCache.readProfile: Blob unvollstaendig (Zahlenfeld fehlt/'
            'unlesbar) — verworfen, Server-Load liefert die Wahrheit',
            name: 'local_cache');
      }
      return profile;
    } catch (e) {
      dev.log('LocalCache.readProfile parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  // ---- lifetime_stats -----------------------------------------------------

  Future<void> writeLifetimeStats(LifetimeStats stats) =>
      _writeJson(_statsKey, _statsToJson(stats));

  Future<LifetimeStats?> readLifetimeStats() async {
    final json = await _readJson(_statsKey);
    if (json == null) return null;
    try {
      return LifetimeStats.fromRow(json);
    } catch (e) {
      dev.log('LocalCache.readLifetimeStats parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  // ---- Diary / favorites / weight (DATA-7) --------------------------------
  // Lists are wrapped as {'items': [...]} so the defensive map-based wire
  // path (_readJson/_writeJson) carries them unchanged.

  Future<void> writeLoggedMeals(List<LoggedMeal> meals) =>
      _writeJson(_loggedMealsKey, <String, dynamic>{
        'items': meals.map(loggedMealToJson).toList(),
      });

  Future<List<LoggedMeal>?> readLoggedMeals() async {
    final items = await _readItems(_loggedMealsKey);
    if (items == null) return null;
    try {
      return items.map(loggedMealFromJson).toList();
    } catch (e) {
      dev.log('LocalCache.readLoggedMeals parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  Future<void> writeFavorites(List<FavoriteMeal> favorites) =>
      _writeJson(_favoritesKey, <String, dynamic>{
        'items': favorites.map(favoriteMealToJson).toList(),
      });

  Future<List<FavoriteMeal>?> readFavorites() async {
    final items = await _readItems(_favoritesKey);
    if (items == null) return null;
    try {
      return items.map(favoriteMealFromJson).toList();
    } catch (e) {
      dev.log('LocalCache.readFavorites parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  /// User recipes (gap A). The wire format is deliberately the server row
  /// ([FitnessRecipe.toRow]/[FitnessRecipe.fromRow]), so a cached recipe is
  /// byte-identical to a freshly loaded one, including the fields `fromRow`
  /// synthesizes.
  Future<void> writeUserRecipes(List<FitnessRecipe> recipes) =>
      _writeJson(_userRecipesKey, _userRecipesToJson(recipes));

  static Map<String, dynamic> _userRecipesToJson(List<FitnessRecipe> recipes) =>
      <String, dynamic>{
        'items': recipes.map((r) => r.toRow()).toList(),
      };

  Future<List<FitnessRecipe>?> readUserRecipes() async {
    final items = await _readItems(_userRecipesKey);
    if (items == null) return null;
    try {
      return items.map(FitnessRecipe.fromRow).toList();
    } catch (e) {
      // Like diary/favorites: the whole slot drops out (null); the server
      // load or next write fixes it. A recipe without a slug throws in
      // fromRow — the slug is the upsert conflict key and must never be
      // invented (S4).
      dev.log('LocalCache.readUserRecipes parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  Future<({List<PlannedMeal> plans, Map<String, bool> checks})?> readMealPlans() async {
    final json = await _readJson(_mealPlansKey);
    if (json == null) return null;
    try {
      // An operation projected into an absent slot writes only its own key;
      // the other collection is then empty, not unreadable.
      final plans = ((json['plans'] as List?) ?? const <Object?>[]).map((row) =>
        PlannedMeal.fromJson((row as Map).cast<String, dynamic>())).toList();
      final checks = ((json['checks'] as List?) ?? const <Object?>[]).map((row) =>
        ShoppingCheck.fromJson((row as Map).cast<String, dynamic>())).toList();
      if (plans.length > 10000 ||
          plans.map((p) => p.id).toSet().length != plans.length) { return null; }
      // Too many checks never cost the plans; the oldest weeks give way.
      return (plans: plans, checks: _retainedShoppingChecks({
        for (final c in checks) c.id: c.checked,
      }));
    } catch (_) { return null; }
  }

  /// Weeks the server keeps (35 days back) plus a week of margin.
  static const int _shoppingCheckRetentionDays = 42;

  /// The server's 2000 rows plus a full outbox of pending ticks.
  static const int _maxCachedShoppingChecks = 2000 + kOutboxMaxOps;

  /// Drops checks of weeks the server has pruned, then the oldest weeks
  /// beyond [_maxCachedShoppingChecks]. Ids start with their week's day key.
  static Map<String, bool> _retainedShoppingChecks(Map<String, bool> checks) {
    final now = clock.now();
    final cutoff = localDayKey(
      DateTime(now.year, now.month, now.day - _shoppingCheckRetentionDays),
    );
    final kept = checks.keys.where((id) => id.compareTo(cutoff) >= 0).toList();
    if (kept.length > _maxCachedShoppingChecks) {
      kept
        ..sort()
        ..removeRange(0, kept.length - _maxCachedShoppingChecks);
    }
    return {for (final id in kept) id: checks[id]!};
  }

  Future<void> writeTrainingHistory(List<TrainingHistoryEntry> entries) =>
      _writeJson(_trainingHistoryKey, {'items': entries.map((e) => e.toRow()).toList()});

  /// From this size on the history is decoded and validated off the UI
  /// isolate: 300 workouts (~1.8 MB) blocked the cold start for ~50 ms (JIT),
  /// the 2000-entry cap for ~0.5 s. Smaller slots skip the isolate spawn.
  static const int historyIsolateMinChars = 256 * 1024;

  Future<List<TrainingHistoryEntry>?> readTrainingHistory() async {
    try {
      final raw = await _store.getString(_trainingHistoryKey);
      if (raw == null || raw.isEmpty) return null;
      if (raw.length < historyIsolateMinChars) return _historyFromRaw(raw);
      return await Isolate.run(
        () => _historyFromRaw(raw),
        debugName: 'cache-history',
      );
    } catch (e) {
      dev.log('LocalCache read failed ($_trainingHistoryKey)',
          error: e, name: 'local_cache');
      return null;
    }
  }

  static List<TrainingHistoryEntry>? _historyFromRaw(String raw) {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? _historyFromJson(decoded) : null;
  }

  static List<TrainingHistoryEntry>? _historyFromJson(
    Map<String, dynamic> json,
  ) {
    final items = json['items'];
    if (items is! List || items.length > 2000) return null;
    try {
      final entries = items.map((row) => TrainingHistoryEntry.fromRow(row as Map)).toList();
      if (entries.map((e) => e.id).toSet().length != entries.length) return null;
      return List.unmodifiable(entries);
    } catch (_) { return null; }
  }

  Future<void> writeTrainingPlans(List<TrainingPlan> plans) =>
      _writeJson(_trainingPlansKey, _trainingPlansToJson(plans));

  /// UUID-only receipts fence stale history and recovery even when mirror
  /// cleanup fails. Never replace unreadable receipts with an empty set.
  Future<Set<String>> readTrainingHistoryDeletions() =>
      _queueTrainingDeletion(_readTrainingHistoryDeletionsNow).timeout(
        settleBudget,
        onTimeout: () => throw const UnreadableCacheSlot(
          'training_history_deletions', 'Pending cache operation',
        ),
      );

  Future<Set<String>> _readTrainingHistoryDeletionsNow() async {
    // Unlike mirrors, even an empty string or invalid JSON is an occupied,
    // unreadable fence. Only an absent slot establishes no prior deletions.
    final String? raw;
    try {
      raw = await _store.getString(_trainingHistoryDeletionsKey);
    } catch (error) {
      throw UnreadableCacheSlot(
          'training_history_deletions', error.runtimeType.toString());
    }
    if (raw == null) {
      await _assertSlotEmpty(_trainingHistoryDeletionsKey, 'training_history_deletions');
      return {};
    }
    final dynamic json;
    try {
      json = jsonDecode(raw);
    } catch (_) {
      throw const FormatException('Invalid training deletion receipts');
    }
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid training deletion receipts');
    }
    final ids = json['ids'];
    if (json.length != 1 || ids is! List || ids.length > 100000 ||
        ids.any((id) => id is! String || !isUuidShape(id)) ||
        ids.toSet().length != ids.length) {
      throw const FormatException('Invalid training deletion receipts');
    }
    return ids.cast<String>().toSet();
  }

  // SharedPreferences is global. Keep the whole read/modify/write ordered
  // across cache instances, even after logout's bounded settle expires.
  // Reads and account-deletion purges use the same namespace queue.
  static final Map<String, Future<void>> _slotTails = {};

  Future<T> _queueTrainingDeletion<T>(Future<T> Function() operation) =>
      _queueSlot(_trainingHistoryDeletionsKey, operation);

  static Future<T> _queueSlot<T>(String key, Future<T> Function() operation) {
    final prior = _slotTails[key] ?? Future<void>.value();
    final result = prior.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _slotTails[key] = tail;
    unawaited(tail.then((_) {
      if (identical(_slotTails[key], tail)) {
        _slotTails.remove(key);
      }
    }));
    return result;
  }

  Future<bool> rememberTrainingHistoryDeletion(String id) {
    if (!isUuidShape(id)) throw const FormatException('Invalid training history ID');
    final write = _queueTrainingDeletion(() async {
      if (_closed) return false;
      final ids = await _readTrainingHistoryDeletionsNow();
      if (_closed) return false;
      if (!ids.contains(id) && ids.length >= 100000) {
        throw StateError('Training deletion receipt limit reached');
      }
      ids.add(id);
      // A failed SharedPreferences write may already be visible in its
      // optimistic memory cache. Even an existing ID needs a confirmed write
      // before the caller may consume the corresponding outbox operation.
      return _writeDurableNow(_trainingHistoryDeletionsKey,
          'training_history_deletions', {'ids': ids.toList()});
    });
    // Timeout releases the caller, never the namespace lock. A later retry
    // must still wait behind the unfinished write and merge its final state.
    return _trackWrite(write).timeout(settleBudget, onTimeout: () => false);
  }

  static Map<String, dynamic> _trainingPlansToJson(List<TrainingPlan> plans) =>
      {'items': plans.map((plan) => plan.toRow()).toList()};

  Future<List<TrainingPlan>?> readTrainingPlans() async {
    final json = await _readJson(_trainingPlansKey);
    final items = json?['items'];
    if (items is! List || items.length > 200) return null;
    try {
      final plans = items.map((row) =>
          TrainingPlan.fromRow((row as Map).cast<String, dynamic>())).toList();
      if (plans.map((plan) => plan.id).toSet().length != plans.length) return null;
      return List.unmodifiable(plans);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeTrainingSelection(String? id) =>
      _writeJson(_trainingSelectionKey, {'id': id});

  Future<String?> readTrainingSelection() async {
    final value = (await _readJson(_trainingSelectionKey))?['id'];
    return value is String && RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(value)
        ? value
        : null;
  }

  Future<TrainingSessionSnapshot?> readTrainingSession({
    bool requireReadable = false,
  }) async {
    var value = await _readJson(_trainingSessionKey);
    if (requireReadable && value == null) {
      try {
        await _assertSlotEmpty(_trainingSessionKey, 'training_session');
      } on UnreadableCacheSlot catch (error) {
        if (error.transient) rethrow;
        // Invalid JSON cannot recover; it must not block a fresh workout.
      }
    }
    final legacy = value?['snapshot'];
    if (legacy is Map && TrainingSessionSnapshot.isLegacyJson(legacy)) {
      // Decode a v1 checkpoint only once its start is pinned durably. A closed
      // or non-atomic cache cannot pin it; that is unreadable for now.
      try {
        final pinned = await _pinLegacyTrainingSession();
        value = LocalCacheMutations._decode(
          pinned.snapshot.values[_trainingSessionKey],
        );
      } catch (error) {
        if (!requireReadable) return null;
        throw UnreadableCacheSlot(
          'training_session',
          error.runtimeType.toString(),
        );
      }
    }
    // A source change may have reached the server before the app stopped.
    // Retain progress for an explicit rollback, but never resume an unknown
    // deletion outcome, even if an identical plan is later adopted again.
    if (value?['source_change_pending'] == true) return null;
    final snapshot = value?['snapshot'];
    if (snapshot is! Map) return null;
    try {
      return TrainingSessionSnapshot.fromJson(snapshot);
    } catch (_) {
      return null;
    }
  }

  Future<void> _trainingSessionWriteTail = Future<void>.value();

  /// A recovery checkpoint is the only copy, so failures cannot be swallowed.
  /// Serialize even test stores; an older pause must not overtake a discard.
  Future<bool> writeTrainingSession(TrainingSessionSnapshot? snapshot) {
    return _writeTrainingSession({'snapshot': snapshot?.toJson()});
  }

  /// A reversible, durable fence before changing a paused workout's source.
  /// Kept in the same encrypted slot as its backup, so no cross-slot commit
  /// can expose a deleted workout after a crash or a failed final clear.
  Future<bool> suspendTrainingSession(TrainingSessionSnapshot snapshot) =>
      _writeTrainingSession({
        'snapshot': snapshot.toJson(),
        'source_change_pending': true,
      });

  Future<bool> _writeTrainingSession(Map<String, dynamic> value) {
    final write = _trainingSessionWriteTail.then((_) async {
      if (_closed) return false;
      final saved = await _writeDurableNow(
          _trainingSessionKey, 'training_session', value);
      if (_closed) {
        // Unlike outbox state, a recovery checkpoint never survives logout.
        try {
          await _store.remove(_trainingSessionKey);
        } catch (_) {
          return false;
        }
        return false;
      }
      return saved;
    });
    _trainingSessionWriteTail = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return _trackWrite(write);
  }

  /// Daily activity (see [_dailyActivityKey]). Wire format:
  /// `{'days': {'2026-08-11': {'steps': 8123, 'kcal': 312}}}`.
  Future<void> writeDailyActivity(
    Map<String, ({int steps, int kcal})> days,
  ) =>
      _writeJson(_dailyActivityKey, <String, dynamic>{
        'days': <String, dynamic>{
          for (final e in days.entries)
            e.key: <String, dynamic>{
              'steps': e.value.steps,
              'kcal': e.value.kcal,
            },
        },
      });

  /// Reads the daily activity. Missing or corrupt -> null; single unreadable
  /// days are skipped rather than dropping the whole slot (as in
  /// [readOutbox]).
  Future<Map<String, ({int steps, int kcal})>?> readDailyActivity() async {
    final json = await _readJson(_dailyActivityKey);
    final days = json?['days'];
    if (days is! Map) return null;
    final result = <String, ({int steps, int kcal})>{};
    for (final entry in days.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      result['${entry.key}'] = (
        steps: _int(value['steps'], 0),
        kcal: _int(value['kcal'], 0),
      );
    }
    return result;
  }

  Future<void> writeWeightLog(WeightLog log) =>
      _writeJson(_weightLogKey, _weightLogToJson(log));

  // A weigh-in is an instant. Rows store it in UTC (`...Z`), which every
  // DateTime.parse, including older builds' readers, resolves to the same
  // instant. Reads convert to local time: the user-facing day is the local
  // day of the instant, as for server rows. Older builds stored the local
  // wall clock without offset; such a legacy row reads in the current zone,
  // the only reading without its lost offset, unless it shows a queued
  // weigh-in ([_queuedWeighInOf]), whose operation keeps the exact instant.
  // Since 2026-10-19 rows keep their `weight_log` id, which an edit or a
  // delete addresses; rows of older builds have none until the next load.
  static Map<String, dynamic> _weightLogToJson(WeightLog log) =>
      <String, dynamic>{
        'items': log.entries
            .map((e) => <String, dynamic>{
                  if (e.id != null) 'id': e.id,
                  't': _weighInTime(e.timestamp),
                  'kg': e.weightKg,
                })
            .toList(),
      };

  static String _weighInTime(DateTime instant) =>
      instant.toUtc().toIso8601String();

  /// The queued weigh-in that cached [row] shows, or null.
  ///
  /// Projection rows carry the operation id. Store snapshots drop it, so an
  /// id-less row at the operation's instant is that weigh-in. With the same
  /// weight it is that weigh-in as well when one side is a legacy wall clock
  /// (row or an operation queued before 2026-09-20) that equals the other
  /// side's instant at a real UTC offset (-12:00 to +14:00, quarter hours);
  /// with microsecond timestamps an unrelated match is practically
  /// impossible.
  static SyncOp? _queuedWeighInOf(
    Map<String, dynamic> row,
    Iterable<SyncOp> queue,
  ) {
    final raw = row['t'] as String;
    final cached = DateTime.parse(raw);
    for (final op in queue) {
      final at = op.recordedAt;
      if (op.kind != SyncOpKind.weightInsert || at == null) continue;
      if (row['id'] == op.entityId) return op;
      if (row['id'] != null) continue;
      if (cached.isAtSameMomentAs(at)) return op;
      if ((row['kg'] as num).toDouble() != op.weightKg) continue;
      final queuedRaw = op.payload['recorded_at'] as String;
      if (!cached.isUtc && _isWallClockOf(raw, at) ||
          !DateTime.parse(queuedRaw).isUtc &&
              _isWallClockOf(queuedRaw, cached)) {
        return op;
      }
    }
    return null;
  }

  static bool _isWallClockOf(String legacy, DateTime instant) {
    final wall = DateTime.tryParse('${legacy}Z');
    if (wall == null) return false;
    final offset = wall.difference(instant.toUtc());
    return offset >= const Duration(hours: -12) &&
        offset <= const Duration(hours: 14) &&
        offset.inMicroseconds % const Duration(minutes: 15).inMicroseconds == 0;
  }

  Future<WeightLog?> readWeightLog() async {
    final items = await _readItems(_weightLogKey);
    if (items == null) return null;
    try {
      final queued = [
        ...?await readOutbox(),
      ].where((op) => op.kind == SyncOpKind.weightInsert).toList();
      final shown = <String>{};
      final entries = <WeightLogEntry>[];
      for (final j in items) {
        final kg = (j['kg'] as num).toDouble();
        final cached = DateTime.parse(j['t'] as String);
        final id = j['id'] is String ? j['id'] as String : null;
        final op = _queuedWeighInOf(
          j,
          queued.where((op) => !shown.contains(op.entityId)),
        );
        if (op != null) {
          shown.add(op.entityId);
          entries.add(
            WeightLogEntry(
              // A row carrying the id is exact (UTC) and may hold an edit
              // queued behind the insert; a legacy row takes the insert's.
              timestamp: id == op.entityId && cached.isUtc
                  ? cached.toLocal()
                  : op.recordedAt!,
              weightKg: kg,
              id: op.entityId,
            ),
          );
        } else if (_queuedWeighInOf(j, queued) == null) {
          entries.add(
            WeightLogEntry(timestamp: cached.toLocal(), weightKg: kg, id: id),
          );
        }
        // Otherwise another row of an already shown queued weigh-in.
      }
      return WeightLog.capped(entries);
    } catch (e) {
      dev.log('LocalCache.readWeightLog parse failed', error: e,
          name: 'local_cache');
      return null;
    }
  }

  // ---- Write outbox + pending stats deltas (DATA-7) -----------------------
  //
  // These two slots go through [_writeDurable], not [_writeJson]: they are
  // the kill safeguard itself, not a speed-up cache.

  /// Writes the outbox. `true` = the blob is on disk, `false` = it is not and
  /// the ops will not survive an app kill.
  ///
  /// The return value is the signal [_writeJson] lacks; existing callers may
  /// keep ignoring it.
  Future<bool> writeOutbox(List<SyncOp> ops) =>
      _writeDurable(_outboxKey, 'outbox', <String, dynamic>{
        'items': ops.map((o) => o.toJson()).toList(),
      });

  /// Reads the persisted outbox. Corrupt or unknown ops are skipped
  /// (SyncOp.tryFromJson) instead of dropping the whole queue.
  Future<List<SyncOp>?> readOutbox() async {
    final items = await _readItems(_outboxKey);
    if (items == null) return null;
    final ops = <SyncOp>[];
    for (final item in items) {
      final op = SyncOp.tryFromJson(item);
      if (op != null) ops.add(op);
    }
    return ops;
  }

  /// Like [readOutbox], but reports a READ ERROR instead of swallowing it.
  ///
  /// Boot hydration is the only reader for which "slot empty" and "slot
  /// unreadable" differ: only in the second case must the next enqueue not
  /// overwrite the persisted blob (up to [kOutboxMaxOps] undelivered writes
  /// hang on it; the guard itself is in `_persistOutbox`,
  /// home_store_sync.dart). All other readers stay on [readOutbox], where a
  /// broken slot is simply "no cache".
  Future<List<SyncOp>?> readOutboxOrThrow() async {
    final ops = await readOutbox();
    if (ops != null) return ops;
    await _assertSlotEmpty(_outboxKey, 'outbox');
    return null;
  }

  /// Writes the pending lifetime deltas together with their request id.
  ///
  /// [requestId] is the bundle's idempotency key
  /// (`increment_lifetime_stats(p_request_id)`). It must be stored WITH the
  /// numbers: a retry only works if it sends the SAME id — a fresh one would
  /// count a second time on the server.
  ///
  /// `null` is written as a MISSING key, not `'request_id': null`, so an
  /// empty bundle keeps the old wire shape and older builds can still read
  /// the slot.
  ///
  /// Return value as in [writeOutbox]: `false` means the deltas are only in
  /// memory and a kill loses these meals' lifetime counters.
  Future<bool> writePendingStatsDeltas({
    required int meals,
    required int weightLogs,
    String? requestId,
  }) =>
      _writeDurable(_pendingStatsKey, 'pending_stats', <String, dynamic>{
        'meals': meals,
        'weight_logs': weightLogs,
        if (requestId != null) 'request_id': requestId,
      });

  /// Reads the pending deltas. `requestId` is `null` for slots from an older
  /// build; the caller assigns one then.
  Future<({int meals, int weightLogs, String? requestId})?>
      readPendingStatsDeltas() async {
    final json = await _readJson(_pendingStatsKey);
    if (json == null) return null;
    final rid = json['request_id'];
    return (
      meals: _int(json['meals'], 0),
      weightLogs: _int(json['weight_logs'], 0),
      requestId: rid is String && rid.isNotEmpty ? rid : null,
    );
  }

  /// Like [readPendingStatsDeltas], but reports a read error (see
  /// [readOutboxOrThrow]). The next flush rewrites the slot wholesale, so a
  /// swallowed read error would restart it at 0 and leave the lifetime
  /// counters short by the stranded meals.
  Future<({int meals, int weightLogs, String? requestId})?>
      readPendingStatsDeltasOrThrow() async {
    final deltas = await readPendingStatsDeltas();
    if (deltas != null) return deltas;
    await _assertSlotEmpty(_pendingStatsKey, 'pending_stats');
    return null;
  }

  /// Clears the user slots.
  ///
  /// [preserveOutbox] `true` keeps outbox, pending stats, pending AI consent
  /// withdrawals and UUID-only training deletion receipts.
  /// All other slots are deleted; unsynced meals replay on the same user's
  /// next login. This retained sync state is encrypted and namespaced by user.
  ///
  /// Default `false` = account deletion clears everything.
  Future<void> clear({bool preserveOutbox = false,
      Map<String, int> guards = const {}}) async {
    // Close BEFORE clearing: turns every later write into a no-op, so nothing
    // running past this point can write the just-deleted PII straight back
    // (F1-02).
    close();

    final storage = _store;
    if (storage is AtomicKeyValueStore) {
      // One commit removes both the entity and its receipts. The receipt queue
      // also orders already-started training writes before this namespace purge.
      final retained = preserveOutbox
          ? {
              'outbox', 'pending_stats', 'training_history_deletions',
              'pending_ai_withdrawal',
            }
          : const <String>{};
      final changes = <String, String?>{
        for (final slot in durableCacheSlotNames)
          if (slot != 'sync_session' && !retained.contains(slot))
            'eatova.v1.$slot.$_userId': null,
      };
      try {
        Future<void> purge() async {
          var expected = guards;
          if (preserveOutbox) {
            final consent = await _consentForLogout();
            expected = {...consent.versions, ...guards};
            if (consent.keep) changes.remove(_aiConsentKey);
          }
          await storage.writeBatch(changes, expectedVersions: expected);
        }
        Future<void> orderedPurge() => _queueSlot(_aiConsentKey, purge);
        final pending = preserveOutbox
            ? orderedPurge()
            : _queueTrainingDeletion(orderedPurge);
        // A timeout reports an unresolved purge; it never releases its ordered
        // position or cancels a transaction that may already have committed.
        await _trackWrite(pending).timeout(settleBudget);
      } on KeyValueConflict {
        rethrow;
      } on TimeoutException {
        rethrow;
      } catch (error) {
        throw UnwritableCacheSlot('account_cache', error.runtimeType.toString());
      }
      return;
    }
    if (guards.isNotEmpty) throw StateError('Atomic account cleanup unavailable');

    // Reserve the namespace now, but retain its authoritative receipt until
    // every dependent slot is gone. A failed cleanup must release the barrier
    // without turning leftover history/recovery into an undeleted workout.
    final cleanupSucceeded = preserveOutbox ? null : Completer<bool>();
    final receiptPurge = preserveOutbox ? null : _trackWrite(
      _queueTrainingDeletion(() async {
        if (!await cleanupSucceeded!.future) return;
        try {
          await _store.remove(_trainingHistoryDeletionsKey);
        } catch (error) {
          throw UnwritableCacheSlot(
              'training_history_deletions', error.runtimeType.toString());
        }
      }),
    );

    try {
      await _store.remove(_profileKey);
      await _store.remove(_legacyDailyKey);
      await _store.remove(_statsKey);
      await _store.remove(_notificationsKey);
      await _store.remove(_reminderTimeKey);
      await _store.remove(_reminderPromptKey);
      await _store.remove(_weeklyResultSeenKey);
      await _store.remove(_weighInReminderKey);
      await _trackWrite(_queueSlot(_aiConsentKey, () async {
        if (!preserveOutbox) await _store.remove(_withdrawalKey);
        if (!preserveOutbox || !(await _consentForLogout()).keep) {
          await _store.remove(_aiConsentKey);
        }
      })).timeout(settleBudget);
      await _store.remove(_coachQuotaKey);
      await _store.remove(_planStatusKey);
      await _store.remove(_paywallPromptKey);
      await _store.remove(_legacyNoticeKey);
      await _store.remove(_upsellShownKey);
      await _store.remove(_healthConnectKey);
      await _store.remove(_healthPromptKey);
      await _store.remove(_healthWeightImportKey);
      await _store.remove(_loggedMealsKey);
      await _store.remove(_favoritesKey);
      await _store.remove(_weightLogKey);
      // User recipes are user content (ingredients, amounts): same M-1 reason
      // as the diary, even with [preserveOutbox].
      await _store.remove(_userRecipesKey);
      await _store.remove(_mealPlansKey);
      await _store.remove(_trainingHistoryKey);
      await _store.remove(_trainingPlansKey);
      await _store.remove(_trainingSelectionKey);
      await _store.remove(_trainingSessionKey);
      // Steps/burned kcal are health data — same M-1 reason.
      await _store.remove(_dailyActivityKey);
      if (!preserveOutbox) {
        await _store.remove(_outboxKey);
        await _store.remove(_pendingStatsKey);
        cleanupSucceeded!.complete(true);
      }
    } catch (error) {
      cleanupSucceeded?.complete(false);
      throw UnwritableCacheSlot('account_cache', error.runtimeType.toString());
    }
    if (preserveOutbox) return;
    // A timed-out old encryption may still land. Its ordered purge remains
    // queued even if this await times out; subsequent reads cannot bypass it.
    await receiptPurge!.timeout(settleBudget);
  }

  // ---- Low-level ----------------------------------------------------------

  Future<void> _writeJson(String key, Map<String, dynamic> value) {
    if (_closed) return Future<void>.value();
    // Tracked so a purge on ANOTHER instance can wait for it ([settle]).
    return _trackWrite(_writeJsonNow(key, value));
  }

  Future<void> _writeJsonNow(String key, Map<String, dynamic> value) async {
    try {
      await _store.setString(key, jsonEncode(value));
      // P3-01, second fence: the instance can be closed DURING the write. The
      // one above only stops writes that have not started, and the encryption
      // runs in an isolate. Whoever closed is purging, and every slot on this
      // path is cleared unconditionally (see [clear]), so take the blob back
      // out. The `remove` rides the store's OWN per-key queue and therefore
      // lands after this write. Deliberately not in [_writeDurable]: a purge
      // with `preserveOutbox` keeps durable sync state.
      if (_closed) await _store.remove(key);
    } catch (e) {
      // A cache write must never kill the UI path — it is pure speed-up for
      // the next cold start, so failures are dropped silently.
      //
      // This holds only for the mirror slots, whose content also lives on the
      // server. Sync-state slots go through [_writeDurable] instead: what is
      // lost there exists nowhere else.
      dev.log('LocalCache write failed ($key)', error: e, name: 'local_cache');
    }
  }

  /// Write path for the sync-state slots (outbox, pending stats deltas).
  ///
  /// Separate from [_writeJson] because these two slots ARE the kill
  /// safeguard (DATA-7), not a speed-up cache: their content exists nowhere
  /// else, so a silently swallowed failure is data loss without any signal.
  ///
  /// Hence two differences: the failure goes (sanitized) to the
  /// [CrashReporter], and the caller gets `false`. Still never throws — the
  /// callers run `unawaited` on the UI path.
  Future<bool> _writeDurable(
    String key,
    String slot,
    Map<String, dynamic> value,
  ) {
    // Closed = not on disk, and the caller is told so; the outbox keeps its
    // in-memory copy and replays on the next login (A2).
    if (_closed) return Future<bool>.value(false);
    // Tracked like [_writeJson]: an account deletion purges these slots too,
    // so it has to wait for a running write (P3-01).
    return _trackWrite(_writeDurableNow(key, slot, value));
  }

  Future<bool> _writeDurableNow(
    String key,
    String slot,
    Map<String, dynamic> value,
  ) async {
    try {
      await _store.setString(key, jsonEncode(value));
      return true;
    } catch (e, s) {
      dev.log('LocalCache durable write failed ($slot)',
          error: e, stackTrace: s, name: 'local_cache');
      // Only slot name and error type leave: never the key (holds the user
      // id) and never the value (health data). Even a FormatException carries
      // its source in the message.
      unawaited(CrashReporter.capture(
        UnwritableCacheSlot(slot, e.runtimeType.toString()),
        s,
        context: 'cache_durable_write',
      ));
      return false;
    }
  }

  /// Reads a list slot wrapped as {'items': [...]} and returns its map
  /// entries. Missing or structurally broken -> null ("no cache").
  Future<List<Map<String, dynamic>>?> _readItems(String key) async {
    final json = await _readJson(key);
    final items = json?['items'];
    if (items is! List) return null;
    return items
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
  }

  Future<Map<String, dynamic>?> _readJson(String key) async {
    try {
      final raw = await _store.getString(key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (e) {
      dev.log('LocalCache read failed ($key)', error: e, name: 'local_cache');
      return null;
    }
  }

  /// Throws [UnreadableCacheSlot] if [key] does carry a raw value, or if the
  /// store refuses to hand it over.
  ///
  /// Counter-check for the `OrThrow` readers: their tolerant path returns
  /// `null` for both an empty slot and a swallowed read error; the raw look
  /// separates the two.
  ///
  /// Deliberately AFTER, not before: the healthy case costs no second store
  /// access. Only empty and broken slots pay.
  ///
  /// Under [EncryptedKeyValueStore] the look goes to the RAW storage
  /// ([RawSlotProbe]), not through the decorator again (P3-02): a read that
  /// failed at EXECUTING the decryption — isolate spawn, OOM, RemoteError —
  /// leaves the slot in place and still answers `null`, so a second read
  /// through the decorator would return `null` once more and this check would
  /// wave the loss through. The raw look needs no cipher and cannot.
  ///
  /// Broken mirror ciphertext is purged and counts as empty. Authoritative
  /// training-deletion receipts stay occupied even when their bytes are
  /// irreparable: they fence stale data held in other slots.
  ///
  /// P3-02c: the throw carries [UnreadableCacheSlot.transient], so the caller
  /// can tell a slot that is merely unreadable RIGHT NOW from one whose
  /// content is provably beyond repair.
  Future<void> _assertSlotEmpty(String key, String slot) async {
    final store = _store;
    // `is` does not promote to an unrelated interface, hence the cast.
    final probe = store is RawSlotProbe ? store as RawSlotProbe : null;
    final RawSlotState zustand;
    try {
      zustand = probe != null
          ? await probe.rawSlotState(key)
          // No transforming store, hence no transient decryption failure:
          // whatever is there is exactly what the reader could not parse.
          : ((await store.getString(key))?.isNotEmpty ?? false)
              ? RawSlotState.brokenContent
              : RawSlotState.empty;
    } catch (e) {
      // Only the error type leaves. The caller reports the throw to the
      // CrashReporter, and e.g. a FormatException carries its source in the
      // message — here the decrypted slot content, i.e. health data.
      //
      // Transient, fail-closed: a storage that refuses to answer may answer
      // next time, and giving the slot up on a guess overwrites data.
      throw UnreadableCacheSlot(slot, e.runtimeType.toString(),
          transient: true);
    }
    switch (zustand) {
      case RawSlotState.empty:
        return;
      case RawSlotState.unreadableForNow:
        throw UnreadableCacheSlot(slot, 'Entschluesselung nicht ausfuehrbar',
            transient: true);
      case RawSlotState.brokenContent:
        throw UnreadableCacheSlot(slot, 'Inhalt nicht lesbar',
            transient: false);
    }
  }

  // ---- (De)serialization --------------------------------------------------
  // Here rather than on the models: the cache owns its own versioned wire
  // format. The profile mapping is the exception — it lives in
  // sync_outbox.dart because cache and outbox op need the same bytes.

  static Map<String, dynamic> _statsToJson(LifetimeStats s) => <String, dynamic>{
        'workouts_completed': s.workoutsCompleted,
        'meals_logged': s.mealsLogged,
        'water_total_ml': s.waterTotalMl,
        'steps_recorded': s.stepsRecorded,
        'weight_logs': s.weightLogs,
        'current_streak': s.currentStreak,
        'longest_streak': s.longestStreak,
        'last_workout_date':
            s.lastTrackedDate == null ? null : _dateOnly(s.lastTrackedDate!),
      };

  static int _int(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  static String _dateOnly(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}

/// A sync-state slot was occupied but unreadable (store error or structurally
/// broken content). Thrown only by [LocalCache.readOutboxOrThrow] and
/// [LocalCache.readPendingStatsDeltasOrThrow].
///
/// Carries only the short slot name and the error type: never the storage key
/// (holds the user id) and never the value (health data), because the object
/// goes into the crash report.
class UnreadableCacheSlot implements Exception {
  const UnreadableCacheSlot(this.slot, this.reason, {this.transient = true});

  /// Short name like `outbox`, deliberately not the storage key.
  final String slot;

  /// Error type or short reason, never a value.
  final String reason;

  /// Whether a LATER read of the same slot can succeed (P3-02c).
  ///
  /// `true` — the read failed at executing the decryption, or the storage
  /// refused to answer at all. The bytes are intact, so the slot must keep its
  /// protection for as long as it takes; the loss on giving up early is up to
  /// [kOutboxMaxOps] undelivered writes.
  ///
  /// `false` — the bytes handed themselves over and the reader still could not
  /// use them. That is a statement about the CONTENT and it is permanent, so
  /// the caller may give up at once instead of protecting a slot that will
  /// never open.
  ///
  /// Defaults to `true`, fail-closed: not knowing is not a licence to
  /// overwrite.
  final bool transient;

  @override
  String toString() =>
      'UnreadableCacheSlot($slot, ${transient ? 'transient' : 'dauerhaft'}): '
      '$reason';
}

/// A sync-state slot could not be WRITTEN — counterpart to
/// [UnreadableCacheSlot] and the only way to learn about a lost outbox or
/// deltas write (see [LocalCache._writeDurable]).
///
/// Same restriction: only slot name and error type, never the storage key
/// (user id) and never the value (health data).
class UnwritableCacheSlot implements Exception {
  const UnwritableCacheSlot(this.slot, this.reason);

  /// Short name like `outbox`, deliberately not the storage key.
  final String slot;

  /// Error type, never a value.
  final String reason;

  @override
  String toString() => 'UnwritableCacheSlot($slot): $reason';
}
