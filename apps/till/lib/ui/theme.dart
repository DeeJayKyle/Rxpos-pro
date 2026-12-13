import 'package:flutter/material.dart';

/// The approved look: light, calm greys, one blue accent, green for money that goes back to the customer.
abstract final class Palette {
  static const ink = Color(0xFF1B1B1B);
  static const quiet = Color(0xFF5E5E5B);
  static const faint = Color(0xFF8A8A86);
  static const line = Color(0xFFD9D9D5);
  static const rail = Color(0xFFEDEDEA);
  static const page = Color(0xFFFFFFFF);
  static const accent = Color(0xFF2B6FD6);
  static const accentSoft = Color(0xFFD5E2F5);
  static const accentWash = Color(0xFFEAF1FB);
  static const good = Color(0xFF1A9E2A);
  static const goodSoft = Color(0xFFE4F3E2);
  static const warn = Color(0xFFD5352B);
  static const amber = Color(0xFFC77700);
  static const amberSoft = Color(0xFFFFF1D6);
  static const bad = Color(0xFFC62F26);
  static const badSoft = Color(0xFFFBE9E7);
  static const keyCap = Color(0xFFF6F6F4);
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    colorScheme: ColorScheme.fromSeed(seedColor: Palette.accent, brightness: Brightness.light, surface: Palette.page)
        .copyWith(primary: Palette.accent, error: Palette.warn),
    scaffoldBackgroundColor: Palette.page,
    dividerColor: Palette.line,
    splashFactory: NoSplash.splashFactory, // no ripples: the till answers at once, without slow ink
    visualDensity: VisualDensity.compact,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: Palette.ink, displayColor: Palette.ink),
    dividerTheme: const DividerThemeData(color: Palette.line, space: 1, thickness: 1),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}

/// Short, smooth motion everywhere: nothing on the till waits for an animation.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 180);
  static const curve = Curves.easeOutCubic;
}
