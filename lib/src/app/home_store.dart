import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import '../l10n/l10n.dart';
import '../models/ai_consent.dart';
import '../models/daily_calorie_balance.dart';
import '../models/day_nutrition.dart';
import '../models/favorite_meal.dart';
import '../models/fitness_recipe.dart';
import '../models/lifetime_stats.dart';
import '../models/logged_meal.dart';
import '../models/plan_status.dart' show PlanFeature, PlanStatus, utcDay;
import '../models/planned_meal.dart';
import '../models/recipe_pick.dart';
import '../models/reminder_time.dart';
import '../models/macro_progress.dart';
import '../models/meal_analysis_result.dart';
import '../models/model_limits.dart' show isValidWeightLogKg;
import '../models/training_plan.dart';
import '../models/training_plan_head.dart';
import '../models/training_session.dart';
import '../models/training_history.dart';
import '../models/training_insights.dart';
import '../models/user_profile.dart';
import '../models/weight_log.dart';
import '../services/coach_chat_service.dart' show CoachQuotaMemory;
import '../services/coach_plan_context.dart';
import '../services/coach_week_summary.dart';
import '../services/complete_day.dart';
import '../services/crash_reporter.dart';
import '../services/day_math.dart';
import '../services/energy_check.dart';
import '../services/durable_cache_store.dart' show LegacyStorageConflict;
import '../services/eatova_sync.dart';
import '../services/health_service.dart';
import '../services/kcal_calculator.dart';
import '../services/local_cache.dart';
import '../services/local_day.dart';
import '../services/meal_totals.dart' as totals;
import '../services/meals_sync.dart' show MealsSync;
import '../services/notification_service.dart';
import '../services/recipe_image_store.dart';
import '../services/recipe_save_result.dart';
import '../services/reminder_prompt.dart';
import '../services/rest_alert_plan.dart';
import '../services/rest_alerts.dart' show PlannedRestAlert;
import '../services/search_credentials.dart';
import '../services/secure_cache_store.dart';
import '../services/stale_auth_retry.dart';
import '../services/streak_reminder_planner.dart';
import '../services/sync_error_messages.dart';
import '../services/sync_outbox.dart';
import '../services/sync_dispatcher.dart';
import '../services/sync_execution_guard.dart';
import '../services/trend_service.dart'
    show TrendDayTotals, TrendService, TrendTotalsCache;
import '../services/training_plans_sync.dart';
import '../services/training_history_sync.dart';
import '../services/training_session_source.dart';
import '../services/user_recipe_reads.dart';
import '../services/uuid.dart';
import '../services/weigh_in_reminder_planner.dart';
import '../theme/app_icons.dart';
import '../widgets/common/app_snack.dart';
// P1-03: `signOutCleanup` is the only code that knows when the cleanup ended,
// so it is the only place that can hand the sign-out intent back to the gate.
import 'ai_trust.dart' show AiConsentCache;
import 'auth_gate.dart' show IntentionalSignOut;
import 'subscription.dart' show PaywallPromptState, PlanStatusCache;

part 'home_store_meals.dart';
part 'home_store_recipe_edits.dart';
part 'home_store_meal_plan.dart';
part 'home_store_profile.dart';
part 'home_store_sync.dart';
part 'home_store_tracking.dart';
part 'home_store_training.dart';
part 'home_store_training_history.dart';
part 'home_store_derivations.dart';
part 'home_store_energy_check.dart';
part 'home_store_ai_consent.dart';
part 'home_store_coach_quota.dart';
part 'home_store_subscription.dart';

/// Context-free snackbar request emitted by [HomeStore].
///
/// The store never holds a BuildContext (ARCH-4 store seam); it only signals
/// the message and `_EatovaHomePageState` turns it into a [showAppSnack].
typedef SnackEmitter =
    void Function(
      String message, {
      IconData icon,
      SnackTone tone,
      Duration? duration,
      SnackBarAction? action,
    });

/// Hard boot budget: how long the network part of the start may hold the
/// welcome gate ([HomeStore.profileReady]).
///
/// No boot step carries a timeout of its own, so a silent socket (captive
/// portal) would pin the app on the WelcomeScreen forever. This is the safety
/// net for the no-usable-cache case; with a cached profile the gate opens
/// earlier (see [HomeStore._hydrateThenBoot]). 8 s: longer than a healthy
/// mobile boot, short enough not to look like a crash. Boot continues in the
/// background afterwards.
const Duration kBootNetworkBudget = Duration(seconds: 8);

/// Wall-clock distance from [now] to the next local midnight — the wait for
/// the midnight timer (B4).
///
/// Midnight is not always 24 h away, so the target comes from [addDays]
/// (calendar arithmetic); `Duration(days: 1)` lands 1 h late on a DST spring
/// forward and in the PAST on a fall back, which would spin the
/// self-rescheduling timer in a hot loop.
Duration durationUntilNextLocalMidnight(DateTime now) {
  final delta = addDays(startOfDay(now), 1).difference(now);
  // Zones that shift at midnight: never return <= 0, or the timer runs hot.
  return delta > Duration.zero ? delta : const Duration(minutes: 1);
}

/// Mirror of `MAX_USER_CONTEXT_CHARS` in coach-chat/guardrails.ts, where the
/// Edge Function truncates `user_context` (tail dropped). Documented bound for
/// the [_HomeStoreBase.coachContext] length tests only — the store never caps,
/// the server stays authoritative. A test keeps the mirror in sync.
const int kCoachContextCapChars = 2000;

/// Shared core of the [HomeStore] parts: constructor dependencies, state used
/// by several parts, and the pure helpers/views on it. Part mixins attach via
/// `on`, so every private member stays library-private. Part-owned state
/// (outbox, health snapshot, flags, archive day sets) lives in its own part.
abstract class _HomeStoreBase extends ChangeNotifier {
  _HomeStoreBase({
    required this.sync,
    required this.health,
    required this.notificationService,
    required this.initialUserName,
    required SnackEmitter emitSnack,
    this.debugCache,
    this.debugCacheFactory,
  }) : _emitSnack = emitSnack,
       _boundSyncSessionId = syncSessionIdFromAccessToken(
         sync?.client.auth.currentSession?.accessToken ?? '',
       );

  final EatovaSync? sync;
  final String? _boundSyncSessionId;
  final HealthService health;
  final NotificationService notificationService;
  final String initialUserName;
  final LocalCache? debugCache;
  @visibleForTesting
  final Future<LocalCache?> Function(String userId)? debugCacheFactory;
  final Set<Future<void>> _cacheUsers = {};

  Future<T> _retainOwnedCache<T>(Future<T> Function() action) {
    final result = Future<T>.sync(action);
    late final Future<void> settled;
    settled = result
        .then<void>((_) {}, onError: (Object _, StackTrace __) {})
        .whenComplete(() => _cacheUsers.remove(settled));
    _cacheUsers.add(settled);
    return result;
  }

  final SnackEmitter _emitSnack;

  /// Strings for the few snack texts the store still builds itself.
  ///
  /// The store holds no BuildContext (see [SnackEmitter]), so
  /// [setLocalizations] injects the resolved [AppLocalizations] from
  /// `didChangeDependencies`. German default keeps store tests that never call
  /// the setter on the previously hardcoded text.
  AppLocalizations _l10n = deL10n;

  void setLocalizations(AppLocalizations l10n) {
    _l10n = l10n;
    // The shell passes every locale change here: Android channel names
    // follow it, also when no reminder path ever ran.
    final Object service = notificationService;
    if (service is NotificationLocalizable) service.setLocalizations(l10n);
  }

  bool _disposed = false;
  bool _trainingSessionEnded = false;

  // Account cleanup precedes dispose. Prevent a pending permission result or
  // meal callback from scheduling this account's reminders after cancellation.
  bool _notificationSessionEnded = false;

  void _endNotificationSession() => _notificationSessionEnded = true;

  // --- State --------------------------------------------------------------
  // Tab indices: 0 = Today, 1 = Food, 2 = Recipes, 3 = Training, 4 = Coach.
  int selectedTab = 0;
  int dailyConsumedKcal = 0;
  int dailySteps = 0;
  int _healthGeneration = 0;
  bool _healthSessionEnded = false;
  // Lives here, not in _HomeStoreTrackingPart: the logout path in
  // _HomeStoreSyncPart resets it on user change (B3), and tracking depends on
  // sync, not the other way round.
  HealthAuthState healthAuthState = HealthAuthState.unknown;
  DateTime selectedFoodDate = DateUtils.dateOnly(clock.now());
  MacroProgress macroProgress = MacroProgress.empty;
  String userName = 'Moritz';

  // The six server-mirrored collections sit behind setters that bump a
  // per-collection version (F1-01, review 2026-08-27). Every assignment in
  // any part goes through them, so the boot load can tell "unchanged since
  // the request went out" (full replacement) from "mutated in the window"
  // (merge, local wins) without the parts knowing about it.
  UserProfile _profileState = const UserProfile();
  List<FavoriteMeal> _favoritesState = <FavoriteMeal>[];
  List<LoggedMeal> _loggedMealsState = <LoggedMeal>[];
  List<FitnessRecipe> _userRecipesState = const <FitnessRecipe>[];
  List<PlannedMeal> _plannedMeals = const [];
  Map<String, bool> _shoppingChecks = const {};
  int _mealPlansVersion = 0;
  bool mealPlansLoading = false;
  bool mealPlansLoadFailed = false;
  List<PlannedMeal> get plannedMeals =>
      List.unmodifiable(_plannedMeals.where((p) => !p.removed));
  Map<String, bool> get shoppingChecks => Map.unmodifiable(_shoppingChecks);
  void _putPlannedMeal(PlannedMeal plan) {
    final existing = _plannedMeals.where((p) => p.id == plan.id).firstOrNull;
    if (existing?.isEaten == true && !plan.isEaten) return;
    _plannedMeals = [plan, ..._plannedMeals.where((p) => p.id != plan.id)];
    _mealPlansVersion++;
  }

  List<TrainingHistoryEntry> _trainingHistoryState = const [];
  int _trainingHistoryVersion = 0;
  final Set<String> _trainingHistoryDeletedIds = {};
  bool _trainingHistoryDeletionsHydrated = false;
  bool _trainingHistoryDeletionReadFailed = false;
  bool _trainingHistoryKnown = false;

  /// The history slot's entries and version as the last hydration read them.
  /// History rows never change after insert, so the same entry instances at
  /// the same slot version mean the slot needs no rewrite.
  ({List<TrainingHistoryEntry> entries, int? version})? _trainingHistoryCached;
  List<TrainingHistoryEntry> get trainingHistory =>
      _trainingHistoryDeletionReadFailed ? const [] : _trainingHistoryState;
  set _trainingHistory(List<TrainingHistoryEntry> value) {
    _trainingHistoryState = List.unmodifiable(
      <TrainingHistoryEntry>[
        ...value.where(
          (entry) => !_trainingHistoryDeletedIds.contains(entry.id),
        ),
      ]..sort((a, b) => b.finishedAt.compareTo(a.finishedAt)),
    );
    _trainingHistoryKnown = true;
    _trainingHistoryVersion++;
  }

  bool _trainingHistoryLoadFailed = false;
  bool get trainingHistoryLoadFailed =>
      _trainingHistoryLoadFailed || _trainingHistoryDeletionReadFailed;

  /// History IDs this device knows as deleted (receipts are permanent).
  Set<String> get trainingHistoryDeletedIds =>
      Set.unmodifiable(_trainingHistoryDeletedIds);

  /// Change fingerprint of [trainingHistoryDeletedIds] for selectors, which
  /// must not copy the set per notify. Exact: receipts are only ever added.
  int get trainingHistoryDeletedCount => _trainingHistoryDeletedIds.length;

  List<TrainingPlan> _trainingPlansState = const <TrainingPlan>[];
  bool _trainingPlansKnown = false;
  bool _trainingPlansAuthoritative = false;
  final Set<String> _trainingSourceIdsKnown = {};
  String? _selectedTrainingPlanId;
  TrainingSessionSnapshot? _trainingSession;
  bool _trainingSessionRetired = false;
  bool _trainingSessionHydrationFailed = false;
  String? _protectedTrainingRecoveryId;
  TrainingSessionSnapshot? get trainingSession {
    final snapshot = _trainingSession;
    if (_trainingHistoryDeletionReadFailed ||
        snapshot == null ||
        _trainingSessionRetired ||
        _trainingHistoryDeletedIds.contains(snapshot.sessionId) ||
        trainingHistory.any((entry) => entry.id == snapshot.sessionId)) {
      return null;
    }
    return _trainingSourceAllows(snapshot) ? snapshot : null;
  }

  bool _trainingSourceBlocked(TrainingSessionSnapshot snapshot);

  bool _trainingSourceAllows(TrainingSessionSnapshot snapshot) {
    if (_trainingSession?.pendingCompletionAt != null &&
        jsonEncode(_trainingSession?.toJson()) ==
            jsonEncode(snapshot.toJson())) {
      return true;
    }
    if (_trainingSourceBlocked(snapshot)) return false;
    // Best-effort mirrors can lag a durable full checkpoint. Only server data
    // or an observed source change can invalidate its embedded workout.
    if (!_trainingPlansAuthoritative &&
        !_trainingSourceIdsKnown.contains(snapshot.plan.id)) {
      return true;
    }
    final source = trainingPlans
        .where((plan) => plan.id == snapshot.plan.id)
        .firstOrNull;
    return trainingSessionMatchesPlan(snapshot, source);
  }

  int _trainingSessionGeneration = 0;
  final Map<String, int> _trainingSourceGenerations = {};
  // Player callbacks carry the generation from route creation. Retirement is
  // scoped by source plan, so deleting another plan cannot invalidate them.
  int get trainingSessionGeneration => _trainingSessionGeneration;
  int _trainingSessionVersion = 0;
  WeightLog _weightLogState = const WeightLog();
  LifetimeStats _lifetimeStatsState = LifetimeStats();

  int _profileVersion = 0;
  int _favoritesVersion = 0;
  int _loggedMealsVersion = 0;
  int _userRecipesVersion = 0;
  int _trainingPlansVersion = 0;
  int _trainingSelectionVersion = 0;
  int _weightLogVersion = 0;
  int _lifetimeStatsVersion = 0;

  /// The stored profile holding a reached target as the weight log says
  /// ([_withTargetHold]); dropped by both setters.
  UserProfile? _heldProfile;

  UserProfile get profile =>
      _heldProfile ??= _withTargetHold(_profileState, _weightLogState);
  set profile(UserProfile value) {
    _profileState = value;
    _heldProfile = null;
    _profileVersion++;
  }

  List<FavoriteMeal> get favorites => _favoritesState;
  set favorites(List<FavoriteMeal> value) {
    _favoritesState = value;
    _favoritesVersion++;
  }

  List<LoggedMeal> get loggedMeals => _loggedMealsState;
  set loggedMeals(List<LoggedMeal> value) {
    _loggedMealsState = value;
    _loggedMealsVersion++;
  }

  List<FitnessRecipe> get _userRecipes => _userRecipesState;
  set _userRecipes(List<FitnessRecipe> value) {
    _userRecipesState = value;
    _userRecipesVersion++;
  }

  List<TrainingPlan> get trainingPlans => _trainingPlansState;
  set _trainingPlans(List<TrainingPlan> value) {
    _trainingPlansState = List.unmodifiable(value);
    _trainingPlansVersion++;
  }

  String? get selectedTrainingPlanId => selectedTrainingPlan?.id;

  TrainingPlan? get selectedTrainingPlan {
    for (final plan in trainingPlans) {
      if (plan.id == _selectedTrainingPlanId) return plan;
    }
    return trainingPlans.isEmpty ? null : trainingPlans.first;
  }

  WeightLog get weightLog => _weightLogState;
  set weightLog(WeightLog value) {
    _weightLogState = value;
    _heldProfile = null;
    _weightLogVersion++;
  }

  LifetimeStats get lifetimeStats => _lifetimeStatsState;
  set lifetimeStats(LifetimeStats value) {
    _lifetimeStatsState = value;
    _lifetimeStatsVersion++;
  }

  LocalCache? _cache;
  bool _ownsCache = false;
  Future<LocalCache?>? _cacheOpening;
  Future<void>? _cacheReleaseFuture;
  bool _hydratedFromRealSource = false;

  /// B4: the calendar day the store last saw as "today".
  ///
  /// Reference for [HomeStore.maybeRollOverToToday]: only a
  /// [selectedFoodDate] equal to this day was the current day and may roll
  /// over. A date rather than a "follows today" flag, because a flag would
  /// have to be maintained by every writer of [selectedFoodDate].
  DateTime _lastKnownToday = DateUtils.dateOnly(clock.now());

  // --- Read-only views for the UI shell ------------------------------------
  List<FitnessRecipe> get userRecipes => _userRecipes;

  /// Own recipes the recipes tab is holding inside an undo window: delete
  /// tapped, toast still up, nothing persisted yet (`_PendingDelete` there).
  /// The row stays in [userRecipes] until that window commits, so every
  /// reader OUTSIDE the tab takes [visibleUserRecipes] — the coach card
  /// derived "Hinzugefügt" from [userRecipes] and kept its button locked
  /// until the toast had gone (2026-09-02). A fresh Set per change: the tab
  /// selectors compare their slices with `!=`, and a mutated Set is
  /// identical to itself.
  Set<String> _pendingRecipeDeletes = const <String>{};
  Set<String> get pendingRecipeDeletes => _pendingRecipeDeletes;

  /// [userRecipes] minus the pending deletes — "the user's recipes right now"
  /// for everything that is not the recipes tab itself.
  List<FitnessRecipe> get visibleUserRecipes => _pendingRecipeDeletes.isEmpty
      ? _userRecipes
      : _userRecipes
            .where((r) => !_pendingRecipeDeletes.contains(r.slug))
            .toList(growable: false);

  /// The recipes tab reports a slug entering ([pending] true) or leaving
  /// (undo, commit) its undo window. Idempotent; notifies only on a change.
  void setRecipeDeletePending(String slug, {required bool pending}) {
    if (pending == _pendingRecipeDeletes.contains(slug)) return;
    _mutate(() {
      final next = <String>{..._pendingRecipeDeletes};
      if (pending) {
        next.add(slug);
      } else {
        next.remove(slug);
      }
      _pendingRecipeDeletes = next;
    });
  }

  String get profileInitial {
    final parts = userName.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'S';
    // A grapheme, not a UTF-16 unit: an emoji would leave half a pair.
    return parts.first.characters.first.toUpperCase();
  }

  /// The diet line of [coachContext]; lives in `_HomeStoreProfilePart`.
  String? _foodPreferencesContext();

  /// The weekly-check line of [coachContext] ([coachEnergyCheckLine]); lives
  /// in `_HomeStoreEnergyCheckPart`.
  String? _energyCheckContext();

  /// Re-plans the reminder nudges and reports a failure; lives in
  /// `_HomeStoreProfilePart`. A weigh-in calls it to drop today's weigh-in
  /// reminder.
  Future<void> _rescheduleGuarded(String context);

  /// The threshold for today's evening reminder follows the saved goal.
  void _rescheduleForGoalChange(int previousGoal) {
    if (previousGoal != profile.dailyKcalGoal) {
      unawaited(_rescheduleGuarded('notifications-goal'));
    }
  }

  /// Compact day/profile snapshot for the AI coach, so it can advise on
  /// concrete numbers.
  ///
  /// Order is FIXED because the Edge Function truncates the TAIL of
  /// `user_context` at [kCoachContextCapChars]: language hint, core values
  /// (weight, effective weight goal, balance, open macros), food preferences
  /// ([_foodPreferencesContext]), the last seven days ([_coachWeekSummary]),
  /// the weekly check's state and today's and tomorrow's planned titles
  /// (2026-10-22, [coachEnergyCheckLine], [coachMealPlanLine]), per-slot
  /// macros ([_todaysSlotSummary]), then
  /// the food list ([_todaysFoodSummary]) — the only line the cap may hit.
  String get coachContext {
    final p = profile;
    final balance = DailyCalorieBalance(
      goalKcal: p.dailyKcalGoal,
      consumedKcal: dailyConsumedKcal,
      burnedKcal: burnedKcalForFoodDate(clock.now()),
    );
    final remKcal = balance.remainingKcal;
    final remProt = (p.proteinGoalG - macroProgress.proteinG).round();
    final remCarbs = (p.carbsGoalG - macroProgress.carbsG).round();
    final remFat = (p.fatGoalG - macroProgress.fatG).round();
    final lines = [
      // Always-English protocol field for the model, not UI text (no ARB).
      // First, never last, so the Edge Function's cap can never hit it. The
      // data stays German; the system prompt's language rule governs the
      // REPLY language only.
      'App language of the user: ${_l10n.localeName}.',
      'Körpergewicht: ${p.weightKg} kg (Ziel ${p.targetWeightKg} kg).',
      // The direction that is actually running (P9-08d). Weight and target
      // alone left the model to infer the plan, and a stored row like "80 kg,
      // Ziel 90 kg" on a deficit goal handed it a target ABOVE the weight next
      // to a deficit daily goal — a contradiction it then advised on.
      // `effectiveWeightGoal` is DERIVED, so this holds for every stored row
      // without a save; nothing is invented here, all three values are read.
      // German like the rest of the context, hence the fixed German bundle and
      // not the user's — the reply language is the system prompt's business.
      'Wirksames Gewichtsziel: ${p.effectiveWeightGoal.label(deL10n)}.',
      'Heute gegessen: ${balance.consumedKcal} von ${balance.budgetKcal} kcal '
          '(noch $remKcal kcal übrig).',
      'Basisziel: ${balance.goalKcal} kcal; '
          'Aktivitätsbonus: ${balance.burnedKcal} kcal.',
      'Makros heute noch offen: Protein $remProt g, Kohlenhydrate $remCarbs g, '
          'Fett $remFat g${_unknownMacrosNote()}.',
    ];
    // Diet and avoided foods right after the core values: constraints, so the
    // cap must never reach them ([_foodPreferencesContext]).
    final preferences = _foodPreferencesContext();
    if (preferences != null) lines.add(preferences);
    // The last seven days (C2) next, before the per-slot and food lines of
    // today.
    lines.add(_coachWeekSummary());
    // The check's state and the planned titles: short, no figures.
    final check = _energyCheckContext();
    if (check != null) lines.add(check);
    final plan = coachMealPlanLine(today: clock.now(), plans: plannedMeals);
    if (plan != null) lines.add(plan);
    // Slot totals BEFORE the food list: short, capped at four slots, and the
    // only source for per-meal macros.
    final perSlot = _todaysSlotSummary();
    if (perSlot != null) lines.add(perSlot);
    // Food names last, so the Edge Function's char cap only ever truncates
    // this line and not the core values before it.
    final foods = _todaysFoodSummary();
    if (foods != null) lines.add(foods);
    return lines.join(' ');
  }

  /// Qualifies the open macros when entries without macro values are in
  /// today's sums: the eaten grams are then lower bounds and the open grams
  /// upper bounds, which the model must not read as exact.
  String _unknownMacrosNote() {
    final n = macroProgress.entriesMissingMacros;
    if (n == 0) return '';
    final entries = n == 1 ? '1 Eintrag' : '$n Einträge';
    return ' (höchstens: $entries ohne Makroangaben)';
  }

  /// The seven-day block of [coachContext] ([coachWeekSummary]) from local
  /// state only, built on send without a network round trip.
  ///
  /// [loggedMeals] holds the 35-day boot window with pending outbox writes
  /// applied, so a day whose entry still waits for delivery counts (the
  /// server-only trend rows would miss it, TRN-9). Past activity credit is
  /// the pinned [burnedKcalForFoodDate] value, as in Trends.
  String _coachWeekSummary() {
    final p = profile;
    return coachWeekSummary(
      today: clock.now(),
      loggedDay: (day) {
        final meals = mealsForFoodDate(day);
        if (meals.isEmpty) return null;
        final m = meals.fold(
          MacroProgress.empty,
          (sum, meal) => sum.add(meal.result),
        );
        return (
          kcal: m.kcal,
          proteinG: m.proteinG,
          proteinMissing: m.proteinMissing,
          budgetKcal: DailyCalorieBalance(
            goalKcal: p.dailyKcalGoal,
            consumedKcal: m.kcal,
            burnedKcal: burnedKcalForFoodDate(day),
          ).budgetKcal,
        );
      },
      goalKcal: p.dailyKcalGoal,
      proteinGoalG: p.proteinGoalG,
      weightLog: weightLog,
      trainingsFinishedAt: trainingHistory.isEmpty
          ? null
          : trainingHistory.map((entry) => entry.finishedAt),
    );
  }

  /// Today's kcal and macros per meal slot, or null if nothing is logged
  /// (then the line is absent from the context instead of empty).
  ///
  /// Only slots with entries, in [MealSlot] order; aggregation is the pure,
  /// unit-tested [totals.slotTotalsForFoodDate]. German labels like
  /// [_todaysFoodSummary]; grams rounded.
  String? _todaysSlotSummary() {
    final bySlot = totals.slotTotalsForFoodDate(loggedMeals, clock.now());
    if (bySlot.isEmpty) return null;
    final parts = bySlot.entries
        .map((e) {
          final m = e.value.macros;
          final n = e.value.entries;
          final count = n == 1 ? '1 Eintrag' : '$n Einträge';
          return '${e.key.germanLabel} ${m.kcal} kcal '
              '(P ${m.proteinG.round()} g, K ${m.carbsG.round()} g, '
              'F ${m.fatG.round()} g, $count)';
        })
        .join('; ');
    return 'Pro Mahlzeit heute: $parts.';
  }

  /// Today's logged meals as `slot: name (kcal)`, or null if none.
  ///
  /// Capped at `maxFoods` entries and 40-char names to stay inside
  /// [kCoachContextCapChars]; a trailing "…" marks a shortened list.
  String? _todaysFoodSummary() {
    const maxFoods = 10;
    final meals = mealsForFoodDate(clock.now());
    if (meals.isEmpty) return null;
    final shown = meals
        .take(maxFoods)
        .map((m) {
          final raw = m.result.mealName.trim();
          // Cut by characters: a cut by UTF-16 units split an emoji, which
          // reached the model as U+FFFD.
          final name = raw.isEmpty
              ? 'Mahlzeit'
              : (raw.characters.length > 40
                    ? '${raw.characters.take(39)}…'
                    : raw);
          return '${m.slot.germanLabel}: $name (${m.result.caloriesKcal} kcal)';
        })
        .join(', ');
    final suffix = meals.length > maxFoods ? ' …' : '';
    return 'Heute gegessene Lebensmittel — $shown$suffix.';
  }

  bool get selectedFoodDateIsToday =>
      _isSameFoodDate(selectedFoodDate, clock.now());

  // Supplied by the tracking part; its day/source checks govern every caller.
  int burnedKcalForFoodDate(DateTime date);

  // Pure aggregation lives in services/meal_totals.dart; these are thin
  // wrappers binding the current loggedMeals.
  List<LoggedMeal> mealsForFoodDate(DateTime date) =>
      totals.mealsForFoodDate(loggedMeals, date);

  int consumedKcalForFoodDate(DateTime date) =>
      totals.consumedKcalForFoodDate(loggedMeals, date);

  MacroProgress macroProgressForFoodDate(DateTime date) =>
      totals.macroProgressForFoodDate(loggedMeals, date);

  // An async load or commit can finish on a different day than it started.
  void _refreshTodayMealTotals() {
    macroProgress = macroProgressForFoodDate(clock.now());
    dailyConsumedKcal = macroProgress.kcal;
  }

  // --- internal helpers -----------------------------------------------------
  /// Runs [fn], then notifies listeners. No-op on the notify side after
  /// dispose.
  void _mutate(VoidCallback fn) {
    fn();
    if (!_disposed) notifyListeners();
  }

  /// Drops the cached 90-day trend window after a change the SERVER will see.
  ///
  /// TrendService reads logged_meals straight from the server, so a cached
  /// window survives a write the user just made and the chart shows a short
  /// bar for today. The TTL bounds that to two minutes; this closes it at the
  /// source. Deliberately NOT hung on [_mutate]: seven of its ~40 call sites
  /// sit in the sync path and fire during boot, which would drop the entry
  /// before it was ever read.
  ///
  /// Only logged_meals matters — the projection is kcal + macros
  /// (trend_service.dart `_projection`); weight and steps never reach it.
  void _invalidateTrendWindow() => TrendTotalsCache.instance.invalidate();

  bool _isSameFoodDate(DateTime a, DateTime b) => DateUtils.isSameDay(a, b);

  DateTime _timestampForFoodDate(DateTime date) {
    final now = clock.now();
    final day = DateUtils.dateOnly(date);
    return DateTime(day.year, day.month, day.day, now.hour, now.minute);
  }
}

/// ARCH-4: single source of truth for the home state, as a [ChangeNotifier] —
/// the UI attaches via `ListenableBuilder`/slice selectors and rebuilds
/// selectively.
///
/// The store knows NO BuildContext: navigation and modal sheets stay in the
/// state shell, user-facing messages go through the injected [SnackEmitter].
///
/// Deliberately ONE class (dozens of tests and widgets depend on the API),
/// split mechanically into `part` files/mixins — same library, private members
/// stay private:
///  * `home_store.dart`          — core: ctor, boot/hydration, shared state
///    and views ([_HomeStoreBase]), tab/date, dispose
///  * `home_store_sync.dart`     — outbox (DATA-7) with replay/backoff, stats
///    deltas, cache write-through, error/snack paths, account cleanup
///  * `home_store_meals.dart`    — meal log/edit/delete, favorites/recents,
///    own recipes, archive day loading
///  * `home_store_profile.dart`  — profile/settings, onboarding, reminders
///  * `home_store_tracking.dart` — weight, health import, streak
class HomeStore extends _HomeStoreBase
    with
        _HomeStoreSyncPart,
        _HomeStoreTrackingPart,
        _HomeStoreProfilePart,
        _HomeStoreMealsPart,
        _HomeStoreEnergyCheckPart,
        _HomeStoreRecipeEditsPart,
        _HomeStoreTrainingPart,
        _HomeStoreMealPlanPart,
        _HomeStoreTrainingHistoryPart,
        _HomeStoreDerivationsPart,
        _HomeStoreAiConsentPart,
        _HomeStoreCoachQuotaPart,
        _HomeStoreSubscriptionPart {
  HomeStore({
    required super.sync,
    required super.health,
    required super.notificationService,
    required super.initialUserName,
    required super.emitSnack,
    super.debugCache,
    super.debugCacheFactory,
  }) {
    userName = initialUserName;
    // The Coach remembers its quota in this account's cache.
    sync?.coachChat.quotaMemory = this;
  }

  final Completer<void> _profileReadyCompleter = Completer<void>();

  /// Guard over [kBootNetworkBudget] — armed in [start], cleared by
  /// [_completeProfileReady]. The only way out of a boot step that never
  /// answers; covers the whole chain, including a hanging cache/keystore
  /// access before the first network call.
  Timer? _bootBudgetTimer;

  Future<void> get profileReady => _profileReadyCompleter.future;

  /// Opens the welcome gate exactly once and clears the budget guard. Every
  /// path that completes [profileReady] goes through here, or the timer would
  /// stay armed for minutes after a fast boot.
  void _completeProfileReady() {
    _bootBudgetTimer?.cancel();
    _bootBudgetTimer = null;
    if (!_profileReadyCompleter.isCompleted) _profileReadyCompleter.complete();
  }

  // --- Boot / Hydration -----------------------------------------------------

  /// Starts the boot. Without sync (test/preview) it is ready immediately;
  /// with sync it hydrates from the durable cache first, then boots over the
  /// network.
  void start() {
    if (sync == null) {
      _completeProfileReady();
      return;
    }
    // Warm up search credentials in the background; never throws, never
    // blocks the boot. After the sync guard so test/preview touch neither
    // SharedPreferences nor Supabase.
    unawaited(SearchCredentialsStore.instance.warmUp());
    // B4: midnight timer while the app is open. Also after the sync guard, so
    // a preview/test instance drags no long-running timers along; the resume
    // path ([maybeRollOverToToday]) still works there, it needs no timer.
    _scheduleMidnightRollover();
    // Arm BEFORE the boot, not inside it: the first step of
    // [_hydrateThenBoot] is `LocalCache.create` (OS keystore), which can hang
    // too — a guard created afterwards would miss exactly that case.
    _bootBudgetTimer = Timer(kBootNetworkBudget, () {
      _bootBudgetTimer = null;
      if (_disposed) return;
      dev.log(
        'Boot-Budget (${kBootNetworkBudget.inSeconds}s) aufgebraucht — die '
        'App wird ohne Server-Antwort angezeigt, der Boot laeuft weiter',
        name: 'eatova_sync',
      );
      _completeProfileReady();
    });
    unawaited(_hydrateThenBootGuarded());
  }

  /// F1-09: the boot chain is fire-and-forget, so a throw anywhere in it (a
  /// PlatformException from the notification plugin at its very end) used to
  /// be an unhandled zone error — "fatal" in Sentry, boot half done. Reported
  /// through the sync filter (an outage is not an incident) and the gate is
  /// opened so the user is not stuck until the budget.
  Future<void> _hydrateThenBootGuarded() async {
    // The whole chain counts as "loading" for the shell: the budget can open
    // the gate while the chain is still before its server load (keystore,
    // hydration, replay), and a retry then must show progress, not start a
    // parallel load.
    _bootChainInFlight = true;
    try {
      await _hydrateThenBoot();
    } catch (e, st) {
      dev.log(
        'Boot-Kette abgebrochen',
        error: e,
        stackTrace: st,
        name: 'eatova_sync',
      );
      unawaited(CrashReporter.captureSyncFailure(e, st, context: 'boot'));
      if (!_disposed) _completeProfileReady();
    } finally {
      if (_disposed) {
        _bootChainInFlight = false;
      } else {
        _mutate(() => _bootChainInFlight = false);
      }
    }
  }

  // --- Boot without an answer (F1-06) ---------------------------------------

  /// The boot-profile load has ANSWERED — a row or "no row" — at least once.
  /// An error or a timeout is not an answer.
  bool _serverProfileAnswered = false;

  /// The in-memory profile and weight log stem from a server answer this
  /// session (an adopted row, a loaded log) — the gate for re-anchoring the
  /// profile on the weight trend: a full profile row is never written from a
  /// cached profile or a cached log alone (docs/WEIGHT-TREND.md). Unlike
  /// [_serverProfileAnswered], a cache hydration that brings back different
  /// rows clears them.
  bool _serverProfileLoaded = false;
  bool _serverWeightLogLoaded = false;

  @override
  bool get _serverAnsweredProfileAndWeightLog =>
      _serverProfileLoaded && _serverWeightLogLoaded;

  @override
  bool get _serverAnsweredWeightLog => _serverWeightLogLoaded;

  @override
  bool get _needsOnboardingForHealth => needsOnboarding;

  // --- Onboarding paywall (docs/PREMIUM.md 4.3) ------------------------------

  /// The account cache slot `paywall_prompt` as this session knows it; null
  /// until a fresh onboarding asked or the cache said so. A missing slot is
  /// no prompt: accounts onboarded before Premium never see the paywall.
  PaywallPromptState? _paywallPrompt;

  /// The paywall waits between the onboarding and the tabs. Never without
  /// sync (test/preview), like [needsOnboarding].
  bool get paywallPending =>
      sync != null && _paywallPrompt == PaywallPromptState.pending;

  @override
  void _promptPaywall() {
    if (_disposed || _paywallPrompt == PaywallPromptState.answered) return;
    _paywallPrompt = PaywallPromptState.pending;
    unawaited(_writePaywallPromptGuarded(PaywallPromptState.pending));
  }

  /// "Weiter mit Free", close, Back or a finished purchase: the paywall is
  /// answered for good, also across restarts.
  Future<void> answerPaywall() async {
    if (_disposed || _paywallPrompt != PaywallPromptState.pending) return;
    _mutate(() => _paywallPrompt = PaywallPromptState.answered);
    await _writePaywallPromptGuarded(PaywallPromptState.answered);
  }

  Future<void> _writePaywallPromptGuarded(PaywallPromptState state) async {
    try {
      await writePaywallPrompt(state);
    } catch (e, st) {
      // A lost write costs one paywall at most; the session goes on.
      unawaited(CrashReporter.capture(e, st, context: 'paywall-prompt-write'));
    }
  }

  /// Reads the slot on the boot path. An answer given in this session
  /// during the read wins.
  Future<void> _hydratePaywallPrompt() async {
    final stored = await _leseSlot('paywall_prompt', readPaywallPrompt);
    if (_disposed || stored == null || _paywallPrompt != null) return;
    _mutate(() => _paywallPrompt = stored);
  }

  /// The meal load answered in this session — the weekly check's third
  /// source (docs/WEIGHT-TREND.md); same lifecycle as the two above.
  @override
  bool _serverMealsLoaded = false;

  static bool _sameMealIds(List<LoggedMeal> a, List<LoggedMeal> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  static bool _sameWeighIns(WeightLog a, WeightLog b) {
    if (a.entries.length != b.entries.length) return false;
    for (var i = 0; i < a.entries.length; i++) {
      final x = a.entries[i];
      final y = b.entries[i];
      if (!x.timestamp.isAtSameMomentAs(y.timestamp) ||
          x.weightKg != y.weightKg) {
        return false;
      }
    }
    return true;
  }

  /// The boot load of `user_recipes` has ANSWERED — a list, possibly empty.
  /// An error, a timeout or a still-running load is not an answer.
  bool _serverRecipesAnswered = false;
  bool _serverRecipePhotosAnswered = false;
  Set<String> _recipePhotoReferences = const {};

  Set<String> get recipePhotoReferences => _recipePhotoReferences;

  /// A server load is running ([_bootFromSupabase]); the shell shows progress
  /// instead of the retry button. Also the re-entry guard of that method.
  bool _bootLoadInFlight = false;

  /// The boot chain ([_hydrateThenBootGuarded]) is running — covers the
  /// phase BEFORE the server load too.
  bool _bootChainInFlight = false;

  /// True while the store knows nothing about the user: no cached profile,
  /// and the server has not answered yet. Once the welcome gate has fallen
  /// (budget or fast failure) the shell shows the "slow connection" state
  /// instead of the onboarding that `needsOnboarding` would claim from ctor
  /// defaults — a returning user must never see onboarding for a slow socket,
  /// and `completeOnboarding` must never overwrite a real profile row.
  bool get bootUnanswered =>
      sync != null && !_hydratedFromRealSource && !_serverProfileAnswered;

  bool get bootLoadInFlight => _bootLoadInFlight || _bootChainInFlight;

  bool _legacyStorageConflict = false;
  bool get legacyStorageConflict => _legacyStorageConflict;

  bool get trainingHistoryLoading => bootLoadInFlight;
  Future<void> retryTrainingHistory() => retryBoot();

  /// True while [trainingHistory] and [trainingHistoryDeletedIds] are a
  /// statement, not a guess: loaded, no load running or failed, deletion
  /// receipts readable and pending writes hydrated. Only then may a consumer
  /// conclude from a MISSING ID that it was never added (Coach `/log` cards).
  bool get trainingHistoryAuthoritative =>
      _trainingHistoryKnown &&
      !trainingHistoryLoading &&
      !trainingHistoryLoadFailed &&
      _trainingHistoryDeletionsHydrated &&
      !_outboxHydrationFailed;

  bool get trainingPlansLoading => bootLoadInFlight;
  bool trainingPlansLoadFailed = false;
  Future<void> retryTrainingPlans() => retryBoot();

  /// True once [userRecipes] is an AUTHORITATIVE statement about which recipes
  /// this account has — the boot load answered for that collection (P3-04b).
  ///
  /// Everything before is provisional, and looks exactly the same from the
  /// outside: the ctor default, a cache slot that is legitimately empty and a
  /// cache slot that lost its last 400 ms to a kill are all `[]`. Only the
  /// server answer separates "the user has no recipes" from "we do not know
  /// yet", and only after it may a consumer draw conclusions from what is
  /// MISSING — the orphan photo sweep in `recipes_screen.dart` deletes files
  /// on exactly that conclusion.
  ///
  /// Both full snapshots must succeed: history can retain photos no longer
  /// referenced by the current recipe. Pending local recipes must also hydrate.
  bool get userRecipesAuthoritative =>
      _serverRecipesAnswered && _serverRecipePhotosAnswered && !_outboxHydrationFailed;

  /// Retry button of the unanswered state: runs the server load again. No-op
  /// while the boot chain or a load is running — two taps are one load.
  Future<void> retryBoot() async {
    if (sync == null || _disposed || bootLoadInFlight) return;
    if (_legacyStorageConflict) {
      await _hydrateThenBootGuarded();
      return;
    }
    try {
      await _bootFromSupabase();
    } catch (e, st) {
      unawaited(CrashReporter.captureSyncFailure(e, st, context: 'boot-retry'));
      if (!_disposed && _bootLoadInFlight) {
        _mutate(() => _bootLoadInFlight = false);
      }
    }
  }

  Future<void> _hydrateThenBoot() async {
    final s = sync;
    if (s == null) return;
    if (debugCache != null) {
      _cache = debugCache;
    } else {
      final userId = s.userId;
      if (userId.isNotEmpty) {
        _ownsCache = true;
        final opening = (debugCacheFactory ?? LocalCache.create)(userId);
        _cacheOpening = opening;
        final LocalCache? opened;
        try {
          opened = await opening;
        } on LegacyStorageConflict {
          if (_disposed || _trainingSessionEnded) return;
          _mutate(() => _legacyStorageConflict = true);
          _completeProfileReady();
          return;
        }
        if (_disposed || _trainingSessionEnded) {
          await opened?.releaseStorage();
          return;
        }
        if (_legacyStorageConflict && opened == null) {
          _completeProfileReady();
          return;
        }
        _cache = opened;
        _mutate(() => _legacyStorageConflict = false);
      }
    }
    if (_cache != null) {
      await _hydrateFromCache();
      // Before the gate opens: a paywall still waiting after a kill shows
      // at once, without a frame of the tabs.
      await _hydratePaywallPrompt();
    } else {
      // Without a cache there is no persisted sync state an early logout
      // would have to preserve — the A2 window does not exist here.
    }
    if (_disposed || _trainingSessionEnded) return;
    unawaited(restoreHealthConnection());
    _outboxInitialHydrationComplete = true;
    // A real cached profile makes the state displayable, so the server load
    // becomes a correction rather than a start step and may finish in the
    // background instead of holding the WelcomeScreen on a silent socket.
    //
    // Tied to [_hydratedFromRealSource] on purpose: without a cached profile
    // `needsOnboarding` would be true and the user would flash through
    // onboarding. That case is covered by [kBootNetworkBudget].
    if (_hydratedFromRealSource) _completeProfileReady();
    // A1: if the DEK restart discarded an unreadable cache, a persisted flag
    // says so — a silent fresh start would let the user believe the offline
    // diary is still there.
    //
    // Not awaited: a hanging prefs access would otherwise stall the start
    // before the first frame. The flag is persisted, so a late snack is fine.
    unawaited(
      CacheKeyProvider.consumeCacheResetNotice().then((liegtAn) {
        if (!liegtAn || _disposed) return;
        _emitSnack(
          _l10n.commonCacheResetNotice,
          icon: AppIcons.info,
          duration: const Duration(seconds: 6),
        );
      }),
    );
    // Replay the outbox BEFORE the server load (best effort), so the refresh
    // already contains the caught-up writes. Offline the replay just fails;
    // the ops stay queued and _applyPendingOpsToState layers them on top.
    await _replayOutbox();
    await _bootFromSupabase();
    await _loadMealPlans();
    // Flush stats deltas persisted from the last run: the boot load just reset
    // lifetimeStats, and increment_lifetime_stats adds atomically on top.
    if (_pendingMealsDelta != 0 || _pendingWeightLogsDelta != 0) {
      unawaited(_flushStatsDelta());
    }
    await _initNotificationsFromCache();
  }

  /// Reads ONE cache slot fault-tolerantly (gap F).
  ///
  /// One `try` per slot, so a broken slot costs only its own content: `null`
  /// means "nothing usable", and the server load or next write repairs it.
  /// Previously a single shared `try` let an unreadable PROFILE skip the
  /// outbox read, silently discarding up to [kOutboxMaxOps] undelivered
  /// writes.
  ///
  /// [onFehler] fires only on a THROW, not on an empty slot — for the outbox
  /// "unreadable" differs from "empty". That distinction requires the throwing
  /// read variants ([LocalCache.readOutboxOrThrow] /
  /// [LocalCache.readPendingStatsDeltasOrThrow]); every other reader swallows
  /// its error and returns `null`.
  Future<T?> _leseSlot<T>(
    String slot,
    Future<T?> Function() read, {
    VoidCallback? onFehler,
  }) async {
    try {
      return await read();
    } catch (e, st) {
      onFehler?.call();
      dev.log(
        'LocalCache hydrate failed ($slot)',
        error: e,
        stackTrace: st,
        name: 'local_cache',
      );
      unawaited(CrashReporter.capture(e, st, context: 'cache-hydrate-$slot'));
      return null;
    }
  }

  @override
  Future<void> _hydrateFromCache({List<SyncOp>? backgroundChanges}) async {
    final persistedCache = _cache;
    if (persistedCache == null) return;
    late final LocalCache cache;
    late final LocalMutationReceipt durable;
    final commitGeneration = _localCommitGeneration;
    var syncReadFailed = false;
    try {
      if (backgroundChanges == null) {
        try {
          await persistedCache.readSyncOperations();
        } catch (_) {
          syncReadFailed = true;
        }
        durable = await persistedCache.readHydrationSnapshot();
      } else {
        durable = await persistedCache.readBackgroundSyncSnapshot(
          backgroundChanges,
        );
      }
      cache = LocalCache(
        InMemoryKeyValueStore({
          for (final entry in durable.snapshot.values.entries)
            if (entry.value != null &&
                !durable.unreadableKeys.contains(entry.key))
              entry.key: entry.value!,
        }),
        persistedCache.userId,
      )..close();
    } catch (error, stack) {
      // Keep the old queue visible so replay can retry the missing receipts.
      if (backgroundChanges != null) rethrow;
      _outboxHydrationFailed = true;
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'atomic-hydration',
        ),
      );
      return;
    }
    final mealPlanVersion = _mealPlansVersion;
    final historyVersion = _trainingHistoryVersion;
    final trainingVersion = _trainingPlansVersion;
    final selectionVersion = _trainingSelectionVersion;
    final sessionVersion = _trainingSessionVersion;
    final cachedMealPlans = await _leseSlot('meal_plans', cache.readMealPlans);
    String slotKey(String slot) => 'eatova.v1.$slot.${persistedCache.userId}';
    bool included(String slot) =>
        backgroundChanges == null ||
        durable.snapshot.values.containsKey(slotKey(slot));
    bool unreadable(String slot) => durable.unreadableKeys.contains(slotKey(slot));
    var outboxLesefehler = syncReadFailed || unreadable('outbox');
    var trainingSessionReadFailed = unreadable('training_session');
    var trainingDeletionReadFailed = unreadable('training_history_deletions');
    // The nine slot reads are independent, so they run concurrently and the
    // boot gate waits for the slowest decrypt instead of the sum (perf
    // finding 4, 2026-08-31). Waves of three, not one big Future.wait: each
    // read decrypts in its own compute() isolate, and an unbounded spawn
    // burst at cold start is exactly the memory pressure the slot-repair
    // paths anticipate failing under. [_leseSlot] never throws, so a wave
    // cannot end in a ParallelWaitError. Pinned in
    // home_store_hydration_parallel_test.dart.
    final (cachedProfile, cachedStats, cachedMeals) = await (
      _leseSlot('profile', cache.readProfile),
      _leseSlot('stats', cache.readLifetimeStats),
      _leseSlot('logged_meals', cache.readLoggedMeals),
    ).wait;
    if (included('profile')) _cachedProfileAtBoot = cachedProfile;
    final (cachedFavorites, cachedWeightLog, cachedOutbox) = await (
      _leseSlot('favorites', cache.readFavorites),
      _leseSlot('weight_log', cache.readWeightLog),
      _leseSlot(
        'outbox',
        cache.readOutboxOrThrow,
        onFehler: () => outboxLesefehler = true,
      ),
    ).wait;
    final (cachedDeltas, cachedRecipes, cachedActivity) = await (
      _leseSlot('pending_stats', cache.readPendingStatsDeltasOrThrow),
      _leseSlot('user_recipes', cache.readUserRecipes),
      _leseSlot('daily_activity', cache.readDailyActivity),
    ).wait;
    final (
      cachedTrainingPlans,
      cachedTrainingSelection,
      cachedTrainingSession,
      cachedTrainingHistory,
    ) = await (
      _leseSlot('training_plans', cache.readTrainingPlans),
      _leseSlot('training_selection', cache.readTrainingSelection),
      _leseSlot(
        'training_session',
        () => cache.readTrainingSession(requireReadable: true),
        onFehler: () => trainingSessionReadFailed = true,
      ),
      _leseSlot('training_history', cache.readTrainingHistory),
    ).wait;
    final cachedTrainingDeletions = await _leseSlot(
      'training_history_deletions',
      cache.readTrainingHistoryDeletions,
      onFehler: () => trainingDeletionReadFailed = true,
    );
    if (_disposed || _trainingSessionEnded) return;
    if (commitGeneration != _localCommitGeneration) {
      await _hydrateFromCache(backgroundChanges: backgroundChanges);
      return;
    }
    _cacheObservedVersions = {
      if (backgroundChanges != null) ..._cacheObservedVersions,
      ...durable.snapshot.versions,
    };
    if (included('training_history')) _trainingHistoryCached = null;
    _adoptTrainingHeads(durable);
    if (included('training_history_deletions')) {
      _trainingHistoryDeletedIds.addAll(cachedTrainingDeletions ?? <String>{});
      _trainingHistoryDeletionReadFailed = trainingDeletionReadFailed;
      _trainingHistoryDeletionsHydrated = !trainingDeletionReadFailed;
    }
    // Leave the persisted blob untouched while it could not be read, or the
    // next write would overwrite it.
    _outboxHydrationFailed = outboxLesefehler;
    if (included('training_session')) {
      _trainingSessionHydrationFailed = trainingSessionReadFailed;
    }
    // Same brake for the second half of the sync state (W7b): otherwise the
    // next flush restarts the deltas slot at 0 and the previous session's
    // meals are missing from the lifetime counters for good.
    // From here the in-memory state mirrors the blob (the take-over below is
    // synchronous), so signOutCleanup may trust `_outbox.length` again. Tied
    // to the sync state only: an unreadable profile says nothing about pending
    // writes and must not stall the logout cleanup.
    // Always adopt outbox + stats deltas — the kill-safe part of the sync
    // state, regardless of what else was cached.
    if (cachedOutbox != null) {
      // Preserve every confirmed legacy intent, even above the admission limit.
      _outbox = cachedOutbox;
    }

    if (cachedDeltas != null) {
      _pendingMealsDelta += cachedDeltas.meals;
      _pendingWeightLogsDelta += cachedDeltas.weightLogs;
      // The bundle's request id must survive the cold start: the flush right
      // after boot is a retry, and a retry only works with the SAME id
      // (finding B). `??=` because a bundle already running here wins; a slot
      // from an older build carries none and `_flushStatsDelta` assigns one.
      _pendingStatsRequestId ??= cachedDeltas.requestId;
    }
    if (cachedProfile == null &&
        cachedStats == null &&
        cachedMeals == null &&
        cachedFavorites == null &&
        cachedWeightLog == null &&
        cachedRecipes == null &&
        cachedMealPlans == null &&
        cachedTrainingHistory == null &&
        cachedTrainingPlans == null &&
        cachedTrainingSession == null &&
        cachedActivity == null &&
        backgroundChanges == null &&
        _outbox.isEmpty) {
      return;
    }
    _mutate(() {
      // Cached state replaces memory: if it differs from what memory held,
      // re-anchoring waits for the server again. The usual conflict re-installs
      // the very rows the last local commit wrote, which keeps the gate open.
      if (cachedProfile != null &&
          jsonEncode(userProfileToJson(cachedProfile)) !=
              jsonEncode(userProfileToJson(profile))) {
        _serverProfileLoaded = false;
      }
      if (cachedWeightLog != null &&
          backgroundChanges == null &&
          !_sameWeighIns(cachedWeightLog, weightLog)) {
        _serverWeightLogLoaded = false;
      }
      if (cachedMeals != null &&
          backgroundChanges == null &&
          !_sameMealIds(cachedMeals, loggedMeals)) {
        _serverMealsLoaded = false;
      }
      if (cachedProfile != null) {
        profile = cachedProfile;
        _hydratedFromRealSource = true;
      }
      if (cachedStats != null) {
        lifetimeStats = cachedStats;
      }
      if (cachedMeals != null) {
        if (backgroundChanges == null) {
          loggedMeals = cachedMeals;
        } else {
          // Archive days only live in RAM. Replace just the diary rows the
          // background receipts could have corrected or deleted.
          final backgroundMealIds = {
            for (final op in backgroundChanges)
              if (op.kind == SyncOpKind.mealInsert ||
                  op.kind == SyncOpKind.mealUpsert ||
                  op.kind == SyncOpKind.mealDelete ||
                  op.kind == SyncOpKind.mealPlanConvert)
                op.entityId,
          };
          loggedMeals = [
            ...loggedMeals.where((m) => !backgroundMealIds.contains(m.id)),
            ...cachedMeals.where((m) => backgroundMealIds.contains(m.id)),
          ]..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
          _invalidateTrendWindow();
        }
      }
      if (cachedFavorites != null) favorites = cachedFavorites;
      if (cachedWeightLog != null) {
        if (backgroundChanges == null) {
          weightLog = cachedWeightLog;
        } else {
          // A worker's authoritative receipt does not invalidate the
          // server-backed history or close the weight import gate.
          for (final op in backgroundChanges) {
            if (op.kind != SyncOpKind.weightInsert &&
                op.kind != SyncOpKind.weightUpsert &&
                op.kind != SyncOpKind.weightDelete) {
              continue;
            }
            final entry = cachedWeightLog.entryWithId(op.entityId);
            weightLog = entry == null
                ? weightLog.removeEntry(op.entityId)
                : weightLog.putEntry(entry);
          }
        }
      }
      // Gap A: without this, airplane mode always started with an empty own
      // recipe list, because only the failing server load knew them.
      //
      // An EMPTY slot is adopted like any other (P3-04b): here it is a no-op
      // anyway (the ctor default is `[]` too), and the case it looks like it
      // could catch — a slot the cache write never reached — is
      // indistinguishable from a genuinely empty one at this point. That
      // distinction is not hydration's job and cannot be made here; only the
      // server answer makes it, and [userRecipesAuthoritative] carries it to
      // the one consumer that draws conclusions from a missing entry.
      if (cachedRecipes != null) _userRecipes = cachedRecipes;
      if (cachedMealPlans != null && mealPlanVersion == _mealPlansVersion) {
        _plannedMeals = List.unmodifiable(cachedMealPlans.plans);
        _shoppingChecks = Map.of(cachedMealPlans.checks);
        _mealPlansVersion++;
      }
      if (cachedTrainingHistory != null &&
          historyVersion == _trainingHistoryVersion) {
        _trainingHistory = cachedTrainingHistory;
        _trainingHistoryCached = (
          entries: cachedTrainingHistory,
          version: durable.snapshot.versions[
              'eatova.v1.training_history.${persistedCache.userId}'],
        );
      }
      if (cachedTrainingPlans != null &&
          trainingVersion == _trainingPlansVersion) {
        _trainingPlans = cachedTrainingPlans;
        _trainingPlansKnown = true;
      }
      if (included('training_selection') &&
          selectionVersion == _trainingSelectionVersion) {
        _selectedTrainingPlanId = cachedTrainingSelection;
      }
      if (included('training_session') &&
          sessionVersion == _trainingSessionVersion &&
          !_trainingSessionEnded) {
        _trainingSession = cachedTrainingSession;
        if (trainingDeletionReadFailed || trainingSessionReadFailed) {
          _protectedTrainingRecoveryId = cachedTrainingSession?.sessionId;
        }
      }
      // Merge, not assign: an early health refresh may already have written
      // today before hydration finished — the newer in-memory value wins for
      // shared days.
      if (cachedActivity != null) {
        dailyActivity = <String, ({int steps, int kcal})>{
          ...cachedActivity,
          ...dailyActivity,
        };
      }
      _applyPendingOpsToState();
      _refreshTodayMealTotals();
    });
    final snapshot = _trainingSession;
    if (snapshot != null &&
        !_outboxHydrationFailed &&
        _outbox.any((op) => _sourceChangeInvalidates(op, snapshot))) {
      await _discardInvalidTrainingRecovery();
    }
  }

  /// Recomputes the two day values when re-hydration recovered outbox ops.
  ///
  /// `_repairOutboxHydration` is the only caller of
  /// `_applyPendingOpsToState` that does not recompute itself
  /// ([_hydrateFromCache] and [_bootFromSupabase] do; `_mergeArchiveMeals`
  /// never touches today). A meal recovered for TODAY would otherwise show in
  /// the diary but be missing from the day balance and macro rings.
  ///
  /// An override rather than a line in the repair path, because that lives in
  /// the sync part (audit 2026-08-14). If the recompute moves there, this
  /// override can go — doing it twice would only be redundant.
  @override
  Future<void> _repairOutboxHydration() async {
    final mealsVorher = loggedMeals;
    await super._repairOutboxHydration();
    // Only when something actually came back; the normal case must neither
    // recompute nor notify a second time.
    if (_disposed || identical(loggedMeals, mealsVorher)) return;
    _mutate(_refreshTodayMealTotals);
  }

  Future<void> _bootFromSupabase({bool allowConflictRetry = true}) async {
    // Re-entry guard: a second concurrent load would reset the flag from the
    // first finished run and adopt a stale snapshot over a fresh one.
    if (_bootLoadInFlight || _disposed) return;
    final s = sync!;
    _mutate(() => _bootLoadInFlight = true);
    // Retry local privacy reads as well as the server. Offline repair can
    // restore the preserved history and unfinished checkpoint independently.
    if (_trainingHistoryDeletionReadFailed || _trainingSessionHydrationFailed) {
      try {
        await prepareTrainingSessionRecovery();
      } catch (_) {
        // Keep this collection hidden; unrelated server loads remain useful.
      }
      if (_disposed || _trainingSessionEnded) {
        _bootLoadInFlight = false;
        return;
      }
    }
    // F1-01: the gate is open on the cached profile while these loads run, so
    // a live write can land in the window. Remember each collection's version
    // and content BEFORE the requests go out: unchanged afterwards means the
    // answer may replace the list wholesale; changed means the answer is a
    // snapshot from before the write and gets MERGED (local wins, missing
    // server ids added, ids deleted locally in the window not revived).
    final vorher = _BootBaseline.of(this);
    final cacheVersionsBeforeLoad = Map<String, int>.of(_cacheObservedVersions);
    // Sentry FLUTTER-9/-A/-B: at every cold start the server rejected ONE of
    // these six loads for its (freshly refreshed) token, and that load was
    // lost for the session. StaleAuthRetry waits and retries, refreshing
    // only on the second strike — see its doc for the edge-log evidence.
    final auth = StaleAuthRetry(() => s.client.auth.refreshSession());
    final recipesLoad = _safeLoad('boot-user-recipes',
        () => auth.run(s.userRecipes.load));
    var profileAnswered = false;
    final results = await Future.wait<Object?>([
      _safeLoad('boot-profile', () async {
        final loaded = await auth.run(s.profile.load);
        // "No row" is an answer too (fresh user -> onboarding); only a throw
        // leaves this unset (F1-06).
        profileAnswered = true;
        return loaded;
      }),
      _safeLoad('boot-meals', () => auth.run(s.meals.loadLoggedMeals)),
      _safeLoad('boot-favorites', () => auth.run(s.meals.loadFavorites)),
      _safeLoad('boot-weight-log', () => auth.run(s.tracking.loadWeightLog)),
      _safeLoad('boot-lifetime-stats', () => auth.run(s.lifetimeStats.load)),
      recipesLoad,
      _safeLoad('boot-training-plans', () => auth.run(s.trainingPlans.load)),
      _safeLoad(
        'boot-training-history',
        // This account's cached rows: only rows the server lists but the
        // cache lacks are downloaded in full.
        () => auth.run(
          () => s.trainingHistory.load(known: vorher.trainingHistory),
        ),
      ),
      _safeLoad('boot-recipe-photo-refs', () async {
        // A later watermark includes history retained during the recipe load.
        await recipesLoad;
        return auth.run(s.userRecipes.loadPhotoReferences);
      }),
    ]);
    if (_disposed) {
      _bootLoadInFlight = false;
      return;
    }
    var healSave = false;
    _mutate(() {
      _bootLoadInFlight = false;
      // The welcome budget can expire while another collection is loading.
      // Open the gate only together with the profile it will actually show.
      if (profileAnswered) _serverProfileAnswered = true;
      final loadedProfile = results[0] as UserProfile?;
      // A profile written in the window (onboarding completed, settings
      // saved) is newer than any snapshot the server can return.
      if (loadedProfile != null && vorher.profileVersion == _profileVersion) {
        profile = loadedProfile;
        // Only an adopted row opens the re-anchor gate: a version change in
        // the window may also be a cache re-hydration, not a newer write.
        _serverProfileLoaded = true;
        _hydratedFromRealSource = true;
        // Measured on [profile], which holds a reached target the row
        // cannot carry: a held plan is no stale row to write back.
        healSave = s.profile.lastLoadHealed && _serverGoalsLookStale(profile);
        // The adopted row is the new reference, so a retryBoot does not
        // queue the same correction twice.
        _cachedProfileAtBoot = profile;
      }

      final loadedMeals = results[1] as List<LoggedMeal>?;
      if (loadedMeals != null) {
        _serverMealsLoaded = true;
        _bootMealsAtCapacity = s.meals.lastLoggedMealsWindowAtCapacity;
        loggedMeals = vorher.loggedMealsVersion == _loggedMealsVersion
            ? loadedMeals
            : _mergeRacedLoad(
                local: loggedMeals,
                server: loadedMeals,
                baseline: vorher.loggedMeals,
                keyOf: (m) => m.id,
                sort: (a, b) => b.loggedAt.compareTo(a.loggedAt),
              );
        // The fresh window load REPLACES the list, so previously fetched
        // archive days are gone and must be reloaded on re-selection. Without
        // this reset the session cache would call the day "loaded" and show it
        // empty. Ghost duplicates cannot happen (merge dedups by id). Failed
        // marks go too: a day the window now covers is complete, an older
        // one is reloaded (and re-marked on failure) when selected.
        _loadedArchiveDays.clear();
        _failedArchiveDays.clear();
      }

      final loadedFavorites = results[2] as List<FavoriteMeal>?;
      // The cap on automatic recents ([_cappedFavorites], [_maxAutoRecents])
      // is a purely LOCAL rule; favorite_meals does not know it, so without
      // capping here the add sheet would show the full history after every
      // cold start. `loadFavorites` returns added_at DESC, the order the cap
      // relies on (pinned favorites stay untouched).
      if (loadedFavorites != null) {
        favorites = vorher.favoritesVersion == _favoritesVersion
            ? _cappedFavorites(loadedFavorites)
            : _cappedFavorites(
                _mergeRacedLoad(
                  local: favorites,
                  server: loadedFavorites,
                  baseline: vorher.favorites,
                  keyOf: (f) => f.id,
                  sort: (a, b) => b.addedAt.compareTo(a.addedAt),
                ),
              );
      }

      final loadedWeightLog = results[3] as WeightLog?;
      if (loadedWeightLog != null) {
        _serverWeightLogLoaded = true;
        weightLog = vorher.weightLogVersion == _weightLogVersion
            ? loadedWeightLog
            : WeightLog.capped(
                _mergeRacedLoad(
                  local: weightLog.entries,
                  server: loadedWeightLog.entries,
                  baseline: vorher.weightLog.entries,
                  keyOf: (e) => e.timestamp.toUtc().toIso8601String(),
                  sort: (a, b) => a.timestamp.compareTo(b.timestamp),
                ),
              );
      }

      final loadedStats = results[4] as LifetimeStats?;
      // A row adopted in the window (live meal, RPC answer) is newer than
      // the snapshot; the next flush brings the authoritative counters.
      if (loadedStats != null &&
          vorher.lifetimeStatsVersion == _lifetimeStatsVersion) {
        lifetimeStats = reconcileLifetimeStatsWithPending(
          loadedStats,
          lifetimeStats,
          _outbox,
        );
      }

      final loadedRecipes = results[5] as List<FitnessRecipe>?;
      final loadedPhotoRefs = results[8] as Set<String>?;
      _serverRecipePhotosAnswered = loadedPhotoRefs != null;
      if (loadedPhotoRefs != null) {
        _recipePhotoReferences = Set.unmodifiable(loadedPhotoRefs);
      }
      if (loadedRecipes != null) {
        // The server named the account's recipes; from here the list is a
        // statement, not a guess ([userRecipesAuthoritative], P3-04b).
        _serverRecipesAnswered = true;
        _userRecipes = vorher.userRecipesVersion == _userRecipesVersion
            ? _mergeUserRecipes(loadedRecipes)
            : _mergeRacedLoad(
                local: _userRecipes,
                server: loadedRecipes,
                baseline: vorher.userRecipes,
                keyOf: (r) => r.slug,
              );
      }

      final loadedTrainingHistory = results[7] as List<TrainingHistoryEntry>?;
      _trainingHistoryLoadFailed = loadedTrainingHistory == null;
      if (loadedTrainingHistory != null) {
        _trainingHistory =
            vorher.trainingHistoryVersion == _trainingHistoryVersion
            ? loadedTrainingHistory
            : _mergeRacedLoad(
                local: _trainingHistoryState,
                server: loadedTrainingHistory,
                baseline: vorher.trainingHistory,
                keyOf: (entry) => entry.id,
              );
      }
      final loadedTrainingPlans = results[6] as List<TrainingPlan>?;
      trainingPlansLoadFailed = loadedTrainingPlans == null;
      if (loadedTrainingPlans != null) {
        _trainingPlansKnown = true;
        _trainingPlansAuthoritative = true;
        _trainingPlans = vorher.trainingPlansVersion == _trainingPlansVersion
            ? loadedTrainingPlans
            : _mergeRacedLoad(
                local: trainingPlans,
                server: loadedTrainingPlans,
                baseline: vorher.trainingPlans,
                keyOf: (plan) => plan.id,
              );
      }

      // Cache-then-network merge: server data wins for synced entries, but
      // undelivered outbox writes stay visible (otherwise the fresh load would
      // throw an offline-logged meal back out of the diary).
      _applyPendingOpsToState();
      _refreshTodayMealTotals();
    });
    // A calendar visit or capped boot can leave the selected day incomplete.
    if (_needsFoodDayLoad(selectedFoodDate)) {
      unawaited(_ensureArchiveDayLoaded(selectedFoodDate));
    }
    if (healSave) _queueHealedProfileSave();
    // Valid training data remains cacheable even if the profile did not load.

    if (results[6] != null && !_outboxHydrationFailed) {
      await _discardInvalidTrainingRecovery();
    }
    final conflict = await _writeCacheSnapshot(cacheVersionsBeforeLoad);
    _completeProfileReady();
    // A scale read held back during the boot is judged against the loaded log.
    if (_serverWeightLogLoaded) _resumeDeferredHealthWeights();
    // The profile follows the weight trend (docs/WEIGHT-TREND.md), once the
    // server answered both profile and weight log in this session: a full
    // row written from a cached profile could overwrite a newer one. After
    // the snapshot, so this commit cannot be what makes it conflict; a
    // conflict re-hydrates the cache, which closes the gate until the re-read.
    if (!conflict && _serverAnsweredProfileAndWeightLog) {
      unawaited(
        _reanchorToWeightTrend().catchError((Object error, StackTrace stack) {
          _reportSyncError('weight-reanchor', error, stack);
        }),
      );
    }
    // The weekly energy check reads three weeks of step values; refresh them
    // once per session before it may propose anything.
    if (!conflict) unawaited(_backfillEnergyCheckWindow());
    // Re-read once: an old response cannot safely rebase over a newer commit.
    if (conflict && allowConflictRetry && !_disposed && !_trainingSessionEnded) {
      await _bootFromSupabase(allowConflictRetry: false);
    }
  }

  // --- Live-goal write-back (F7-01, boot hook) -----------------------------

  /// The profile slot as hydration found it, replaced by the adopted server
  /// row after each load — the re-entry guard for [_serverGoalsLookStale].
  UserProfile? _cachedProfileAtBoot;

  /// Whether a healed load still needs its write-back.
  ///
  /// The exact signal is `ProfileSync.lastLoadHealed` (checked by the
  /// caller): the row differed from the CURRENT calculator and `load` healed
  /// it locally but stayed a read. This guard only keeps the write from
  /// repeating: skipped while a profile op is queued (that save carries the
  /// fix) and when the adopted reference already carries the healed goals
  /// (a retryBoot before the save landed). Without a reference (fresh
  /// device) the healed signal alone decides.
  bool _serverGoalsLookStale(UserProfile loaded) {
    if (loaded.manualEnergy || !loaded.onboardingCompleted) return false;
    if (_outbox.any((o) => o.kind == SyncOpKind.profileUpsert)) return false;
    final cached = _cachedProfileAtBoot;
    if (cached == null) return true;
    return cached.dailyKcalGoal != loaded.dailyKcalGoal ||
        cached.proteinGoalG != loaded.proteinGoalG ||
        cached.carbsGoalG != loaded.carbsGoalG ||
        cached.fatGoalG != loaded.fatGoalG;
  }

  /// Writes the healed live goals back — one full-row upsert through the
  /// regular outbox path (same entity key as every profile op, so it replays
  /// in order behind any pending profile edit).
  void _queueHealedProfileSave() {
    final s = sync;
    if (s == null || _disposed) return;
    final healed = profile;
    dev.log(
      'Live-Ziele nach Boot-Heilung zurueckgeschrieben '
      '(${healed.dailyKcalGoal} kcal)',
      name: 'eatova_sync',
    );
    // Silent: an automatic correction at cold start must not raise the
    // "queued, will retry" snack the user did nothing to cause; the outbox
    // still carries the op.
    unawaited(
      _commitSyncIntents([
        SyncOp.profileUpsert(healed),
      ], notifyQueued: false).catchError((Object error, StackTrace stack) {
        _reportSyncError('profile-healing', error, stack);
        return SyncDelivery.queuedRetry;
      }),
    );
  }

  /// A complete server snapshot removes only previously versioned rows.
  List<FitnessRecipe> _mergeUserRecipes(List<FitnessRecipe> fromServer) {
    // A missing versioned row was deleted remotely; preserve unversioned
    // legacy drafts that have never established a server identity.
    final known = fromServer.map((recipe) => recipe.slug).toSet();
    return [
      ...fromServer,
      ..._userRecipes.where(
        (recipe) =>
            recipe.serverRevision == null && !known.contains(recipe.slug),
      ),
    ];
  }

  /// F1-01 merge for a collection mutated while its load was in flight.
  ///
  /// [local] wins for every shared key (it may carry an edit the snapshot
  /// predates). Server rows are added only if they are in NEITHER list: a key
  /// in [baseline] but not in [local] was deleted locally in the window and
  /// must not come back. [sort] restores the server order afterwards.
  static List<T> _mergeRacedLoad<T>({
    required List<T> local,
    required List<T> server,
    required List<T> baseline,
    required String Function(T) keyOf,
    int Function(T, T)? sort,
  }) {
    final localKeys = local.map(keyOf).toSet();
    final baselineKeys = baseline.map(keyOf).toSet();
    final merged = <T>[
      ...local,
      ...server.where((row) {
        final key = keyOf(row);
        return !localKeys.contains(key) && !baselineKeys.contains(key);
      }),
    ];
    if (sort != null) merged.sort(sort);
    return merged;
  }

  Future<T?> _safeLoad<T>(
    String operation,
    Future<T?> Function() loader,
  ) async {
    try {
      return await loader();
    } catch (e, st) {
      dev.log(
        'Eatova load failed ($operation)',
        error: e,
        stackTrace: st,
        name: 'eatova_sync',
      );
      // `captureSyncFailure`, not `capture`: a cold start offline is the
      // designed cache-then-network flow, not an incident — and since the
      // expired-JWT retry the refresh itself can fail offline here too.
      unawaited(CrashReporter.captureSyncFailure(e, st, context: operation));
      return null;
    }
  }

  // --- Tab / date -----------------------------------------------------------

  void setTab(int index) => _mutate(() => selectedTab = index);

  void setFoodDate(DateTime date) {
    final day = DateUtils.dateOnly(date);
    _mutate(() => selectedFoodDate = day);
    // An old day or a day in a capped boot window may be incomplete.
    if (_needsFoodDayLoad(day)) {
      unawaited(_ensureArchiveDayLoaded(day));
    }
    // Archive day: pull the burned-kcal value from the health history if this
    // session has not fetched it yet.
    unawaited(_maybeBackfillDailyActivity(day));
  }

  // --- Day rollover (B4) ----------------------------------------------------

  /// Safety margin on the timer wait so the callback runs AFTER midnight, not
  /// in the last millisecond before it (drift/rounding would make it a no-op
  /// that immediately rearms on the same second).
  static const Duration _midnightSafetyMargin = Duration(seconds: 2);

  /// One-shot timer to the next local midnight — not `Timer.periodic`, whose
  /// 24 h grid drifts across every DST switch. The callback rearms it.
  Timer? _midnightTimer;

  /// Whether the midnight timer is armed. Tests only.
  @visibleForTesting
  bool get debugMidnightTimerIsActive => _midnightTimer?.isActive ?? false;

  /// B4: advances the store to today when midnight has passed since the last
  /// look at the clock. Returns `true` if a rollover was processed.
  ///
  /// Two callers: the midnight timer while the app is open, and
  /// `didChangeAppLifecycleState(resumed)` — a suspended app gets no tick.
  ///
  /// [selectedFoodDate] only follows if it sat exactly on [_lastKnownToday];
  /// a deliberately opened archive day stays put.
  ///
  /// [dailyConsumedKcal] and [macroProgress] are ALWAYS recomputed, even on an
  /// archive day: they always describe today, and the profile tiles and
  /// [coachContext] hang off them.
  ///
  /// [dailySteps] stays untouched: it belongs to the health path, whose
  /// snapshot returns `null` (not 0) while unverified, and the resume calls
  /// `refreshHealthSteps()` anyway.
  bool maybeRollOverToToday() {
    if (_disposed) return false;
    final today = DateUtils.dateOnly(clock.now());
    final previousToday = _lastKnownToday;
    if (_isSameFoodDate(previousToday, today)) return false;

    final folgteHeute = _isSameFoodDate(selectedFoodDate, previousToday);
    _lastKnownToday = today;
    _mutate(() {
      if (folgteHeute) selectedFoodDate = today;
      dailyConsumedKcal = consumedKcalForFoodDate(today);
      macroProgress = macroProgressForFoodDate(today);
    });
    _refreshEnergyCheckWindowForNewDay();
    // A suspend halts timers, so after a rollover the timer may point at a
    // long-past midnight. Rearm — but only if it was armed, so a resume in a
    // sync-less instance creates no timer out of nowhere.
    if (_midnightTimer != null) _scheduleMidnightRollover();
    return true;
  }

  void _scheduleMidnightRollover() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
    if (_disposed) return;
    _midnightTimer = Timer(
      durationUntilNextLocalMidnight(clock.now()) + _midnightSafetyMargin,
      () {
        // Clear before the rollover: [maybeRollOverToToday] only rearms an
        // armed timer, and the line below rearms unconditionally — also when
        // the timer fired a second early and there was no rollover.
        _midnightTimer = null;
        if (_disposed) return;
        maybeRollOverToToday();
        _scheduleMidnightRollover();
      },
    );
  }

  @override
  void dispose() {
    _disposeRecipeSaveHandles();
    _disposed = true;
    _healthGeneration++;
    if (!_healthSessionEnded) health.reset();
    _healthSessionEnded = true;
    _outboxRetryTimer?.cancel();
    _outboxRetryTimer = null;
    _midnightTimer?.cancel();
    _midnightTimer = null;
    _bootBudgetTimer?.cancel();
    _bootBudgetTimer = null;
    unawaited(_releaseOwnedCache());
    sync?.dispose();
    super.dispose();
  }
  @visibleForTesting
  Future<void> get storageReleased =>
      _cacheReleaseFuture ?? Future<void>.value();

  Future<void> _releaseOwnedCache() => _cacheReleaseFuture ??= (() async {
    if (!_ownsCache) return;
    try {
      final opened = await _cacheOpening;
      while (_cacheUsers.isNotEmpty) {
        await Future.wait(List<Future<void>>.of(_cacheUsers));
      }
      await _localMutationTail;
      await _trainingSessionTail;
      await _cacheSnapshotInFlight;
      await _outboxReplayFuture;
      await (_cache ?? opened)?.releaseStorage();
    } catch (error, stack) {
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'local-cache-release',
        ),
      );
    }
  })();
}

/// Versions and contents of the mirrored collections at the moment the boot
/// loads went out (F1-01). Contents are the immutable list instances of that
/// moment, so holding them costs nothing.
class _BootBaseline {
  const _BootBaseline({
    required this.profileVersion,
    required this.loggedMealsVersion,
    required this.favoritesVersion,
    required this.weightLogVersion,
    required this.lifetimeStatsVersion,
    required this.userRecipesVersion,
    required this.trainingPlansVersion,
    required this.trainingHistoryVersion,
    required this.loggedMeals,
    required this.favorites,
    required this.weightLog,
    required this.userRecipes,
    required this.trainingPlans,
    required this.trainingHistory,
  });

  factory _BootBaseline.of(_HomeStoreBase store) => _BootBaseline(
    profileVersion: store._profileVersion,
    loggedMealsVersion: store._loggedMealsVersion,
    favoritesVersion: store._favoritesVersion,
    weightLogVersion: store._weightLogVersion,
    lifetimeStatsVersion: store._lifetimeStatsVersion,
    userRecipesVersion: store._userRecipesVersion,
    trainingPlansVersion: store._trainingPlansVersion,
    trainingHistoryVersion: store._trainingHistoryVersion,
    loggedMeals: store.loggedMeals,
    favorites: store.favorites,
    weightLog: store.weightLog,
    userRecipes: store._userRecipes,
    trainingPlans: store.trainingPlans,
    trainingHistory: store._trainingHistoryState,
  );

  final int profileVersion;
  final int loggedMealsVersion;
  final int favoritesVersion;
  final int weightLogVersion;
  final int lifetimeStatsVersion;
  final int userRecipesVersion;
  final int trainingPlansVersion;
  final int trainingHistoryVersion;
  final List<LoggedMeal> loggedMeals;
  final List<FavoriteMeal> favorites;
  final WeightLog weightLog;
  final List<FitnessRecipe> userRecipes;
  final List<TrainingPlan> trainingPlans;
  final List<TrainingHistoryEntry> trainingHistory;
}
