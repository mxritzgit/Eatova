part of 'exercise_rig.dart';

/// The animation repaints a single tile without rebuilding the demo sheet.
class ExercisePainter extends CustomPainter {
  ExercisePainter({
    required this.clip,
    this.progress,
    this.alternate = false,
    this.atlas,
    this.still,
  }) : super(repaint: progress);

  final ExerciseClip clip;
  final Animation<double>? progress;
  final bool alternate;
  final ExerciseAtlas? atlas;
  final ExerciseStill? still;

  // Bilinear sampling stays within the transparent border of each tile.
  static final _paint = Paint()..filterQuality = FilterQuality.low;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final view = atlas;
    final image = view?._image;
    if (image == null || view!._clip != clip || view.alternate != alternate) {
      final pose = still?._image;
      if (pose != null &&
          still?.clip == clip &&
          still?.alternate == alternate) {
        _draw(
          canvas,
          size,
          pose,
          Rect.fromLTWH(0, 0, pose.width.toDouble(), pose.height.toDouble()),
        );
        return;
      }
      _draw(canvas, size, clip._sheet, clip._thumbnail);
      return;
    }

    final grid = clip._view(alternate);
    // The exported loop omits the duplicate final pose. Scrubbing to the
    // very end therefore shows exactly the frame at the start of the loop.
    final phase = progress?.value ?? clip.poster;
    final tick = (phase * clip._frames.length).round() % clip._frames.length;
    _draw(canvas, size, image, grid.tile(clip._frames[tick]));
  }

  void _draw(Canvas canvas, Size size, ui.Image image, Rect source) {
    final fitted = applyBoxFit(BoxFit.contain, source.size, size);
    final target = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(image, source, target, _paint);
  }

  @override
  bool shouldRepaint(ExercisePainter old) =>
      old.clip != clip ||
      old.progress != progress ||
      old.atlas != atlas ||
      old.still != still ||
      old.alternate != alternate;
}
