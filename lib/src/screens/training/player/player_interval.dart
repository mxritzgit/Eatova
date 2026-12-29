import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../models/training_plan.dart';
import '../../../models/training_session.dart';
import '../../../services/training_session_controller.dart';
import '../../../theme/app_tokens.dart';
import '../../../widgets/design/design.dart';
import 'player_format.dart';
import 'puls.dart';

/// Workout time only. The silent motion guide has a separate playback clock.
class PlayerInterval extends StatelessWidget {
  const PlayerInterval({
    super.key,
    required this.session,
    required this.exercise,
    required this.onFinish,
  });

  final TrainingSessionController session;
  final TrainingExercise exercise;
  final VoidCallback? onFinish;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final resting = session.phase == TrainingSessionPhase.rest;
    final duration = Duration(seconds: exercise.durationSeconds!);
    // During rest, preview the next set without borrowing the rest deadline.
    final remaining = resting ? duration : session.remaining;
    final seconds = ceilSeconds(remaining);
    final lead = resting ? 0 : ceilSeconds(session.getReadyRemaining);
    final running = !resting && session.isRunning;
    // Rounding is for the digits only. A pause at 29.8 s still shows 00:30.
    final status = lead > 0
        ? l.trainingTimerGetReady(lead)
        : running
        ? l.trainingTimerRunning
        : remaining == Duration.zero
        ? l.trainingTimerTapToFinish
        : remaining < duration
        ? l.trainingTimerPaused
        : l.trainingPlayerReady;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: kSpace12,
              runSpacing: kSpace4,
              children: [
                Semantics(
                  key: const ValueKey('training-timer-readout'),
                  label: l.trainingTimerSecondsRemaining(seconds),
                  excludeSemantics: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatClock(seconds),
                      maxLines: 1,
                      style:
                          Puls.text(
                            32,
                            weight: FontWeight.w800,
                            height: 1.04,
                            spacing: -1,
                          ).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                ),
                Text(
                  status,
                  key: const ValueKey('training-timer-status'),
                  textAlign: TextAlign.center,
                  style: Puls.text(
                    14,
                    weight: FontWeight.w700,
                    color: running ? Puls.mint : Puls.muted,
                  ),
                ),
                if (running && lead == 0 && exercise.sets > 1)
                  EatovaTextAction(
                    buttonKey: const ValueKey('training-timer-done-early'),
                    onTap: onFinish,
                    color: Puls.mint,
                    textStyle: Puls.text(14, weight: FontWeight.w700),
                    label: l.trainingTimerDoneEarly,
                  ),
              ],
            ),
          ),
        ),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: (remaining.inMilliseconds / duration.inMilliseconds)
                .clamp(0, 1)
                .toDouble(),
            minHeight: 3,
            backgroundColor: Puls.line,
            color: Puls.mint,
            borderRadius: BorderRadius.circular(rPill),
          ),
        ),
      ],
    );
  }
}
