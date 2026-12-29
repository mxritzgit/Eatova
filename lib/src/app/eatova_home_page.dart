import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../auth/auth_repository.dart';
import '../models/coach_day_brief.dart';
import '../models/logged_meal.dart';
import '../models/fitness_recipe.dart';
import '../models/macro_progress.dart';
import '../models/plan_status.dart' show PlanFeature, PlanStatus;
import '../models/recipe_pick.dart';
import '../models/training_history.dart';
import '../models/training_log.dart';
import '../models/training_plan.dart';
import '../models/training_session.dart';
import '../models/user_profile.dart'
    show UserProfileWeightPlan, WeightGoal;
import '../services/app_entry.dart';
import '../services/app_shortcuts.dart';
import '../services/crash_reporter.dart';
import '../services/data_export.dart';
import '../services/day_math.dart';
import '../services/background_sync_scheduler.dart';
import '../services/billing/purchase_flow.dart';
import '../services/eatova_sync.dart';
import '../services/fallback_product_service.dart'
    show defaultProductLookupService;
import '../services/favorites_view.dart' show favoriteUseCounts;
import '../services/health_service.dart';
import '../services/local_cache.dart';
import '../services/local_hour_ticker.dart';
import '../services/meal_analyzer.dart';
import '../services/meal_camera_launcher.dart';
import '../services/meal_photo_input.dart';
import '../services/notification_service.dart';
import '../services/open_food_facts_product_service.dart';
import '../services/recipe_image_store.dart';
import '../services/recipe_import_inbox.dart';
import '../services/recipe_import_service.dart';
import '../services/rest_alerts.dart';
import '../services/meal_scan_identity.dart';
import '../services/sync_error_messages.dart';
import '../services/sync_connectivity.dart';
import '../services/trend_report.dart';
import '../services/trend_service.dart';
import '../services/uuid.dart';
import '../screens/coach/coach_chat_screen.dart';
import '../screens/coach/coach_meal_describe.dart';
import '../screens/meal_analysis_screen.dart';
import '../screens/onboarding_screen.dart';
import '../screens/premium/paywall_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/recipes/meal_plan_screen.dart';
import '../screens/recipes/recipes_screen.dart';
import '../screens/recipes/recipe_import_sheet.dart';
import '../screens/settings/goals_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/today/today_legacy_notice.dart';
import '../screens/today/today_screen.dart';
import '../screens/today/today_trends.dart' show TodayTrendsPreview;
import '../screens/trends_screen.dart';
import '../screens/today/today_texts.dart' show greetingForHour;
import '../screens/training/training_screen.dart';
import '../screens/training/training_history_screen.dart';
import '../screens/training/training_log_editor.dart';
import '../services/rest_alert_guard.dart';
import '../screens/training/training_player_screen.dart';
import '../screens/training/training_plan_editor.dart';
import '../l10n/l10n.dart';
import '../theme/app_tokens.dart';
import '../widgets/auth/welcome_screen.dart';
import '../widgets/common/app_snack.dart';
import '../widgets/common/store_selector.dart';
import '../widgets/design/design.dart';
import '../widgets/kcal/add_meal_sheet.dart' show FoodStoreScope;
import '../widgets/kcal/edit_meal_sheet.dart';
import '../widgets/profile/profile_widgets.dart'
    show WeighInActions, showWeightEntrySheet;
import '../widgets/profile/subscription_card.dart' show restorePurchasesFor;
import '../widgets/recipes/recipe_pick_actions.dart';
import '../widgets/shared/reminder_time_picker.dart';
import '../widgets/shared/settings_sheet.dart';
import 'ai_trust.dart';
import 'auth_gate.dart';
import 'home_store.dart';
import 'home_tab_switcher.dart';
import 'subscription.dart';

class EatovaHomePage extends StatefulWidget {
  EatovaHomePage({
    super.key,
    this.mealAnalyzer,
    this.productService,
    this.photoInput,
    this.mealCameraLauncher,
    this.healthService,
    this.notificationService = const NoopNotificationService(),
    this.appShortcuts = const NoopAppShortcuts(),
    this.initialUserName = 'Moritz',
    this.userEmail,
    this.authRepository,
    this.onSignOut,
    this.sync,
    this.showWelcome = false,
    this.debugCache,
    this.syncConnectivity,
    this.backgroundSyncScheduler,
    this.recipeImportInbox,
    this.recipeImportService,
    this.trendTotalsLoader,
    this.purchaseFlow,
  });

  final MealAnalyzer? mealAnalyzer;
  final ProductLookupService? productService;
  final MealPhotoInput? photoInput;
  final MealCameraLauncher? mealCameraLauncher;
  final HealthService? healthService;

  /// On-device notifications (PROD-1). Defaults to
  /// [NoopNotificationService] so widget tests never touch a platform channel.
  final NotificationService notificationService;

  /// App-icon shortcuts: shown once this account is onboarded, their picks
  /// routed like a tapped reminder. [NoopAppShortcuts] in tests.
  final AppShortcuts appShortcuts;

  final String initialUserName;

  /// Session mail address for settings. Null without auth; the row hides.
  final String? userEmail;

  /// Backs password/mail changes in settings. Null without auth, so those
  /// rows are omitted.
  final AuthRepository? authRepository;
  final Future<void> Function()? onSignOut;
  final EatovaSync? sync;
  final SyncConnectivity? syncConnectivity;
  final BackgroundSyncScheduler? backgroundSyncScheduler;
  final RecipeImportInbox? recipeImportInbox;
  final RecipeImportService? recipeImportService;

  /// Test seam (DATA-3): inject the durable cache so clobber-guard and
  /// hydration are testable without a Supabase session. Null in production.
  @visibleForTesting
  final LocalCache? debugCache;

  /// The trends page's server window; null reads the signed-in user's.
  final TrendTotalsLoader? trendTotalsLoader;

  /// The app's purchase pipeline; null means no purchases.
  final PurchaseFlow? purchaseFlow;

  /// True only on a fresh login/register; false on session restore.
  final bool showWelcome;

  @override
  State<EatovaHomePage> createState() => _EatovaHomePageState();
}

/// Test seam: exposes the shell's private [HomeStore].
///
/// The resume handovers mutate only store state the shell does not render.
@visibleForTesting
abstract interface class HomePageDebugAccess {
  HomeStore get debugStore;
}

/// ARCH-4: thin, context-carrying shell around [HomeStore] — navigation,
/// sheets, snackbars, lifecycle. All state lives in the store.
class _EatovaHomePageState extends State<EatovaHomePage>
    with WidgetsBindingObserver
    implements HomePageDebugAccess {
  @override
  HomeStore get debugStore => _store;

  late final HomeStore _store;

  /// The account's AI consent and Coach reports (2026-10-19), bound into the
  /// app-level [AiTrustScope] while this shell lives. Without sync (preview,
  /// tests) nothing can be logged, so nothing is asked.
  late final AiTrustController _aiTrust;
  AiTrustBinding? _aiTrustBinding;

  /// The account's plan and purchases (2026-10-25), bound into the app-level
  /// [SubscriptionScope] and the purchase pipeline while this shell lives.
  /// Without sync (preview, tests) there is no server, so nothing is sold.
  late final SubscriptionController _subscription;
  SubscriptionBinding? _subscriptionBinding;

  /// A tier change resets the Coach's remembered limit and quota slot, also
  /// while the Coach tab was never built (docs/PREMIUM.md 4.5).
  StreamSubscription<PlanStatus>? _coachTierChanges;
  late final PurchaseFlow _purchaseFlow;
  ReconnectSyncCoordinator? _reconnectSync;
  bool _backgroundSyncRequested = false;

  // ARCH-1/PERF-2: drives the AnimatedBuilder bridge in [_openProfile]; a
  // store notify never reaches that pushed route's navigator subtree.
  final ValueNotifier<int> _profileRefresh = ValueNotifier<int>(0);

  /// Requests the food tab's add sheet for exactly one slot.
  ///
  /// A notifier, not a parameter: the shell caches tab widgets by identity
  /// (`_tabViews`), so a changed parameter would never reach a built tab.
  final ValueNotifier<MealSlot?> _addSlotRequest = ValueNotifier<MealSlot?>(
    null,
  );
  final ValueNotifier<int> _planDraftRequest = ValueNotifier<int>(0);
  final ValueNotifier<int> _logDraftRequest = ValueNotifier<int>(0);

  /// A prepared Coach question from Today or Trends ([_askCoach]).
  final ValueNotifier<int> _questionDraftRequest = ValueNotifier<int>(0);
  String _coachQuestion = '';

  /// Requests a capture in the food tab (app-icon shortcuts); a notifier for
  /// the reason [_addSlotRequest] is one.
  final ValueNotifier<FoodCapture?> _captureRequest =
      ValueNotifier<FoodCapture?>(null);
  StreamSubscription<String>? _notificationTaps;
  StreamSubscription<AppEntry>? _shortcutPicks;

  /// A tapped rest alert waits here until the tabs show (see
  /// [_resumeAfterRestAlert]).
  bool _restAlertTapPending = false;

  /// A tapped reminder or picked shortcut waits here until the tabs show
  /// (see [_resumePendingEntry]).
  AppEntry? _pendingEntry;

  /// The app language as of the last dependency change, and the one the
  /// app-icon shortcuts were last put up in.
  AppLocalizations? _shortcutsL10n;
  String? _shortcutsLocale;

  /// Hour boundaries for time-of-day content (the coach's greeting, the next
  /// meal slot behind every tab's pick and accent), which change without any
  /// store change.
  final LocalHourTicker _localHours = LocalHourTicker();
  TrainingPlan? _selectedPlanForCoach;
  bool _trainingRouteOpen = false;
  bool _trainingAdoptionReviewOpen = false;
  bool _trainingHistoryRouteOpen = false;
  bool _trainingLogOpen = false;
  bool _profileRouteOpen = false;
  bool _goalsRouteOpen = false;
  bool _settingsRouteOpen = false;
  bool _premiumRouteOpen = false;
  late bool _welcomeFinished;
  bool _recipeImportOpen = false;
  bool _recipeImportScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store = HomeStore(
      sync: widget.sync,
      health: widget.healthService ?? const NoopHealthService(),
      notificationService: widget.notificationService,
      initialUserName: widget.initialUserName,
      debugCache: widget.debugCache,
      emitSnack: _emitSnack,
    );
    _store.addListener(_onStoreChanged);
    final sync = widget.sync;
    _aiTrust = sync == null
        ? AiTrustController.preview()
        : AiTrustController(
            cache: _store,
            consentLog: sync.aiTrust,
            reportLog: sync.aiTrust,
          );
    _purchaseFlow = widget.purchaseFlow ?? const NoPurchaseFlow();
    _subscription = sync == null
        ? SubscriptionController.preview()
        : SubscriptionController(
            userId: sync.userId,
            cache: _store,
            log: sync.subscription,
            flow: _purchaseFlow,
          );
    _coachTierChanges = _subscription.tierChanges.listen(
      (plan) => _store.sync?.coachChat.adoptPlanLimit(
        plan.limitFor(PlanFeature.coach),
        used: plan.usedToday(PlanFeature.coach),
      ),
    );
    widget.recipeImportInbox?.addListener(_scheduleRecipeImport);
    // No sync (preview/test) means no boot/welcome phase.
    _welcomeFinished = widget.sync == null;
    if (widget.healthService != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.healthService is HealthConnectAccess) {
          // Production restores only after its account cache has been read.
          if (widget.sync == null) unawaited(_store.restoreHealthConnection());
        } else {
          // HealthKit asks once the onboarding is known complete, never
          // over it (review 2026-10-19); [_onStoreChanged] retries.
          _healthAutoConnectPending = true;
          _maybeAutoConnectHealth();
        }
      });
    }
    _store.start();
    // After the start: a purchase verified at once is cached in the opening
    // account cache.
    if (sync != null) _purchaseFlow.bindAccount(_subscription);
    if (widget.notificationService case final NotificationTapSource source) {
      _notificationTaps = source.taps.listen(_onNotificationTap);
      // The alert that launched the app; read once the first frame is up.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(
          source.launchPayload().then((payload) {
            if (payload != null) _onNotificationTap(payload);
          }),
        );
      });
    }
    // App-icon shortcuts take the reminders' way in, the launching one too.
    _shortcutPicks = widget.appShortcuts.picks.listen(_openEntry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pendingPick = widget.appShortcuts.takePendingPick();
      if (pendingPick != null) _openEntry(pendingPick);
    });
    final connectivity = widget.syncConnectivity;
    if (widget.sync != null && connectivity != null) {
      _reconnectSync = ReconnectSyncCoordinator(
        connectivity: connectivity,
        synchronize: () {
          _retryPendingConsent();
          return _store.syncPendingWrites();
        },
      )..start();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The store holds no BuildContext (ARCH-4). Re-pushed on every call, so
    // store-built snack texts follow the active locale.
    _store.setLocalizations(context.l10n);
    // Bound before the first frame, so no AI entry point can act unbound.
    final binding = AiTrustScope.maybeOf(context);
    if (!identical(binding, _aiTrustBinding)) {
      _aiTrustBinding?.unbind(_aiTrust);
      _aiTrustBinding = binding;
      if (binding != null) {
        binding.bind(_aiTrust);
        unawaited(_aiTrust.load());
      }
    }
    final subscriptions = SubscriptionScope.maybeOf(context);
    if (!identical(subscriptions, _subscriptionBinding)) {
      _subscriptionBinding?.unbind(_subscription);
      _subscriptionBinding?.unregisterOpener(_openPremium);
      _subscriptionBinding = subscriptions;
      if (subscriptions != null) {
        subscriptions.bind(_subscription);
        subscriptions.registerOpener(_openPremium);
        unawaited(_subscription.load());
      }
    }
    _scheduleRecipeImport();
    _shortcutsL10n = context.l10n;
    _syncAppShortcuts();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_notificationTaps?.cancel());
    unawaited(_shortcutPicks?.cancel());
    _reconnectSync?.dispose();
    _store.removeListener(_onStoreChanged);
    widget.recipeImportInbox?.removeListener(_scheduleRecipeImport);
    _profileRefresh.dispose();
    _addSlotRequest.dispose();
    _planDraftRequest.dispose();
    _logDraftRequest.dispose();
    _questionDraftRequest.dispose();
    _captureRequest.dispose();
    _localHours.dispose();
    _aiTrustBinding?.unbind(_aiTrust);
    _aiTrust.dispose();
    _subscriptionBinding?.unbind(_subscription);
    _subscriptionBinding?.unregisterOpener(_openPremium);
    if (widget.sync != null) _purchaseFlow.unbindAccount(_subscription);
    unawaited(_coachTierChanges?.cancel());
    _subscription.dispose();
    _store.dispose();
    super.dispose();
  }

  /// The store emitted a mutation notify.
  ///
  /// Only what no widget observes hangs here: the profile bridge into a
  /// pushed route and the calendar-day guard for steps (B3b).
  void _onStoreChanged() {
    _scheduleRecipeImport();
    _resumeAfterRestAlert();
    _resumePendingEntry();
    _syncAppShortcuts();
    _maybeAutoConnectHealth();
    if (_profileRouteOpen && mounted) _profileRefresh.value++;
    // B3b: the midnight rollover keeps `dailySteps`, so pull one refresh per
    // calendar day or yesterday's steps feed `burnedKcal` all day.
    if (!DateUtils.isSameDay(_healthDay, clock.now())) _refreshHealthSteps();
    if (_healthRefreshPending && !_store.healthSyncing) {
      _healthRefreshPending = false;
      _refreshHealthSteps(replay: true);
    }
    if (_store.pendingOutbox.isEmpty) {
      _backgroundSyncRequested = false;
    } else if (!_backgroundSyncRequested) {
      _backgroundSyncRequested = true;
      unawaited(widget.backgroundSyncScheduler?.request());
    }
  }

  /// HealthKit's first connect of this session still waits for
  /// `HomeStore.healthAutoConnectAllowed`.
  bool _healthAutoConnectPending = false;

  void _maybeAutoConnectHealth() {
    if (!_healthAutoConnectPending || !_store.healthAutoConnectAllowed) return;
    _healthAutoConnectPending = false;
    unawaited(_store.connectHealth());
  }

  /// Calendar day of the last health refresh (guard for [_onStoreChanged]).
  DateTime _healthDay = DateUtils.dateOnly(clock.now());
  bool _healthRefreshPending = false;
  bool _healthReplayInFlight = false;

  /// May a refresh run without pointlessly toggling `healthSyncing`?
  ///
  /// `refreshHealthSteps()` does not check "connected"; the guard sits here.
  /// `unverified`/`denied` are in (B3): `readSnapshot()` re-verifies silently,
  /// so a late grant heals here. An unknown iOS startup retries authorization;
  /// Android still requires this account's explicit Health Connect opt-in.
  bool get _healthMayRefresh => switch (_store.healthAuthState) {
    HealthAuthState.granted ||
    HealthAuthState.unverified ||
    HealthAuthState.denied ||
    HealthAuthState.noData ||
    HealthAuthState.updateRequired ||
    HealthAuthState.error => true,
    // Not over the onboarding or past Today's unanswered Health intro.
    HealthAuthState.unknown =>
      widget.healthService != null &&
          widget.healthService is! HealthConnectAccess &&
          _store.healthAutoConnectAllowed,
    HealthAuthState.unsupported || HealthAuthState.unavailable => false,
  };

  void _refreshHealthSteps({bool replay = false}) {
    _healthDay = DateUtils.dateOnly(clock.now());
    if (!_healthMayRefresh) return;
    if (_store.healthSyncing) {
      // Coalesce a resume that arrives during startup or a native query.
      // A replay cannot enqueue itself through permission-sheet lifecycle events.
      if (!_healthReplayInFlight) _healthRefreshPending = true;
      return;
    }
    unawaited(_runHealthRefresh(replay: replay));
  }

  Future<void> _runHealthRefresh({required bool replay}) async {
    if (replay) _healthReplayInFlight = true;
    try {
      if (_store.healthAuthState == HealthAuthState.unknown) {
        await _store.connectHealth();
      } else {
        await _store.refreshHealthSteps();
      }
    } finally {
      if (replay) _healthReplayInFlight = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // Push pending sync writes before the OS may kill the app.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _reconnectSync?.pause();
      _store.flushPendingWrites();
      // Scheduling is cheap and independent of a currently hanging request.
      // The worker reads committed intents and the current session itself.
      if (widget.sync != null) unawaited(widget.backgroundSyncScheduler?.request());
    }
    if (state != AppLifecycleState.resumed) return;

    // Set the day guard first, or the rollover notify below fires a second,
    // identical refresh.
    _healthDay = DateUtils.dateOnly(clock.now());

    // B4: a suspended app gets no timer tick. Advance the day BEFORE the
    // flush, so a flush-triggered refresh carries the new day.
    _store.maybeRollOverToToday();
    // Same for the hour: its pending tick may be hours late.
    _localHours.resync();

    // Replay stranded outbox ops / stats deltas (DATA-7).
    _store.flushPendingWrites();
    _reconnectSync?.resume();

    // A withdrawal made offline is separate from the store's outbox.
    _retryPendingConsent();

    // A renewal, an expiry or a purchase on another device (throttled).
    if (_subscriptionBinding != null) unawaited(_subscription.refresh());

    // D11: re-read the OS permission silently; lifts `ReminderState.blocked`.
    unawaited(_store.refreshNotificationPermission());

    // Otherwise steps stay at the cold-start value all day.
    _refreshHealthSteps();
  }

  void _retryPendingConsent() {
    if (mounted &&
        identical(_aiTrustBinding?.controller, _aiTrust) &&
        _isStoreSessionCurrent(_store)) {
      unawaited(_aiTrust.retryPendingRevocations());
    }
  }

  /// Turns the store's context-free snack request into [showAppSnack].
  void _emitSnack(
    String message, {
    IconData icon = AppIcons.info,
    SnackTone tone = SnackTone.positive,
    Duration? duration,
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    if (duration != null) {
      showAppSnack(
        context,
        message,
        icon: icon,
        tone: tone,
        duration: duration,
        action: action,
      );
    } else {
      showAppSnack(context, message, icon: icon, tone: tone, action: action);
    }
  }

  // --- context-carrying flows (sheets / navigation) ------------------------

  /// "Profil & Ziele" — body data, activity, goal, macros, reminders.
  ///
  /// A pushed route, separate from settings. Returns [SettingsResult].
  Future<void> _openGoals() async {
    // One form: a hidden second copy keeps the profile of its opening and
    // could save it over a newer edit.
    if (_goalsRouteOpen) return;
    _goalsRouteOpen = true;
    try {
      await _pushGoals();
    } finally {
      _goalsRouteOpen = false;
    }
  }

  Future<void> _pushGoals() async {
    final ownerStore = _store;
    await Navigator.of(context).push<SettingsResult>(
      MaterialPageRoute<SettingsResult>(
        builder: (_) => StoreSelector(
          store: _store,
          selector: () => (_store.reminderState, _store.reminderTime),
          builder: (_) => GoalsScreen(
            profile: _store.profile,
            weightTrendKg: _store.weightLog.planWeightKg(clock.now()),
            latestWeighInKg: _store.weightLog.latest?.weightKg,
            notificationsEnabled: _store.notificationsEnabled,
            // Resume may change permission while this route remains open.
            reminderState: _store.reminderState,
            reminderTime: _store.reminderTime,
            // The way out of a blocked permission (review 2026-10-22).
            onOpenSystemSettings: openNotificationSettings,
            onSave: (result) async {
              if (!_isStoreSessionCurrent(ownerStore)) {
                throw StateError('Profile owner changed');
              }
              await ownerStore.applySettings(
                newProfile: result.profile,
                notificationsEnabled: result.notificationsEnabled,
              );
            },
          ),
        ),
      ),
    );
  }

  /// Settings — account, display, data, danger zone. Body data and goals live
  /// in [_openGoals]; mixing them is what bloated the old sheet.
  Future<void> _openSettings() async {
    if (_settingsRouteOpen) return;
    _settingsRouteOpen = true;
    try {
      await _pushSettings();
    } finally {
      _settingsRouteOpen = false;
    }
  }

  Future<void> _pushSettings() async {
    final ownerStore = _store;
    final subscription = _subscription;
    // Plus the plan: the "Abo" row and the deletion warning follow it.
    final changes = Listenable.merge(<Listenable>[ownerStore, subscription]);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => StoreSelector(
          store: changes,
          selector: () => (ownerStore.pendingOutbox.length, ownerStore.syncBlockedReason, ownerStore.syncStatusReadable, ownerStore.reminderState, ownerStore.reminderTime, ownerStore.weighInReminderState, subscription.plan),
          builder: (_) => SettingsScreen(
          pendingSyncCount: ownerStore.pendingOutbox.length,
          syncStatusReadable: ownerStore.syncStatusReadable,
          syncBlockedReason: ownerStore.syncBlockedReason,
          onSyncNow: widget.sync == null ? null : () async {
            if (!_isStoreSessionCurrent(ownerStore)) throw StateError('Settings owner changed');
            await ownerStore.syncPendingWrites(retryBlocked: true);
          },
          // C4: the reminder where settings are looked for; same store
          // state and opt-in as the switch in "Profil & Ziele".
          reminderState: ownerStore.reminderState,
          reminderTime: ownerStore.reminderTime,
          onReminderEnabledChanged: (enabled) {
            if (_isStoreSessionCurrent(ownerStore)) {
              unawaited(ownerStore.setNotificationsEnabled(enabled));
            }
          },
          onReminderTimeChanged: (time) {
            if (_isStoreSessionCurrent(ownerStore)) {
              unawaited(ownerStore.setReminderTime(time));
            }
          },
          weighInReminderState: ownerStore.weighInReminderState,
          onWeighInReminderChanged: (enabled) {
            if (_isStoreSessionCurrent(ownerStore)) {
              unawaited(ownerStore.setWeighInReminderEnabled(enabled));
            }
          },
          onOpenNotificationSettings: openNotificationSettings,
          subscriptionPlan: subscription.plan,
          onOpenPremium: () => unawaited(
            openPremium(routeContext, source: PremiumSource.settings),
          ),
          onManageSubscription: () =>
              unawaited(subscription.openManageSubscriptions()),
          // No "linked account" row: the app does not know which provider
          // carried the sign-in, and a guessed row is worse than none.
          email: widget.userEmail,
          authRepository: widget.authRepository,
          onOpenGoals: _openGoals,
          onSignOut: widget.onSignOut != null ? _signOut : null,
          localRecipePhotoCount: () => ownerStore.visibleUserRecipes
              .where((r) => RecipeImageStore.isLocalReference(r.imageAsset))
              .length,
          onDeleteAccount: widget.sync != null
              ? (deleteRemote, isCurrentSession) =>
                  _deleteAccount(ownerStore, deleteRemote, isCurrentSession)
              : null,
          onExportData: widget.sync != null
              ? () => DataExportService(
                  widget.sync!.client,
                  widget.sync!.userId,
                ).buildExportJson()
              : null,
        ),
        ),
      ),
    );
  }

  /// GDPR Art. 17: the store deletes account and data; sign out on success.
  Future<void> _deleteAccount(
    HomeStore ownerStore,
    Future<void> Function() deleteRemote,
    bool Function() isCurrentSession,
  ) async {
    if (!_isStoreSessionCurrent(ownerStore) || !isCurrentSession()) {
      throw const AuthUnavailableException();
    }
    if (!await ownerStore.deleteAccount(
      deleteRemote: () async {
        await deleteRemote();
        // Deleted server-side: a session end from here on (a refresh failing
        // during local cleanup) belongs to the deletion, not to an expiry.
        IntentionalSignOut.mark(reason: SignOutIntent.accountDeleted);
      },
      isCurrentSession: isCurrentSession,
    )) {
      throw StateError('Account deletion failed');
    }
    // Deletion closes the cache, so the store can no longer accept writes.
    // Check the original shell and auth session before signing it out.
    if (!_ownsStore(ownerStore) || !isCurrentSession()) return;
    // The account is gone: revoke the device's Google grant too. Best
    // effort and never awaited; it is queued before the sign-out below.
    if (widget.authRepository case final ProviderGrantRevocation grants) {
      unawaited(grants.revokeProviderGrants());
    }
    // Local cleanup may outlast the intent's window.
    IntentionalSignOut.mark(reason: SignOutIntent.accountDeleted);
    await widget.onSignOut?.call();
  }

  /// Prepare durable logout before clearing local data; cleanup still needs
  /// the signed-in user. The intent distinguishes logout from session loss.
  Future<void> _signOut() async {
    // Captured first: AuthGate may already have switched when a failure lands.
    final auth = widget.authRepository;
    final signedIn = auth?.currentUser;
    IntentionalSignOut.mark();
    try {
      if (auth case final CoordinatedSignOut repository) {
        await repository.signOutWithCleanup(_store.signOutCleanup);
      } else {
        await _store.signOutCleanup();
        await widget.onSignOut?.call();
      }
    } catch (error, stack) {
      final now = auth?.currentUser;
      if (signedIn != null &&
          (now == null ||
              now.id != signedIn.id ||
              now.sessionId != signedIn.sessionId)) {
        // AUTH-3: the session already ended locally; only the server
        // revocation failed (offline). Keep the intent for AuthGate.
        unawaited(CrashReporter.captureSyncFailure(error, stack,
            context: 'sign-out-server-revoke'));
        return;
      }
      // Sign-out failed, so no intent may explain a later auth event.
      IntentionalSignOut.clear();
      if (!mounted) return;
      _emitSnack(context.l10n.settingsSignOutFailed, tone: SnackTone.error);
    }
  }

  Future<void> _openProfile() async {
    // One route: a second tap during the push transition stacked a copy, and
    // closing either one switched the bridge below off for the other.
    if (_profileRouteOpen) return;
    // ARCH-1/PERF-2: while open, the store listener bumps _profileRefresh so
    // mid-route state changes reach the ProfileScreen.
    _profileRouteOpen = true;
    final ownerStore = _store;
    final subscription = _subscription;
    // The plan notifies on its own, outside the store bridge.
    final refresh = Listenable.merge(<Listenable>[
      _profileRefresh,
      subscription,
    ]);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (routeContext) => AnimatedBuilder(
            animation: refresh,
            builder: (_, __) => ProfileScreen(
              name: _store.userName,
              profile: _store.profile,
              weightLog: _store.weightLog,
              stats: _store.lifetimeStats,
              dailyConsumedKcal: _store.dailyConsumedKcal,
              dailySteps: _store.stepsForFoodDate(clock.now()),
              healthAuthState: _store.healthAuthState,
              healthLastFetch: _store.healthLastFetch,
              healthConnect: _store.health is HealthConnectAccess,
              healthSyncing: _store.healthSyncing,
              onHealthSettings: _store.openHealthSettings,
              onLogWeight: _store.logWeight,
              weighIns: _weighInActions(ownerStore),
              onEditProfile: _openGoals,
              onOpenSettings: _openSettings,
              onConnectHealth: _store.connectHealth,
              onRefreshHealth: _store.refreshHealthSteps,
              healthWeightImport: _store.healthWeightImportEnabled,
              onHealthWeightImportChanged: (enabled) => unawaited(
                enabled
                    ? _store.enableHealthWeightImport()
                    : _store.disableHealthWeightImport(),
              ),
              onSaveFoodPreferences: (preferences) {
                if (!_isStoreSessionCurrent(ownerStore)) {
                  throw StateError('Profile owner changed');
                }
                return ownerStore.updateFoodPreferences(preferences);
              },
              subscriptionPlan: subscription.plan,
              onOpenPremium: () => unawaited(
                openPremium(routeContext, source: PremiumSource.profile),
              ),
              onManageSubscription: () =>
                  unawaited(subscription.openManageSubscriptions()),
              onRestorePurchases: () => restorePurchasesFor(subscription),
              // Sign-out, deletion, export and "about" hang off
              // [_openSettings]; the profile block duplicated them.
            ),
          ),
        ),
      );
    } finally {
      // Route popped: the listener stops bumping _profileRefresh again.
      _profileRouteOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    _scheduleRecipeImport();
    if (!_welcomeFinished) {
      return WelcomeScreen(
        firstName: _store.userName,
        profileReady: _store.profileReady,
        celebrateLogin: widget.showWelcome,
        onComplete: () {
          if (!mounted) return;
          setState(() => _welcomeFinished = true);
          _resumeAfterRestAlert();
          _resumePendingEntry();
        },
      );
    }

    // PERF-2: only (tab, boot state, onboarding gate) rebuild the shell; data
    // slices rebuild their own tab contents.
    return StoreSelector(
      store: _store,
      selector: () => (
        _store.selectedTab,
        _store.bootUnanswered,
        _store.bootLoadInFlight,
        _store.legacyStorageConflict,
        _store.needsOnboarding,
        _store.paywallPending,
      ),
      builder: (context) {
        // F1-06: the gate fell (budget or fast failure) without a cached
        // profile and without a server answer. `needsOnboarding` would be
        // true from ctor defaults here — a returning user must see "slow
        // connection", not onboarding.
        if (_store.bootUnanswered || _store.legacyStorageConflict) {
          return _BootUnansweredScreen(
            loading: _store.bootLoadInFlight,
            onRetry: _store.retryBoot,
            storageConflict: _store.legacyStorageConflict,
          );
        }

        // Mandatory onboarding for real users; skipped in test/preview.
        //
        // D7: must stay ABOVE the shell's PopScope — OnboardingScreen has its
        // own, and a pop invokes ALL of them (step back AND switch tab).
        if (_store.needsOnboarding) {
          return OnboardingScreen(
            firstName: _store.userName,
            initialProfile: _store.profile,
            onComplete: _store.completeOnboarding,
            // AUTH-3: the same coordinated sign-out as in the settings.
            onSignOut: widget.onSignOut != null ? _signOut : null,
          );
        }

        // The Premium screen as the onboarding's last step, once
        // (docs/PREMIUM.md 4.3). Above the shell's PopScope for the D7
        // reason: its own turns system Back into "Weiter mit Free".
        if (_store.paywallPending) {
          return PaywallScreen(
            mode: PaywallMode.onboarding,
            controller: _subscription,
            onAnswered: _store.answerPaywall,
          );
        }

        final tab = _store.selectedTab;
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

        // D7: back used to close the app from any tab. The shell now switches
        // to tab 0 first and only there releases the pop.
        return PopScope<Object?>(
          canPop: tab == 0 && !keyboardOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            FocusManager.instance.primaryFocus?.unfocus();
            if (keyboardOpen) return;
            _store.setTab(0);
          },
          child: Scaffold(
            backgroundColor: context.t.bg,
            // AddMealSheet does its own keyboard inset; a resizing scaffold
            // would shift the background behind the translucent barrier.
            resizeToAvoidBottomInset: tab != _tabFood,
            // The nav bar floats: the body runs under it and receives the
            // bar's band as MediaQuery.padding.bottom, which the SafeArea
            // below passes on (bottom: false) so each tab scrolls under the
            // glass and pins its docks above it. The status bar passes on the
            // same way (top: false): tabs scroll under it and start their
            // header at TabChrome.topInset.
            extendBody: true,
            bottomNavigationBar: AppNavBar(
              index: tab,
              onChanged: (index) {
                FocusManager.instance.primaryFocus?.unfocus();
                _store.setTab(index);
              },
              items: _navItems(context),
              docked: tab == _tabFood || tab == _tabCoach,
            ),
            // Tabs scroll internally, so no outer SingleChildScrollView.
            // Large windows get a bounded column; phones are unaffected.
            body: SafeArea(
              top: false,
              bottom: false,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: ReadableWidth(child: _buildTabStack(tab)),
                  ),
                  const Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    child: StatusBarScrim(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // --- Tabs (D6) ------------------------------------------------------------

  /// Tab order: 0 = today (day overview, landing), 1 = food (diary),
  /// 2 = recipes, 3 = training, 4 = coach.
  static const int _tabHeute = 0;
  static const int _tabFood = 1;
  static const int _tabRezepte = 2;
  static const int _tabTraining = 3;
  static const int _tabCoach = 4;
  static const int _tabCount = 5;

  /// keyIds carry the test keys and stay German; labels come from the ARB.
  List<AppNavItem> _navItems(BuildContext context) {
    final l10n = context.l10n;
    return <AppNavItem>[
      AppNavItem(icon: AppSymbol.today, label: l10n.navToday, keyId: 'Heute'),
      AppNavItem(icon: AppSymbol.food, label: l10n.navFood, keyId: 'Food'),
      AppNavItem(
        icon: AppSymbol.recipes,
        label: l10n.navRecipes,
        keyId: 'Rezepte',
      ),
      AppNavItem(
        icon: AppSymbol.training,
        label: l10n.navTraining,
        keyId: 'Training',
      ),
      AppNavItem(icon: AppSymbol.coach, label: l10n.navCoach, keyId: 'Coach'),
    ];
  }

  /// Tabs that have been visible at least once (D6, lazy building).
  final Set<int> _mountedTabs = <int>{};

  /// Cached widget INSTANCES of the mounted tabs.
  ///
  /// Identical instances let `Element.updateChild` skip the subtree; without
  /// the cache every switch would rebuild ALL mounted tabs (G11).
  final List<Widget?> _tabViews = List<Widget?>.filled(_tabCount, null);

  @override
  void didUpdateWidget(EatovaHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // New widget config: drop the cached instances. The element tree survives
    // (same types and keys), so tab state is not lost.
    _tabViews.fillRange(0, _tabCount, null);
  }

  /// D6: an IndexedStack instead of `switch`, so a visited tab stays mounted.
  /// [HomeTabSwitcher] keeps that contract and fades through on a switch.
  ///
  /// **Lazy:** built on first display — an eager stack would fire the coach's
  /// three cold-start network calls. **[TickerMode]:** hidden children keep
  /// animating, so their tickers are muted (battery, `pumpAndSettle`).
  Widget _buildTabStack(int tab) {
    _mountedTabs.add(tab);
    return HomeTabSwitcher(
      key: const ValueKey('home-tab-stack'),
      index: tab,
      children: <Widget>[
        for (var i = 0; i < _tabCount; i++)
          if (_mountedTabs.contains(i))
            ExcludeFocus(
              excluding: i != tab,
              child: TickerMode(enabled: i == tab, child: _tabAt(i)),
            )
          else
            const SizedBox.shrink(),
      ],
    );
  }

  Widget _tabAt(int index) => _tabViews[index] ??= KeyedSubtree(
    key: ValueKey('tab-fixed-$index'),
    // No per-tab entrance wrapper: HomeTabSwitcher's fade-through is the
    // tab's arrival on every switch, first visit included. (G10: a key over
    // the whole body forced the unmount D6 fixes and re-rasterised the kcal
    // card; the old LivelyEntrance also left an opacity layer over it.)
    child: Padding(
      // Food, Recipes, Training and Coach own their gutters; Today keeps the
      // shell's side gutters even while mounted in the hidden stack. No top
      // or bottom inset: every tab runs to the screen edges, under the
      // status bar and the floating bar (TabChrome, AppNavBar).
      padding:
          index == _tabTraining ||
              index == _tabFood ||
              index == _tabRezepte ||
              index == _tabCoach
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 20),
      child: switch (index) {
        _tabFood => _foodTab(),
        _tabRezepte => _recipesTab(),
        _tabTraining => _trainingTab(),
        _tabCoach => _coachTab(),
        _ => _todayTab(),
      },
    ),
  );

  /// The day overview. Narrower slice than the food tab: streak and name,
  /// but no favourites or analyzers.
  Widget _todayTab() => StoreSelector(
    // Plus the hour: the pick and the accent slot move on with the clock.
    store: Listenable.merge(<Listenable>[_store, _localHours]),
    selector: () => (
      mealSlotForHour(clock.now().hour),
      _store.selectedFoodDate,
      _store.loggedMeals,
      _store.profile,
      // The weekly energy check also reads the weight log, and waits for its
      // step backfill and server answers (the gate itself, not only the
      // inputs that change with it today).
      _store.weightLog,
      _store.energyCheckStepsReady,
      _store.energyCheckSourcesReady,
      // "Verstanden" on the week's result changes nothing else.
      _store.energyCheckResultSeenOn,
      _store.stepsForFoodDate(_store.selectedFoodDate),
      // Map identity as fingerprint (G11): an upsert replaces the map.
      _store.dailyActivity,
      // Health connection status can change without a new measurement.
      _store.healthAuthState,
      _store.userName,
      _store.lifetimeStats,
      _store.isLoadingFoodDay(_store.selectedFoodDate),
      _store.selectedFoodDateIsToday,
      // Inputs of the recipe pick and the next workout (Task 7 rule: select
      // the inputs, never the freshly built results).
      _store.userRecipes,
      _store.pendingRecipeDeletes,
      _store.mealPlansRevision,
      _store.trainingPlans,
      _store.selectedTrainingPlanId,
      _store.trainingHistory,
      _store.trainingSession,
      // The one-time reminder card (C4).
      _store.reminderPromptVisible,
      _store.reminderTime,
      // Apple Health's intro card (2026-10-19).
      _store.healthIntroVisible,
      // Health Connect's card and missing-steps row, the scale import's
      // question (2026-10-22).
      _store.healthConnectLinked,
      _store.healthWeightImportOfferVisible,
    ),
    builder: (context) {
      assert(_countTabBuild(_tabHeute));
      final ownerStore = _store;
      final tag = _store.selectedFoodDate;
      final today = _store.selectedFoodDateIsToday;
      return TodayScreen(
        userName: _store.userName,
        profile: _store.profile,
        selectedDate: tag,
        // One shared day summary (budget incl. activity credit: today live,
        // archive days from the value frozen per day).
        summary: _store.nutritionSummaryForFoodDate(tag),
        meals: _store.mealsForFoodDate(tag),
        dayLoading: _store.isLoadingFoodDay(tag),
        // null = no step source -> no steps card.
        steps: _store.stepsForFoodDate(tag),
        healthConnect: _store.health is HealthConnectAccess,
        healthConnectLinked: _store.healthConnectLinked,
        streak: _store.loggingStreak,
        profileInitial: _store.profileInitial,
        // Both are about today; archive days show neither.
        pick: today
            ? _store.nextMealPick(localeName: context.l10n.localeName)
            : null,
        nextWorkout: today ? _store.nextTrainingWorkoutForToday() : null,
        activeSession: today ? _store.trainingSession : null,
        accentSlot: today ? _store.nextOpenMainSlot() : null,
        onDateSelected: _store.setFoodDate,
        // Settings moved behind the avatar: the profile page opens them.
        onOpenProfile: _openProfile,
        onOpenMealSlot: (slot) {
          // The food tab builds lazily: set the request before it mounts.
          _addSlotRequest.value = slot;
          _store.setTab(_tabFood);
        },
        onOpenPick: (pick) => _openTodayPick(context, pick),
        onOpenFoodLog: () => _store.setTab(_tabFood),
        onOpenTraining: () => _store.setTab(_tabTraining),
        // Training's Resume path: the player opens over Today.
        onResumeWorkout: _resumeTrainingWorkout,
        energyCheck: today ? _store.energyCheckProposal : null,
        onAcceptEnergyCheck: () {
          final proposal = _store.energyCheckProposal;
          return proposal == null
              ? Future<void>.value()
              : _store.acceptEnergyCheck(proposal);
        },
        onDismissEnergyCheck: _store.dismissEnergyCheck,
        reminderPrompt: today && _store.reminderPromptVisible
            ? _store.reminderTime
            : null,
        onAcceptReminderPrompt: _acceptReminderPrompt,
        onDismissReminderPrompt: _store.dismissReminderPrompt,
        onChangeReminderTime: (time) => unawaited(_store.setReminderTime(time)),
        energyCheckProgress: today ? _store.energyCheckProgress : null,
        energyCheckResult: today ? _store.energyCheckResult : null,
        onAskCoachAboutCheck: widget.sync == null
            ? null
            : () => _askCoach(context.l10n.coachAskWeeklyCheck),
        onAcknowledgeEnergyCheckResult: () =>
            unawaited(_store.acknowledgeEnergyCheckResult()),
        // The weight chip: the profile's weigh-in path, for this session.
        latestWeightKg: _store.weightLog.latest?.weightKg,
        onLogWeight: today ? (kg) => _logWeightFromToday(ownerStore, kg) : null,
        weighIns: today ? _weighInActions(ownerStore) : null,
        healthPrompt: today && _store.healthIntroVisible
            ? (
                connect: _store.acceptHealthIntro,
                dismiss: _store.dismissHealthIntro,
              )
            : null,
        weightImportPrompt: today && _store.healthWeightImportOfferVisible
            ? (
                accept: _store.enableHealthWeightImport,
                dismiss: _store.disableHealthWeightImport,
              )
            : null,
        trendsPreview: today ? _todayTrendsPreview() : null,
        // The card shows seven days, so the page opens on them.
        onOpenTrends: () => _openTrends(rangeDays: TrendRange.week.days),
        isCompleteDay: _store.isCompleteFoodDay,
        onFillYesterday: today && _store.yesterdayRescuesStreak
            ? _fillYesterday
            : null,
        // The way a reminder or a shortcut takes: Food on today, its sheet.
        onFirstEntry: today && _store.firstEntryPending ? _openEntry : null,
        targetReached: switch (today ? _store.targetReachedPrompt : null) {
          final reached? => (
            targetKg: reached.targetKg,
            gain: reached.gain,
            hold: _store.holdReachedTarget,
            newGoal: () => unawaited(_openGoals()),
          ),
          null => null,
        },
        // Legacy accounts' one-time notice; it listens to the plan itself.
        legacyNotice: TodayLegacyNotice(
          controller: _subscription,
          readDismissed: ownerStore.readLegacyNotice,
          writeDismissed: (until) => _isStoreSessionCurrent(ownerStore)
              ? ownerStore.writeLegacyNotice(until)
              : Future<void>.value(),
          onUpgrade: () =>
              unawaited(openPremium(context, source: PremiumSource.profile)),
        ),
      );
    },
  );

  /// Today's streak hint: the Food tab on yesterday with its add sheet open.
  /// The request waits a frame, so the tab has rebuilt on the new day when
  /// its listener opens the sheet.
  void _fillYesterday() {
    _store.setFoodDate(addDays(startOfDay(clock.now()), -1));
    _store.setTab(_tabFood);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _addSlotRequest.value = mealSlotForHour(clock.now().hour);
    });
  }

  // --- Trends -----------------------------------------------------------

  /// The trends page over the current store: the server window plus the
  /// store's days, steps, weigh-ins and workouts, rebuilt on every store
  /// change while open. Reached from Today's card and the Food tab's day
  /// card; [rangeDays] is the range it opens on.
  void _openTrends({int rangeDays = 30}) {
    final ownerStore = _store;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StoreSelector(
          // A scale import can move the plan while this route is open.
          store: ownerStore,
          selector: () => (
            ownerStore.profile.dailyKcalGoal,
            ownerStore.profile.effectiveWeightGoal,
          ),
          builder: (_) => TrendsScreen(
            initialRangeDays: rangeDays,
            kcalGoal: ownerStore.profile.dailyKcalGoal,
            loadTotals: widget.trendTotalsLoader ?? loadSignedInTrendTotals,
            // "Goal hit" against goal plus step bonus, like Today (F7-05).
            burnedKcalFor: ownerStore.burnedKcalForFoodDate,
            local: TrendLocalSource(
              changes: ownerStore,
              read: () => _trendLocalData(ownerStore, deviceDays: true),
            ),
            onBackfillSteps: (days) => _isStoreSessionCurrent(ownerStore)
                ? ownerStore.backfillStepsForTrends(days)
                : Future<void>.value(),
            // A stable weight is the intended outcome of maintenance.
            onAskCoachAboutWeight:
                widget.sync == null ||
                    ownerStore.profile.effectiveWeightGoal == WeightGoal.maintain
                ? null
                : () => _askCoach(context.l10n.coachAskWeightStall),
          ),
        ),
      ),
    );
  }

  /// What the trends page reads from [store]. [confirmedOnly] limits the day
  /// overlay to a store whose meal load answered this session (see
  /// `HomeStore.trendLocalTotals`); Today's preview takes the cached days
  /// as well. [deviceDays] adds the page's offline fallback.
  static TrendLocalData _trendLocalData(
    HomeStore store, {
    bool confirmedOnly = true,
    int days = TrendService.trendWindowDays,
    bool deviceDays = false,
  }) {
    final today = clock.now();
    return TrendLocalData(
      dayTotals: store.trendLocalTotals(
        confirmedOnly: confirmedOnly,
        days: days,
      ),
      deviceDayTotals: deviceDays
          ? store.trendLocalTotals(
              confirmedOnly: false,
              days: TrendLocalData.deviceWindowDays,
            )
          : const <String, TrendDayTotals?>{},
      stepsByDay: {
        for (final entry in store.dailyActivity.entries)
          entry.key: entry.value.steps,
      },
      stepsToday: store.stepsForFoodDate(today),
      hasStepSource:
          store.healthConnectLinked ||
          store.healthAuthState == HealthAuthState.granted ||
          store.healthAuthState == HealthAuthState.noData ||
          store.stepsForFoodDate(today) != null ||
          store.dailyActivity.isNotEmpty,
      weighIns: store.weightLog.entries,
      workoutsFinishedAt: [
        for (final entry in store.trainingHistory) entry.finishedAt,
      ],
      proteinGoalG: store.profile.proteinGoalG,
      stepsGoal: store.profile.dailyStepsGoal,
    );
  }

  /// Today uses the same seven-day window as Trends. The averages
  /// exclude the current day. No extra server read is needed.
  TodayTrendsPreview _todayTrendsPreview() {
    final data = _trendLocalData(
      _store,
      confirmedOnly: false,
      days: TrendRange.week.days,
    );
    final report = TrendReport.build(
      range: TrendRange.week,
      today: clock.now(),
      totals: overlayTrendTotals(const <TrendDayTotals>[], data.dayTotals),
      goals: TrendGoals(kcal: _store.profile.dailyKcalGoal),
      stepsByDay: data.stepsByDay,
      stepsToday: data.stepsToday,
    );
    return (
      avgKcal: report.avgKcal,
      avgProteinG: report.macros?.proteinG,
      proteinAtLeast: report.macrosAtLeast.protein,
      avgSteps: report.avgSteps,
    );
  }

  /// The reminder card's "yes" (C4): the store's opt-in, then one honest
  /// line. A refused permission is said once, the card is gone either way,
  /// and the settings row shows the blocked state from here on.
  Future<void> _acceptReminderPrompt() async {
    final ownerStore = _store;
    final state = await ownerStore.acceptReminderPrompt();
    if (!mounted || !_isStoreSessionCurrent(ownerStore)) return;
    final l10n = context.l10n;
    switch (state) {
      case ReminderState.active:
        _emitSnack(
          l10n.reminderTimeEnabledSnack(
            formatReminderTime(context, ownerStore.reminderTime),
          ),
          icon: AppIcons.notificationsActive,
        );
      case ReminderState.blocked:
        _emitSnack(
          l10n.reminderTimeDeniedSnack,
          icon: AppIcons.notificationsOff,
          tone: SnackTone.warning,
          action: SnackBarAction(
            label: l10n.reminderOpenSettingsAction,
            onPressed: () => unawaited(openNotificationSettings()),
          ),
        );
      case ReminderState.off:
        break;
    }
  }

  Future<void> _logWeightFromToday(HomeStore ownerStore, double kg) async {
    // A sheet opened before an account change must not write into the new
    // session; the sheet then names the failed save.
    if (!_isStoreSessionCurrent(ownerStore)) {
      throw StateError('Weight owner changed');
    }
    await ownerStore.logWeight(kg);
  }

  /// Dated weigh-ins and the history with edit and delete, bound to
  /// [ownerStore]: a sheet opened before an account change fails its save
  /// instead of writing into the new session.
  WeighInActions _weighInActions(HomeStore ownerStore) {
    void ensureOwner() {
      if (!_isStoreSessionCurrent(ownerStore)) {
        throw StateError('Weight owner changed');
      }
    }

    return WeighInActions(
      changes: ownerStore,
      log: () => ownerStore.weightLog,
      logAt: (kg, at) async {
        ensureOwner();
        await ownerStore.logWeight(kg, at: at);
      },
      update: (id, kg, at) async {
        ensureOwner();
        await ownerStore.updateWeighIn(id, kg: kg, at: at);
      },
      delete: (id) async {
        ensureOwner();
        await ownerStore.deleteWeighIn(id);
      },
    );
  }

  /// "Tonight's pick" through the shared pick actions: a suggestion opens
  /// its recipe detail (adding there logs to the shown day), a planned meal
  /// the meal plan, whose "Eat" is `eatPlannedMeal`.
  void _openTodayPick(BuildContext context, RecipePick pick) {
    final ownerStore = _store;
    openRecipePick(
      context,
      pick,
      addMeal: (result, slot) =>
          ownerStore.addResultToDailyTotal(result, slot: slot),
      openMealPlan: () {
        if (_isStoreSessionCurrent(ownerStore)) {
          unawaited(MealPlanScreen.open(context, ownerStore));
        }
      },
      isSessionCurrent: () => _isStoreSessionCurrent(ownerStore),
      photoInput: widget.photoInput,
      productService: widget.productService,
    );
  }

  // MealEditScope passes the edit callbacks around the screen signature;
  // FoodStoreScope does the same for the two lists the add-meal sheet renders.
  // A modal route never rebuilds from a store notify, so without the scope the
  // sheet's copy of "already added" and the favorites only ever flowed one way
  // and missed every undo (review P8-01/-05).
  Widget _foodTab() => StoreSelector(
    // Plus the hour: the pick's slot moves on with the clock.
    store: Listenable.merge(<Listenable>[_store, _localHours]),
    // G11: INPUT values only. Derived getters return a NEW list per call,
    // so a selector on them is always "changed"; the store's lists are
    // reassigned per mutation, making identity an O(1) fingerprint.
    selector: () => (
      mealSlotForHour(clock.now().hour),
      _store.selectedFoodDate,
      _store.loggedMeals,
      _store.favorites,
      _store.profile,
      _store.burnedKcalForFoodDate(_store.selectedFoodDate),
      _store.userName,
      _store.isLoadingFoodDay(_store.selectedFoodDate),
      _store.foodDayLoadFailed(_store.selectedFoodDate),
      _store.selectedFoodDateIsToday,
      // The recipe pick's other inputs (Task 7 selector rule).
      _store.userRecipes,
      _store.pendingRecipeDeletes,
      _store.mealPlansRevision,
      // The repeat offers' source: whether the previous day is complete.
      _store.previousFoodDayComplete(_store.selectedFoodDate),
    ),
    builder: (context) {
      assert(_countTabBuild(_tabFood));
      final ownerStore = _store;
      return FoodStoreScope(
        store: _store,
        // Read at call time, not captured: the sheet asks again on every
        // notify, so these must answer with the store's state of THAT
        // moment. `favorites` hands out the store's own list instance —
        // the sheet uses its identity as the change fingerprint.
        mealsForDay: (day) => _store.mealsForFoodDate(day),
        favorites: () => _store.favorites,
        favoriteUseCounts: () =>
            favoriteUseCounts(_store.loggedMeals, now: clock.now()),
        // The search's "From you" (E3): local only, no network.
        diaryMeals: () => _store.loggedMeals,
        ownRecipes: () => _store.visibleUserRecipes,
        // "What still fits?": the same budget as the day card.
        remainingKcalForDay: (day) =>
            _store.nutritionSummaryForFoodDate(day).remainingKcal,
        child: MealEditScope(
          onUpdateMeal: _store.updateLoggedMealDetails,
          onRemoveMeal: _store.removeLoggedMeal,
          onCopyMeals: _store.copyLoggedMeals,
          onUpdateFavorite: _store.updateFavorite,
          child: MealAnalysisScreen(
            analyzer: widget.mealAnalyzer,
            productService: widget.productService,
            photoInput: widget.photoInput,
            cameraLauncher: widget.mealCameraLauncher,
            selectedDate: _store.selectedFoodDate,
            onDateSelected: (date) => _store.setFoodDate(date),
            dayLoading: _store.isLoadingFoodDay(_store.selectedFoodDate),
            dayLoadFailed: _store.foodDayLoadFailed(_store.selectedFoodDate),
            onRetryDayLoad: () => unawaited(
              ownerStore.retryFoodDayLoad(ownerStore.selectedFoodDate),
            ),
            dailyConsumedKcal: _store.consumedKcalForFoodDate(
              _store.selectedFoodDate,
            ),
            profile: _store.profile,
            favorites: _store.favorites,
            loggedMeals: _store.mealsForFoodDate(_store.selectedFoodDate),
            onAddMeal: (result, slot, bound) => _store.addResultToDailyTotal(
              result,
              slot: slot,
              foodDate: bound.day,
              startedToday: bound.startedToday,
            ),
            onUpdateMeal: _store.updateLoggedMealResult,
            isFavorite: _store.isFavorite,
            onToggleFavorite: _store.toggleFavorite,
            onRemoveFavorite: _store.removeFavorite,
            onRemoveMeal: _store.removeLoggedMeal,
            // Trends measure "goal hit" against goal + step bonus, like
            // the Today tab (F7-05).
            trendBurnedKcalFor: _store.burnedKcalForFoodDate,
            onOpenTrends: _openTrends,
            addSlotRequest: _addSlotRequest,
            captureRequest: _captureRequest,
            nutrition: _store.nutritionSummaryForFoodDate(
              _store.selectedFoodDate,
            ),
            recipePick: _store.selectedFoodDateIsToday
                ? _store.nextMealPick(localeName: context.l10n.localeName)
                : null,
            // A planned pick is eaten in the plan (eatPlannedMeal).
            onOpenMealPlan: () {
              if (_isStoreSessionCurrent(ownerStore)) {
                unawaited(MealPlanScreen.open(context, ownerStore));
              }
            },
            previousDayMeals: _store.repeatableMealsBefore(
              _store.selectedFoodDate,
            ),
            onRepeatSlot: _store.repeatPreviousDaySlot,
          ),
        ),
      );
    },
  );

  Widget _recipesTab() => StoreSelector(
    // Plus the hour, which moves the pick's slot on (see the selector).
    store: Listenable.merge(<Listenable>[_store, _localHours]),
    // Only what the view reads: own recipes plus goals and daily progress
    // for the "fits your goal" filter.
    selector: () => (
      _store.userRecipes,
      _store.pendingRecipeDeletes,
      // The flag flips with the boot answer and gates the photo sweep
      // (P3-04b); without it in the slice the screen could miss the flip.
      _store.userRecipesAuthoritative,
      _store.recipePhotoReferences,
      _store.profile,
      // Inputs of the hero pick and its bookmark (G11: never the pick).
      _store.loggedMeals,
      _store.dailyActivity,
      _store.stepsForFoodDate(clock.now()),
      _store.mealPlansRevision,
      _store.favorites,
      // The pick's slot follows the clock (11/15/21:00): the hour tick or
      // any notify after a boundary moves the hero on.
      mealSlotForHour(clock.now().hour),
    ),
    builder: (context) {
      assert(_countTabBuild(_tabRezepte));
      final ownerStore = _store;
      // Today's shared day summary (budget incl. activity credit), as on the
      // other tabs.
      final today = _store.nutritionSummaryForFoodDate(clock.now());
      return RecipesScreen(
        // "Picked for tonight": the pick Today and Food show too.
        mealPick: _store.nextMealPick(localeName: context.l10n.localeName),
        // Promoted lists (shelves, fallback hero) follow the profile diet
        // and avoided foods like the pick does.
        diet: _store.profile.diet,
        avoidances: _store.profile.foodAvoidances,
        todayOverBudget: today.remainingKcal <= 0,
        // The pick is for today, so it logs to today whatever day the food
        // tab shows.
        onAddPickToToday: (result, slot) {
          if (!_isStoreSessionCurrent(ownerStore)) {
            throw StateError('Recipes session ended');
          }
          return ownerStore.addResultToDailyTotal(
            result,
            slot: slot,
            foodDate: clock.now(),
          );
        },
        onEatPlannedMeal: (id) {
          if (!_isStoreSessionCurrent(ownerStore)) {
            throw StateError('Recipes session ended');
          }
          return ownerStore.eatPlannedMeal(id);
        },
        onUndoAddedMeal: (id) async {
          if (_isStoreSessionCurrent(ownerStore)) {
            await ownerStore.removeLoggedMeal(id);
          }
        },
        isFavorite: ownerStore.isFavorite,
        onToggleFavorite: (result) async {
          if (_isStoreSessionCurrent(ownerStore)) {
            await ownerStore.toggleFavorite(result);
          }
        },
        productService: widget.productService,
        // No hard foodDate: falls back to the store's selectedFoodDate,
        // read at call time, so adding lands on the food tab's day.
        onAddMeal: (result, slot) =>
            _store.addResultToDailyTotal(result, slot: slot),
        initialUserRecipes: _store.userRecipes,
        // Only after the boot load answered is the list complete enough
        // to conclude that a photo has no recipe left (P3-04b).
        userRecipesAuthoritative: _store.userRecipesAuthoritative,
        recipePhotoReferences: _store.recipePhotoReferences,
        onLoadRecipeHistory: widget.sync == null ? null : ownerStore.loadUserRecipeHistory,
        onRestoreRecipe: widget.sync == null ? null : ownerStore.restoreUserRecipe,
        // Persistence only with real sync (test/preview: session-local).
        onCreateRecipe: widget.sync == null ? null : ownerStore.saveUserRecipe,
        onUpdateRecipe: widget.sync == null
            ? null
            : ownerStore.editUserRecipe,
        isSessionCurrent: () => _isStoreSessionCurrent(ownerStore),
        onImport: () => _openRecipeImport(),
        onOpenMealPlan: () {
          if (_isStoreSessionCurrent(ownerStore)) {
            unawaited(MealPlanScreen.open(context, ownerStore));
          }
        },
        onPlanRecipe: (context, recipe) async {
          if (_isStoreSessionCurrent(ownerStore)) {
            await MealPlanScreen.planRecipe(context, ownerStore, recipe);
          }
        },
        onDeleteRecipe: widget.sync == null ? null : _store.deleteUserRecipe,
        // Always wired: the undo window must hide the recipe from the
        // coach card even when nothing is persisted (2026-09-02).
        onDeletePendingChanged: _store.setRecipeDeletePending,
        isDeletePending: (slug) => _store.pendingRecipeDeletes.contains(slug),
        // What is left of today's goals, kcal including the activity credit.
        remainingMacros: MacroProgress(
          proteinG: today.proteinLeftG.toDouble(),
          carbsG: today.carbsLeftG.toDouble(),
          fatG: today.fatLeftG.toDouble(),
          kcal: today.remainingKcal < 0 ? 0 : today.remainingKcal,
        ),
      );
    },
  );

  void _openTrainingCoach() {
    _selectedPlanForCoach = null;
    _planDraftRequest.value++;
    _store.setTab(_tabCoach);
  }

  /// The [PremiumOpener] of this shell (docs/PREMIUM.md 4.3): the Premium
  /// screen as a route on the root Navigator, pushed from the shell's own
  /// context so it lands above any sheet that asked for it; once at a time.
  Future<void> _openPremium(BuildContext _, PremiumSource source) async {
    if (_premiumRouteOpen || !mounted) return;
    _premiumRouteOpen = true;
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PaywallScreen(
            mode: PaywallMode.upsell,
            source: source,
            controller: _subscription,
          ),
        ),
      );
    } finally {
      _premiumRouteOpen = false;
    }
  }

  void _scheduleRecipeImport() {
    if (!mounted || _recipeImportScheduled || _recipeImportOpen ||
        !(widget.recipeImportInbox?.hasPending ?? false)) {
      return;
    }
    _recipeImportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recipeImportScheduled = false;
      if (!mounted || _recipeImportOpen || !_welcomeFinished ||
          _store.bootUnanswered || _store.legacyStorageConflict ||
          _store.needsOnboarding || _store.paywallPending) {
        return;
      }
      final source = widget.recipeImportInbox?.take();
      if (source != null) unawaited(_openRecipeImport(source.text));
    });
    // A warm share can arrive while Flutter is idle; a post-frame callback
    // alone does not request the frame needed to display its sheet.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openRecipeImport([String initialText = '']) async {
    if (_recipeImportOpen || !mounted) return;
    final ownerStore = _store;
    final identity = MealScanIdentity();
    final inboxGeneration = widget.recipeImportInbox?.generation;
    final owner = widget.authRepository?.currentUser;
    bool isCurrent() {
      final current = widget.authRepository?.currentUser;
      return _isStoreSessionCurrent(ownerStore) && identity.isCurrent &&
          widget.recipeImportInbox?.generation == inboxGeneration &&
          current?.id == owner?.id && current?.sessionId == owner?.sessionId;
    }
    if (!isCurrent()) return;
    _recipeImportOpen = true;
    try {
      final recipe = await showRecipeImportSheet(
        context: context,
        service: widget.recipeImportService ?? const EdgeFunctionRecipeImportService(),
        initialText: initialText,
        sessionIsCurrent: isCurrent,
        isSaved: (slug) => ownerStore.visibleUserRecipes.any((r) => r.slug == slug),
        onSave: (recipe) {
          if (!isCurrent()) {
            throw const RecipeImportException(RecipeImportFailure.reauthRequired);
          }
          return ownerStore.saveUserRecipe(recipe);
        },
      );
      if (recipe != null && isCurrent()) ownerStore.setTab(_tabRezepte);
    } finally {
      _recipeImportOpen = false;
      _scheduleRecipeImport();
    }
  }

  bool _isStoreSessionCurrent(HomeStore ownerStore) =>
      _ownsStore(ownerStore) && ownerStore.sessionActive;

  bool _ownsStore(HomeStore ownerStore) {
    final ownerSync = ownerStore.sync;
    return mounted &&
        identical(_store, ownerStore) &&
        widget.sync?.userId == ownerSync?.userId &&
        identical(widget.sync?.client, ownerSync?.client);
  }

  void _discussTrainingPlan(TrainingPlan plan) {
    if (!_isStoreSessionCurrent(_store)) return;
    final current = _store.trainingPlans
        .where((p) => p.id == plan.id)
        .firstOrNull;
    if (current == null) return;
    _selectedPlanForCoach = current;
    _planDraftRequest.value++;
    _store.setTab(_tabCoach);
  }

  /// The workout history; with [entry] that one workout's detail instead
  /// (a "Recent" row of the Training tab).
  Future<void> _openTrainingHistory([TrainingHistoryEntry? entry]) async {
    if (_trainingHistoryRouteOpen || !_isStoreSessionCurrent(_store)) return;
    _trainingHistoryRouteOpen = true;
    final ownerStore = _store;
    Future<SyncDelivery> delete(String id) async {
      if (!_isStoreSessionCurrent(ownerStore)) {
        throw StateError('Training session ended');
      }
      return ownerStore.deleteTrainingHistory(id);
    }

    // The same records as the Recent row's badge.
    final history = ownerStore.trainingHistory;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => entry != null
              ? TrainingHistoryDetail(
                  entry: entry,
                  onDelete: delete,
                  history: history,
                )
              : StoreSelector(
                  store: ownerStore,
                  selector: () => (
                    ownerStore.trainingHistory,
                    ownerStore.trainingHistoryLoading,
                    ownerStore.trainingHistoryLoadFailed,
                  ),
                  builder: (_) => TrainingHistoryScreen(
                    entries: ownerStore.trainingHistory,
                    loading: ownerStore.trainingHistoryLoading,
                    loadFailed: ownerStore.trainingHistoryLoadFailed,
                    onRetry: () {
                      if (_isStoreSessionCurrent(ownerStore)) {
                        ownerStore.retryTrainingHistory();
                      }
                    },
                    onDelete: delete,
                    // Same as the Training tab: no account, nothing to log.
                    onLogWorkout: widget.sync == null
                        ? null
                        : () => unawaited(
                            _openTrainingLog(
                              FreeLogRequest(historyId: uuidV4()),
                            ),
                          ),
                  ),
                ),
        ),
      );
    } finally {
      _trainingHistoryRouteOpen = false;
    }
  }

  void _startTrainingWorkout(TrainingPlan plan, int workoutIndex) {
    unawaited(_openTrainingPlayer(plan: plan, workoutIndex: workoutIndex));
  }

  void _resumeTrainingWorkout() {
    unawaited(_openTrainingPlayer());
  }

  /// The one write path of a logged workout, for Training's log editor and
  /// the Coach's `/log` review alike, bound to [ownerStore].
  Future<TrainingLogSaveOutcome> Function(TrainingHistoryEntry)
  _trainingLogSaver(HomeStore ownerStore) => (entry) async {
    if (!_isStoreSessionCurrent(ownerStore)) {
      return TrainingLogSaveOutcome.failed;
    }
    // The entry itself says whether it is plan-backed, so no caller can
    // let one through while a session would count it twice.
    return trainingLogSaveOutcome(
      () => ownerStore.logCompletedWorkout(
        entry,
        planAttached: !isLoggedTrainingEntry(entry),
      ),
    );
  };

  /// Opens the log editor for [request], whose history ID was allocated for
  /// this opening: every Add in it, retries included, carries that ID.
  Future<void> _openTrainingLog(TrainingLogEditorRequest request) async {
    if (_trainingLogOpen || !_isStoreSessionCurrent(_store)) return;
    _trainingLogOpen = true;
    final ownerStore = _store;
    try {
      await showTrainingLogEditor(
        context,
        request: request,
        onSave: _trainingLogSaver(ownerStore),
        history: ownerStore.trainingHistory,
      );
    } finally {
      _trainingLogOpen = false;
    }
  }

  /// "Tell the Coach instead": the Coach prepares `/log ` and sends nothing.
  void _openCoachLog() {
    _logDraftRequest.value++;
    _store.setTab(_tabCoach);
  }

  /// A prepared Coach question from Today or Trends (2026-10-22): it lands in
  /// the composer unsent, so asking stays the user's tap.
  void _askCoach(String question) {
    if (!_isStoreSessionCurrent(_store)) return;
    _coachQuestion = question;
    _questionDraftRequest.value++;
    _store.setTab(_tabCoach);
  }

  /// `/meal` in the Coach (2026-10-22): the Food tab's describe sheet for
  /// today on this account's add path. True once a meal was added.
  Future<bool> _describeMealFromCoach(BuildContext context, String text) {
    final ownerStore = _store;
    final day = DateUtils.dateOnly(clock.now());
    return describeMealFromCoach(
      context,
      text: text,
      productService: widget.productService ?? defaultProductLookupService(),
      favorites: () => ownerStore.favorites,
      onAdd: (result, slot) async {
        if (!_isStoreSessionCurrent(ownerStore)) {
          throw StateError('Meal owner changed');
        }
        return ownerStore.addResultToDailyTotal(
          result,
          slot: slot,
          foodDate: day,
          startedToday: true,
        );
      },
      onUpdateMeal: ownerStore.updateLoggedMealResult,
      isFavorite: ownerStore.isFavorite,
      onToggleFavorite: ownerStore.toggleFavorite,
    );
  }

  /// "Open" on a saved Coach recipe's toast: its detail, adding to today on
  /// this account's path. Editing stays in the Recipes tab.
  void _openCoachRecipe(BuildContext context, FitnessRecipe recipe) {
    final ownerStore = _store;
    if (!_isStoreSessionCurrent(ownerStore)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecipeDetailScreen(
          recipe: recipe,
          onAddMeal: (result, slot) async {
            if (!_isStoreSessionCurrent(ownerStore)) {
              throw StateError('Meal owner changed');
            }
            await ownerStore.addResultToDailyTotal(
              result,
              slot: slot,
              foodDate: DateUtils.dateOnly(clock.now()),
            );
          },
          avoidances: ownerStore.profile.foodAvoidances,
          photoInput: widget.photoInput,
          productService: widget.productService,
          isSessionCurrent: () => _isStoreSessionCurrent(ownerStore),
        ),
      ),
    );
  }

  /// A tapped rest alert (spec A5) opens Training and, with a saved
  /// workout, the player on its active set. Only for the signed-in account
  /// this store belongs to. A tapped reminder leads where its text points
  /// ([AppEntry], review 2026-10-22).
  void _onNotificationTap(String payload) {
    if (payload != trainingRestNotificationPayload) {
      final entry = AppEntry.tryParse(payload);
      if (entry != null) _openEntry(entry);
      return;
    }
    if (widget.sync == null || !_isStoreSessionCurrent(_store)) return;
    _store.setTab(_tabTraining);
    _restAlertTapPending = true;
    _resumeAfterRestAlert();
  }

  /// The one way in from outside the app: a tapped reminder or a picked
  /// app-icon shortcut. Waits, like a tapped rest alert, until the tabs show:
  /// a cold start passes the welcome, the boot and the onboarding first.
  void _openEntry(AppEntry entry) {
    if (!mounted) return;
    _pendingEntry = entry;
    _resumePendingEntry();
  }

  void _resumePendingEntry() {
    final entry = _pendingEntry;
    if (entry == null ||
        !mounted ||
        !_welcomeFinished ||
        _store.bootUnanswered ||
        _store.legacyStorageConflict ||
        _store.needsOnboarding ||
        _store.paywallPending) {
      return;
    }
    _pendingEntry = null;
    if (!_isStoreSessionCurrent(_store)) return;
    // Every entry is about now: the food tab and Today show today first.
    _store.setFoodDate(clock.now());
    switch (entry) {
      case AppEntry.logMeal:
        _requestFoodTab(() => _addSlotRequest.value = currentMealSlot());
      case AppEntry.photo:
        _requestFoodTab(() => _captureRequest.value = FoodCapture.photo);
      case AppEntry.barcode:
        _requestFoodTab(() => _captureRequest.value = FoodCapture.barcode);
      case AppEntry.describe:
        _requestFoodTab(() => _captureRequest.value = FoodCapture.describe);
      case AppEntry.weighIn:
        _store.setTab(_tabHeute);
        unawaited(_openWeighIn());
    }
  }

  /// Shows the food tab, then [request]s its sheet a frame later, once the
  /// tab has rebuilt on today (as in [_fillYesterday]).
  void _requestFoodTab(VoidCallback request) {
    _store.setTab(_tabFood);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) request();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The weigh-in sheet of Today's weight chip, bound to this account.
  Future<void> _openWeighIn() async {
    final ownerStore = _store;
    await showWeightEntrySheet(
      context,
      initial:
          ownerStore.weightLog.latest?.weightKg ??
          ownerStore.profile.weightKg.toDouble(),
      onSave: (kg) => _logWeightFromToday(ownerStore, kg),
      actions: _weighInActions(ownerStore),
    );
  }

  /// Puts the app-icon shortcuts up, in the app language, once this account
  /// is signed in (this shell exists) and onboarded. The auth gate removes
  /// them at every session end.
  void _syncAppShortcuts() {
    final l10n = _shortcutsL10n;
    if (!mounted ||
        l10n == null ||
        _store.bootUnanswered ||
        _store.legacyStorageConflict ||
        _store.needsOnboarding ||
        _store.paywallPending) {
      return;
    }
    if (_shortcutsLocale == l10n.localeName) return;
    _shortcutsLocale = l10n.localeName;
    unawaited(widget.appShortcuts.show(appShortcutsFor(l10n)));
  }

  /// Opens the player for a tapped rest alert once the tabs show: a cold
  /// start taps through the welcome, and the checkpoint arrives with the
  /// account cache before it ends.
  void _resumeAfterRestAlert() {
    if (!_restAlertTapPending ||
        !_welcomeFinished ||
        _store.bootUnanswered ||
        _store.legacyStorageConflict ||
        _store.needsOnboarding ||
        _store.paywallPending) {
      return;
    }
    _restAlertTapPending = false;
    if (_isStoreSessionCurrent(_store) && _store.trainingSession != null) {
      unawaited(_openTrainingPlayer());
    }
  }

  Future<void> _openTrainingPlayer({
    TrainingPlan? plan,
    int workoutIndex = 0,
  }) async {
    if (_trainingRouteOpen || !mounted) return;
    _trainingRouteOpen = true;
    final ownerStore = _store;
    final sessionGeneration = ownerStore.trainingSessionGeneration;
    try {
      TrainingSessionSnapshot? snapshot;
      TrainingPlan? currentPlan;
      late final String sourcePlanId;
      try {
        // A failed receipt read hides recovery; only repaired storage can
        // establish that starting a new session will not replace saved work.
        snapshot = await ownerStore.prepareTrainingSessionRecovery();
        if (!mounted || !_isStoreSessionCurrent(ownerStore)) return;
        currentPlan = snapshot == null
            ? ownerStore.trainingPlans
                  .where((candidate) => candidate.id == plan?.id)
                  .firstOrNull
            : null;
        if (snapshot == null &&
            (currentPlan == null ||
                workoutIndex < 0 ||
                workoutIndex >= currentPlan.workouts.length)) {
          return;
        }
        sourcePlanId = (snapshot?.plan ?? currentPlan)!.id;
        if (ownerStore.isTrainingSessionRetired(
          generation: sessionGeneration,
          sourcePlanId: sourcePlanId,
        )) {
          return;
        }
      } catch (_) {
        if (mounted && _isStoreSessionCurrent(ownerStore)) {
          _emitSnack(
            context.l10n.commonGenericRetryError,
            icon: AppIcons.error,
            tone: SnackTone.error,
          );
        }
        return;
      }
      // Rest alerts and their permission (spec A5) come from the
      // notification service when it carries them; scheduling is pinned to
      // this account, cancelling always runs.
      final notifications = widget.notificationService;
      final restAlerts = GuardedRestAlertScheduler(
        notifications is RestAlertScheduler
            ? notifications as RestAlertScheduler
            : const NoopRestAlertScheduler(),
        () => _isStoreSessionCurrent(ownerStore),
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => TrainingPlayerScreen(
            plan: currentPlan,
            workoutIndex: workoutIndex,
            initialSnapshot: snapshot,
            history: ownerStore.trainingHistory,
            restAlerts: restAlerts,
            alertPermission: notifications is RestAlertPermissionGate
                ? notifications as RestAlertPermissionGate
                : null,
            onComplete: (entry) async {
              if (!_isStoreSessionCurrent(ownerStore)) {
                throw StateError('Training session ended');
              }
              await ownerStore.completeTrainingSession(
                entry,
                generation: sessionGeneration,
              );
            },
            onPersist: (value) async {
              bool sourceRetired() {
                // Token refresh preserves the owner; account changes do not.
                if (!_isStoreSessionCurrent(ownerStore)) {
                  throw StateError('Training session ended');
                }
                return ownerStore.isTrainingSessionRetired(
                  generation: sessionGeneration,
                  sourcePlanId: sourcePlanId,
                );
              }

              // A refused checkpoint is reported, never claimed as saved; the
              // player shows "not stored" and Finish still saves the workout.
              if (sourceRetired()) return false;
              try {
                return await ownerStore.saveTrainingSession(
                  value,
                  generation: sessionGeneration,
                  sourcePlanId: sourcePlanId,
                );
              } catch (_) {
                // Source invalidation may have overtaken an awaited write.
                // The obsolete route can close without touching new recovery.
                if (!sourceRetired()) rethrow;
                return false;
              }
            },
          ),
        ),
      );
    } finally {
      _trainingRouteOpen = false;
    }
  }

  Future<void> _reviewTrainingAdoption(TrainingPlan plan) async {
    if (_trainingAdoptionReviewOpen || !mounted) return;
    final owner = _store;
    final operation = owner.pendingTrainingAdoptions
        .where((op) => op.entityId == plan.id)
        .firstOrNull;
    if (operation == null) return;
    final draftOperation = owner.trainingAdoptionDraft(operation.operationId);
    final draft = draftOperation.trainingPlan;
    final sourceId = draft?.coachSourceId;
    if (draft == null || sourceId == null) return;
    _trainingAdoptionReviewOpen = true;
    try {
      final head = await owner.loadTrainingPlanHead(sourceId);
      if (!mounted || !_isStoreSessionCurrent(owner)) return;
      await showTrainingPlanEditor(
        context,
        initialDraft: draft.proposal,
        explanation: context.l10n.trainingAdoptionReviewBody(
          head?.plan?.title ?? draft.title,
        ),
        submitLabel: context.l10n.coachPlanAdoptButton,
        confirmationMessage: () =>
            owner.pendingTrainingAdoptions.any((op) => op.entityId == draft.id)
            ? context.l10n.settingsSyncTrainingConflict
            : null,
        onSave: (reviewed) {
          if (!_isStoreSessionCurrent(owner)) {
            throw StateError('Training session ended');
          }
          return owner.resolveTrainingAdoption(
            operation.operationId,
            expectedDraftOperationId: draftOperation.operationId,
            expectedHead: head,
            reviewedDraft: draft.copyWith(proposal: reviewed),
          );
        },
      );
    } catch (_) {
      if (mounted && _isStoreSessionCurrent(owner)) {
        showAppSnack(
          context,
          context.l10n.commonGenericRetryError,
          tone: SnackTone.error,
        );
      }
    } finally {
      _trainingAdoptionReviewOpen = false;
    }
  }

  Future<void> _discardTrainingAdoption(TrainingPlan plan) async {
    if (_trainingAdoptionReviewOpen || !mounted) return;
    final owner = _store;
    final operation = owner.pendingTrainingAdoptions
        .where((op) => op.entityId == plan.id)
        .firstOrNull;
    if (operation == null) return;
    _trainingAdoptionReviewOpen = true;
    try {
      final l10n = context.l10n;
      final confirmed = await showEatovaDialog<bool>(
        context: context,
        builder: (dialogContext) => EatovaConfirmDialog(
          title: l10n.trainingAdoptionDiscardAction,
          body: l10n.trainingAdoptionDiscardBody,
          icon: AppIcons.delete,
          destructive: true,
          cancelLabel: l10n.trainingPageCancel,
          onCancel: () => Navigator.pop(dialogContext, false),
          confirmKey: const ValueKey('training-discard-confirm'),
          confirmLabel: l10n.trainingAdoptionDiscardAction,
          onConfirm: () => Navigator.pop(dialogContext, true),
        ),
      );
      if (confirmed != true || !mounted || !_isStoreSessionCurrent(owner)) {
        return;
      }
      await owner.discardTrainingAdoption(operation.operationId);
    } catch (_) {
      if (mounted && _isStoreSessionCurrent(owner)) {
        showAppSnack(
          context,
          context.l10n.commonGenericRetryError,
          tone: SnackTone.error,
        );
      }
    } finally {
      _trainingAdoptionReviewOpen = false;
    }
  }

  Widget _trainingTab() => StoreSelector(
    store: _store,
    selector: () => (
      _store.trainingPlans,
      _store.selectedTrainingPlanId,
      _store.trainingPlansLoading,
      _store.trainingPlansLoadFailed,
      _store.trainingSession,
      _store.pendingTrainingAdoptions,
      // Inputs of the derivations below (never their fresh results), plus
      // the day: the week strip and the rotation follow midnight.
      _store.trainingHistory,
      _store.trainingHistoryLoadFailed,
      DateUtils.dateOnly(clock.now()),
    ),
    builder: (context) {
      assert(_countTabBuild(_tabTraining));
      return TrainingScreen(
        plans: _store.trainingPlans,
        selectedPlanId: _store.selectedTrainingPlanId,
        onSelectPlan: _store.selectTrainingPlan,
        onCreatePlan: _store.saveTrainingPlan,
        onUpdatePlan: (plan, draft) =>
            _store.saveTrainingPlan(plan.copyWith(proposal: draft)),
        onDeletePlan: _store.deleteTrainingPlan,
        onStartWorkout: _startTrainingWorkout,
        onOpenCoach: _openTrainingCoach,
        onDiscussPlan: _discussTrainingPlan,
        onOpenHistory: () => unawaited(_openTrainingHistory()),
        loading: _store.trainingPlansLoading,
        loadFailed: _store.trainingPlansLoadFailed,
        onRetry: _store.retryTrainingPlans,
        hasActiveSession: _store.trainingSession != null,
        activeSession: _store.trainingSession,
        onResumeWorkout: _resumeTrainingWorkout,
        adoptionConflicts: [
          for (final op in _store.pendingTrainingAdoptions)
            if (_store.trainingAdoptionDraft(op.operationId).trainingPlan
                case final plan?) plan,
        ],
        onReviewAdoption: _reviewTrainingAdoption,
        onDiscardAdoption: _discardTrainingAdoption,
        nextWorkout: _store.nextTrainingWorkoutForToday(),
        week: _store.currentTrainingWeek(),
        volume: _store.weeklyTrainingVolume(),
        recentWorkouts: _store.recentWorkoutSummaries(limit: 3),
        history: _store.trainingHistory,
        onOpenWorkout: (entry) => unawaited(_openTrainingHistory(entry)),
        // Logging writes account data: none in the local preview. Each
        // opening allocates its history ID once.
        onLogWorkout: widget.sync == null
            ? null
            : () => unawaited(
                _openTrainingLog(FreeLogRequest(historyId: uuidV4())),
              ),
        onLogPlannedWorkout: widget.sync == null
            ? null
            : (plan, workoutIndex) => unawaited(
                _openTrainingLog(
                  PlanAttachedLogRequest(
                    historyId: uuidV4(),
                    plan: plan,
                    workoutIndex: workoutIndex,
                  ),
                ),
              ),
        onOpenCoachLog: widget.sync == null ? null : _openCoachLog,
        historyLoadFailed: _store.trainingHistoryLoadFailed,
        onRetryHistory: _store.retryTrainingHistory,
      );
    },
  );

  Widget _coachTab() => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[
      _planDraftRequest,
      _logDraftRequest,
      _questionDraftRequest,
    ]),
    builder: (context, _) => StoreSelector(
      // Plus the hour: greeting and meal slot move on with the clock alone.
      store: Listenable.merge(<Listenable>[_store, _localHours]),
      // The INPUTS of `coachContext`; the getter itself builds a fresh
      // string per call and must stay out.
      selector: () => (
        greetingForHour(clock.now().hour, context.l10n),
        mealSlotForHour(clock.now().hour),
        _store.userName,
        _store.profile,
        _store.dailyConsumedKcal,
        // Includes the snapshot's day validity without timestamp churn.
        _store.burnedKcalForFoodDate(clock.now()),
        _store.macroProgress,
        _store.loggedMeals,
        // The seven-day block: weigh-ins, past activity credit and the day
        // the window ends on.
        _store.weightLog,
        _store.dailyActivity,
        DateUtils.dateOnly(clock.now()),
        // The plan titles and the weekly check's state (2026-10-22).
        _store.mealPlansRevision,
        _store.energyCheckSourcesReady,
        // Deleting in the recipes tab must re-enable the card button —
        // already while the delete sits in its undo window (2026-09-02).
        _store.userRecipes,
        _store.pendingRecipeDeletes,
        _store.trainingPlans,
        // A /log card's state derives from these (Added, Removed, waiting).
        _store.trainingHistory,
        _store.trainingHistoryDeletedCount,
        _store.trainingHistoryAuthoritative,
      ),
      builder: (context) {
        assert(_countTabBuild(_tabCoach));
        // C8 (AI disclosure) lives in the coach screens; another line here
        // would only repeat it.
        return CoachChatScreen(
          // Keep pending replies and review sheets bound to this store's
          // session when AuthGate rebuilds on a same-user token refresh.
          service: _store.sync?.coachChat,
          userName: _store.userName,
          // The start card reads the same budget as Today (inputs above:
          // profile, burned kcal, logged meals).
          dayBrief: coachDayBrief(
            summary: _store.nutritionSummaryForFoodDate(clock.now()),
            loggedToday: _store.mealsForFoodDate(clock.now()).isNotEmpty,
            nextMainSlot: _store.nextOpenMainSlot(),
          ),
          userContext: widget.sync != null ? _store.coachContext : null,
          // /recipe's only profile data (C3); `_store.profile` above is in
          // the selector, so an edit reaches the next request.
          recipePreferences: widget.sync != null
              ? _store.coachRecipePreferences
              : null,
          // Confirmed /recipe suggestions take the manual form's path.
          onCreateRecipe: widget.sync == null ? null : _store.createUserRecipe,
          // `visibleUserRecipes`, not `userRecipes`: a recipe inside the
          // recipes tab's undo window is gone from the user's point of view,
          // so the card offers "add" again right away (2026-09-02).
          userRecipeSlugs: {
            for (final recipe in _store.visibleUserRecipes) recipe.slug,
          },
          onCreateTrainingPlan: _store.adoptTrainingPlan,
          hasTrainingAdoptionConflict: (id) => _store.pendingTrainingAdoptions.any(
            (op) => op.entityId == id,
          ),
          userTrainingPlanIds: {
            for (final plan in _store.trainingPlans) plan.id,
          },
          userTrainingPlanSourceIds: {
            for (final plan in _store.trainingPlans)
              if (plan.coachSourceId case final sourceId?) sourceId,
          },
          onOpenTraining: () => _store.setTab(_tabTraining),
          planDraftRequest: _planDraftRequest.value,
          selectedPlanForCoach: _selectedPlanForCoach,
          // Runs only from the review sheet's Add (the user's confirmation).
          onLogWorkout: widget.sync == null ? null : _trainingLogSaver(_store),
          trainingHistoryIds: {
            for (final entry in _store.trainingHistory) entry.id,
          },
          trainingHistoryDeletedIds: _store.trainingHistoryDeletedIds,
          trainingHistoryAuthoritative: _store.trainingHistoryAuthoritative,
          trainingHistory: _store.trainingHistory,
          logDraftRequest: _logDraftRequest.value,
          onDescribeMeal: widget.sync == null
              ? null
              : (text) => _describeMealFromCoach(context, text),
          onOpenRecipe: widget.sync == null
              ? null
              : (recipe) => _openCoachRecipe(context, recipe),
          questionDraftRequest: _questionDraftRequest.value,
          questionDraft: _coachQuestion,
          subscription: _subscription,
        );
      },
    ),
  );
}

/// Boot without a server answer (F1-06): no cached profile, budget spent or
/// load failed. Offers a retry; shows progress while a load is running.
class _BootUnansweredScreen extends StatelessWidget {
  const _BootUnansweredScreen({
    required this.loading,
    required this.onRetry,
    this.storageConflict = false,
  });

  final bool loading;
  final VoidCallback onRetry;
  final bool storageConflict;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return Scaffold(
      key: const ValueKey('screen-boot-unanswered'),
      backgroundColor: t.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  storageConflict ? AppIcons.lock : AppIcons.cloudOff,
                  size: 40,
                  color: t.ink2,
                ),
                const SizedBox(height: 18),
                // Screen title, so rank 1 — the shared widget adds the
                // `header` trait AND the rank a hand-written Semantics
                // cannot express (P9-06b). Type stays display-22: this is an
                // a11y fix, not a design change.
                HeadingSemantics(
                  level: 1,
                  child: Text(
                    storageConflict
                        ? l10n.commonLegacyStorageConflictTitle
                        : l10n.commonBootUnansweredTitle,
                    textAlign: TextAlign.center,
                    style: AppType.display(22, color: t.ink),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  storageConflict
                      ? l10n.commonLegacyStorageConflictBody
                      : l10n.commonBootUnansweredBody,
                  textAlign: TextAlign.center,
                  style: AppType.ui(14, color: t.ink2, height: 1.4),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: loading
                      ? Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: t.accent,
                            ),
                          ),
                        )
                      : PrimaryActionButton(
                          key: const ValueKey('boot-unanswered-retry'),
                          label: l10n.commonBootUnansweredRetry,
                          icon: AppIcons.refresh,
                          onTap: onRetry,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Test seam (G11): counts subtree builds per tab index. Only maintained
/// under `assert`, so it vanishes in release builds.
@visibleForTesting
final Map<int, int> debugTabBuilds = <int, int>{};

bool _countTabBuild(int tab) {
  debugTabBuilds.update(tab, (value) => value + 1, ifAbsent: () => 1);
  return true;
}
