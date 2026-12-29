import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../models/training_limits.dart';
import '../../../services/training_session_controller.dart';
import '../../../training/exercise_catalog.dart';
import '../../../widgets/design/design.dart';
import '../exercise_demo.dart';
import 'player_format.dart';
import 'puls.dart';

enum PulsPauseChoice { resume, finish }

class PulsPauseSheet extends StatelessWidget {
  const PulsPauseSheet({
    super.key,
    required this.elapsed,
    required this.completed,
    required this.total,
  });

  final int elapsed;
  final int completed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return _SheetContent(
      title: l.trainingPulsPaused,
      children: [
        Text(
          l.trainingTimerProgress(completed, total),
          textAlign: TextAlign.center,
          style: Puls.text(15, color: Puls.muted),
        ),
        const SizedBox(height: 24),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            formatClock(elapsed),
            style: Puls.text(64, weight: FontWeight.w700, spacing: -2),
          ),
        ),
        const SizedBox(height: 24),
        PrimaryActionButton(
          key: const ValueKey('training-puls-continue'),
          label: l.trainingTimerKeepTraining,
          icon: AppIcons.playArrow,
          onTap: () => Navigator.pop(context, PulsPauseChoice.resume),
        ),
        const SizedBox(height: 10),
        SoftPillButton(
          key: const ValueKey('training-puls-finish'),
          label: l.trainingTimerFinish,
          tone: SoftPillTone.neutral,
          expand: true,
          onTap: () => Navigator.pop(context, PulsPauseChoice.finish),
        ),
      ],
    );
  }
}

/// Adjust a future rest explicitly. Incremental changes to a countdown that
/// has already started are handled by the rest bar instead.
class PulsRestEditor extends StatefulWidget {
  const PulsRestEditor({super.key, required this.initial});
  final int initial;

  @override
  State<PulsRestEditor> createState() => _PulsRestEditorState();
}

class _PulsRestEditorState extends State<PulsRestEditor> {
  late int seconds = widget.initial;
  static const max = TrainingLimits.restSecondsMax;

  void change(int value) => setState(() => seconds = value.clamp(0, max));

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return _SheetContent(
      title: l.trainingPulsEditRest,
      children: [
        Text(
          l.trainingPulsRestNote,
          textAlign: TextAlign.center,
          style: Puls.text(15, color: Puls.muted),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            AppIconButton(
              key: const ValueKey('training-puls-rest-minus'),
              icon: AppIcons.remove,
              target: 48,
              semanticLabel: l.trainingTimerRestShorterLabel,
              onTap: seconds > 0 ? () => change(seconds - 15) : null,
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatClock(seconds),
                  semanticsLabel: l.trainingPageRestSeconds(seconds),
                  style: Puls.text(52, weight: FontWeight.w700, spacing: -1.6),
                ),
              ),
            ),
            AppIconButton(
              key: const ValueKey('training-puls-rest-plus'),
              icon: AppIcons.add,
              target: 48,
              semanticLabel: l.trainingTimerRestLongerLabel,
              onTap: seconds < max ? () => change(seconds + 15) : null,
            ),
          ],
        ),
        Slider(
          key: const ValueKey('training-puls-rest-slider'),
          value: seconds.toDouble(),
          max: max.toDouble(),
          divisions: max,
          label: l.trainingPulsRest(seconds),
          semanticFormatterCallback: (value) =>
              l.trainingPageRestSeconds(value.round()),
          onChanged: (value) => change(value.round()),
        ),
        const SizedBox(height: 16),
        PrimaryActionButton(
          key: const ValueKey('training-puls-rest-save'),
          label: l.commonSave,
          onTap: () => Navigator.pop(context, seconds),
        ),
        const SizedBox(height: 8),
        SoftPillButton(
          label: l.commonCancel,
          tone: SoftPillTone.neutral,
          expand: true,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }
}

class _SheetContent extends StatelessWidget {
  const _SheetContent({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HeadingSemantics(
            level: 1,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: Puls.text(26, weight: FontWeight.w700, spacing: -.7),
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );
}

class PulsOverview extends StatelessWidget {
  const PulsOverview({super.key, required this.session, required this.moves});
  final TrainingSessionController session;
  final List<ExerciseMove?> moves;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return _SheetContent(
      title: l.trainingPulsSequence,
      children: [
        for (final (index, exercise) in session.workout.exercises.indexed)
          ListTile(
            key: ValueKey('training-puls-preview-$index'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 5,
            ),
            selected: index == session.activeSet?.exerciseIndex,
            selectedColor: Puls.mint,
            selectedTileColor: Puls.soft,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: SizedBox.square(
              dimension: 48,
              child: moves[index] != null
                  ? ExerciseIllustration(move: moves[index]!)
                  : Center(child: Text('${index + 1}')),
            ),
            title: Text(
              exercise.name,
              style: Puls.text(
                15,
                color: index == session.activeSet?.exerciseIndex
                    ? Puls.mint
                    : Puls.ink,
              ),
            ),
            subtitle: Text(
              planSummary(
                exercise.copyWith(restSeconds: session.restSecondsFor(index)),
                l,
              ),
              style: Puls.text(13, color: Puls.muted),
            ),
            trailing: moves[index] == null
                ? null
                : const Icon(AppIcons.playArrow, color: Puls.mint),
            onTap: moves[index] == null
                ? null
                : () => showExerciseDemo(context, moves[index]!),
          ),
        const SizedBox(height: 12),
        PrimaryActionButton(
          key: const ValueKey('training-puls-overview-close'),
          label: l.trainingTimerKeepTraining,
          onTap: () => Navigator.pop(context),
        ),
      ],
    );
  }
}
