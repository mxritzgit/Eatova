import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../l10n/l10n.dart';
import '../../../theme/app_tokens.dart';
import '../../../training/exercise_catalog.dart';
import '../../../training/exercise_rig.dart';
import '../../../widgets/design/design.dart';
import '../exercise_demo.dart';
import '../training_menu.dart';
import '../training_studio_widgets.dart';
import 'puls.dart';
import 'puls_ring.dart';

/// One silent preview in the current exercise. The workout owns navigation
/// and timers. Play and pause here affect only the illustrated movement.
class PlayerMotion extends StatefulWidget {
  const PlayerMotion({
    super.key,
    required this.move,
    required this.height,
    required this.onShowDemo,
    required this.setNumber,
    required this.totalSets,
    required this.restSeconds,
    required this.onRestTap,
    this.active = true,
  });

  final ExerciseMove move;
  final double height;
  final VoidCallback? onShowDemo;
  final bool active;
  final int setNumber;
  final int totalSets;
  final int restSeconds;
  final VoidCallback? onRestTap;

  @override
  State<PlayerMotion> createState() => _PlayerMotionState();
}

class _PlayerMotionState extends State<PlayerMotion> {
  ScrollPosition? _scroll;
  bool _onScreen = true;
  bool _checking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_scroll == scroll) return;
    _scroll?.removeListener(_checkVisibility);
    _scroll = scroll;
    _onScreen = scroll == null;
    _scroll?.addListener(_checkVisibility);
  }

  // SingleChildScrollView retains offscreen cards. Test the actual viewport
  // after layout, including keyboard, rest-bar and automatic scroll changes.
  void _checkVisibility() {
    if (_checking || _scroll == null) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted || _scroll == null) return;
      final box = context.findRenderObject();
      if (box == null || !box.attached) return;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return;
      final bounds = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        box.paintBounds,
      );
      final visible = bounds.overlaps(viewport.paintBounds);
      if (visible != _onScreen) setState(() => _onScreen = visible);
    });
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkVisibility);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _checkVisibility();
    final move = widget.move;
    final height = math.max(0.0, widget.height - kMinInteractiveDimension);
    return FutureBuilder<ExerciseRig>(
      initialData: ExerciseRig.ready,
      future: ExerciseRig.shared,
      builder: (context, data) {
        Widget content(Widget hero, [ExercisePreviewControls? controls]) =>
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      hero,
                      // The written instructions stay reachable even if the
                      // poster sheet is still loading or the decoder fails.
                      PositionedDirectional(
                        end: 0,
                        bottom: 0,
                        child: _Disc(
                          child: TrainingDemoButton(
                            key: const ValueKey('training-inline-expand'),
                            icon: AppIcons.arrowOutward,
                            exercise: move.name(context.l10n),
                            onTap: widget.active ? widget.onShowDemo : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                PulsCadence(
                  setNumber: widget.setNumber,
                  totalSets: widget.totalSets,
                  restSeconds: widget.restSeconds,
                  onRestTap: widget.active ? widget.onRestTap : null,
                  slow: controls?.slow,
                  onSpeed: widget.active ? controls?.speed : null,
                ),
              ],
            );
        if (data.hasError) {
          return content(
            Center(
              child: Icon(
                AppIcons.info,
                color: Puls.muted,
                semanticLabel: context.l10n.demoUnavailable,
              ),
            ),
          );
        }
        final clip = data.data?.clips[move];
        if (clip == null) return content(const SizedBox.expand());
        return ExercisePlayback(
          key: ValueKey(move),
          clip: clip,
          maxHeight: height,
          active: widget.active && _onScreen,
          preview: (painter, controls) => content(
            _Stage(
              controls: controls,
              painter: painter,
              enabled: widget.active,
            ),
            controls,
          ),
        );
      },
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({
    required this.controls,
    required this.painter,
    required this.enabled,
  });

  final ExercisePreviewControls controls;
  final ExercisePainter painter;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final failed = controls.failed && painter.atlas == null;
    final speed = controls.slow ? '½×' : '1×';
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        final diameter = math.min(w * .92, h * .94);
        final cx = w / 2;
        final cy = h * .475;
        final target = IconButtonSize.compact.target;
        final aspect = painter.clip.aspectRatio(painter.alternate);

        // A wide floor pose needs clearance above the two pairs of controls.
        // Standing poses can use the space between them, all the way down.
        final preferredWidth = diameter * (aspect > 1 ? .91 : .83);
        final preferredHeight = diameter * .84;
        final between = math.max(0.0, w - 4 * target - kSpace8);
        final above = math.max(
          0.0,
          h - target - kSpace4 - (cy - preferredHeight / 2),
        );
        final width = math.min(
          math.min(preferredWidth, preferredHeight * aspect),
          math.max(between, above * aspect),
        );
        final height = math.min(preferredHeight, width / aspect);
        final top = math.max(
          0.0,
          math.min(
            cy - height / 2,
            width > between ? h - target - kSpace4 - height : h - height,
          ),
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: enabled ? controls.toggle : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: cy - diameter / 2,
                left: cx - diameter / 2,
                width: diameter,
                height: diameter,
                child: PulsRing(
                  key: const ValueKey('training-inline-ring'),
                  progress: painter.progress!,
                ),
              ),
              Positioned(
                left: cx - width / 2,
                top: top,
                width: width,
                height: height,
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey('training-inline-motion'),
                    painter: painter,
                  ),
                ),
              ),
              PositionedDirectional(
                start: 0,
                bottom: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Disc(
                      child: AppIconButton(
                        key: const ValueKey('training-inline-toggle'),
                        icon: failed
                            ? AppIcons.refresh
                            : controls.playing
                            ? AppIcons.pause
                            : AppIcons.playArrow,
                        semanticLabel: failed
                            ? '${l.demoUnavailable} ${l.demoPlay}'
                            : controls.playing
                            ? l.demoPause
                            : l.demoPlay,
                        onTap: enabled ? controls.toggle : null,
                        tone: IconButtonTone.plain,
                        size: IconButtonSize.compact,
                      ),
                    ),
                    _Disc(
                      child: AppIconButton(
                        key: const ValueKey('training-inline-speed'),
                        semanticLabel: '${l.demoSlow}, $speed',
                        onTap: enabled ? controls.speed : null,
                        tone: IconButtonTone.plain,
                        size: IconButtonSize.compact,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            speed,
                            style: Puls.text(
                              14,
                              weight: FontWeight.w700,
                              color: controls.slow ? Puls.mint : Puls.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              PositionedDirectional(
                end: target,
                bottom: 0,
                child: _Disc(
                  child: AppIconButton(
                    key: const ValueKey('training-inline-view'),
                    semanticLabel: controls.failed && painter.atlas != null
                        ? '${l.demoAngleUnavailable} ${l.demoAngle}'
                        : '${l.demoAngle}. ${l.demoAngleOf(controls.alternate ? 2 : 1)}',
                    selected: controls.alternate,
                    onTap: enabled ? controls.switchView : null,
                    icon: AppIcons.changeView,
                    tone: IconButtonTone.plain,
                    size: IconButtonSize.compact,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Disc extends StatelessWidget {
  const _Disc({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      SizedBox.square(
        dimension: IconButtonSize.compact.disc,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppTokens.dark.bg.withValues(alpha: .59),
            shape: BoxShape.circle,
            border: Border.all(color: Puls.line),
          ),
        ),
      ),
      child,
    ],
  );
}

/// The middle label stays centered even when the tempo label changes width.
/// A custom exercise with no matching demonstration omits only the tempo.
class PulsCadence extends StatelessWidget {
  const PulsCadence({
    super.key,
    required this.setNumber,
    required this.totalSets,
    required this.restSeconds,
    required this.onRestTap,
    this.slow,
    this.onSpeed,
  });

  final int setNumber;
  final int totalSets;
  final int restSeconds;
  final VoidCallback? onRestTap;
  final bool? slow;
  final VoidCallback? onSpeed;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tempo = slow == true ? l.trainingPulsSlow : l.trainingPulsNormal;
    final type = Puls.text(14, weight: FontWeight.w700, color: Puls.mint);
    return SizedBox(
      height: kMinInteractiveDimension,
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: slow == null
                  ? const SizedBox.shrink()
                  : Builder(
                      builder: (anchor) => TextButton(
                        key: const ValueKey('training-inline-tempo'),
                        onPressed: onSpeed == null
                            ? null
                            : () async {
                                final selected = await showTrainingMenu<bool>(
                                  anchor,
                                  [
                                    for (final half in [false, true])
                                      eatovaMenuItem(
                                        key: ValueKey(
                                          half
                                              ? 'training-inline-slow'
                                              : 'training-inline-normal',
                                        ),
                                        value: half,
                                        label: half
                                            ? l.trainingPulsSlow
                                            : l.trainingPulsNormal,
                                        icon: slow == half
                                            ? AppIcons.check
                                            : null,
                                      ),
                                  ],
                                );
                                if (selected != null &&
                                    anchor.mounted &&
                                    selected != slow) {
                                  onSpeed?.call();
                                }
                              },
                        style: _style(),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(AppIcons.speed, size: 18),
                              const SizedBox(width: kSpace4),
                              Text(
                                tempo,
                                style: type,
                                semanticsLabel: '${l.demoSlow}, $tempo',
                              ),
                              const Icon(AppIcons.expandMore, size: 16),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          Expanded(
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Puls.soft,
                  borderRadius: BorderRadius.circular(rPill),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 9,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      l.trainingPulsSet(setNumber, totalSets),
                      semanticsLabel: l.trainingPlayerPlanned(
                        setNumber,
                        totalSets,
                      ),
                      style: Puls.text(
                        14,
                        weight: FontWeight.w700,
                        color: Puls.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('training-inline-rest'),
                onPressed: onRestTap,
                style: _style(),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(AppIcons.timer, size: 18),
                      const SizedBox(width: kSpace4),
                      Text(
                        l.trainingPulsRest(restSeconds),
                        semanticsLabel: l.trainingPageRestSeconds(restSeconds),
                        style: type,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  ButtonStyle _style() => TextButton.styleFrom(
    foregroundColor: Puls.mint,
    minimumSize: const Size(72, kMinInteractiveDimension),
    padding: const EdgeInsets.symmetric(horizontal: kSpace4),
  );
}
