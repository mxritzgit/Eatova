import 'package:flutter/material.dart';

import '../../widgets/common/persistence_action.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_training_proposal.dart';
import '../../models/training_history.dart';
import '../../models/training_insights.dart';
import '../../models/training_plan.dart';
import '../../models/training_session.dart';
import '../../services/sync_error_messages.dart';
import '../../services/uuid.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/common/app_snack.dart';
import '../../widgets/common/lively.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import 'exercise_library.dart';
import 'training_menu.dart';
import 'training_overview_widgets.dart';
import 'training_plan_picker.dart';
import 'training_studio_widgets.dart';
import 'training_plan_editor.dart';
import 'training_templates.dart';

class TrainingScreen extends StatefulWidget {
  const TrainingScreen({
    super.key,
    required this.plans,
    required this.onCreatePlan,
    required this.onUpdatePlan,
    required this.onSelectPlan,
    this.selectedPlanId,
    required this.onDeletePlan,
    required this.onStartWorkout,
    required this.onOpenCoach,
    this.loading = false,
    this.loadFailed = false,
    this.onRetry,
    this.hasActiveSession = false,
    this.activeSession,
    this.onResumeWorkout,
    this.onOpenHistory,
    this.onDiscussPlan,
    this.adoptionConflicts = const [],
    this.onReviewAdoption,
    this.onDiscardAdoption,
    this.nextWorkout,
    this.week,
    this.volume,
    this.recentWorkouts = const [],
    this.history = const [],
    this.onOpenWorkout,
    this.onLogWorkout,
    this.onLogPlannedWorkout,
    this.onOpenCoachLog,
    this.historyLoadFailed = false,
    this.onRetryHistory,
  });

  final List<TrainingPlan> plans;
  final Future<SyncDelivery> Function(TrainingPlan) onCreatePlan;
  final Future<SyncDelivery> Function(TrainingPlan, CoachTrainingProposal)
  onUpdatePlan;
  final String? selectedPlanId;
  final PersistValueChanged<String> onSelectPlan;
  final Future<SyncDelivery> Function(String) onDeletePlan;
  final void Function(TrainingPlan, int workoutIndex) onStartWorkout;
  final VoidCallback onOpenCoach;
  final bool loading;
  final bool loadFailed;
  final VoidCallback? onRetry;
  final bool hasActiveSession;

  /// The saved session behind [hasActiveSession]: the card shows its
  /// workout, so "Resume" continues exactly what is on screen.
  final TrainingSessionSnapshot? activeSession;
  final VoidCallback? onResumeWorkout;
  final VoidCallback? onOpenHistory;
  final ValueChanged<TrainingPlan>? onDiscussPlan;
  final List<TrainingPlan> adoptionConflicts;
  final Future<void> Function(TrainingPlan)? onReviewAdoption;
  final Future<void> Function(TrainingPlan)? onDiscardAdoption;

  /// The selected plan's workout for today (`nextTrainingWorkoutForToday`);
  /// without it the card starts the plan at its first workout. Once that
  /// workout is done today, the card offers the one after it.
  final TrainingNextWorkout? nextWorkout;

  /// This week's finished workouts (`currentTrainingWeek`); hidden if null.
  final TrainingWeek? week;

  /// Weekly load (`weeklyTrainingVolume`); hidden if null.
  final TrainingVolumeTrend? volume;

  /// The newest workouts (`recentWorkoutSummaries`); the section hides when
  /// empty.
  final List<TrainingWorkoutSummary> recentWorkouts;

  /// Completed workouts, for "Last time" of a workout picked by hand.
  final List<TrainingHistoryEntry> history;

  /// Opens one finished workout (a "Recent" row).
  final ValueChanged<TrainingHistoryEntry>? onOpenWorkout;

  /// Opens the free log editor ("Log workout"); hidden when null.
  final VoidCallback? onLogWorkout;

  /// Opens the log editor for workout [workoutIndex] of [plan] ("Log as
  /// done"); hidden when null and while a session exists.
  final void Function(TrainingPlan plan, int workoutIndex)? onLogPlannedWorkout;

  /// Opens the Coach on `/log` ("Tell the Coach instead"); hidden when null.
  final VoidCallback? onOpenCoachLog;

  /// The workout history did not load: week, volume and Recent may be
  /// incomplete, and the page says so.
  final bool historyLoadFailed;
  final VoidCallback? onRetryHistory;

  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  /// A workout picked with "Choose workout"; null follows the rotation.
  int? _chosenWorkout;
  bool _deleting = false;
  bool _reviewingAdoption = false;
  final _scroll = ScrollController();
  final _cardKey = GlobalKey();

  TrainingPlan? get _plan => _selectedPlan(widget);

  static TrainingPlan? _selectedPlan(TrainingScreen screen) {
    if (screen.plans.isEmpty) return null;
    return screen.plans.firstWhere(
      (plan) => plan.id == screen.selectedPlanId,
      orElse: () => screen.plans.first,
    );
  }

  /// The rotation's workout for [plan]: the store's pick when it belongs to
  /// this plan, else the plan's first workout (nothing trained yet).
  TrainingNextWorkout? _next(TrainingPlan? plan) {
    if (plan == null || plan.workouts.isEmpty) return null;
    final next = widget.nextWorkout;
    if (next != null &&
        next.plan.id == plan.id &&
        next.workoutIndex < plan.workouts.length) {
      return next;
    }
    return TrainingNextWorkout(
      plan: plan,
      workoutIndex: 0,
      completedToday: false,
      exercises: [
        for (final exercise in plan.workouts.first.exercises)
          TrainingExercisePreview(exercise: exercise),
      ],
    );
  }

  /// The rotation's workout to start: [next] itself, or once that one is done
  /// today the one after it. The successor is counted in [plan], not in the
  /// store's copy ([TrainingNextWorkout.upNextWorkoutIndex]), which may be
  /// stale with more or fewer workouts; an index outside [plan] falls back to
  /// the first workout.
  TrainingNextWorkout _upNext(TrainingPlan plan, TrainingNextWorkout next) {
    if (!next.completedToday) return next;
    final index = next.workoutIndex + 1;
    return _withLastTime(
      plan,
      index > 0 && index < plan.workouts.length ? index : 0,
    );
  }

  /// The saved session, if the card must show it (see [activeSession]).
  TrainingSessionSnapshot? get _session =>
      widget.hasActiveSession ? widget.activeSession : null;

  /// What the card shows: a saved session's workout, else the hand-picked
  /// one, else the rotation's ([upNext]).
  TrainingNextWorkout _shown(TrainingPlan plan, TrainingNextWorkout upNext) {
    final session = _session;
    if (session != null) {
      return _withLastTime(session.plan, session.workoutIndex);
    }
    final chosen = _chosenWorkout;
    if (chosen == null ||
        chosen == upNext.workoutIndex ||
        chosen >= plan.workouts.length) {
      return upNext;
    }
    return _withLastTime(plan, chosen);
  }

  /// Workout [index] of [plan] with "Last time" as the store derives it
  /// (this plan first, then the same name elsewhere).
  TrainingNextWorkout _withLastTime(TrainingPlan plan, int index) {
    return TrainingNextWorkout(
      plan: plan,
      workoutIndex: index,
      completedToday: false,
      exercises: [
        for (final exercise in plan.workouts[index].exercises)
          TrainingExercisePreview(
            exercise: exercise,
            lastTopSet: topTrainingSet(
              lastTrainingPerformanceFor(
                widget.history,
                planId: plan.id,
                exercise: exercise,
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TrainingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldPlan = _selectedPlan(oldWidget);
    final plan = _plan;
    final sourceChanged =
        oldPlan?.id != plan?.id ||
        oldPlan?.incarnation != plan?.incarnation ||
        oldWidget.selectedPlanId != widget.selectedPlanId;
    // A finished (or deleted) workout moves the rotation: the card follows
    // it again instead of a pick made before.
    final historyChanged = !identical(oldWidget.history, widget.history);
    final chosen = _chosenWorkout;
    int? next;
    if (!sourceChanged &&
        !historyChanged &&
        chosen != null &&
        oldPlan != null &&
        plan != null &&
        chosen < oldPlan.workouts.length) {
      // Plan edits may reorder workouts; exercise ids keep the pick.
      final exerciseIds = oldPlan.workouts[chosen].exercises
          .map((exercise) => exercise.id)
          .whereType<String>()
          .toSet();
      final match = plan.workouts.indexWhere(
        (workout) => workout.exercises.any(
          (exercise) => exerciseIds.contains(exercise.id),
        ),
      );
      if (match >= 0) next = match;
    }
    _chosenWorkout = next;
    if (sourceChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  Future<void> _edit(BuildContext context, [TrainingPlan? plan]) async {
    if (plan != null && widget.adoptionConflicts.any((p) => p.id == plan.id)) {
      await _reviewAdoption(plan);
      return;
    }
    // Capture the account-bound callback before opening the route.
    final create = widget.onCreatePlan;
    final update = widget.onUpdatePlan;
    final newId = plan == null ? uuidV4() : null;
    await showTrainingPlanEditor(
      context,
      initialDraft: plan?.proposal,
      onSave: (draft) => plan == null
          ? create(TrainingPlan(id: newId!, proposal: draft))
          : update(plan, draft),
    );
  }

  Future<void> _reviewAdoption(TrainingPlan plan) async {
    final review = widget.onReviewAdoption;
    if (_reviewingAdoption || _deleting || review == null) return;
    setState(() => _reviewingAdoption = true);
    try {
      await review(plan);
    } finally {
      if (mounted) setState(() => _reviewingAdoption = false);
    }
  }

  Future<void> _delete(BuildContext context, TrainingPlan plan) async {
    if (_deleting) return;
    if (widget.adoptionConflicts.any((entry) => entry.id == plan.id)) {
      await _discardAdoption(plan);
      return;
    }
    final delete = widget.onDeletePlan;
    final l10n = context.l10n;
    final confirmed = await showEatovaDialog<bool>(
      context: context,
      builder: (dialogContext) => EatovaConfirmDialog(
        title: l10n.trainingPageDeleteTitle,
        // The workout card can belong to a saved session of another plan.
        body: '${plan.title}\n\n${l10n.trainingPageDeleteBody}',
        icon: AppIcons.delete,
        destructive: true,
        cancelLabel: l10n.trainingPageCancel,
        onCancel: () => Navigator.pop(dialogContext, false),
        confirmKey: const ValueKey('training-delete-confirm'),
        confirmLabel: l10n.trainingPageDelete,
        onConfirm: () => Navigator.pop(dialogContext, true),
      ),
    );
    if (!mounted || confirmed != true) return;
    // The store deletes by ID and resolves its current incarnation. A
    // readoption while the dialog was open needs its own confirmation.
    if (!widget.plans.any(
      (current) =>
          current.id == plan.id && current.incarnation == plan.incarnation,
    )) {
      if (context.mounted) {
        showAppSnack(
          context,
          l10n.trainingPageDeleteError,
          tone: SnackTone.error,
        );
      }
      return;
    }
    setState(() => _deleting = true);
    try {
      final delivery = await delete(plan.id);
      if (!mounted || !context.mounted) return;
      showAppSnack(
        context,
        deliveryHint(l10n.trainingPageDeleted, delivery, l10n),
        icon: AppIcons.delete,
        tone: SnackTone.error,
      );
    } catch (_) {
      if (!mounted || !context.mounted) return;
      showAppSnack(
        context,
        l10n.trainingPageDeleteError,
        tone: SnackTone.error,
      );
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _discardAdoption(TrainingPlan plan) async {
    final discard = widget.onDiscardAdoption;
    if (_deleting || _reviewingAdoption || discard == null) return;
    setState(() => _deleting = true);
    try {
      await discard(plan);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _choosePlan(BuildContext context) async {
    final select = widget.onSelectPlan;
    final coach = widget.onOpenCoach;
    final result = await showEatovaSheet<Object>(
      context,
      TrainingPlanPicker(plans: widget.plans, selectedPlanId: _plan?.id),
    );
    if (!mounted || !context.mounted || result == null) return;
    if (result == TrainingPlanLibraryAction.create) {
      await _edit(context);
    } else if (result == TrainingPlanLibraryAction.coach) {
      coach();
    } else if (result is String &&
        widget.plans.any((plan) => plan.id == result)) {
      if (!await tryPersistChange(context, () => select(result)) || !mounted) {
        return;
      }
      setState(() => _chosenWorkout = null);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _browseTemplates() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    showEatovaSheet<void>(
      context,
      TrainingTemplates(onCreatePlan: widget.onCreatePlan),
    );
  }

  Future<T?> _menu<T>(BuildContext anchor, List<PopupMenuEntry<T>> items) =>
      showTrainingMenu<T>(anchor, items);

  /// "Choose workout": shows the picked workout on the card and scrolls the
  /// card (with its Start) into view. Starting stays an explicit tap.
  Future<void> _chooseWorkout(
    BuildContext anchor,
    TrainingPlan plan,
    int shown,
  ) async {
    final t = context.t;
    final l10n = context.l10n;
    final picked = await _menu<int>(anchor, [
      for (var i = 0; i < plan.workouts.length; i++)
        PopupMenuItem<int>(
          key: ValueKey('training-workout-$i'),
          value: i,
          child: Semantics(
            selected: i == shown,
            label:
                '${l10n.trainingPageWorkoutNumber(i + 1)}: '
                '${plan.workouts[i].title}',
            excludeSemantics: true,
            child: MenuRow(
              icon: i == shown ? AppIcons.check : null,
              iconColor: t.accentText,
              label: plan.workouts[i].title,
            ),
          ),
        ),
    ]);
    final current = _plan;
    if (!mounted ||
        picked == null ||
        current == null ||
        current.id != plan.id ||
        picked >= current.workouts.length) {
      return;
    }
    setState(() => _chosenWorkout = picked);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _cardKey.currentContext;
      if (!mounted || card == null || !card.mounted) return;
      Scrollable.ensureVisible(
        card,
        duration: motionDuration(context, const Duration(milliseconds: 280)),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// The round "adjust" button: edit or delete the plan.
  Future<void> _planMenu(BuildContext anchor, TrainingPlan plan) async {
    final l10n = context.l10n;
    final conflict = widget.adoptionConflicts.any(
      (entry) => entry.id == plan.id,
    );
    final action = await _menu<String>(anchor, [
      eatovaMenuItem(
        value: 'edit',
        icon: AppIcons.edit,
        label: l10n.trainingPageEdit,
      ),
      eatovaMenuItem(
        value: 'delete',
        icon: AppIcons.delete,
        label: conflict
            ? l10n.trainingAdoptionDiscardAction
            : l10n.trainingPageDelete,
        destructive: true,
      ),
    ]);
    if (!mounted) return;
    if (action == 'edit') {
      await _edit(context, plan);
    } else if (action == 'delete') {
      await _delete(context, plan);
    }
  }

  @override
  Widget build(BuildContext context) => SnackHost(
    enabled: TickerMode.valuesOf(context).enabled,
    currentRouteOnly: true,
    // First view of the tab: the sections enter top to bottom, once per
    // session (the shell keeps a visited tab mounted).
    child: LivelyStaggerScope(child: _pageBody(context)),
  );

  Widget _pageBody(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final plan = _plan;
    final next = _next(plan);
    // Computed once per build: the card tells the rotation's pick apart from
    // a hand-picked workout by identity.
    final upNext = plan != null && next != null ? _upNext(plan, next) : null;
    final selectedConflict = widget.adoptionConflicts
        .where((entry) => entry.id == plan?.id)
        .firstOrNull;
    final conflict = selectedConflict ?? widget.adoptionConflicts.firstOrNull;
    final volume = widget.volume;
    final hasHistory = widget.recentWorkouts.isNotEmpty;
    // The floating tab bar's band (from the shell): the page scrolls under
    // the glass and its end clears the bar like the design (150 px at 102).
    final navInset = MediaQuery.paddingOf(context).bottom;
    const gap = SizedBox(height: 14);
    return ColoredBox(
      color: t.bg,
      child: SingleChildScrollView(
        key: const PageStorageKey('training-scroll'),
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          20,
          TabChrome.topInset(context),
          20,
          navInset + 48,
        ),
        // Own layer: scrolling moves the recorded page instead of
        // re-recording it every frame.
        child: RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
          children: livelyStagger([
              _header(context, plan),
              gap,
              if (conflict != null) ...[
                _notice(
                  context,
                  l10n.trainingAdoptionReviewBody(conflict.title),
                  icon: AppIcons.syncProblem,
                  action: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SoftPillButton(
                        key: const ValueKey('training-review-adoption'),
                        onTap: _reviewingAdoption || _deleting
                            ? null
                            : () => _reviewAdoption(conflict),
                        label: l10n.trainingAdoptionReviewAction,
                      ),
                      if (widget.onDiscardAdoption != null)
                        SoftPillButton(
                          key: const ValueKey('training-discard-adoption'),
                          onTap: _reviewingAdoption || _deleting
                              ? null
                              : () => _discardAdoption(conflict),
                          label: l10n.trainingAdoptionDiscardAction,
                          tone: SoftPillTone.danger,
                        ),
                    ],
                  ),
                ),
                gap,
              ],
              if (widget.hasActiveSession) ...[
                _notice(
                  context,
                  l10n.trainingPageInProgress,
                  icon: AppIcons.pauseCircle,
                  // A durable checkpoint can outlive the local plan list.
                  // Keep Resume reachable when no card offers it.
                  action: plan == null || selectedConflict != null
                      ? _resumeAction(context)
                      : null,
                ),
                gap,
              ],
              if (widget.loadFailed) ...[
                CalmState(
                  key: const ValueKey('training-load-error'),
                  card: true,
                  icon: AppIcons.cloudOff,
                  text: l10n.trainingPageLoadError,
                  actions: [
                    SoftPillButton(
                      onTap: widget.onRetry,
                      icon: AppIcons.refresh,
                      label: l10n.trainingPageRetry,
                    ),
                  ],
                ),
                gap,
              ],
              if (widget.historyLoadFailed) ...[
                CalmState(
                  key: const ValueKey('training-history-load-error'),
                  card: true,
                  icon: AppIcons.cloudOff,
                  text: l10n.trainingHistoryRootLoadError,
                  actions: [
                    if (widget.onRetryHistory case final retry?)
                      SoftPillButton(
                        key: const ValueKey('training-history-retry'),
                        onTap: retry,
                        icon: AppIcons.refresh,
                        label: l10n.trainingPageRetry,
                      ),
                  ],
                ),
                gap,
              ],
              if (widget.week case final week?) ...[
                TrainingWeekCard(
                  key: const ValueKey('training-week'),
                  week: week,
                  target: plan?.sessionsPerWeek,
                ),
                gap,
              ],
              if (plan != null && next != null && upNext != null)
                _workoutCard(context, plan, next, upNext, selectedConflict)
              else if (widget.loading)
                _loadingState(context)
              else if (!widget.loadFailed)
                _empty(context),
              if (plan != null && upNext != null) ...[
                const SizedBox(height: 20),
                _quickStart(context, plan, upNext),
              ] else if (widget.loading || widget.loadFailed) ...[
                // Bundled plans and demos are available even while offline.
                if (widget.loading) gap,
                TrainingQuickGrid(tiles: _browseTiles(context)),
              ],
              if (volume != null &&
                  (hasHistory || volume.weeks.any((w) => w.volumeKg > 0))) ...[
                gap,
                TrainingVolumeCard(
                  key: const ValueKey('training-volume'),
                  trend: volume,
                ),
              ],
              if (hasHistory) ...[
                gap,
                TrainingRecentSection(
                  key: const ValueKey('training-recent'),
                  workouts: widget.recentWorkouts,
                  onOpen: widget.onOpenWorkout,
                  onOpenAll: widget.onOpenHistory,
                ),
              ],
          ]),
          ),
        ),
      ),
    );
  }

  Widget _resumeAction(BuildContext context) => TrainingStartButton(
    key: const ValueKey('training-resume'),
    label: context.l10n.trainingPageResume,
    onPressed: widget.onResumeWorkout,
  );

  Widget _workoutCard(
    BuildContext context,
    TrainingPlan plan,
    TrainingNextWorkout next,
    TrainingNextWorkout upNext,
    TrainingPlan? selectedConflict,
  ) {
    final t = context.t;
    final l10n = context.l10n;
    final shown = _shown(plan, upNext);
    final workout = shown.workout;
    // Today's finished workout stays named; the card offers the next one.
    final doneToday = next.completedToday && _session == null
        ? next.title
        : null;
    final eyebrow = _session != null
        ? l10n.trainingInProgress
        : identical(shown, upNext)
        ? l10n.trainingNextWorkout
        : l10n.trainingPageWorkoutNumber(shown.workoutIndex + 1);
    final logPlanned = widget.onLogPlannedWorkout;
    final action = selectedConflict != null
        ? TrainingStartButton(
            key: const ValueKey('training-review-adoption-primary'),
            label: l10n.trainingAdoptionReviewAction,
            icon: AppIcons.syncProblem,
            onPressed: _reviewingAdoption
                ? null
                : () => _reviewAdoption(selectedConflict),
          )
        : widget.hasActiveSession
        ? _resumeAction(context)
        : TrainingStartButton(
            key: const ValueKey('training-start'),
            label: l10n.trainingPageStart,
            onPressed: () => widget.onStartWorkout(plan, shown.workoutIndex),
          );
    final stackAction = trainingLargeText(context);
    return TrainingHeroCard(
      key: _cardKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (doneToday != null) ...[
            Row(
              key: const ValueKey('training-done-today'),
              children: [
                StateIcon(
                  AppIcons.checkCircle,
                  on: true,
                  size: AppIconSize.small,
                  color: t.success,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    l10n.trainingDoneTodayLine(doneToday),
                    style: AppType.ui(
                      13,
                      weight: FontWeight.w700,
                      color: t.success,
                      height: kTrainingLine,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          TrainingWorkoutBrief(
            eyebrow: eyebrow,
            shown: shown,
            session: _session,
          ),
          if (_session case final saved?) ...[
            const SizedBox(height: kSpace12),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                key: const ValueKey('training-resume-progress'),
                value: saved.completedSets.length / saved.totalSets,
                borderRadius: BorderRadius.circular(rPill),
                color: t.progressAccent,
                backgroundColor: t.arcTrack,
              ),
            ),
          ],
          if (workout.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              workout.description,
              style: AppType.ui(13, color: t.ink2, height: 1.45),
            ),
          ],
          const SizedBox(height: kSpace16),
          // At large text the round menu button would squeeze the label
          // to "Start workou|t"; it moves under the full-width action.
          Flex(
            direction: stackAction ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: stackAction
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.center,
            children: [
              if (stackAction) action else Expanded(child: action),
              const SizedBox(width: 10, height: 10),
              Builder(
                builder: (anchor) => TrainingRoundButton(
                  key: const ValueKey('training-plan-menu'),
                  icon: AppIcons.tune,
                  semanticLabel: l10n.trainingPageMore,
                  busy: _deleting,
                  onTap: _deleting ? null : () => _planMenu(anchor, plan),
                ),
              ),
            ],
          ),
          // One session at a time: a saved session offers Resume only.
          if (logPlanned != null &&
              selectedConflict == null &&
              !widget.hasActiveSession) ...[
            const SizedBox(height: 6),
            EatovaTextAction(
              buttonKey: const ValueKey('training-log-done'),
              onTap: () => logPlanned(plan, shown.workoutIndex),
              icon: AppIcons.checkCircle,
              label: l10n.trainingLogAsDone,
            ),
          ],
          const SizedBox(height: kSpace12),
          TrainingExerciseRows(
            key: ValueKey('training-rows-${plan.id}'),
            exercises: shown.exercises,
          ),
        ],
      ),
    );
  }

  List<Widget> _browseTiles(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return [
      TrainingQuickTile(
        key: const ValueKey('training-open-templates'),
        icon: const Icon(AppIcons.folderCopy),
        label: l10n.trainingTemplateQuick,
        semanticLabel: l10n.demoPlansTitle,
        tint: t.accentTintStrong,
        ink: t.accentText,
        onTap: _browseTemplates,
      ),
      TrainingQuickTile(
        key: const ValueKey('training-open-exercises'),
        icon: const Icon(AppIcons.exerciseDemo),
        label: l10n.exerciseLibraryTitle,
        semanticLabel: l10n.trainingExerciseBrowse,
        tint: t.activityTint,
        ink: t.activityInk,
        onTap: () => showExerciseLibrary(context),
      ),
    ];
  }

  Widget _quickStart(
    BuildContext context,
    TrainingPlan plan,
    TrainingNextWorkout upNext,
  ) {
    final t = context.t;
    final l10n = context.l10n;
    final discuss = widget.onDiscussPlan;
    final log = widget.onLogWorkout;
    final coachLog = widget.onOpenCoachLog;
    final shown = _shown(plan, upNext).workoutIndex;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: HeadingSemantics(
            level: 2,
            child: Text(
              l10n.trainingQuickStartTitle,
              style: AppType.display(
                20,
                weight: FontWeight.w700,
                color: t.ink,
                letterSpacing: -0.2,
                height: kTrainingLine,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        TrainingQuickGrid(
          tiles: [
            // The header + creates plans; this slot logs a finished workout.
            if (log != null)
              TrainingQuickTile(
                key: const ValueKey('training-quick-log'),
                icon: const Icon(AppIcons.editNote),
                label: l10n.trainingLogQuick,
                semanticLabel: l10n.trainingLogTitle,
                tint: t.accentTintStrong,
                ink: t.accentText,
                onTap: log,
              ),
            // A saved session owns the card until it is resumed or ended.
            if (plan.workouts.length > 1 && !widget.hasActiveSession)
              Builder(
                builder: (anchor) => TrainingQuickTile(
                  key: const ValueKey('training-quick-workouts'),
                  icon: const Icon(AppIcons.formatListNumbered),
                  label: l10n.trainingQuickWorkouts,
                  semanticLabel: l10n.trainingQuickChooseWorkout,
                  tint: t.activityTint,
                  ink: t.activityInk,
                  onTap: () => _chooseWorkout(anchor, plan, shown),
                ),
              ),
            TrainingQuickTile(
              key: const ValueKey('training-open-plans'),
              icon: const Icon(AppIcons.menuBook),
              label: l10n.trainingStudioPlans,
              tint: t.carbsSurface,
              ink: t.carbsInk,
              onTap: () => _choosePlan(context),
            ),
            TrainingQuickTile(
              key: const ValueKey('training-discuss-plan'),
              icon: const AppIcon(AppSymbol.coach),
              label: l10n.trainingQuickCoach,
              tint: t.proteinSurface,
              ink: t.proteinInk,
              onTap: discuss != null ? () => discuss(plan) : widget.onOpenCoach,
            ),
            ..._browseTiles(context),
          ],
        ),
        if (coachLog != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: EatovaTextAction(
              buttonKey: const ValueKey('training-log-coach'),
              onTap: coachLog,
              icon: AppIcons.mic,
              label: l10n.trainingLogTellCoach,
            ),
          ),
        ],
      ],
    );
  }

  /// A notice as an icon row: the glyph in an accent tile beside the text,
  /// its actions under the text.
  Widget _notice(
    BuildContext context,
    String text, {
    required IconData icon,
    Widget? action,
  }) {
    final t = context.t;
    // From 1.5x text the tile gives its width to the text.
    final large = MediaQuery.textScalerOf(context).scale(16) > 24;
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!large) ...[
            IconBadge(icon: icon, tone: IconBadgeTone.accent),
            const SizedBox(width: kRowLeadingGap),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Centred on the tile while the text is one line.
                Padding(
                  padding: EdgeInsets.only(top: large ? 0 : 9),
                  child: Text(
                    text,
                    style: AppType.ui(14, color: t.ink, height: 1.45),
                  ),
                ),
                if (action != null) ...[const SizedBox(height: 12), action],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The plans are on their way: the next-workout card in outline, so the
  /// real one replaces it without a jump. Static; one spoken label.
  Widget _loadingState(BuildContext context) {
    final t = context.t;
    Widget exercise(double name, double meta) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: IconButtonSize.large.target,
            height: IconButtonSize.large.target,
            decoration: BoxDecoration(
              color: t.tile,
              borderRadius: BorderRadius.circular(rControl),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBar(widthFactor: name),
                const SizedBox(height: 8),
                SkeletonBar(widthFactor: meta, height: 10),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      key: const ValueKey('training-loading'),
      container: true,
      label: context.l10n.trainingPageLoading,
      child: ExcludeSemantics(
        child: TrainingHeroCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SkeletonBar(widthFactor: 0.3, height: 10),
              const SizedBox(height: 14),
              const SkeletonBar(widthFactor: 0.72, height: 26),
              const SizedBox(height: 14),
              const SkeletonBar(widthFactor: 0.46),
              const SizedBox(height: kSpace16),
              Container(
                height: kPrimaryButtonHeight,
                decoration: BoxDecoration(
                  color: t.tile,
                  borderRadius: BorderRadius.circular(rButton),
                ),
              ),
              const SizedBox(height: kSpace12),
              exercise(0.5, 0.34),
              exercise(0.42, 0.3),
              exercise(0.58, 0.36),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return Column(
      key: const ValueKey('training-empty'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrainingTemplateWelcome(onBrowse: _browseTemplates),
        const SizedBox(height: 14),
        TrainingQuickGrid(
          tiles: [
            TrainingQuickTile(
              key: const ValueKey('training-empty-coach'),
              icon: const AppIcon(AppSymbol.coach),
              label: l10n.trainingPageCoach,
              tint: t.proteinSurface,
              ink: t.proteinInk,
              onTap: widget.onOpenCoach,
            ),
            TrainingQuickTile(
              key: const ValueKey('training-empty-create'),
              icon: const Icon(AppIcons.edit),
              label: l10n.trainingPageCreate,
              tint: t.accentTintStrong,
              ink: t.accentText,
              onTap: () => _edit(context),
            ),
          ],
        ),
        // A finished workout needs no plan.
        if (widget.onLogWorkout case final log?) ...[
          const SizedBox(height: 6),
          EatovaTextAction(
            buttonKey: const ValueKey('training-empty-log'),
            onTap: log,
            icon: AppIcons.editNote,
            label: l10n.trainingLogTitle,
          ),
        ],
        if (widget.onOpenCoachLog case final coachLog?) ...[
          if (widget.onLogWorkout == null) const SizedBox(height: 6),
          EatovaTextAction(
            buttonKey: const ValueKey('training-empty-log-coach'),
            onTap: coachLog,
            icon: AppIcons.mic,
            label: l10n.trainingLogTellCoach,
          ),
        ],
      ],
    );
  }

  Widget _header(BuildContext context, TrainingPlan? plan) => LayoutBuilder(
    key: TabChrome.headerKey,
    builder: (context, constraints) {
      final t = context.t;
      final l10n = context.l10n;
      final titleStyle = AppType.pageTitle(t.ink);
      final painter = TextPainter(
        text: TextSpan(text: l10n.trainingPageTitle, style: titleStyle),
        textDirection: Directionality.of(context),
        textScaler: AppType.pageTitleScaler(context),
      )..layout();
      final titleWidth = painter.width;
      painter.dispose();
      final actionsWidth =
          HeaderIconButton.size +
          (widget.onOpenHistory != null ? HeaderIconButton.size + 8 : 0);
      final inline = titleWidth + 12 + actionsWidth <= constraints.maxWidth;
      final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (plan != null) ...[
            Text(
              plan.title,
              key: const ValueKey('training-plan-title'),
              style: AppType.ui(
                14,
                weight: FontWeight.w600,
                color: t.ink2,
                height: kTrainingLine,
              ),
            ),
            const SizedBox(height: 2),
          ],
          HeadingSemantics(
            level: 1,
            child: Text(
              l10n.trainingPageTitle,
              style: titleStyle,
              textScaler: AppType.pageTitleScaler(context),
            ),
          ),
        ],
      );
      final actions = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.onOpenHistory != null) ...[
            HeaderIconButton(
              key: const ValueKey('training-open-history'),
              icon: AppIcons.history,
              semanticLabel: l10n.trainingHistoryTitle,
              onTap: widget.onOpenHistory,
            ),
            const SizedBox(width: 8),
          ],
          HeaderIconButton(
            key: const ValueKey('training-create'),
            icon: AppIcons.add,
            semanticLabel: l10n.trainingPageCreateTitle,
            onTap: () => _edit(context),
          ),
        ],
      );
      return inline
          ? Row(
              children: [
                Expanded(child: heading),
                const SizedBox(width: 12),
                actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, const SizedBox(height: 12), actions],
            );
    },
  );
}
