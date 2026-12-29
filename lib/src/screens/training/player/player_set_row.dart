import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../models/training_plan.dart';
import '../../../models/training_session.dart';
import '../../../theme/app_tokens.dart';
import '../../../training/exercise_catalog.dart';
import '../../../widgets/common/motion.dart';
import '../../../widgets/design/design.dart';
import '../training_actual_fields.dart';
import 'player_format.dart';
import 'puls.dart';

/// What a list row or card may ask the player to do.
final class PlayerActions {
  const PlayerActions({
    required this.complete,
    required this.start,
    required this.undo,
    required this.skipSet,
    required this.skipExercise,
    required this.completeRemaining,
    required this.editActive,
    required this.editCompleted,
    required this.validity,
    required this.copyLast,
  });

  /// ✓ on the active row (also "Done early").
  final VoidCallback complete;

  /// ▶ on the active timed row.
  final VoidCallback start;

  /// Unchecks the most recent completed set.
  final VoidCallback undo;
  final VoidCallback skipSet;
  final VoidCallback skipExercise;
  final VoidCallback completeRemaining;
  final void Function(int? reps, double? weightKg) editActive;
  final void Function(
    TrainingSetReference reference,
    int? reps,
    double? weightKg,
  )
  editCompleted;

  /// One cell ('reps' or 'weight') of a row turned valid or invalid.
  final void Function(TrainingSetReference reference, String cell, bool valid)
  validity;
  final void Function(TrainingSetActual last) copyLast;
}

enum PlayerSetState { done, active, upcoming, skipped }

/// The trailing control of a row; ≥ 56 dp on the active row (spec A3).
enum PlayerSetButtonKind { complete, start, undo, done, locked, skipped }

/// A shared grid keeps the labels, editable values and previews aligned.
/// Empty history gives the two inputs all the available width.
class PlayerSetLog extends StatelessWidget {
  const PlayerSetLog({
    super.key,
    required this.timed,
    required this.hasHistory,
    required this.children,
  });

  final bool timed;
  final bool hasHistory;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Reserve space for the index, action and gaps. Move history below
      // the fields when the three value columns would be too narrow.
      final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
      final inline =
          hasHistory &&
          constraints.maxWidth >= 124 + 192 * (scale < 1 ? 1 : scale);
      final l = context.l10n;
      Widget label(String text) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          style: AppType.ui(13, weight: FontWeight.w600, color: context.t.ink2),
        ),
      );
      return _LogLayout(
        inlineHistory: inline,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: _SetColumns(
                number: label(l.trainingTimerColumnSet),
                last: inline ? label(l.trainingTimerColumnLast) : null,
                weight: label(l.trainingTimerColumnWeight),
                work: label(
                  timed ? l.trainingTimerColumnTime : l.trainingTimerColumnReps,
                ),
                action: const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 4),
            ...children,
          ],
        ),
      );
    },
  );
}

class _LogLayout extends InheritedWidget {
  const _LogLayout({required this.inlineHistory, required super.child});

  final bool inlineHistory;

  @override
  bool updateShouldNotify(_LogLayout oldWidget) =>
      inlineHistory != oldWidget.inlineHistory;
}

class _SetColumns extends StatelessWidget {
  const _SetColumns({
    required this.number,
    required this.last,
    required this.weight,
    required this.work,
    required this.action,
  });

  final Widget number;
  final Widget? last;
  final Widget weight;
  final Widget work;
  final Widget action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Row(
      children: [
        SizedBox(width: 32, child: number),
        const SizedBox(width: 6),
        if (last case final history?) ...[
          Expanded(flex: 6, child: history),
          const SizedBox(width: 6),
        ],
        // Keep focused editors mounted when the history column moves.
        Expanded(key: const ValueKey('weight'), flex: 5, child: weight),
        const SizedBox(width: 6),
        Expanded(key: const ValueKey('work'), flex: 4, child: work),
        const SizedBox(width: 6),
        SizedBox(width: 56, child: Center(child: action)),
      ],
    ),
  );
}

/// Completed and active sets edit in place. Upcoming sets show the prefill.
class PlayerSetRow extends StatelessWidget {
  const PlayerSetRow({
    super.key,
    required this.reference,
    required this.exercise,
    required this.state,
    required this.reps,
    required this.weightKg,
    required this.button,
    required this.actions,
    this.move,
    this.restSeconds,
    this.onRestTap,
    this.timerSeconds,
    this.onTimerChanged,
    this.actionAnchor,
    this.intervalAction,
    this.lastTime,
    this.enabled = true,
    this.buttonEnabled = true,
    this.onConfirmLegacy,
    this.replaceRevision,
    this.buttonLit = true,
  });

  final TrainingSetReference reference;
  final TrainingExercise exercise;
  final PlayerSetState state;
  final int? reps;
  final double? weightKg;
  final PlayerSetButtonKind button;
  final PlayerActions actions;
  final ExerciseMove? move;
  final int? restSeconds;
  final VoidCallback? onRestTap;
  final int? timerSeconds;
  final ValueChanged<int>? onTimerChanged;
  final Key? actionAnchor;
  final String? intervalAction;
  final TrainingSetActual? lastTime;
  final bool enabled;
  final bool buttonEnabled;

  /// A timed set completed by a #70 build has no values yet; confirming it
  /// records them (the save needs one per completed set).
  final VoidCallback? onConfirmLegacy;

  /// Bumped by Copy last time on the active row; see
  /// [TrainingSetValueField.replaceRevision].
  final int? replaceRevision;

  /// See [PlayerSetButton.lit].
  final bool buttonLit;

  String get _id => '${reference.exerciseIndex}-${reference.setIndex}';
  int get _number => reference.setIndex + 1;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final active = state == PlayerSetState.active;
    final editable = enabled && (active || state == PlayerSetState.done);

    final layout = context.dependOnInheritedWidgetOfExactType<_LogLayout>();
    final inlineHistory = layout?.inlineHistory ?? false;
    final bodyweight = move?.gear == ExerciseGear.bodyweight;
    final perHand =
        move?.gear == ExerciseGear.dumbbells &&
        move != ExerciseMove.gobletSquat &&
        move != ExerciseMove.tricepsExtension;
    TrainingStepperBuilder stepper(String cell, String label) =>
        (field, focused, valid, decrease, increase) => _PulsTile(
          label: label,
          optional: cell == 'weight' && bodyweight,
          unit: cell == 'weight' ? l.commonUnitKg : null,
          decreaseKey: ValueKey('training-set-$cell-minus-$_id'),
          increaseKey: ValueKey('training-set-$cell-plus-$_id'),
          onDecrease: decrease,
          onIncrease: increase,
          focused: focused,
          valid: valid,
          child: field,
        );

    Widget valueText(String text, String column) => SizedBox(
      height: 48,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            semanticsLabel: '$column $text',
            maxLines: 1,
            style: AppType.ui(
              active ? 25 : 15,
              weight: FontWeight.w600,
              color: active
                  ? t.ink
                  : state == PlayerSetState.done
                  ? t.ink2
                  : t.ink3,
              tabular: true,
            ),
          ),
        ),
      ),
    );

    Widget weightCell() {
      if (state == PlayerSetState.skipped) {
        return valueText('–', l.trainingTimerColumnWeight);
      }
      if (!editable && !active) {
        return valueText(
          weightKg == null ? '–' : formatTrainingWeight(weightKg!, l),
          l.trainingTimerColumnWeight,
        );
      }
      return TrainingSetValueField(
        key: ValueKey('training-set-weight-cell-$_id'),
        fieldKey: ValueKey('training-set-weight-$_id'),
        value: weightKg,
        decimal: true,
        stepperBuilder: active
            ? stepper(
                'weight',
                perHand ? l.trainingPulsPerDumbbell : l.trainingPulsWeight,
              )
            : null,
        muted: active,
        enabled: enabled,
        replaceRevision: replaceRevision,
        semanticLabel: l.trainingTimerWeightField(_number),
        onValidityChanged: (valid) =>
            actions.validity(reference, 'weight', valid),
        onChanged: (value) {
          if (active) {
            actions.editActive(reps, value?.toDouble());
          } else {
            actions.editCompleted(reference, reps, value?.toDouble());
          }
        },
      );
    }

    Widget repsCell() {
      if (exercise.isTimed) {
        return valueText(
          formatClock(exercise.durationSeconds ?? 0),
          l.trainingTimerColumnTime,
        );
      }
      if (state == PlayerSetState.skipped) {
        return valueText('–', l.trainingTimerColumnReps);
      }
      if (!editable && !active) {
        return valueText('${reps ?? exercise.reps}', l.trainingTimerColumnReps);
      }
      return TrainingSetValueField(
        key: ValueKey('training-set-reps-cell-$_id'),
        fieldKey: ValueKey('training-set-reps-$_id'),
        value: reps,
        decimal: false,
        stepperBuilder: active
            ? stepper('reps', l.trainingPageRepetitions)
            : null,
        muted: active,
        enabled: enabled,
        replaceRevision: replaceRevision,
        semanticLabel: l.trainingTimerRepsField(_number),
        onValidityChanged: (valid) =>
            actions.validity(reference, 'reps', valid),
        onChanged: (value) {
          if (active) {
            actions.editActive(value?.toInt(), weightKg);
          } else {
            actions.editCompleted(reference, value?.toInt(), weightKg);
          }
        },
      );
    }

    Widget timerTile() {
      final seconds = timerSeconds ?? exercise.durationSeconds!;
      final ready =
          button == PlayerSetButtonKind.start &&
          intervalAction != l.trainingTimerResume;
      final adjust = enabled && ready ? onTimerChanged : null;
      const min = TrainingLimits.durationSecondsMin;
      const max = TrainingLimits.durationSecondsMax;
      return _PulsTile(
        label: l.trainingLogSeconds,
        decreaseKey: ValueKey('training-set-time-minus-$_id'),
        increaseKey: ValueKey('training-set-time-plus-$_id'),
        onDecrease: adjust == null || seconds <= min
            ? null
            : () => adjust((seconds - 5).clamp(min, max)),
        onIncrease: adjust == null || seconds >= max
            ? null
            : () => adjust((seconds + 5).clamp(min, max)),
        child: KeyedSubtree(
          key: ValueKey('training-set-time-$_id'),
          child: valueText('$seconds', l.trainingLogSeconds),
        ),
      );
    }

    Widget restTile() {
      final seconds = restSeconds ?? exercise.restSeconds;
      final tap = enabled ? onRestTap : null;
      return Semantics(
        key: ValueKey('training-set-rest-$_id'),
        button: true,
        enabled: tap != null,
        label:
            '${l.trainingPulsEditRest}, ${l.trainingHistorySetSecondsLabel(seconds)}',
        excludeSemantics: true,
        onTap: tap,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: tap,
            borderRadius: BorderRadius.circular(21),
            focusColor: t.accentTintStrong,
            child: _PulsTile(
              label: l.trainingPulsSetRest,
              child: valueText(
                l.trainingPulsRest(seconds),
                l.trainingPulsSetRest,
              ),
            ),
          ),
        ),
      );
    }

    final number = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '$_number',
        maxLines: 1,
        style: AppType.ui(
          15,
          weight: FontWeight.w600,
          color: t.ink2,
          tabular: true,
        ),
      ),
    );
    final last = _LastTimeCell(
      id: _id,
      exercise: exercise,
      lastTime: lastTime,
      inline: inlineHistory,
      onCopy: active && enabled && lastTime != null
          ? () => actions.copyLast(lastTime!)
          : null,
    );
    final trailing = PlayerSetButton(
      key: ValueKey('training-set-check-$_id'),
      kind: button,
      setNumber: _number,
      large: active,
      lit: buttonLit,
      label: button == PlayerSetButtonKind.start || exercise.sets == 1
          ? intervalAction
          : null,
      onPressed: !enabled || !buttonEnabled
          ? null
          : switch (button) {
              PlayerSetButtonKind.complete => actions.complete,
              PlayerSetButtonKind.start => actions.start,
              PlayerSetButtonKind.undo => actions.undo,
              _ => null,
            },
    );

    if (active) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final large = MediaQuery.textScalerOf(context).scale(14) > 19;
              final stack = box.maxWidth < 280 || (large && box.maxWidth < 420);
              final width = stack
                  ? box.maxWidth
                  : (box.maxWidth - kSpace12) / 2;
              // Wrapping rather than swapping subtrees preserves keyboard focus.
              return Wrap(
                spacing: kSpace12,
                runSpacing: kSpace8,
                children: [
                  SizedBox(
                    width: width,
                    child: exercise.isTimed ? timerTile() : repsCell(),
                  ),
                  SizedBox(
                    width: width,
                    child: bodyweight ? restTile() : weightCell(),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: kSpace16),
          KeyedSubtree(key: actionAnchor, child: trailing),
          if (bodyweight) ...[const SizedBox(height: kSpace16), weightCell()],
          if (lastTime != null) last,
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SetColumns(
            number: number,
            last: inlineHistory ? last : null,
            weight: weightCell(),
            work: repsCell(),
            action: trailing,
          ),
          if (!inlineHistory && lastTime != null) last,
          if (onConfirmLegacy != null)
            EatovaTextAction(
              buttonKey: ValueKey('training-set-confirm-$_id'),
              onTap: onConfirmLegacy,
              label: l.trainingActualConfirmLegacyTimed,
            ),
        ],
      ),
    );
  }
}

/// Number and unit share a tile. When space is tight the unit moves up
/// to the label instead of narrowing the editable field.
class _PulsTile extends StatelessWidget {
  const _PulsTile({
    required this.label,
    required this.child,
    this.focused = false,
    this.valid = true,
    this.optional = false,
    this.unit,
    this.decreaseKey,
    this.increaseKey,
    this.onDecrease,
    this.onIncrease,
  });

  final String label;
  final Widget child;
  final bool focused;
  final bool valid;
  final bool optional;
  final String? unit;
  final Key? decreaseKey;
  final Key? increaseKey;
  final VoidCallback? onDecrease;
  final VoidCallback? onIncrease;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final l = context.l10n;
      final t = context.t;
      // Scaffold consumes the IME inset when it resizes the player body.
      final compact = View.of(context).viewInsets.bottom > 0;
      final inlineUnit =
          unit != null &&
          box.maxWidth >= 161 &&
          MediaQuery.textScalerOf(context).scale(14) <= 17;
      final name = unit == null || inlineUnit ? label : '$label ($unit)';
      final title = optional ? '$name · ${l.trainingActualOptional}' : name;
      final horizontal =
          optional &&
          box.maxWidth >= 280 &&
          MediaQuery.textScalerOf(context).scale(14) <= 18;
      Widget step({required bool up}) {
        final tap = up ? onIncrease : onDecrease;
        return AppIconButton(
          key: up ? increaseKey : decreaseKey,
          size: IconButtonSize.compact,
          semanticLabel: '$title, ${up ? l.commonIncrease : l.commonDecrease}',
          onTap: tap,
          tone: IconButtonTone.plain,
          haptic: true,
          child: Icon(
            up ? AppIcons.add : AppIcons.remove,
            color: tap == null ? Puls.mint.withValues(alpha: .38) : Puls.mint,
            size: 19,
          ),
        );
      }

      return AnimatedContainer(
        duration: motionDuration(context, kMotionPressOut),
        curve: kMotionCurve,
        constraints: BoxConstraints(
          minHeight: horizontal
              ? 52
              : compact
              ? 73
              : 92,
        ),
        padding: horizontal
            ? EdgeInsets.zero
            : EdgeInsets.only(top: compact ? 5 : 10, bottom: compact ? 1 : 6),
        decoration: BoxDecoration(
          color: !valid
              ? t.fieldError
              : focused
              ? Puls.mint.withValues(alpha: .12)
              : Puls.soft,
          borderRadius: BorderRadius.circular(21),
          border: Border.all(color: !valid ? t.danger : Puls.line),
        ),
        child: Flex(
          direction: horizontal ? Axis.horizontal : Axis.vertical,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: horizontal ? box.maxWidth * .42 : null,
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: Puls.text(
                        13,
                        weight: FontWeight.w600,
                        color: Puls.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: horizontal ? box.maxWidth * .58 - 2 : null,
              child: Row(
                children: [
                  if (decreaseKey != null) step(up: false),
                  Expanded(
                    child: DefaultTextStyle(
                      style: Puls.text(
                        28,
                        weight: FontWeight.w700,
                        height: 1.12,
                      ),
                      child: child,
                    ),
                  ),
                  if (inlineUnit)
                    ExcludeSemantics(
                      child: Text(
                        unit!,
                        style: Puls.text(
                          13,
                          weight: FontWeight.w500,
                          color: Puls.muted,
                        ),
                      ),
                    ),
                  if (increaseKey != null) step(up: true),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _LastTimeCell extends StatelessWidget {
  const _LastTimeCell({
    required this.id,
    required this.exercise,
    required this.lastTime,
    required this.inline,
    required this.onCopy,
  });

  final String id;
  final TrainingExercise exercise;
  final TrainingSetActual? lastTime;
  final bool inline;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final set = lastTime;
    final text = set == null ? '–' : lastTimeValue(set, exercise, l);
    final label = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: kSpace4,
      children: [
        if (onCopy != null)
          Icon(AppIcons.copy, size: AppIconSize.meta, color: t.accentText),
        if (!inline)
          Text(l.trainingTimerColumnLast, style: AppType.ui(13, color: t.ink2)),
        Text(
          text,
          textAlign: TextAlign.center,
          style: AppType.ui(
            13,
            weight: onCopy == null ? FontWeight.w500 : FontWeight.w700,
            color: onCopy == null ? t.ink2 : t.accentText,
            tabular: true,
          ),
        ),
      ],
    );
    if (onCopy == null) {
      return Semantics(
        excludeSemantics: true,
        label: set == null ? null : '${l.trainingTimerColumnLast} $text',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 24),
          child: label,
        ),
      );
    }
    return Semantics(
      button: true,
      label: l.trainingTimerCopyLast(text),
      excludeSemantics: true,
      onTap: onCopy,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('training-set-last-$id'),
          onTap: onCopy,
          borderRadius: BorderRadius.circular(rControl),
          focusColor: t.accentTintStrong,
          highlightColor: t.accentTint,
          splashFactory: NoSplash.splashFactory,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: label,
          ),
        ),
      ),
    );
  }
}

/// Only the active set and the most recently completed set accept taps.
/// A running rest gives primary emphasis to Skip in the rest bar.
class PlayerSetButton extends StatelessWidget {
  const PlayerSetButton({
    super.key,
    required this.kind,
    required this.setNumber,
    required this.large,
    required this.onPressed,
    this.label,
    this.lit = true,
  });

  final PlayerSetButtonKind kind;
  final int setNumber;
  final bool large;
  final VoidCallback? onPressed;
  final String? label;

  /// False while another action of the view carries the light (a rest).
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final size = large ? IconButtonSize.large : IconButtonSize.compact;
    final target = large ? null : 48.0;
    switch (kind) {
      case PlayerSetButtonKind.complete:
      case PlayerSetButtonKind.start:
        final start = kind == PlayerSetButtonKind.start;
        final text =
            label ?? (start ? l.trainingPlayerStartTimer : l.trainingPulsDone);
        final action = start ? AppIcons.playArrow : AppIcons.check;
        // The rest strip and keyboard can leave just one control row visible.
        final keyboard = View.of(context).viewInsets.bottom > 0;
        final caption = Text(
          text,
          textAlign: TextAlign.center,
          semanticsLabel: !start
              ? l.trainingTimerCompleteSetLabel(setNumber)
              : text == l.trainingTimerResume
              ? l.trainingTimerResume
              : l.trainingTimerStartSetLabel(setNumber),
        );
        return FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(action, size: 22),
          label: keyboard
              ? FittedBox(fit: BoxFit.scaleDown, child: caption)
              : caption,
          style: FilledButton.styleFrom(
            backgroundColor: lit ? Puls.mint : Puls.soft,
            foregroundColor: lit ? Puls.onMint : Puls.mint,
            disabledBackgroundColor: Puls.soft,
            disabledForegroundColor: Puls.muted.withValues(alpha: .6),
            minimumSize: const Size(0, 57),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            shape: const StadiumBorder(),
            textStyle: Puls.text(17, weight: FontWeight.w700, height: 1.15),
          ),
        );
      case PlayerSetButtonKind.undo:
        return AppIconButton(
          icon: AppIcons.undo,
          semanticLabel: l.trainingTimerUndoSetLabel(setNumber),
          tone: IconButtonTone.accent,
          size: size,
          target: target,
          onTap: onPressed,
        );
      case PlayerSetButtonKind.locked:
        return AppIconButton(
          icon: AppIcons.check,
          semanticLabel: l.trainingTimerSetLocked(setNumber),
          tone: IconButtonTone.plain,
          size: size,
          target: target,
          onTap: null,
        );
      case PlayerSetButtonKind.done:
      case PlayerSetButtonKind.skipped:
        final done = kind == PlayerSetButtonKind.done;
        return Semantics(
          button: true,
          enabled: false,
          label: done
              ? l.trainingTimerSetDoneLabel(setNumber)
              : l.trainingTimerSkippedSet,
          excludeSemantics: true,
          child: SizedBox.square(
            dimension: target ?? size.target,
            child: Icon(
              done ? AppIcons.check : AppIcons.remove,
              size: AppIconSize.standard,
              color: done ? t.accentText : t.ink3,
            ),
          ),
        );
    }
  }
}
