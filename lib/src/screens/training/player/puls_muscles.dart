import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_tokens.dart';
import '../../../training/exercise_catalog.dart';
import '../../../training/exercise_muscles.dart';
import 'puls.dart';

/// The names are always visible, even when the camera hides a highlighted area.
class PulsMuscles extends StatelessWidget {
  const PulsMuscles({super.key, required this.move});

  final ExerciseMove move;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l = context.l10n;
    final targets = move.muscleTargets;

    Widget legend(Color color, String title, List<ExerciseMuscle> muscles) {
      final names = muscles.map((m) => m.label(l)).join(', ');
      return MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: kSpace4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  border: Border.all(color: t.lineStrong),
                ),
                child: const SizedBox.square(dimension: kSpace12),
              ),
            ),
            const SizedBox(width: kSpace8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppType.caption(t.ink2)),
                  const SizedBox(height: kSpace4),
                  Text(names, style: AppType.rowTitle(t.ink)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        legend(Puls.primaryMuscle, l.trainingMusclePrimary, targets.primary),
        if (targets.secondary.isNotEmpty) ...[
          const SizedBox(height: kSpace12),
          legend(
            Puls.secondaryMuscle,
            l.trainingMuscleSecondary,
            targets.secondary,
          ),
        ],
        const SizedBox(height: kSpace12),
        Text(l.trainingMuscleNote, style: AppType.subhead(t.ink2)),
      ],
    );
  }
}
