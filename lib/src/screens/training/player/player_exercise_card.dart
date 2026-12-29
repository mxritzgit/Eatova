import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../models/training_insights.dart'
    show TrainingProgression, TrainingProgressionKind;
import '../../../models/training_plan.dart';
import '../../../models/training_session.dart';
import '../../../services/training_session_controller.dart';
import '../../../theme/app_tokens.dart';
import '../../../training/exercise_catalog.dart';
import '../../../training/exercise_muscles.dart';
import '../../../widgets/design/design.dart';
import '../training_actual_fields.dart' show formatTrainingWeight;
import '../exercise_demo.dart' show ExerciseIllustration;
import 'player_format.dart';
import 'player_motion.dart';
import 'player_interval.dart';
import 'player_set_row.dart';
import 'puls.dart';

/// The active movement owns the stage and editable log. Other exercises
/// are compact entries, with the most recent set available for undo.
class PlayerExerciseCard extends StatelessWidget {
  const PlayerExerciseCard({
    super.key,
    required this.session,
    required this.exerciseIndex,
    required this.lastTime,
    required this.actions,
    required this.expanded,
    required this.onToggleExpanded,
    required this.notesOpen,
    required this.onToggleNotes,
    required this.rowKey,
    required this.activeValid,
    required this.enabled,
    this.onShowDemo,
    this.restSeconds,
    this.onRestTap,
    this.onTimerChanged,
    this.onOverview,
    required this.move,
    required this.viewportHeight,
    required this.motionActive,
    required this.intervalKey,
    this.copyRevision = 0,
    this.progression,
    this.onApplyProgression,
  });

  final TrainingSessionController session;
  final int exerciseIndex;

  /// Last time's sets of this exercise, ordered by set index.
  final List<TrainingSetActual> lastTime;

  /// The progression hint, shown as a chip while this exercise is active;
  /// only [onApplyProgression] (a tap) takes its value.
  final TrainingProgression? progression;
  final ValueChanged<TrainingProgression>? onApplyProgression;
  final PlayerActions actions;

  /// A done or upcoming card the user opened.
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final bool notesOpen;
  final VoidCallback onToggleNotes;

  /// Stable keys per row, so the player can scroll the active row into view.
  final GlobalKey Function(TrainingSetReference reference) rowKey;

  /// False while a field of the active row holds an invalid value.
  final bool activeValid;
  final bool enabled;
  final VoidCallback? onShowDemo;
  final ExerciseMove? move;
  final double viewportHeight;
  final bool motionActive;
  final int? restSeconds;
  final VoidCallback? onRestTap;
  final ValueChanged<int>? onTimerChanged;
  final VoidCallback? onOverview;
  final Key intervalKey;

  /// Counts Copy last time taps; only the active row receives it, so a row
  /// that stops being active is never force-replaced.
  final int copyRevision;

  TrainingExercise get _exercise => session.workout.exercises[exerciseIndex];

  TrainingSetReference _ref(int set) =>
      TrainingSetReference(exerciseIndex: exerciseIndex, setIndex: set);

  @override
  Widget build(BuildContext context) {
    final sets = [for (var i = 0; i < _exercise.sets; i++) _ref(i)];
    final current = session.activeSet;
    if (current != null && current.exerciseIndex == exerciseIndex) {
      return _active(context, current, sets);
    }
    return _entry(context, sets);
  }

  Widget _active(
    BuildContext context,
    TrainingSetReference current,
    List<TrainingSetReference> sets,
  ) {
    final l = context.l10n;
    final exercise = _exercise;
    final known = move;
    final label = known != null && exercise.name == known.name(l)
        ? known.pulsTitle(l)
        : exercise.name;
    final remaining = sets
        .where((ref) => !session.isCompleted(ref) && !session.isSkipped(ref))
        .length;
    final others = sets.where((ref) => ref != current).toList();
    final count = current.setIndex + 1;
    final pause = restSeconds ?? exercise.restSeconds;
    final rest = enabled ? onRestTap : null;
    final compact = MediaQuery.sizeOf(context).width < 365;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
    final titleStyle = Puls.text(
      compact || label.length > 15 ? 28 : 34,
      weight: FontWeight.w800,
      spacing: -1.35,
      height: 1.12,
    );
    final info = known != null && onShowDemo != null;
    final hint = known?.pulsSubtitle(l);
    return Column(
      key: ValueKey('training-exercise-$exerciseIndex'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _menu(context, current, remaining),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (info && !compact && !largeText && label.length <= 14)
              SizedBox(width: IconButtonSize.compact.target),
            Flexible(
              child: DefaultTextStyle.merge(
                textAlign: TextAlign.center,
                child: HeadingSemantics.wrapping(
                  label,
                  level: 2,
                  style: titleStyle,
                ),
              ),
            ),
            if (info)
              AppIconButton(
                key: ValueKey('training-exercise-info-$exerciseIndex'),
                semanticLabel: l.trainingExerciseDemoFor(exercise.name),
                tone: IconButtonTone.plain,
                size: IconButtonSize.compact,
                onTap: enabled ? onShowDemo : null,
                child: const Icon(AppIcons.info, color: Puls.muted, size: 19),
              ),
          ],
        ),
        if (hint != null)
          Text(
            hint,
            textAlign: TextAlign.center,
            style: Puls.text(13, color: Puls.muted, weight: FontWeight.w500),
          ),
        if (notesOpen && exercise.notes.isNotEmpty) _notes(context),
        const SizedBox(height: kSpace12),
        if (known != null)
          PlayerMotion(
            key: ValueKey('training-exercise-demo-$exerciseIndex'),
            move: known,
            onShowDemo: enabled ? onShowDemo : null,
            height: _stageHeight(context),
            active: motionActive,
            setNumber: count,
            totalSets: exercise.sets,
            restSeconds: pause,
            onRestTap: rest,
          )
        else
          PulsCadence(
            setNumber: count,
            totalSets: exercise.sets,
            restSeconds: pause,
            onRestTap: rest,
          ),
        if (exercise.isTimed)
          PlayerInterval(
            key: intervalKey,
            session: session,
            exercise: exercise,
            onFinish: enabled && activeValid ? actions.complete : null,
          ),
        const SizedBox(height: kSpace8),
        _row(context, current),
        ?_progressionChip(context),
        if (others.isNotEmpty) ...[
          const SizedBox(height: kSpace24),
          _setLog(context, others),
        ],
      ],
    );
  }

  // At normal size, reserve the index, title, caption and editor plus
  // enough room to reach the action above the bottom inset. On shorter
  // screens keep the movement next to its interval and let the list scroll.
  double _stageHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final extra = (scale - 1).clamp(0, 1) * 114;
    final clock = _exercise.isTimed ? 56.0 : 0.0;
    // At accessibility sizes the input tiles stack and require scrolling.
    // Use the area left by the caption for a legible figure. Keep enough
    // room for the interval on starting or resuming a timed set.
    final minHeight = scale > 1.3
        ? (viewportHeight - 190).clamp(142.0, 248.0)
        : 142.0;
    final budget = viewportHeight - 318 - clock - extra;
    // Keep the optional load field on the first screen when possible.
    // Never trade the entire demonstration for it on short displays.
    final load = move?.gear == ExerciseGear.bodyweight
        ? (budget - 212).clamp(0.0, 52.0)
        : 0.0;
    return (budget - load).clamp(minHeight, 458.0);
  }

  Widget _menu(
    BuildContext context,
    TrainingSetReference current,
    int remaining,
  ) {
    final l = context.l10n;
    final exercise = _exercise;
    final count = session.workout.exercises.length;
    return Align(
      child: PopupMenuButton<String>(
        key: ValueKey('training-exercise-menu-$exerciseIndex'),
        position: PopupMenuPosition.under,
        tooltip: l.trainingTimerExerciseOptions(exercise.name),
        enabled: enabled,
        onSelected: (value) {
          // A deadline can expire while the menu is on screen.
          if (session.activeSet != current) return;
          switch (value) {
            case 'overview':
              onOverview?.call();
            case 'notes':
              onToggleNotes();
            case 'skip-set':
              actions.skipSet();
            case 'complete-remaining':
              actions.completeRemaining();
            case 'undo-previous':
              actions.undo();
            case 'skip-exercise':
              actions.skipExercise();
          }
        },
        itemBuilder: (context) => [
          if (onOverview != null)
            eatovaMenuItem(
              key: const ValueKey('training-puls-overview'),
              value: 'overview',
              icon: AppIcons.notes,
              label: l.trainingPulsSequence,
            ),
          if (session.lastCompleted case final previous?
              when session.phase == TrainingSessionPhase.rest &&
                  previous.exerciseIndex != exerciseIndex)
            eatovaMenuItem(
              key: const ValueKey('training-timer-undo-previous'),
              value: 'undo-previous',
              icon: AppIcons.undo,
              label: l.trainingPlayerUndoPrevious,
            ),
          if (exercise.notes.isNotEmpty)
            eatovaMenuItem(
              key: ValueKey('training-exercise-notes-$exerciseIndex'),
              value: 'notes',
              icon: AppIcons.notes,
              label: l.trainingTimerShowNotes,
            ),
          eatovaMenuItem(
            key: const ValueKey('training-timer-skip-set'),
            value: 'skip-set',
            icon: AppIcons.skipNext,
            label: l.trainingTimerNextSet,
          ),
          eatovaMenuItem(
            key: const ValueKey('training-timer-complete-remaining'),
            value: 'complete-remaining',
            icon: AppIcons.doneAll,
            label: l.trainingTimerCompleteRemaining(remaining),
            enabled: activeValid,
          ),
          eatovaMenuItem(
            key: const ValueKey('training-timer-skip-exercise'),
            value: 'skip-exercise',
            icon: AppIcons.redo,
            label: l.trainingTimerSkipExercise,
          ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  l
                      .trainingPulsStep(
                        (exerciseIndex + 1).toString().padLeft(2, '0'),
                        count.toString().padLeft(2, '0'),
                      )
                      .toUpperCase(),
                  key: ValueKey('training-exercise-summary-$exerciseIndex'),
                  semanticsLabel: l.trainingPlayerStep(
                    exerciseIndex + 1,
                    count,
                  ),
                  textAlign: TextAlign.center,
                  style: Puls.text(
                    11,
                    color: Puls.mint,
                    weight: FontWeight.w800,
                    spacing: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: kSpace4),
              const Icon(AppIcons.expandMore, color: Puls.mint, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _notes(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
    child: Text(_exercise.notes, style: AppType.callout(context.t.ink2)),
  );

  Widget _setLog(BuildContext context, List<TrainingSetReference> sets) =>
      PlayerSetLog(
        timed: _exercise.isTimed,
        hasHistory: sets.any((ref) => _lastTimeFor(ref.setIndex) != null),
        children: [for (final ref in sets) _row(context, ref)],
      );

  Widget _entry(BuildContext context, List<TrainingSetReference> sets) {
    final l = context.l10n;
    final t = context.t;
    final exercise = _exercise;
    final done = sets.every(
      (ref) => session.isCompleted(ref) || session.isSkipped(ref),
    );
    final completed = [
      for (final ref in sets)
        if (session.actualFor(ref) case final actual?
            when session.isCompleted(ref))
          actual,
    ];
    // Keep the most recent row editable during the transition to another
    // movement. After rest the completed exercise can be reopened on demand.
    final resting =
        session.phase == TrainingSessionPhase.rest &&
        session.exerciseIndex == exerciseIndex;
    final controls = <Widget>[
      if (exercise.notes.isNotEmpty)
        AppIconButton(
          key: ValueKey('training-exercise-notes-$exerciseIndex'),
          icon: AppIcons.notes,
          semanticLabel: l.trainingTimerShowNotes,
          tone: notesOpen ? IconButtonTone.accent : IconButtonTone.plain,
          selected: notesOpen,
          target: 48,
          onTap: onToggleNotes,
        ),
      if (done && !resting)
        AppIconButton(
          key: ValueKey('training-exercise-expand-$exerciseIndex'),
          icon: expanded ? AppIcons.expandLess : AppIcons.expandMore,
          semanticLabel: expanded
              ? l.trainingTimerHideSets
              : l.trainingTimerShowSets,
          tone: IconButtonTone.plain,
          target: 48,
          onTap: onToggleExpanded,
        ),
    ];
    final wrapControls =
        controls.length > 1 &&
        (MediaQuery.sizeOf(context).width < 362 ||
            MediaQuery.textScalerOf(context).scale(16) > 22);
    return Padding(
      key: ValueKey('training-exercise-$exerciseIndex'),
      padding: const EdgeInsets.symmetric(
        vertical: kSpace12,
        horizontal: kSpace4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (move case final known? when onShowDemo != null)
                _Preview(
                  key: ValueKey('training-exercise-demo-$exerciseIndex'),
                  move: known,
                  label: l.trainingExerciseDemoFor(exercise.name),
                  onTap: enabled ? onShowDemo : null,
                  done: done && completed.isNotEmpty,
                )
              else
                _IndexBadge(
                  number: exerciseIndex + 1,
                  done: done && completed.isNotEmpty,
                ),
              const SizedBox(width: kSpace12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HeadingSemantics.wrapping(
                      exercise.name,
                      level: 3,
                      style: AppType.rowTitle(t.ink),
                    ),
                    const SizedBox(height: kSpace4),
                    Text(
                      done
                          ? doneSummary(exercise, completed, l)
                          : planSummary(exercise, l),
                      key: ValueKey('training-exercise-summary-$exerciseIndex'),
                      style: AppType.subhead(t.ink2),
                    ),
                  ],
                ),
              ),
              if (!wrapControls) ...controls,
            ],
          ),
          if (wrapControls)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: controls),
          if (notesOpen && exercise.notes.isNotEmpty) _notes(context),
          if (expanded || resting) ...[
            const SizedBox(height: kSpace12),
            _setLog(context, sets),
          ],
        ],
      ),
    );
  }

  String _timerLabel(
    BuildContext context,
    PlayerSetButtonKind kind,
    bool gettingReady,
  ) {
    final l = context.l10n;
    if (kind == PlayerSetButtonKind.start) {
      final paused =
          session.phase != TrainingSessionPhase.rest &&
          session.remaining < session.phaseDuration;
      return paused ? l.trainingTimerResume : l.trainingPlayerStartTimer;
    }
    return session.isRunning && !gettingReady
        ? l.trainingTimerDoneEarly
        : l.trainingPlayerComplete;
  }

  Widget _row(BuildContext context, TrainingSetReference ref) {
    final isActive = session.activeSet == ref;
    final state = session.isCompleted(ref)
        ? PlayerSetState.done
        : session.isSkipped(ref)
        ? PlayerSetState.skipped
        : isActive
        ? PlayerSetState.active
        : PlayerSetState.upcoming;
    final exercise = _exercise;
    final timedIdle =
        exercise.isTimed &&
        (session.phase == TrainingSessionPhase.rest ||
            (!session.isRunning && session.remaining > Duration.zero));
    final kind = switch (state) {
      PlayerSetState.done =>
        ref == session.lastCompleted
            ? PlayerSetButtonKind.undo
            : PlayerSetButtonKind.done,
      PlayerSetState.skipped => PlayerSetButtonKind.skipped,
      PlayerSetState.upcoming => PlayerSetButtonKind.locked,
      PlayerSetState.active =>
        timedIdle ? PlayerSetButtonKind.start : PlayerSetButtonKind.complete,
    };
    // Right after ▶ the same button is ✓: it waits out the get-ready, as
    // Done early does, so a double tap never logs a set that did not run.
    final gettingReady = isActive && session.getReadyRemaining > Duration.zero;
    return KeyedSubtree(
      key: ValueKey(ref),
      child: PlayerSetRow(
        reference: ref,
        actionAnchor: isActive ? rowKey(ref) : null,
        move: move,
        restSeconds: restSeconds,
        onRestTap: enabled && isActive ? onRestTap : null,
        timerSeconds: exercise.durationSeconds,
        onTimerChanged: enabled && isActive && session.canSetTimer
            ? onTimerChanged
            : null,
        intervalAction: isActive && exercise.isTimed
            ? _timerLabel(context, kind, gettingReady)
            : null,
        exercise: exercise,
        state: state,
        reps: session.shownReps(ref),
        weightKg: session.shownWeight(ref),
        button: kind,
        actions: actions,
        lastTime: _lastTimeFor(ref.setIndex),
        enabled: enabled,
        replaceRevision: isActive ? copyRevision : null,
        // A running rest lights its Skip; the ✓ waits in the accent tint.
        buttonLit: session.phase != TrainingSessionPhase.rest,
        buttonEnabled: !gettingReady && (!isActive || activeValid),
        onConfirmLegacy:
            enabled &&
                state == PlayerSetState.done &&
                exercise.isTimed &&
                session.actualFor(ref) == null
            ? () => actions.editCompleted(ref, null, null)
            : null,
      ),
    );
  }

  /// "Step up: 82.5 kg" (T3); none for a hold, which changes nothing. It
  /// stays selected once taken, so the rows never jump under the ✓.
  Widget? _progressionChip(BuildContext context) {
    final hint = progression;
    final apply = onApplyProgression;
    if (hint == null || apply == null) return null;
    if (hint.kind == TrainingProgressionKind.hold) return null;
    final l = context.l10n;
    final weight = hint.weightKg;
    final value = weight != null
        ? l.trainingHistoryWeightValue(formatTrainingWeight(weight, l))
        : l.trainingProgressionReps(hint.reps!);
    final taken = weight != null
        ? session.actualWeightKg == weight
        : session.actualReps == hint.reps;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilterChipPill(
          key: ValueKey('training-progression-$exerciseIndex'),
          label: switch (hint.kind) {
            TrainingProgressionKind.increase => l.trainingProgressionUp(value),
            TrainingProgressionKind.afterBreak =>
              l.trainingProgressionAfterBreak(value),
            _ => l.trainingProgressionLighter(value),
          },
          icon: hint.kind == TrainingProgressionKind.increase
              ? AppIcons.trendingUp
              : AppIcons.trendingDown,
          selected: taken,
          onTap: enabled ? () => apply(hint) : null,
        ),
      ),
    );
  }

  TrainingSetActual? _lastTimeFor(int setIndex) {
    for (final set in lastTime) {
      if (set.reference.setIndex != setIndex) continue;
      // Timed sets only have a weight to copy. Their duration belongs to
      // the plan and may have changed since that workout.
      if (_exercise.isTimed && set.weightKg == null) return null;
      return set;
    }
    return null;
  }
}

/// An upcoming exercise can be studied without shifting the ledger cursor.
class _Preview extends StatelessWidget {
  const _Preview({
    super.key,
    required this.move,
    required this.label,
    required this.onTap,
    required this.done,
  });
  final ExerciseMove move;
  final String label;
  final VoidCallback? onTap;
  final bool done;
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    onTap: onTap,
    excludeSemantics: true,
    child: Material(
      color: context.t.surf,
      borderRadius: BorderRadius.circular(rControl),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 62,
          height: 58,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: const EdgeInsets.all(3),
                child: ExerciseIllustration(move: move),
              ),
              if (done)
                Align(
                  alignment: AlignmentDirectional.bottomEnd,
                  child: Icon(
                    AppIcons.checkCircle,
                    size: 16,
                    color: context.t.accentText,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _IndexBadge extends StatelessWidget {
  const _IndexBadge({required this.number, required this.done});

  final int number;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return ExcludeSemantics(
      child: Container(
        width: 32,
        height: 32,
        // A fixed circle: at large text the number shrinks to fit inside it
        // instead of breaking into "2 / 0".
        padding: const EdgeInsets.all(4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: done ? t.accentTint : t.tile,
          shape: BoxShape.circle,
        ),
        // The digit in [StepNumber]'s display face, so the order reads in
        // the app's one number style; the fill carries the state.
        child: done
            ? Icon(
                AppIcons.check,
                size: AppIconSize.button,
                color: t.accentText,
              )
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$number',
                  maxLines: 1,
                  style: AppType.display(32 * 0.46, color: t.ink2),
                ),
              ),
      ),
    );
  }
}
