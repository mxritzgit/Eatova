import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'puls.dart';

/// The ticks are static. Only the leading arc follows the playback clock.
class PulsRing extends StatelessWidget {
  const PulsRing({super.key, required this.progress});

  final Animation<double> progress;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: const _Dial(),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _Arc(progress),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ),
  );
}

double _stroke(Size size) => (size.shortestSide * .019).clamp(2.0, 7.0);

class _Dial extends CustomPainter {
  const _Dial();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = _stroke(size);
    final radius = (size.shortestSide - stroke) / 2;
    if (radius <= 0) return;
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Puls.ink.withValues(alpha: .16)
        ..strokeWidth = stroke,
    );
    final tick = Paint()
      ..color = Puls.muted.withValues(alpha: .74)
      ..strokeWidth = math.max(1.0, stroke * .2);
    final count = radius < 88 ? 48 : 88;
    final inner = radius - stroke * 2.25;
    for (var n = 0; n < count; n++) {
      final direction = Offset.fromDirection(2 * math.pi * n / count);
      canvas.drawLine(
        center + direction * inner,
        center + direction * (inner + stroke * .72),
        tick,
      );
    }
  }

  @override
  bool shouldRepaint(_Dial old) => false;
}

class _Arc extends CustomPainter {
  _Arc(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = _stroke(size);
    if (progress.value <= 0 || size.shortestSide <= stroke) return;
    canvas.drawArc(
      (Offset.zero & size).deflate(stroke * .5),
      -math.pi / 2,
      2 * math.pi * progress.value,
      false,
      Paint()
        ..color = Puls.mint
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_Arc old) => old.progress != progress;
}
