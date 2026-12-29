import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_tokens.dart';
import '../../../widgets/common/motion.dart';
import '../../../widgets/design/design.dart';
import '../training_menu.dart';
import 'player_format.dart';
import 'puls.dart';

/// The workout clock and overall progress stay separate from the animated
/// demonstration, including during a rest or while the summary is visible.
class PlayerHeader extends StatelessWidget {
  const PlayerHeader({
    super.key,
    required this.title,
    required this.done,
    required this.total,
    required this.elapsed,
    required this.enabled,
    required this.backEnabled,
    required this.onBack,
    required this.onFinish,
    required this.onDiscard,
    this.onPauseWorkout,
    this.onPause,
    this.onResume,
  });

  final String title;
  final int done;
  final int total;

  /// Time since the first ✓ or ▶; null before it.
  final ValueListenable<int?> elapsed;
  final bool enabled;

  /// Leaving stays possible while a failed save waits for Retry.
  final bool backEnabled;
  final VoidCallback onBack;
  final VoidCallback onFinish;
  final VoidCallback onDiscard;
  final VoidCallback? onPauseWorkout;
  final VoidCallback? onPause;
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final back = AppIconButton(
      key: const ValueKey('training-timer-back'),
      semanticLabel: l.trainingTimerBack,
      icon: AppIcons.expandMore,
      target: 48,
      onTap: backEnabled ? onBack : null,
    );
    final toggle = AppIconButton(
      key: const ValueKey('training-timer-workout-toggle'),
      semanticLabel: onResume == null
          ? l.trainingTimerPause
          : l.trainingTimerResume,
      icon: onResume == null ? AppIcons.pause : AppIcons.playArrow,
      target: 48,
      onTap: enabled ? onResume ?? onPauseWorkout ?? onPause : null,
    );
    final finish = AppIconButton(
      key: const ValueKey('training-timer-finish'),
      semanticLabel: l.trainingTimerFinish,
      icon: AppIcons.flag,
      tone: IconButtonTone.plain,
      size: IconButtonSize.compact,
      target: 48,
      onTap: enabled ? onFinish : null,
    );
    final menu = TrainingMenuButton<String>(
      key: const ValueKey('training-timer-menu'),
      semanticLabel: l.trainingTimerMenu,
      enabled: enabled,
      target: 48,
      onSelected: (value) => switch (value) {
        'pause' => onPause?.call(),
        'resume' => onResume?.call(),
        _ => onDiscard(),
      },
      itemBuilder: (context) => [
        if (onPause != null)
          eatovaMenuItem(
            key: const ValueKey('training-timer-pause'),
            value: 'pause',
            icon: AppIcons.pause,
            label: l.trainingTimerPause,
          ),
        if (onResume != null)
          eatovaMenuItem(
            key: const ValueKey('training-timer-resume'),
            value: 'resume',
            icon: AppIcons.playArrow,
            label: l.trainingTimerResume,
          ),
        eatovaMenuItem(
          key: const ValueKey('training-timer-discard'),
          value: 'discard',
          icon: AppIcons.delete,
          label: l.trainingTimerDiscard,
          destructive: true,
        ),
      ],
    );
    final heading = DefaultTextStyle.merge(
      textAlign: TextAlign.center,
      child: HeadingSemantics.wrapping(
        title.replaceAll(RegExp(r'\s+'), ' ').trim(),
        level: 1,
        maxLines: 2,
        style: Puls.text(
          15,
          weight: FontWeight.w700,
          height: 1.16,
          spacing: -.35,
        ),
      ),
    );
    final summary = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: kSpace8,
      children: [
        PlayerElapsed(
          elapsed: elapsed,
          textKey: const ValueKey('training-timer-elapsed'),
          compact: true,
        ),
        Text(
          l.trainingTimerSetsDone(done, total),
          key: const ValueKey('training-timer-progress-label'),
          semanticsLabel: l.trainingTimerProgress(done, total),
          style: Puls.text(12, weight: FontWeight.w500, color: Puls.muted),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Keep the central title readable without shrinking the four
          // touch targets on small displays or at larger type settings.
          if (constraints.maxWidth < 308 ||
              MediaQuery.textScalerOf(context).scale(16) > 21) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    back,
                    Expanded(child: heading),
                    toggle,
                  ],
                ),
                Row(
                  children: [
                    menu,
                    Expanded(child: summary),
                    finish,
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              back,
              menu,
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [heading, const SizedBox(height: 2), summary],
                ),
              ),
              finish,
              toggle,
            ],
          );
        },
      ),
    );
  }
}

/// One mark per completed set. On long plans use a continuous track so
/// the gaps never crowd out the marks. The count carries the spoken value.
class PlayerSetProgress extends StatelessWidget {
  const PlayerSetProgress({super.key, required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return ExcludeSemantics(
      child: SizedBox(
        height: kSpace4,
        child: LayoutBuilder(
          builder: (context, box) {
            if (total < 2 || box.maxWidth < total * 10) {
              return LinearProgressIndicator(
                value: total == 0 ? 0 : done / total,
                borderRadius: BorderRadius.circular(rPill),
                color: t.progressAccent,
                backgroundColor: t.arcTrack,
              );
            }
            return Row(
              spacing: kSpace4,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < total; i++)
                  Expanded(
                    child: AnimatedContainer(
                      duration: motionDuration(context, kMotionPressOut),
                      curve: kMotionCurve,
                      decoration: BoxDecoration(
                        color: i < done ? t.progressAccent : t.arcTrack,
                        borderRadius: BorderRadius.circular(rPill),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Only these digits refresh each second in the header and finish sheet.
class PlayerElapsed extends StatelessWidget {
  const PlayerElapsed({
    super.key,
    required this.elapsed,
    this.textKey,
    this.compact = false,
  });

  final ValueListenable<int?> elapsed;
  final Key? textKey;
  final bool compact;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int?>(
    valueListenable: elapsed,
    builder: (context, seconds, _) {
      if (seconds == null && !compact) return const SizedBox.shrink();
      final clock = formatClock(seconds ?? 0);
      return Semantics(
        label: seconds == null
            ? clock
            : context.l10n.trainingTimerElapsedLabel(seconds ~/ 60),
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: kSpace4,
            children: [
              if (!compact)
                Icon(
                  AppIcons.timer,
                  size: AppIconSize.small,
                  color: context.t.ink2,
                ),
              Text(
                clock,
                key: textKey,
                style: Puls.text(
                  compact ? 12 : 13,
                  color: compact ? Puls.muted : context.t.ink2,
                  spacing: compact ? .35 : 0,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      );
    },
  );
}
