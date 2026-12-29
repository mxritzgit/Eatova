import 'package:flutter/widgets.dart';

// ---------------------------------------------------------------------------
// TEXT SCALE — width reservation instead of `FittedBox(scaleDown)`.
//
// A FittedBox around a label neutralises the system font size: a 10.5 px
// caption stays 10.5 px at 1.3x. Reserving width that grows with the scaler
// (capped, so the neighbour does not vanish) keeps the text honest and the
// row aligned.
// ---------------------------------------------------------------------------

/// [base] logical px grown with the system font, clamped to `[base, max]`.
/// [max] defaults to 1.5x [base].
double scaledWidth(BuildContext context, double base, {double? max}) {
  final scaler = MediaQuery.textScalerOf(context);
  return scaler.scale(base).clamp(base, max ?? base * 1.5);
}

/// Use shorter hints and full-width rows when icons and the enlarged text
/// would otherwise compete for the same space.
bool narrowWithLargeText(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 380 &&
    MediaQuery.textScalerOf(context).scale(14) > 21;
