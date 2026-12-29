import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../l10n/l10n.dart';
import '../../theme/app_tokens.dart';
import '../../training/exercise_catalog.dart';
import '../../training/exercise_rig.dart';
import '../../widgets/common/motion.dart';
import '../../widgets/design/design.dart';
import 'player/puls_muscles.dart';

String gearLabel(AppLocalizations l10n, ExerciseGear gear) => switch (gear) {
  ExerciseGear.bodyweight => l10n.demoNoGear,
  ExerciseGear.dumbbells => l10n.demoDumbbells,
};

String levelLabel(AppLocalizations l10n, TrainingLevel level) =>
    switch (level) {
      TrainingLevel.beginner => l10n.demoBeginner,
      TrainingLevel.intermediate => l10n.demoIntermediate,
      TrainingLevel.advanced => l10n.demoAdvanced,
    };

/// Only the visible player writes the timeline. The two views share at
/// most one pose while the full-resolution image for a view is decoding.
class ExerciseDemoSession {
  ExerciseStill? _still;
  bool _disposed = false;
  ExerciseMove? _move;
  double _phase = 0;
  bool _playing = false;
  bool _slow = false;
  bool _alternate = false;
  bool _reduced = false;

  void _capture(ExerciseAtlas atlas, double phase) {
    if (_disposed) return;
    _still?.dispose();
    _still = atlas.still(phase);
  }

  void dispose() {
    _disposed = true;
    _still?.dispose();
    _still = null;
  }
}

class ExerciseDemoScope extends InheritedWidget {
  const ExerciseDemoScope({
    super.key,
    required this.session,
    required super.child,
  });

  final ExerciseDemoSession session;

  @override
  bool updateShouldNotify(ExerciseDemoScope oldWidget) =>
      session != oldWidget.session;
}

Future<void> showExerciseDemo(
  BuildContext context,
  ExerciseMove move, {
  ExerciseDemoSession? session,
}) async {
  if (ModalRoute.isCurrentOf(context) == false) return;
  final sheet = _DemoSheet(
    key: const ValueKey('training-exercise-demo-sheet'),
    move: move,
  );
  await showEatovaSheet<void>(
    context,
    session != null && session._move == move
        ? ExerciseDemoScope(session: session, child: sheet)
        : sheet,
  );
}

/// One static frame for a plan or list. There are no tickers in the browser.
class ExerciseIllustration extends StatelessWidget {
  const ExerciseIllustration({super.key, required this.move});
  final ExerciseMove move;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: FutureBuilder<ExerciseRig>(
      initialData: ExerciseRig.ready,
      future: ExerciseRig.shared,
      builder: (_, data) {
        final clip = data.data?.clips[move];
        if (clip == null) return const SizedBox.expand();
        return RepaintBoundary(
          child: CustomPaint(
            painter: ExercisePainter(clip: clip),
            child: const SizedBox.expand(),
          ),
        );
      },
    ),
  );
}

class _DemoSheet extends StatelessWidget {
  const _DemoSheet({super.key, required this.move});
  final ExerciseMove move;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    final steps = move.instructions(l10n).split('\n');
    return SafeArea(
      top: false,
      child: ReadableWidth(
        child: LayoutBuilder(
          builder: (context, viewport) => CustomScrollView(
            shrinkWrap: true,
            slivers: [
              SliverToBoxAdapter(
                child: SheetHeader(
                  compact: viewport.maxHeight < 540,
                  title: move.name(l10n),
                  subtitle:
                      '${move.area(l10n)} · ${gearLabel(l10n, move.gear)}',
                  onClose: () => Navigator.pop(context),
                  closeKey: const ValueKey('exercise-demo-close'),
                ),
              ),
              SliverLayoutBuilder(
                builder: (context, box) {
                  // Reserve space for the controls after the actual wrapped
                  // title, including at large text sizes and in landscape.
                  final available =
                      viewport.maxHeight - box.precedingScrollExtent;
                  final maxHeight = math
                      .min(
                        viewport.maxHeight * .55,
                        available - kMinInteractiveDimension - kSpace16,
                      )
                      .clamp(112.0, 360.0);
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: kPageGutter,
                      ),
                      child: FutureBuilder<ExerciseRig>(
                        initialData: ExerciseRig.ready,
                        future: ExerciseRig.shared,
                        builder: (_, data) {
                          if (data.hasError) {
                            return SignalNote(
                              l10n.demoUnavailable,
                              icon: AppIcons.info,
                            );
                          }
                          final clip = data.data?.clips[move];
                          if (clip == null) return SizedBox(height: maxHeight);
                          // Controls may remain in view after the motion has
                          // scrolled off. Only count the painted stage itself.
                          final width = box.crossAxisExtent - 2 * kPageGutter;
                          final height = (width / clip.aspectRatio(false))
                              .clamp(math.min(maxHeight, 180.0), maxHeight);
                          return ExercisePlayback(
                            clip: clip,
                            maxHeight: height.toDouble(),
                            active:
                                box.scrollOffset < height &&
                                box.remainingPaintExtent > 0,
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  kPageGutter,
                  kSpace16,
                  kPageGutter,
                  kSpace24,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SignalNote(move.tip(l10n)),
                      const SizedBox(height: kSpace20),
                      PulsMuscles(move: move),
                      const SizedBox(height: kSpace20),
                      HeadingSemantics(
                        level: 2,
                        child: Text(
                          l10n.demoInstructions,
                          style: AppType.section(t.ink),
                        ),
                      ),
                      for (int i = 0; i < steps.length; i++) ...[
                        const SizedBox(height: kSpace12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            StepNumber(i + 1, size: 26),
                            const SizedBox(width: kSpace12),
                            Expanded(
                              child: Text(steps[i], style: AppType.body(t.ink)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A compact preview shares the sheet's decoder, motion policy and ticker.
typedef ExercisePreviewControls = ({
  bool playing,
  bool slow,
  bool alternate,
  bool failed,
  VoidCallback toggle,
  VoidCallback speed,
  VoidCallback switchView,
});

typedef ExercisePreviewBuilder =
    Widget Function(ExercisePainter painter, ExercisePreviewControls controls);

class ExercisePlayback extends StatefulWidget {
  const ExercisePlayback({
    super.key,
    required this.clip,
    required this.maxHeight,
    this.preview,
    this.active = true,
  });

  final ExerciseClip clip;
  final double maxHeight;
  final ExercisePreviewBuilder? preview;
  final bool active;

  @override
  State<ExercisePlayback> createState() => _PlayerState();
}

class _PlayerState extends State<ExercisePlayback>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _animation = AnimationController(
    vsync: this,
    value: widget.clip.poster,
    animationBehavior: AnimationBehavior.preserve,
  );
  ExerciseAtlas? _atlas;
  AssetBundle? _bundle;
  Animation<double>? _entrance;
  bool _active = false;
  bool _requested = false;
  bool _loading = false;
  bool _hasFrame = false;
  bool _failed = false;
  bool _slow = false;
  bool _playing = false;
  bool _visible = true;
  bool _scrubbing = false;
  bool? _reduced;
  ExerciseDemoSession? _session;
  bool _sharing = false;

  bool get _inFront => _visible && _active && widget.active;

  // The sheet needs a scrubbable frame even under Reduce Motion. A preview
  // can stay on the shared poster until the user actually asks for playback.
  bool get _needsView =>
      mounted &&
      _inFront &&
      !_failed &&
      (_playing || _requested || _hasFrame || widget.preview == null) &&
      _atlas?.alternate != _requested;

  @override
  void initState() {
    super.initState();
    _animation.addListener(_rememberPhase);
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _visible = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = context
        .dependOnInheritedWidgetOfExactType<ExerciseDemoScope>()
        ?.session;
    if (session != _session) {
      _sharing = false;
      _session = session;
    }
    final route = ModalRoute.of(context);
    if (_entrance != route?.animation) {
      _entrance?.removeStatusListener(_routeChanged);
      _entrance = route?.animation;
      _entrance?.addStatusListener(_routeChanged);
    }
    _active = TickerMode.valuesOf(context).enabled && route?.isCurrent != false;
    _checkMotion();
    _bundle = DefaultAssetBundle.of(context);
    _syncPlayback();
  }

  @override
  void didUpdateWidget(ExercisePlayback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _syncPlayback();
  }

  // At most one decode in flight. A second tap can return immediately to the
  // current view, without allocating a third texture or jumping to its poster.
  Future<void> _loadView() async {
    if (_loading) return;
    _loading = true;
    while (_needsView) {
      final alternate = _requested;
      final ExerciseAtlas next;
      try {
        next = await widget.clip.loadAtlas(alternate, bundle: _bundle);
      } catch (_) {
        if (!_needsView || alternate != _requested) continue;
        setState(() {
          _failed = true;
          if (_atlas == null) _playing = false;
          _requested = _atlas?.alternate ?? false;
        });
        break;
      }
      if (!_needsView || alternate != _requested) {
        next.dispose();
        continue;
      }
      final previous = _atlas;
      if (widget.preview == null &&
          _session == null &&
          !_hasFrame &&
          previous == null &&
          _playing &&
          !_scrubbing &&
          _animation.value == widget.clip.poster) {
        _animation.value = 0;
      }
      setState(() {
        _hasFrame = true;
        _atlas = next;
      });
      previous?.dispose();
    }
    _loading = false;
    if (mounted) _syncPlayback();
  }

  void _switchView() {
    setState(() {
      _requested = !_requested;
      _failed = false;
    });
    _syncPlayback();
  }

  void _checkMotion() {
    // iOS reports Reduce Motion separately from disableAnimations.
    final reduced =
        reducedMotion(context) ||
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .reduceMotion;
    if (_reduced == null) _playing = !reduced;
    if (reduced && _reduced != true) _playing = false;
    _reduced = reduced;
  }

  @override
  void didChangeAccessibilityFeatures() {
    setState(_checkMotion);
    _syncPlayback();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _visible = state == AppLifecycleState.resumed);
    _syncPlayback();
  }

  void _routeChanged(AnimationStatus _) => _syncPlayback();

  void _rememberPhase() {
    if (_sharing) _session?._phase = _animation.value;
  }

  void _syncSession() {
    final session = _session;
    if (session == null) return;
    // The sheet's controls still own user edits when only its image is
    // scrolled away. An inactive route must never overwrite the new owner.
    if (!_active || !_visible || (!widget.active && widget.preview != null)) {
      _sharing = false;
      return;
    }
    if (!_sharing && session._move == widget.clip.move) {
      _animation.value = session._phase;
      _slow = session._slow;
      _requested = session._alternate;
      _playing = session._playing && (_reduced != true || session._reduced);
      if (session._phase != widget.clip.poster) _hasFrame = true;
    }
    _sharing = true;
    session
      .._move = widget.clip.move
      .._playing = _playing
      .._slow = _slow
      .._alternate = _requested
      .._reduced = _reduced ?? false;
    _rememberPhase();
  }

  void _syncPlayback() {
    if (!_inFront && _sharing && _visible && _atlas != null) {
      _session?._capture(_atlas!, _animation.value);
    }
    _syncSession();
    if (!_inFront) {
      // Never retain an offscreen animation sheet.
      if (_atlas != null) _failed = false;
      _atlas?.dispose();
      _atlas = null;
    } else if (_needsView && !_loading) {
      unawaited(_loadView());
    }
    final animate =
        _inFront &&
        _playing &&
        !_scrubbing &&
        _entrance?.isCompleted != false &&
        _atlas?.alternate == _requested;
    if (animate && !_animation.isAnimating) {
      _animation.repeat(period: widget.clip.duration * (_slow ? 2 : 1));
    } else if (!animate && _animation.isAnimating) {
      _animation.stop();
    }
  }

  void _toggle() {
    setState(() {
      _playing = !_playing;
      if (_atlas == null) _failed = false;
    });
    _syncPlayback();
  }

  void _speed() {
    setState(() => _slow = !_slow);
    // A tempo menu returns its selection before the underlying route
    // becomes current again. Restore the selected tempo on resumption.
    final session = _session;
    if (session != null && session._move == widget.clip.move) {
      session._slow = _slow;
    }
    _animation.stop();
    _syncPlayback();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _entrance?.removeStatusListener(_routeChanged);
    _animation.dispose();
    _atlas?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = ExercisePainter(
      clip: widget.clip,
      progress: _animation,
      alternate: _atlas?.alternate ?? _requested,
      atlas: _atlas,
      still: _session?._still,
    );
    if (widget.preview case final preview?) {
      return preview(painter, (
        playing: _playing,
        slow: _slow,
        alternate: _requested,
        failed: _failed,
        toggle: _toggle,
        speed: _speed,
        switchView: _switchView,
      ));
    }
    final l10n = context.l10n;
    final t = context.t;
    final hold =
        widget.clip.move == ExerciseMove.forearmPlank ||
        widget.clip.move == ExerciseMove.sidePlank;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          excludeFromSemantics: true,
          onTap: _toggle,
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: widget.maxHeight,
            padding: const EdgeInsets.all(kSpace4),
            decoration: BoxDecoration(
              color: t.surf2,
              borderRadius: BorderRadius.circular(rCard),
            ),
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('exercise-demo-motion'),
                painter: painter,
              ),
            ),
          ),
        ),
        const SizedBox(height: kSpace8),
        _controls(context),
        if (_failed)
          SignalNote(
            _atlas == null ? l10n.demoUnavailable : l10n.demoAngleUnavailable,
            liveRegion: true,
          ),
        if (hold)
          Text(
            l10n.demoHold,
            textAlign: TextAlign.center,
            style: AppType.callout(t.ink2),
          ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final l10n = context.l10n;
    final t = context.t;
    final speed =
        '${NumberFormat.decimalPattern(l10n.localeName).format(_slow ? .5 : 1)}×';
    return SizedBox(
      height: kMinInteractiveDimension,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IconButton.filled(
            key: const ValueKey('exercise-demo-pause'),
            style: IconButton.styleFrom(
              backgroundColor: t.accent,
              foregroundColor: t.onLime,
              minimumSize: const Size.square(kMinInteractiveDimension),
            ),
            icon: Icon(_playing ? AppIcons.pause : AppIcons.playArrow),
            onPressed: _toggle,
            tooltip: _playing ? l10n.demoPause : l10n.demoPlay,
          ),
          Expanded(
            child: MergeSemantics(
              child: Semantics(
                label: l10n.demoScrub,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                  ),
                  child: AnimatedBuilder(
                    animation: _animation,
                    builder: (context, _) => Slider(
                      key: const ValueKey('exercise-demo-slider'),
                      activeColor: t.accent,
                      inactiveColor: t.ink3,
                      padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                      value: _animation.value,
                      onChangeStart: (_) {
                        _scrubbing = true;
                        _syncPlayback();
                      },
                      onChanged: _failed && _atlas == null
                          ? null
                          : (v) => _animation.value = v,
                      onChangeEnd: (_) {
                        _scrubbing = false;
                        _syncPlayback();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 60,
            child: TextButton(
              key: const ValueKey('exercise-demo-speed'),
              onPressed: _speed,
              style: TextButton.styleFrom(
                foregroundColor: _slow ? t.accentText : t.ink,
                minimumSize: const Size.square(kMinInteractiveDimension),
                padding: const EdgeInsets.symmetric(horizontal: kSpace4),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  speed,
                  semanticsLabel: '${l10n.demoSlow}, $speed',
                  style: AppType.ui(15, weight: FontWeight.w700),
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('exercise-demo-view'),
            onPressed: _switchView,
            style: IconButton.styleFrom(
              foregroundColor: _requested ? t.accentText : t.ink,
              backgroundColor: _requested ? t.accentTint : null,
              minimumSize: const Size.square(kMinInteractiveDimension),
            ),
            icon: Semantics(
              value: l10n.demoAngleOf(_requested ? 2 : 1),
              child: const Icon(AppIcons.changeView),
            ),
            tooltip: l10n.demoAngle,
          ),
        ],
      ),
    );
  }
}
