import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'app_tokens.dart';

/// The workout takes over the display like the dedicated media player it is.
/// A local theme also follows the route's menus, dialogs and bottom sheets.
abstract final class Puls {
  static const mint = Color(0xFF92FAD8);
  static const onMint = Color(0xFF142B29);
  static const ink = Color(0xFFF6F7FF);
  static const muted = Color(0xFFC0BBDE);
  static const soft = Color(0x14FFFFFF);
  static const line = Color(0x25FFFFFF);
  static const primaryMuscle = Color(0xFFFB3725);
  static const secondaryMuscle = Color(0xFFEDB097);
  static const _night = Color(0xFF19152E);
  static const _sheet = Color(0xFF211F3F);
  static const _panel = Color(0xFF302C50);
  static const background = RadialGradient(
    center: Alignment(0, -.16),
    radius: 1.08,
    colors: [Color(0xFF6551AA), Color(0xFF362C6B), _night],
    stops: [0, .48, 1],
  );

  static TextStyle text(
    double size, {
    FontWeight weight = FontWeight.w600,
    Color color = ink,
    double height = 1.2,
    double spacing = 0,
  }) => TextStyle(
    fontFamily: 'DMSans',
    fontFamilyFallback: const [AppType.uiFamily],
    fontSize: size,
    color: color,
    height: height,
    letterSpacing: spacing,
    fontWeight: weight,
    fontVariations: [FontVariation.weight(weight.value.toDouble())],
  );

  static final ThemeData theme = _build();

  static ThemeData _build() {
    final t = AppTokens.dark.copyWith(
      bg: _sheet,
      surf: _panel,
      surf2: const Color(0xFF363255),
      surfRaised: const Color(0xFF393459),
      surfWell: _night,
      surfLit: _panel,
      tile: soft,
      line: line,
      lineStrong: const Color(0x47FFFFFF),
      ink: ink,
      inkSoft: const Color(0xFFEBE8FF),
      inkMuted: muted,
      ink2: muted,
      ink3: muted,
      lime: mint,
      onLime: onMint,
      forest: mint,
      onForest: onMint,
      onAccentMuted: onMint,
      accent: mint,
      accentText: mint,
      accentTint: const Color(0x1B92FAD8),
      accentTintStrong: const Color(0x3392FAD8),
      accentGlow: const Color(0x4492FAD8),
      progressAccent: mint,
      arcStart: mint,
      arcEnd: mint,
      arcTrack: line,
      field: soft,
      softFill: soft,
      fieldFocus: const Color(0x1F92FAD8),
    );
    final base = buildEatovaTheme(Brightness.dark);
    final typography = base.textTheme.apply(
      fontFamily: 'DMSans',
      bodyColor: ink,
      displayColor: ink,
    );
    return base.copyWith(
      extensions: [t],
      textTheme: typography,
      primaryTextTheme: typography,
      scaffoldBackgroundColor: _night,
      canvasColor: _sheet,
      colorScheme: base.colorScheme.copyWith(
        primary: mint,
        onPrimary: onMint,
        secondary: mint,
        onSecondary: onMint,
        surface: _sheet,
        onSurface: ink,
        surfaceContainerHighest: _panel,
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: _sheet,
        modalBackgroundColor: _sheet,
      ),
      dialogTheme: base.dialogTheme.copyWith(backgroundColor: _sheet),
      popupMenuTheme: base.popupMenuTheme.copyWith(color: _panel),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: mint,
        selectionColor: Color(0x6692FAD8),
        selectionHandleColor: mint,
      ),
    );
  }
}
