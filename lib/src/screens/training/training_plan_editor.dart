import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/coach_training_proposal.dart';
import '../../models/number_input.dart';
import '../../models/training_plan.dart';
import '../../services/sync_error_messages.dart';
import '../../services/uuid.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/common/app_snack.dart';
import '../../widgets/common/decimal_text.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import 'training_exercise_list.dart';
import 'training_menu.dart';
import 'training_overview_widgets.dart' show TrainingMetaItem;

part 'training_plan_fields.dart';

/// Draft review and editing never persist data before the explicit save action.
Future<bool> showTrainingPlanEditor(
  BuildContext context, {
  CoachTrainingProposal? initialDraft,
  required Future<SyncDelivery> Function(CoachTrainingProposal) onSave,
  String? submitLabel,
  String? explanation,
  String? Function()? confirmationMessage,
}) async =>
    await showEatovaSheet<bool>(
      context,
      _TrainingPlanEditor(
        initialDraft: initialDraft,
        onSave: onSave,
        submitLabel: submitLabel,
        explanation: explanation,
        confirmationMessage: confirmationMessage,
      ),
      dragHandle: false,
      enableDrag: false,
    ) ??
    false;

class _TrainingPlanEditor extends StatefulWidget {
  const _TrainingPlanEditor({
    this.initialDraft,
    required this.onSave,
    this.submitLabel,
    this.explanation,
    this.confirmationMessage,
  });

  final CoachTrainingProposal? initialDraft;
  final Future<SyncDelivery> Function(CoachTrainingProposal) onSave;
  final String? submitLabel;
  final String? explanation;
  final String? Function()? confirmationMessage;

  @override
  State<_TrainingPlanEditor> createState() => _TrainingPlanEditorState();
}

class _TrainingPlanEditorState extends State<_TrainingPlanEditor> {
  late final _PlanText _title;
  late final _PlanText _description;
  late final _PlanText _goal;

  /// Empty means no weekly target.
  late final _PlanText _sessions;
  late final List<_WorkoutFields> _workouts;
  late bool _editing;
  bool _dirty = false;
  bool _busy = false;
  bool _closing = false;
  String? _error;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    _editing = draft == null;
    _title = _PlanText(
      draft?.title ?? '',
      TrainingLimits.titleMaxLength,
      required: true,
    );
    _description = _PlanText(
      draft?.description ?? '',
      TrainingLimits.descriptionMaxLength,
    );
    _goal = _PlanText(draft?.goal ?? '', TrainingLimits.goalMaxLength);
    _sessions = _PlanText(
      '${draft?.sessionsPerWeek ?? ''}',
      TrainingLimits.sessionsPerWeekMax,
      min: 1,
      optional: true,
    );
    _workouts =
        draft?.workouts.map(_WorkoutFields.new).toList() ??
        [_WorkoutFields(null)];
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final value in [_title, _description, _goal, _sessions]) {
      value.dispose();
    }
    for (final workout in _workouts) {
      workout.dispose();
    }
    super.dispose();
  }

  Iterable<_PlanText> get _values sync* {
    yield* [_title, _description, _goal, _sessions];
    for (final workout in _workouts) {
      yield* workout.values;
    }
  }

  void _changed() => setState(() {
    _dirty = true;
    _error = null;
  });

  Future<void> _close() async {
    if (_busy || _closing) return;
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    _closing = true;
    final l10n = context.l10n;
    final discard = await confirmDiscardChanges(
      context,
      title: l10n.trainingPageDiscardTitle,
      body: l10n.trainingPageDiscardBody,
      confirmLabel: l10n.trainingPageDiscard,
      keepLabel: l10n.trainingPageKeepEditing,
      dialogKey: const ValueKey('training-discard-dialog'),
      confirmKey: const ValueKey('training-discard-confirm'),
    );
    _closing = false;
    if (mounted && discard) finishOwnRoute(context, false);
  }

  Future<void> _save() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final l10n = context.l10n;
    var valid = true;
    for (final value in _values) {
      value.error = value.validate(l10n);
      if (value.error != null) valid = false;
    }
    if (!valid) {
      setState(() {
        _editing = true;
        _error = l10n.trainingPageInvalid;
      });
      return;
    }
    late final CoachTrainingProposal draft;
    try {
      draft = CoachTrainingProposal(
        title: _title.controller.text,
        description: _description.controller.text,
        goal: _goal.controller.text,
        workouts: _workouts.map((workout) => workout.build()).toList(),
        sessionsPerWeek: _sessions.optionalNumber,
      );
    } on FormatException {
      setState(() => _error = l10n.trainingPageContentLimit);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final delivery = await widget.onSave(draft);
      if (!mounted) return;
      showAppSnack(
        context,
        widget.confirmationMessage?.call() ??
            deliveryHint(l10n.trainingPageSaved, delivery, l10n),
      );
      finishOwnRoute(context, true);
    } catch (_) {
      if (mounted) setState(() => _error = l10n.trainingPageSaveError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 400;
        final scrollHeader = constraints.maxHeight < 280;
        final title = _editing
            ? (widget.initialDraft == null
                  ? l10n.trainingPageCreateTitle
                  : l10n.trainingPageEditTitle)
            : l10n.trainingPageReviewTitle;
        final header = _header(context, title, compact: compact);
        return PopScope(
          canPop: !_busy && !_dirty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _close();
          },
          child: SheetDismissGuard(
            // Own the gesture from pointer-down; dirty/busy may change mid-drag.
            active: true,
            followDrag: true,
            onDismissAttempt: _close,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SheetHandle(),
                Visibility(
                  visible: !scrollHeader,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 18, 12),
                    child: header,
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    key: const ValueKey('training-editor-scroll'),
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Visibility(visible: scrollHeader, child: header),
                        if (compact) ...[
                          HeadingSemantics(
                            level: 1,
                            child: Text(
                              title,
                              style: AppType.display(
                                24,
                                color: t.ink,
                                height: 1.15,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (widget.explanation case final explanation?) ...[
                          Text(
                            explanation,
                            style: AppType.ui(14, color: t.ink2, height: 1.45),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_editing)
                          ..._editFields(context)
                        else
                          ..._review(context),
                      ],
                    ),
                  ),
                ),
                // A failed save can add several lines while the keyboard
                // is open. Keep Save and a field in reach at the same time.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.45,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    reverse: true,
                    child: _footer(context),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SignalNote(
                  _error!,
                  tone: t.danger,
                  icon: AppIcons.error,
                  boxed: true,
                  liveRegion: true,
                ),
              ),
            PrimaryActionButton(
              key: const ValueKey('training-editor-save'),
              label: _busy
                  ? l10n.trainingPageSaving
                  : widget.submitLabel ?? l10n.trainingPageSave,
              busy: _busy,
              onTap: _busy ? null : _save,
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String title, {required bool compact}) {
    final close = SheetCloseButton(
      buttonKey: const ValueKey('training-editor-close'),
      onTap: _busy ? null : _close,
      tooltip: context.l10n.trainingPageClose,
    );
    if (compact) {
      return Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.trainingPageTitle,
              style: AppType.ui(
                15,
                weight: FontWeight.w600,
                color: context.t.ink,
              ),
            ),
          ),
          close,
        ],
      );
    }
    final style = sheetTitleStyle(context.t);
    final heading = HeadingSemantics(
      level: 1,
      child: Text(title, style: style),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        var inline = true;
        for (final word in title.split(RegExp(r'\s+'))) {
          final measure = TextPainter(
            text: TextSpan(text: word, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          if (measure.width > constraints.maxWidth - 56) inline = false;
          measure.dispose();
        }
        // Title and close only, like Log workout and Plan with Coach.
        return inline
            ? Row(
                children: [
                  Expanded(child: heading),
                  const SizedBox(width: 8),
                  close,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(alignment: Alignment.centerRight, child: close),
                  heading,
                ],
              );
      },
    );
  }

  void _beginEditing() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  List<Widget> _review(BuildContext context) {
    final draft = widget.initialDraft!;
    final t = context.t;
    final l10n = context.l10n;
    return [
      Text(
        l10n.trainingPageReviewBody,
        style: AppType.ui(14, color: t.ink2, height: 1.45),
      ),
      const SizedBox(height: 20),
      Text(draft.title, style: AppType.display(26, color: t.ink)),
      if (draft.description.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(
          draft.description,
          style: AppType.ui(14, color: t.ink2, height: 1.45),
        ),
      ],
      // Goal and weekly sessions as the workout card's meta line.
      if (draft.goal.isNotEmpty || draft.sessionsPerWeek != null) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            if (draft.goal.isNotEmpty)
              TrainingMetaItem(icon: AppIcons.flag, text: draft.goal),
            if (draft.sessionsPerWeek case final sessions?)
              TrainingMetaItem(
                key: const ValueKey('training-editor-review-sessions'),
                icon: AppIcons.calendar,
                text: l10n.trainingPageSessionsPerWeekValue(sessions),
              ),
          ],
        ),
      ],
      const SizedBox(height: 16),
      SoftPillButton(
        key: const ValueKey('training-editor-edit'),
        onTap: _busy ? null : _beginEditing,
        icon: AppIcons.edit,
        label: l10n.trainingPageEdit,
      ),
      for (var i = 0; i < draft.workouts.length; i++) ...[
        const SizedBox(height: 20),
        Text(
          l10n.trainingPageWorkoutNumber(i + 1),
          style: AppType.ui(13, color: t.ink2),
        ),
        const SizedBox(height: 6),
        SectionHeading(title: draft.workouts[i].title),
        if (draft.workouts[i].description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              draft.workouts[i].description,
              style: AppType.ui(14, color: t.ink2, height: 1.45),
            ),
          ),
        TrainingExerciseList(exercises: draft.workouts[i].exercises),
      ],
    ];
  }

  Widget _field(
    _PlanText value,
    String label,
    String key, {
    String? hint,
    int lines = 1,
  }) => Focus(
    canRequestFocus: false,
    onFocusChange: (focused) {
      if (!focused && mounted) {
        setState(() => value.error = value.validate(context.l10n));
      }
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            label,
            style: AppType.ui(
              13,
              color: context.t.ink2,
              weight: FontWeight.w500,
            ),
          ),
        ),
        SheetField(
          key: ObjectKey(value),
          fieldKey: ValueKey(key),
          label: null,
          semanticLabel: label,
          hint: hint ?? label,
          controller: value.controller,
          enabled: !_busy,
          maxLines: lines,
          keyboardType: value.min == null
              ? (lines > 1 ? TextInputType.multiline : TextInputType.text)
              : TextInputType.number,
          // Four digits cover every bound (3600 s); separators pass through
          // to [_PlanText.validate] instead of being dropped by `digitsOnly`.
          inputFormatters: value.min == null
              ? null
              : const [DigitBudgetFormatter(4)],
          errorText: value.error,
          onChanged: (_) {
            if (value.error != null) value.error = value.validate(context.l10n);
            _changed();
          },
        ),
      ],
    ),
  );

  List<Widget> _editFields(BuildContext context) {
    final l10n = context.l10n;
    return [
      if (widget.initialDraft == null) ...[
        Text(
          l10n.trainingCreateIntro,
          style: AppType.ui(14, color: context.t.ink2, height: 1.45),
        ),
        const SizedBox(height: 22),
      ],
      _field(
        _title,
        l10n.trainingPagePlanName,
        'training-editor-title',
        hint: l10n.trainingPagePlanNameHint,
      ),
      _field(
        _description,
        l10n.trainingPageDescription,
        'training-editor-description',
        hint: l10n.trainingPageDescriptionHint,
        lines: 2,
      ),
      _field(
        _goal,
        l10n.trainingPageGoal,
        'training-editor-goal',
        hint: l10n.trainingPageNotesHint,
      ),
      _field(
        _sessions,
        l10n.trainingPageSessionsPerWeek,
        'training-editor-sessions',
        hint: l10n.trainingPageSessionsPerWeekHint,
      ),
      const SizedBox(height: 8),
      for (var i = 0; i < _workouts.length; i++) _workoutFields(context, i),
      CreationAddButton(
        key: const ValueKey('training-editor-add-workout'),
        onPressed: _busy || _workouts.length >= TrainingLimits.workoutsMax
            ? null
            : () {
                _workouts.add(_WorkoutFields(null));
                _changed();
              },
        label: l10n.trainingPageAddWorkout,
      ),
    ];
  }

  Widget _workoutFields(BuildContext context, int index) {
    final workout = _workouts[index];
    final l10n = context.l10n;
    return Column(
      key: ObjectKey(workout),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              // 8 px down, so the menu's 48 px target (fully inside the row)
              // centres on the 32 px number tile.
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: CreationSectionHeading(
                  number: index + 1,
                  title: l10n.trainingPageWorkoutNumber(index + 1),
                  note: l10n.trainingWorkoutIntro,
                ),
              ),
            ),
            if (_workouts.length > 1)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: _orderMenu(
                  keyPrefix: 'training-editor-workout-$index',
                  title: l10n.trainingPageWorkoutNumber(index + 1),
                  removeLabel: l10n.trainingPageRemoveWorkout,
                  index: index,
                  count: _workouts.length,
                  move: (target) {
                    _workouts.removeAt(index);
                    _workouts.insert(target, workout);
                    _changed();
                  },
                  remove: () {
                    _workouts.removeAt(index);
                    workout.dispose();
                    _changed();
                  },
                ),
              ),
          ],
        ),
        _field(
          workout.title,
          l10n.trainingPageWorkoutName,
          'training-editor-workout-$index-title',
          hint: l10n.trainingPageWorkoutNameHint,
        ),
        _field(
          workout.description,
          l10n.trainingPageWorkoutNotes,
          'training-editor-workout-$index-description',
          hint: l10n.trainingPageNotesHint,
          lines: 2,
        ),
        for (var j = 0; j < workout.exercises.length; j++)
          _exerciseFields(context, index, j),
        CreationAddButton(
          key: ValueKey('training-editor-add-exercise-$index'),
          onPressed:
              _busy || workout.exercises.length >= TrainingLimits.exercisesMax
              ? null
              : () {
                  workout.exercises.add(_ExerciseFields(null));
                  _changed();
                },
          label: l10n.trainingPageAddExercise,
        ),
        const SizedBox(height: 22),
      ],
    );
  }

  Widget _exerciseFields(BuildContext context, int workoutIndex, int index) {
    final exercises = _workouts[workoutIndex].exercises;
    final exercise = exercises[index];
    final l10n = context.l10n;
    final prefix = 'training-editor-exercise-$workoutIndex-$index';
    final title = exercise.name.controller.text.trim().isEmpty
        ? l10n.trainingPageExerciseNumber(index + 1)
        : exercise.name.controller.text;
    return Padding(
      key: ObjectKey(exercise),
      padding: const EdgeInsets.only(bottom: 14),
      child: _ExerciseCard(
        toggleKey: ValueKey('$prefix-toggle'),
        number: index + 1,
        title: title,
        menu: exercises.length > 1
            ? _orderMenu(
                keyPrefix: prefix,
                title: title,
                removeLabel: l10n.trainingPageRemoveExercise,
                index: index,
                count: exercises.length,
                move: (target) {
                  exercises.removeAt(index);
                  exercises.insert(target, exercise);
                  _changed();
                },
                remove: () {
                  exercises.removeAt(index);
                  exercise.dispose();
                  _changed();
                },
              )
            : null,
        children: [
          _field(
            exercise.name,
            l10n.trainingPageExerciseName,
            '$prefix-name',
            hint: l10n.trainingPageExerciseNameHint,
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final timed in [false, true])
                // The app's selection chip, held to the 44 px touch floor.
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: FilterChipPill(
                    key: ValueKey('$prefix-${timed ? 'time' : 'reps'}'),
                    selected: timed == exercise.timed,
                    label: timed
                        ? l10n.trainingPageTimed
                        : l10n.trainingPageRepetitions,
                    onTap: _busy
                        ? null
                        : () {
                            exercise.timed = timed;
                            _changed();
                          },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          CreationFieldGrid(
            children: [
              _field(exercise.sets, l10n.trainingPageSets, '$prefix-sets'),
              if (exercise.timed)
                _field(
                  exercise.duration,
                  l10n.trainingPageDuration,
                  '$prefix-duration',
                )
              else
                _field(
                  exercise.reps,
                  l10n.trainingPageReps,
                  '$prefix-repetitions',
                ),
              _field(exercise.rest, l10n.trainingPageRest, '$prefix-rest'),
            ],
          ),
          _field(
            exercise.notes,
            l10n.trainingPageExerciseNotes,
            '$prefix-notes',
            hint: l10n.trainingPageNotesHint,
            lines: 2,
          ),
        ],
      ),
    );
  }

  /// The ⋯ menu of a workout or exercise (the app's MenuRow entries): move
  /// up or down where there is room, and remove; only shown while there are
  /// at least two.
  Widget _orderMenu({
    required String keyPrefix,
    required String title,
    required String removeLabel,
    required int index,
    required int count,
    required ValueChanged<int> move,
    required VoidCallback remove,
  }) {
    final l10n = context.l10n;
    return TrainingMenuButton<String>(
      key: ValueKey('$keyPrefix-menu'),
      semanticLabel: l10n.trainingPageItemOptions(title),
      enabled: !_busy,
      target: 48,
      onSelected: (value) {
        if (_busy) return;
        switch (value) {
          case 'up':
            move(index - 1);
          case 'down':
            move(index + 1);
          default:
            remove();
        }
      },
      itemBuilder: (context) => [
        if (index > 0)
          eatovaMenuItem(
            key: ValueKey('$keyPrefix-up'),
            value: 'up',
            icon: AppIcons.arrowUpward,
            label: l10n.trainingPageMoveUp,
          ),
        if (index < count - 1)
          eatovaMenuItem(
            key: ValueKey('$keyPrefix-down'),
            value: 'down',
            icon: AppIcons.arrowDownward,
            label: l10n.trainingPageMoveDown,
          ),
        eatovaMenuItem(
          key: ValueKey('$keyPrefix-remove'),
          value: 'remove',
          icon: AppIcons.delete,
          label: removeLabel,
          destructive: true,
        ),
      ],
    );
  }
}

/// One exercise of the editor: a card whose header row (number, name, the
/// optional [menu] and a chevron) folds its fields away. It starts open.
class _ExerciseCard extends StatefulWidget {
  const _ExerciseCard({
    required this.toggleKey,
    required this.number,
    required this.title,
    required this.children,
    this.menu,
  });

  final Key toggleKey;
  final int number;
  final String title;
  final List<Widget> children;

  /// The card's ⋯ menu, just before the chevron.
  final Widget? menu;

  /// Room the menu's 48 px button takes in the header row.
  static const double _menuSlot = 48;

  /// The header's end padding plus the chevron, i.e. where the slot ends.
  static const double _menuEnd = 12 + AppIconSize.standard;

  @override
  State<_ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<_ExerciseCard> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    const motion = Duration(milliseconds: 180);
    final header = Semantics(
      button: true,
      expanded: _open,
      label: widget.title,
      child: InkWell(
        key: widget.toggleKey,
        onTap: () => setState(() => _open = !_open),
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(
                children: [
                  // The exercise order in the app's one number style.
                  StepNumber(widget.number, size: 32),
                  const SizedBox(width: kRowLeadingGap),
                  Expanded(
                    child: Text(widget.title, style: AppType.rowTitle(t.ink)),
                  ),
                  const SizedBox(width: 8),
                  if (widget.menu != null)
                    const SizedBox(width: _ExerciseCard._menuSlot),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: motionDuration(context, motion),
                    curve: kMotionCurve,
                    child: Icon(
                      AppIcons.expandMore,
                      size: AppIconSize.standard,
                      color: t.ink2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final menu = widget.menu;
    // The menu sits over its slot in the toggle row: its own button, next
    // to the fold toggle rather than inside it.
    final head = menu == null
        ? header
        : Stack(
            children: [
              header,
              PositionedDirectional(
                top: 0,
                bottom: 0,
                end: _ExerciseCard._menuEnd,
                width: _ExerciseCard._menuSlot,
                child: Center(child: menu),
              ),
            ],
          );
    return AppCard(
      clip: true,
      // Own ink layer: the card's fill would hide the sheet's ripples.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head,
            maybeAnimatedSize(
              context,
              duration: motion,
              curve: kMotionCurve,
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: widget.children,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}
