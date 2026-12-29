import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_icons.dart';
import '../../theme/app_tokens.dart';
import 'motion.dart';

/// Standard toast durations — deliberately short.
///
/// These are DWELL times, not motion: they must NOT run through
/// [motionDuration]. Reduced to 0 under "reduce motion" the toast would be gone
/// before anyone can read it — a behaviour bug, not an a11y fix.
const Duration kSnackShort = Duration(milliseconds: 1600); // plain confirmation
const Duration kSnackAction = Duration(
  milliseconds: 4000,
); // with action (undo)
// — long enough to read the toast and still reach the undo (owner decision
// 2026-11-01; it was 2.2 s). With a screen reader it does not time out at
// all ([_AutoDismiss]).
const Duration kSnackError = Duration(milliseconds: 3000);

/// Meaning instead of color: non-visual layers say WHAT a toast is, the theme
/// decides the tone. Passing `Color` constants ruled out light mode and spread
/// design decisions into the logic.
enum SnackTone { positive, neutral, warning, error }

Color _toneColor(AppTokens t, SnackTone tone) => switch (tone) {
  SnackTone.positive => t.lime,
  SnackTone.neutral => t.ink2,
  SnackTone.warning => t.warning,
  SnackTone.error => t.danger,
};

/// The glyph a toast shows when its caller names none: every toast carries
/// the tone disc, so feedback looks the same on every screen.
IconData _toneIcon(SnackTone tone) => switch (tone) {
  SnackTone.positive => AppIcons.checkCircle,
  SnackTone.neutral => AppIcons.info,
  SnackTone.warning => AppIcons.warning,
  SnackTone.error => AppIcons.error,
};

/// Alpha of the disc behind the glyph. Glyph and disc share one color, so the
/// disc IS the glyph's ground — the correction below has to know it.
const double _kSnackIconTint = 0.18;

/// Contrast floor for the glyph on that disc: WCAG 1.4.11 asks 3:1 for
/// graphical objects, plus a little headroom.
const double _kSnackIconMinContrast = 3.2;

/// Contrast ratio per WCAG 2.1 (1..21).
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// A [tone] that stays legible on the toast.
///
/// Correct against the actual toast surface and its own foreground. This
/// works with both pale lavender and dark/custom surfaces; assuming the page
/// background or mixing towards page ink can reverse the correction.
Color _legibleOnSnack(Color tone, Color ground, Color onGround) {
  bool holds(Color c) =>
      _contrast(
        c,
        Color.alphaBlend(c.withValues(alpha: _kSnackIconTint), ground),
      ) >=
      _kSnackIconMinContrast;
  if (holds(tone)) return tone;
  // Postcondition (P9-04b): the search only ever returns `hi`, and `hi` starts
  // at the FULL mix without being tested. Verify that upper bound first — if
  // even `onGround` misses the floor, no point on the line reaches it and
  // there is nothing to search for. Report it instead of handing back a value
  // that quietly breaks the contract. With the shipped palettes this cannot
  // happen (`onForest` on its own disc over `forest` is far above the floor),
  // so the branch is a guard against a future toast surface, not a live case.
  if (!holds(onGround)) {
    assert(
      false,
      'Snack tone: even the full mix towards $onGround stays under '
      '$_kSnackIconMinContrast:1 on $ground — this surface has no legible '
      'glyph tone at all, so the toast needs a different ground, not a '
      'different tone.',
    );
    return onGround;
  }
  // Binary search on the mix. Monotonic: lightening the glyph lifts its disc
  // by only 18 % of the same step. 8 rounds ≈ 1/256, the color resolution.
  // `hi` is now a verified solution, so the invariant "hi holds, lo does not"
  // is true on entry and preserved by every round.
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 8; i++) {
    final mid = (lo + hi) / 2;
    if (holds(Color.lerp(tone, onGround, mid)!)) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return Color.lerp(tone, onGround, hi)!;
}

/// Shows a short floating toast. ALWAYS removes the current one first so
/// snackbars do not stack on rapid actions. Without [icon] the toast shows
/// its [tone]'s glyph.
///
/// Auto-dismiss: Flutter's built-in snackbar timer does NOT fire reliably when
/// system animations are off ("reduce motion") — the entrance completes
/// synchronously and the timer never starts. Hence an own dismiss timer on the
/// content's lifecycle ([_AutoDismiss]), cancelled on dispose. A toast with
/// an [action] stays while a screen reader is on, as Flutter's own does.
void showAppSnack(
  BuildContext context,
  String message, {
  IconData? icon,
  SnackTone tone = SnackTone.positive,
  Color? accent,
  SnackBarAction? action,
  Duration? duration,
  ValueChanged<SnackBarClosedReason>? onClosed,
}) {
  // A live sheet host wins over the caller's own messenger: the root one
  // paints UNDER a modal sheet's scrim, where an undo button looks alive but
  // is dead (review F3-02). Store toasts arrive with the home page context
  // and are redirected the same way.
  final host = SnackHost._topmost;
  final messenger = host?._messenger ?? ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.removeCurrentSnackBar();
  final glyph = icon ?? _toneIcon(tone);
  // The toast sits on the brand surface (snackBarTheme), so the icon takes the
  // lime accent, not the card accent, which would be invisible here. [accent]
  // stays as a direct override for surfaces that still pass a color. Whichever
  // it is, [_SnackIcon] lifts it onto that surface's contrast floor.
  final effectiveAccent = accent ?? _toneColor(context.t, tone);
  final effective = duration ?? (action != null ? kSnackAction : kSnackShort);
  final target = host?.context ?? context;
  final scaler = MediaQuery.textScalerOf(target);
  // Keep the entire row for the message if Undo would leave less than
  // eight em. Material's built-in overflow layout still reserves 40%.
  final stacked = action != null &&
      MediaQuery.sizeOf(target).width - 72 - 34 - 48 -
              TextPainter.computeWidth(
                text: TextSpan(
                  text: action.label,
                  style: Theme.of(target).textTheme.labelLarge,
                ),
                textScaler: scaler,
                textDirection: Directionality.of(target),
              ) <
          scaler.scale(13.5) * 8;
  final line = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _SnackIcon(icon: glyph, accent: effectiveAccent),
      const SizedBox(width: 10),
      Flexible(child: _SnackMessage(message, stacked: stacked)),
    ],
  );
  final snackBar = SnackBar(
    duration: effective,
    // The same lifetime and native action apply in either layout.
    persist: action != null,
    actionOverflowThreshold: 1,
    content: _AutoDismiss(
      duration: effective,
      holdForScreenReader: action != null,
      child: stacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line,
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ],
            )
          : line,
    ),
    action: stacked ? null : action,
  );
  final closed = host != null
      ? host._show(snackBar, message, stacked: stacked)
      : messenger.showSnackBar(snackBar).closed;
  if (onClosed != null) closed?.then(onClosed);
}

// Floating margin, content padding and a little headroom for line rounding.
const double _snackInsets = 52;

double _actionHeight(TextScaler scaler, bool stacked) =>
    stacked ? math.max(48.0, scaler.scale(20) + 16) : 0;

/// The strip belongs to the current sheet, which can be much shorter than
/// the window. Publish its height to the snack even as the keyboard moves.
class _SnackSpace extends InheritedWidget {
  const _SnackSpace({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_SnackSpace oldWidget) => height != oldWidget.height;
}

/// Keep Undo fixed and the whole message accessible for long meal names.
class _SnackMessage extends StatelessWidget {
  const _SnackMessage(this.message, {required this.stacked});

  final String message;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final strip = context.dependOnInheritedWidgetOfExactType<_SnackSpace>();
    final media = MediaQuery.of(context);
    final height = strip?.height ??
        (media.size.height - media.viewInsets.bottom - media.padding.vertical) * .6;
    final maxHeight = math.max(
      media.textScaler.scale(16),
      height - _snackInsets - _actionHeight(media.textScaler, stacked),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final text = Text(message);
        final painter = TextPainter(
          text: TextSpan(text: message, style: DefaultTextStyle.of(context).style),
          textDirection: Directionality.of(context),
          textScaler: media.textScaler,
        )..layout(maxWidth: box.maxWidth);
        final needsScroll = painter.height > maxHeight;
        painter.dispose();
        if (!needsScroll) return text;
        return SizedBox(
          height: maxHeight,
          child: SingleChildScrollView(primary: false, child: text),
        );
      },
    );
  }
}

/// Toast surface INSIDE a modal sheet that stays open after actions (add-meal,
/// favorites).
///
/// Wraps the sheet content in its own [ScaffoldMessenger]. While a toast
/// shows, the host reserves a strip below the content and presents the toast
/// there on a transparent [Scaffold] — so it sits below the last row instead
/// of on it, and the content above stays tappable. Without a toast the strip
/// has no height and ignores pointers. While the host's route is on the
/// navigator it is the target of every [showAppSnack] — sheet-local and
/// store-emitted alike — so toasts land above the scrim. Nested hosts stack;
/// the topmost live one wins.
class SnackHost extends StatefulWidget {
  const SnackHost({
    super.key,
    required this.child,
    this.enabled = true,
    this.currentRouteOnly = false,
    this.measureToast = false,
    this.minPinnedHeight = 0,
  });

  final Widget child;

  /// Retained tabs must opt out while hidden or covered by another route.
  final bool enabled;

  /// Page hosts yield immediately when another route covers them.
  final bool currentRouteOnly;

  /// For scrollable sheets that can yield space to multiline feedback.
  /// Fixed-header editors retain their established reservation until adapted.
  final bool measureToast;

  /// Below this height scroll the header and results together. Opt in only
  /// with a shrink-wrapping column and a loose Flexible scroll area.
  final double minPinnedHeight;

  static final List<_SnackHostState> _hosts = <_SnackHostState>[];

  static _SnackHostState? get _topmost {
    for (final host in _hosts.reversed) {
      if (host._isLive) return host;
    }
    return null;
  }

  /// Is some sheet host currently the toast target? For tests that pin the
  /// routing without inspecting the tree.
  @visibleForTesting
  static bool get hasLiveHost => _topmost != null;

  /// Empties the registry — for tests whose tree is not unmounted between
  /// cases. Hosts unregister themselves in `dispose` otherwise.
  @visibleForTesting
  static void debugResetHosts() => _hosts.clear();

  @override
  State<SnackHost> createState() => _SnackHostState();
}

class _SnackHostState extends State<SnackHost> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  ModalRoute<dynamic>? _route;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _current;
  bool _visible = false;
  String _message = '';
  bool _stacked = false;
  String? _actionLabel;

  ScaffoldMessengerState? get _messenger => _messengerKey.currentState;

  /// Live only while the host's route is on the navigator: a popped sheet
  /// stays in the tree for its exit animation but must not catch toasts, and
  /// a host without a route is never a target.
  bool get _isLive =>
      mounted &&
      widget.enabled &&
      (_route?.isActive ?? false) &&
      (!widget.currentRouteOnly || (_route?.isCurrent ?? false));

  @override
  void initState() {
    super.initState();
    SnackHost._hosts.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    assert(
      _route != null,
      'SnackHost needs a route (ModalRoute.of) to know when it stops being live',
    );
  }

  @override
  void dispose() {
    SnackHost._hosts.remove(this);
    super.dispose();
  }

  /// Presents [snackBar] and keeps the strip reserved until it has closed —
  /// the controller's `closed` future is the only lifecycle signal needed.
  Future<SnackBarClosedReason>? _show(
    SnackBar snackBar,
    String message, {
    required bool stacked,
  }) {
    final messenger = _messenger;
    if (messenger == null) return null;
    setState(() {
      _visible = true;
      _message = message;
      _stacked = stacked;
      _actionLabel = snackBar.action?.label;
    });
    final controller = messenger.showSnackBar(snackBar);
    _current = controller;
    controller.closed.then((_) {
      if (!mounted || !identical(_current, controller)) return;
      setState(() {
        _visible = false;
        _current = null;
      });
    });
    return controller.closed;
  }

  /// Real fonts and large text can wrap past the old two-line estimate.
  double _toastReserve(BuildContext context, double width) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final twoLines = 2 * scaler.scale(13.5) * 1.5;
    if (!widget.measureToast && !_stacked) {
      return math.max(48.0, twoLines + 28) + 24;
    }
    final direction = Directionality.of(context);
    final style = theme.snackBarTheme.contentTextStyle ?? AppType.ui(13.5);
    double measure(String text, TextStyle style, double maxWidth) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
      )..layout(maxWidth: maxWidth);
      final result = maxWidth.isFinite ? painter.height : painter.width;
      painter.dispose();
      return result;
    }

    final actionWidth = _actionLabel == null
        ? 0.0
        : measure(_actionLabel!, theme.textTheme.labelLarge!, double.infinity) +
              48;
    // 40 px inset (snackBarTheme.insetPadding) plus 2 x 16 content padding.
    final textWidth = math.max(
      1.0,
      width - 72 - 34 - actionWidth,
    );
    final textHeight = measure(_message, style, textWidth);
    final extra = _actionHeight(scaler, _stacked);
    return math.max(48.0, math.max(twoLines, textHeight) + 28) +
        extra +
        24 +
        MediaQuery.viewPaddingOf(context).bottom;
  }

  Widget _content() {
    if (widget.minPinnedHeight == 0) return widget.child;
    // Measure inside the animated padding, including intermediate frames.
    // Keep the search field mounted as the keyboard changes the viewport.
    return LayoutBuilder(
      builder: (context, box) {
        final scrollAll = box.maxHeight < widget.minPinnedHeight;
        return SingleChildScrollView(
          primary: false,
          physics: scrollAll ? null : const NeverScrollableScrollPhysics(),
          child: ConstrainedBox(
            // Unbounded height lets the inner list take its natural height.
            constraints: BoxConstraints(
              maxHeight: scrollAll ? double.infinity : box.maxHeight,
            ),
            child: widget.child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // A message must leave at least one row of the sheet in reach.
        final reserve = _visible
            ? math.min(
                _toastReserve(context, constraints.maxWidth),
                math.max(0.0, constraints.maxHeight - 64),
              )
            : 0.0;
        return ScaffoldMessenger(
          key: _messengerKey,
          child: Stack(
            children: <Widget>[
              AnimatedPadding(
                duration: motionDuration(
                  context,
                  const Duration(milliseconds: 160),
                ),
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.only(bottom: reserve),
                child: _content(),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: reserve,
                child: IgnorePointer(
                  ignoring: !_visible,
                  child: _SnackSpace(
                    height: reserve - MediaQuery.viewPaddingOf(context).bottom,
                    child: const Scaffold(
                      backgroundColor: Colors.transparent,
                      // The sheet already lifts itself above the keyboard.
                      resizeToAvoidBottomInset: false,
                      body: SizedBox.shrink(),
                    ),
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

/// Attaches a dismiss timer to the snackbar content, covering the case where
/// the built-in auto-dismiss does not fire (animations off). Bound to the
/// content's state, so dispose cancels it — no dangling timer in tests.
class _AutoDismiss extends StatefulWidget {
  const _AutoDismiss({
    required this.child,
    required this.duration,
    this.holdForScreenReader = false,
  });

  final Widget child;
  final Duration duration;

  /// A toast with an action (undo) does not time out while TalkBack or
  /// VoiceOver is on: swiping to the action takes longer than any dwell
  /// time. Flutter's SnackBar keeps such a toast the same way; it leaves
  /// with its action, a swipe, the screen reader's dismiss or the next toast.
  final bool holdForScreenReader;

  @override
  State<_AutoDismiss> createState() => _AutoDismissState();
}

class _AutoDismissState extends State<_AutoDismiss> {
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A reader may start or stop while an undo is on screen. Give the
    // action its full dwell time when the reader stops.
    if (widget.holdForScreenReader &&
        MediaQuery.accessibleNavigationOf(context)) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    // Slightly after the snackbar duration: gives the built-in timer priority
    // but steps in when it does not fire.
    _timer ??= Timer(widget.duration + const Duration(milliseconds: 400), () {
      if (!mounted) return;
      // removeCurrentSnackBar (not hideCurrentSnackBar): removes IMMEDIATELY
      // without exit animation, so it is gone even with animations off.
      ScaffoldMessenger.maybeOf(
        context,
      )?.removeCurrentSnackBar(reason: SnackBarClosedReason.timeout);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Small icon that pops in on appearance (easeOutBack scale).
class _SnackIcon extends StatelessWidget {
  const _SnackIcon({required this.icon, required this.accent});

  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    // The ground comes from the theme rather than from a token guess, so the
    // math follows if the toast surface is ever repainted.
    final snackTheme = Theme.of(context).snackBarTheme;
    final ground = snackTheme.backgroundColor ?? context.t.forest;
    final onGround = snackTheme.contentTextStyle?.color ?? context.t.onForest;
    final tone = _legibleOnSnack(accent, ground, onGround);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.5, end: 1.0),
      duration: motionDuration(context, const Duration(milliseconds: 260)),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Transform.scale(scale: t, child: child),
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: tone.withValues(alpha: _kSnackIconTint),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: AppIconSize.small, color: tone),
      ),
    );
  }
}
