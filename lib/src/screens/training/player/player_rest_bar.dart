import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_tokens.dart';
import '../../../training/exercise_catalog.dart';
import '../../../widgets/design/design.dart';
import '../exercise_demo.dart';
import '../training_studio_widgets.dart';
import 'player_format.dart';
import 'puls.dart';
import 'puls_ring.dart';

/// What the rest bar and the full-screen rest view show and do.
final class PlayerRestState {
  const PlayerRestState({
    required this.seconds,
    required this.running,
    required this.nextExercise,
    required this.nextSet,
    required this.alertsOff,
    required this.enabled,
    required this.onShorter,
    required this.onLonger,
    required this.onSkip,
    required this.onResume,
    required this.alertsAsk,
    required this.onAlertsOff,
    this.plannedSeconds,
    this.nextMove,
    this.onShowDemo,
    this.onPause,
    this.onUndo,
    this.nextValues,
  });

  final int seconds;

  /// Between exercises the pause belongs to the exercise just completed.
  final int? plannedSeconds;
  final bool running;
  final String nextExercise;
  final ExerciseMove? nextMove;
  final int nextSet;
  final bool alertsOff;
  final bool enabled;
  final VoidCallback onShorter;

  /// Null while +15 s would pass the planned rest (the button is off).
  final VoidCallback? onLonger;
  final VoidCallback onSkip;
  final VoidCallback onResume;
  final VoidCallback? onShowDemo;
  final VoidCallback? onPause;
  final VoidCallback? onUndo;
  final String? nextValues;

  double? get fraction {
    final planned = plannedSeconds;
    if (planned == null || planned <= 0) return null;
    return (seconds / planned).clamp(0.0, 1.0);
  }

  /// The "Alerts off" chip asks the system (never requested on this device)
  /// rather than opening the notification settings.
  final bool alertsAsk;
  final VoidCallback onAlertsOff;
}

/// A tap anywhere in the pinned countdown opens [PlayerRestView].
class PlayerRestBar extends StatelessWidget {
  const PlayerRestBar({super.key, required this.rest, required this.onExpand});

  final PlayerRestState rest;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Container(
      key: const ValueKey('training-rest-bar'),
      decoration: BoxDecoration(
        color: t.surf,
        border: Border.all(color: Puls.line),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(rCard)),
        boxShadow: floatingShadow(t),
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(15, 7, 15, 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rest.fraction case final remaining?)
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                  child: LinearProgressIndicator(
                    value: remaining,
                    color: Puls.mint,
                    backgroundColor: Puls.line,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(rPill),
                  ),
                ),
              ),
            _RestActions(rest: rest, onExpand: onExpand),
            if (rest.alertsOff) ...[
              const SizedBox(height: kSpace8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _AlertsOffChip(rest: rest),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RestActions extends StatelessWidget {
  const _RestActions({required this.rest, required this.onExpand});

  final PlayerRestState rest;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = context.t;
    final label = rest.running
        ? l.trainingTimerRestLabel
        : l.trainingTimerPaused;
    final next = l.trainingTimerRestNext(rest.nextExercise, rest.nextSet);
    final clock = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        formatClock(rest.seconds),
        key: const ValueKey('training-timer-rest-time'),
        style: Puls.text(
          36,
          weight: FontWeight.w700,
          height: 1.1,
          spacing: -1.6,
        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    );
    final status = Text(
      label.toUpperCase(),
      style: AppType.sectionEyebrow(Puls.mint, size: 11),
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Keep the tappable clock at the top even when the bar is height
        // limited. The full view always has the entire exercise name.
        final stacked =
            box.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(13) > 17;
        final upcoming = Text(
          next,
          maxLines: stacked ? null : 2,
          overflow: stacked ? TextOverflow.clip : TextOverflow.ellipsis,
          style: Puls.text(13, weight: FontWeight.w500, color: Puls.muted),
        );
        final expand = Row(
          spacing: kSpace12,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: box.maxWidth * (stacked ? .5 : .4),
                maxHeight: stacked ? kButtonMinHeight : double.infinity,
              ),
              child: clock,
            ),
            Expanded(
              child: stacked
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: status,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: kSpace4,
                      children: [status, upcoming],
                    ),
            ),
            Icon(AppIcons.expandLess, color: t.ink2, size: AppIconSize.large),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              label: [
                label,
                l.trainingTimerSecondsRemaining(rest.seconds),
                if (!stacked) next,
              ].join(', '),
              hint: l.trainingTimerRestExpand,
              excludeSemantics: true,
              onTap: onExpand,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: const ValueKey('training-timer-rest-expand'),
                  onTap: onExpand,
                  borderRadius: BorderRadius.circular(rControl),
                  splashFactory: NoSplash.splashFactory,
                  focusColor: t.accentTintStrong,
                  highlightColor: t.accentTint,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: kButtonMinHeight,
                    ),
                    child: expand,
                  ),
                ),
              ),
            ),
            SizedBox(height: stacked ? kSpace4 : kSpace8),
            PlayerRestControls(rest: rest, keepRow: true),
            // At high text scales let Skip come before a long next title.
            if (stacked) ...[const SizedBox(height: kSpace8), upcoming],
          ],
        );
      },
    );
  }
}

/// Expanded rest leaves the next goal visible and keeps actions near the hand.
/// On small displays or at larger type sizes the content remains scrollable.
class PlayerRestView extends StatelessWidget {
  const PlayerRestView({
    super.key,
    required this.rest,
    required this.onCollapse,
  });

  final PlayerRestState rest;
  final VoidCallback onCollapse;

  static const _padding = EdgeInsets.fromLTRB(20, 8, 20, 16);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Material(
      key: const ValueKey('training-rest-view'),
      color: context.t.bg,
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: Puls.background),
        child: LayoutBuilder(
          builder: (context, box) {
            final available = math.max(0.0, box.maxHeight - _padding.vertical);
            final diameter = math.min(
              math.max(0.0, box.maxWidth - _padding.horizontal),
              (available - 380).clamp(168.0, 324.0),
            );
            return SingleChildScrollView(
              primary: false,
              padding: _padding,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: available),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: kSpace12,
                  children: [
                    Row(
                      spacing: kSpace8,
                      children: [
                        SheetCloseButton(
                          buttonKey: const ValueKey(
                            'training-timer-rest-collapse',
                          ),
                          tooltip: l.trainingTimerRestCollapse,
                          icon: AppIcons.expandMore,
                          onTap: onCollapse,
                        ),
                        Expanded(
                          child: Text(
                            l.trainingTimerAlertSetDoneBody,
                            style: Puls.text(
                              18,
                              weight: FontWeight.w700,
                              spacing: -.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      spacing: kSpace16,
                      children: [
                        SizedBox.square(
                          dimension: diameter,
                          child: _RestCountdown(rest: rest),
                        ),
                        _RestAdjustments(rest: rest),
                        if (rest.alertsOff) _AlertsOffChip(rest: rest),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _NextExercise(rest: rest),
                        const SizedBox(height: kSpace16),
                        PrimaryActionButton(
                          key: const ValueKey('training-timer-skip-rest'),
                          label: l.trainingTimerSkipRest,
                          icon: AppIcons.skipNext,
                          onTap: rest.enabled ? rest.onSkip : null,
                        ),
                        if (rest.onUndo != null) ...[
                          const SizedBox(height: kSpace4),
                          SoftPillButton(
                            key: const ValueKey('training-timer-rest-undo'),
                            label: l.commonUndo,
                            semanticLabel: l.trainingPlayerUndoPrevious,
                            icon: AppIcons.undo,
                            tone: SoftPillTone.quiet,
                            onTap: rest.enabled ? rest.onUndo : null,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Follow the session countdown, independent of the demonstration's clock.
class _RestCountdown extends StatelessWidget {
  const _RestCountdown({required this.rest});

  final PlayerRestState rest;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final label = rest.running
        ? l.trainingTimerRestLabel
        : l.trainingTimerPaused;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (rest.fraction case final remaining?)
          PulsRing(progress: AlwaysStoppedAnimation(remaining)),
        FractionallySizedBox(
          widthFactor: .79,
          heightFactor: .65,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              spacing: kSpace8,
              children: [
                HeadingSemantics(
                  level: 1,
                  child: Text(
                    label.toUpperCase(),
                    semanticsLabel: label,
                    style: AppType.sectionEyebrow(Puls.mint, size: 15),
                  ),
                ),
                Text(
                  formatClock(rest.seconds),
                  semanticsLabel: l.trainingTimerSecondsRemaining(rest.seconds),
                  key: const ValueKey('training-rest-view-time'),
                  style:
                      Puls.text(
                        82,
                        weight: FontWeight.w700,
                        spacing: -4,
                        height: 1,
                      ).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RestAdjustments extends StatelessWidget {
  const _RestAdjustments({required this.rest});

  final PlayerRestState rest;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final pause = rest.running;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: kSpace12,
      runSpacing: kSpace8,
      children: [
        _adjustment(context, rest, shorter: true),
        if (!pause || rest.onPause != null)
          AppIconButton(
            key: ValueKey(
              pause
                  ? 'training-timer-rest-pause'
                  : 'training-timer-rest-resume',
            ),
            target: 48,
            icon: pause ? AppIcons.pause : AppIcons.playArrow,
            semanticLabel: pause ? l.trainingTimerPause : l.trainingTimerResume,
            onTap: !rest.enabled
                ? null
                : pause
                ? rest.onPause
                : rest.onResume,
          ),
        _adjustment(context, rest, shorter: false),
      ],
    );
  }
}

class _NextExercise extends StatelessWidget {
  const _NextExercise({required this.rest});

  final PlayerRestState rest;

  @override
  Widget build(BuildContext context) {
    final upNext = context.l10n.trainingTimerRestUpNext(rest.nextSet);
    final move = rest.nextMove;
    final demo = rest.onShowDemo;
    return Container(
      padding: const EdgeInsets.all(kSpace12),
      decoration: BoxDecoration(
        color: Puls.soft,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Puls.line),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final roomy =
              box.maxWidth >=
              MediaQuery.textScalerOf(context).scale(16) * 9 + 104;
          return Row(
            spacing: kSpace12,
            children: [
              if (move != null && roomy)
                SizedBox(
                  width: 78,
                  height: 94,
                  child: ExerciseIllustration(move: move),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: kSpace4,
                  children: [
                    Text(
                      upNext.toUpperCase(),
                      semanticsLabel: upNext,
                      style: AppType.sectionEyebrow(Puls.muted, size: 11),
                    ),
                    Text(
                      rest.nextExercise,
                      style: Puls.text(16, weight: FontWeight.w700),
                    ),
                    if (rest.nextValues case final values?)
                      Text(values, style: Puls.text(14, color: Puls.muted)),
                  ],
                ),
              ),
              if (demo != null)
                TrainingDemoButton(
                  exercise: rest.nextExercise,
                  onTap: rest.enabled ? demo : null,
                ),
            ],
          );
        },
      ),
    );
  }
}

SoftPillButton _adjustment(
  BuildContext context,
  PlayerRestState rest, {
  required bool shorter,
}) {
  final l = context.l10n;
  return SoftPillButton(
    key: ValueKey(
      shorter ? 'training-timer-rest-minus' : 'training-timer-rest-plus',
    ),
    label: shorter ? l.trainingTimerRestShorter : l.trainingTimerRestLonger,
    semanticLabel: shorter
        ? l.trainingTimerRestShorterLabel
        : l.trainingTimerRestLongerLabel,
    tone: SoftPillTone.neutral,
    onTap: !rest.enabled
        ? null
        : shorter
        ? rest.onShorter
        : rest.onLonger,
  );
}

/// −15 s · +15 s · (Resume) · Skip in one row of one height while every
/// label fits on one line (measured, so "Pause überspringen" gets the width
/// it needs). When stacked, keep Skip above the adjustment controls so a
/// long or enlarged label stays visible in the height-limited rest bar.
class PlayerRestControls extends StatelessWidget {
  const PlayerRestControls({
    super.key,
    required this.rest,
    this.keepRow = false,
  });

  final PlayerRestState rest;

  /// The pinned bar can trade a wrapped label for more room for the next set.
  final bool keepRow;

  static const double _gap = 8;

  /// What a pill adds to its label: [SoftPillButton]'s 20 px sides or
  /// [PrimaryActionButton]'s 18 px ones, and an 18 px icon with its gap.
  static const double _softSides = 40;
  static const double _primarySides = 36;
  static const double _iconRoom = 26;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    VoidCallback? live(VoidCallback? action) => rest.enabled ? action : null;
    final pills = [
      _adjustment(context, rest, shorter: true),
      _adjustment(context, rest, shorter: false),
      if (!rest.running)
        SoftPillButton(
          key: const ValueKey('training-timer-rest-resume'),
          label: l.trainingTimerResume,
          icon: AppIcons.playArrow,
          tone: SoftPillTone.neutral,
          onTap: live(rest.onResume),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        double textWidth(String text, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final width = painter.width.ceilToDouble();
          painter.dispose();
          return width;
        }

        // The width each pill needs for its label on one line.
        final smallWidths = [
          for (final pill in pills)
            textWidth(pill.label, AppType.ui(14, weight: FontWeight.w700)) +
                _softSides +
                (pill.icon == null ? 0 : _iconRoom),
        ];
        final labelWidth =
            textWidth(
              l.trainingTimerSkipRest,
              AppType.ui(15, weight: FontWeight.w800, letterSpacing: -0.1),
            ) +
            _primarySides;
        final maxWidth = constraints.maxWidth;
        final smallTotal = smallWidths.fold(0.0, (sum, width) => sum + width);
        final smallRowWidth = smallTotal + _gap * (pills.length - 1);
        // Drop the decorative icon before wrapping or stacking Skip.
        final available = maxWidth - smallRowWidth - _gap;
        final inline = available >= labelWidth;
        final compactRow =
            keepRow &&
            pills.length == 2 &&
            maxWidth >= 340 &&
            scaler.scale(14) <= 21;
        final skipRoom = inline
            ? available
            : compactRow
            ? (maxWidth - 2 * _gap) / 2
            : maxWidth;
        final showIcon = skipRoom >= labelWidth + _iconRoom;
        final skip = PrimaryActionButton(
          key: const ValueKey('training-timer-skip-rest'),
          label: l.trainingTimerSkipRest,
          icon: showIcon ? AppIcons.skipNext : null,
          height: kButtonMinHeight,
          onTap: live(rest.onSkip),
        );

        // One height for a row of pills, whatever each label's line height;
        // [widths] are the shares of the row's width.
        Widget row(List<Widget> children, List<double> widths) =>
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) const SizedBox(width: _gap),
                    Expanded(
                      flex: (widths[i] * 100).round(),
                      child: children[i],
                    ),
                  ],
                ],
              ),
            );

        if (inline) {
          final skipWidth = labelWidth + (showIcon ? _iconRoom : 0);
          final free = available - skipWidth;
          // Every label on one line; Skip and the small pills split what is
          // left, so −15 s and +15 s stay a matched pair.
          return row(
            [...pills, skip],
            [
              for (final width in smallWidths)
                width + free / 2 * width / smallTotal,
              skipWidth + free / 2,
            ],
          );
        }
        if (compactRow) {
          return row([...pills, skip], const [1, 1, 2]);
        }
        // −15 s and +15 s stay a pair where Resume no longer fits beside
        // them (large text).
        final pairWidth = smallWidths[0] + _gap + smallWidths[1];
        final List<Widget> smallRows;
        if (smallRowWidth <= maxWidth) {
          smallRows = [row(pills, smallWidths)];
        } else if (pairWidth <= maxWidth) {
          smallRows = [
            row(pills.sublist(0, 2), smallWidths.sublist(0, 2)),
            for (final pill in pills.skip(2)) ...[
              const SizedBox(height: _gap),
              pill,
            ],
          ];
        } else {
          smallRows = [
            for (var i = 0; i < pills.length; i++) ...[
              if (i > 0) const SizedBox(height: _gap),
              pills[i],
            ],
          ];
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            skip,
            const SizedBox(height: kSpace4),
            ...smallRows,
          ],
        );
      },
    );
  }
}

class _AlertsOffChip extends StatelessWidget {
  const _AlertsOffChip({required this.rest});

  final PlayerRestState rest;

  /// Still tappable (it asks or opens the settings): the quiet neutral pill.
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SoftPillButton(
      key: const ValueKey('training-timer-alerts-off'),
      label: l.trainingTimerAlertsOff,
      semanticLabel: rest.alertsAsk
          ? l.trainingTimerAlertsOffAskLabel
          : l.trainingTimerAlertsOffLabel,
      icon: AppIcons.notificationsOff,
      tone: SoftPillTone.neutral,
      onTap: rest.onAlertsOff,
    );
  }
}
