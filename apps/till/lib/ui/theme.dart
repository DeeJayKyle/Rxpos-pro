import 'package:flutter/material.dart';

/// One set of colours for the whole app. Every look has a light and a dark twin built from its accent, so a pharmacy
/// can pick a colour and still have dark mode. Text on the accent is white or near-black, whichever reads better.
class Look {
  const Look({
    required this.id,
    required this.name,
    required this.group,
    required this.dark,
    required this.ink,
    required this.quiet,
    required this.faint,
    required this.line,
    required this.rail,
    required this.page,
    required this.accent,
    required this.accentSoft,
    required this.accentWash,
    required this.good,
    required this.goodSoft,
    required this.warn,
    required this.amber,
    required this.amberSoft,
    required this.bad,
    required this.badSoft,
    required this.keyCap,
  });
  final String id;
  final String name;
  final String group;
  final bool dark;
  final Color ink, quiet, faint, line, rail, page, accent, accentSoft, accentWash, good, goodSoft, warn, amber, amberSoft, bad, badSoft, keyCap;

  /// The light look the app was approved in, with any accent.
  factory Look.light(String id, String name, String group, Color accent) {
    final a = _deepen(accent, Colors.white);
    return Look(
      id: id, name: name, group: group, dark: false,
      ink: const Color(0xFF1B1B1B), quiet: const Color(0xFF5E5E5B), faint: const Color(0xFF8A8A86), line: const Color(0xFFD9D9D5),
      rail: Color.alphaBlend(a.withValues(alpha: 0.04), const Color(0xFFEDEDEA)), page: Colors.white,
      accent: a, accentSoft: Color.alphaBlend(a.withValues(alpha: 0.2), Colors.white), accentWash: Color.alphaBlend(a.withValues(alpha: 0.09), Colors.white),
      good: const Color(0xFF1A9E2A), goodSoft: const Color(0xFFE4F3E2), warn: const Color(0xFFD5352B), amber: const Color(0xFFC77700),
      amberSoft: const Color(0xFFFFF1D6), bad: const Color(0xFFC62F26), badSoft: const Color(0xFFFBE9E7), keyCap: const Color(0xFFF6F6F4),
    );
  }

  /// The dark twin: deep grey-blue surfaces, soft white text, the accent lifted so it reads on the dark.
  factory Look.darkOf(String id, String name, String group, Color accent, {Color base = const Color(0xFF15181D)}) {
    final a = _lift(accent, base);
    return Look(
      id: id, name: name, group: group, dark: true,
      ink: const Color(0xFFE8EAED), quiet: const Color(0xFFA7ACB3), faint: const Color(0xFF7A8088),
      line: Color.alphaBlend(Colors.white.withValues(alpha: 0.13), base),
      rail: Color.alphaBlend(Colors.white.withValues(alpha: 0.04), base), page: base,
      accent: a, accentSoft: Color.alphaBlend(a.withValues(alpha: 0.3), base), accentWash: Color.alphaBlend(a.withValues(alpha: 0.14), base),
      good: const Color(0xFF4CC25A), goodSoft: Color.alphaBlend(const Color(0xFF4CC25A).withValues(alpha: 0.16), base),
      warn: const Color(0xFFFF6B5E), amber: const Color(0xFFF2A93B), amberSoft: Color.alphaBlend(const Color(0xFFF2A93B).withValues(alpha: 0.16), base),
      bad: const Color(0xFFFF6B5E), badSoft: Color.alphaBlend(const Color(0xFFFF6B5E).withValues(alpha: 0.16), base),
      keyCap: Color.alphaBlend(Colors.white.withValues(alpha: 0.07), base),
    );
  }

  /// Text that sits on the accent (a filled button): white, or near-black when white would not read.
  Color get onAccent => contrast(Colors.white, accent) >= 4.5 ? Colors.white : const Color(0xFF111111);
}

/// WCAG contrast ratio between two colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

Color _deepen(Color c, Color on) {
  var h = HSLColor.fromColor(c);
  for (var i = 0; i < 20 && contrast(h.toColor(), on) < 4.5; i++) {
    h = h.withLightness((h.lightness - 0.03).clamp(0.0, 1.0));
  }
  return h.toColor();
}

Color _lift(Color c, Color on) {
  var h = HSLColor.fromColor(c);
  for (var i = 0; i < 20 && contrast(h.toColor(), on) < 4.5; i++) {
    h = h.withLightness((h.lightness + 0.03).clamp(0.0, 1.0));
  }
  return h.toColor();
}

/// A look family: a name and an accent, with a light and a dark twin. Some looks are dark first.
class LookFamily {
  const LookFamily(this.id, this.name, this.group, this.accent, {this.darkBase, this.darkFirst = false});
  final String id;
  final String name;
  final String group;
  final Color accent;
  final Color? darkBase;
  final bool darkFirst;

  Look get light => id == 'contrast' ? Looks.contrastLight : Look.light(id, name, group, accent);
  Look get dark => id == 'contrast'
      ? Looks.contrastDark
      : Look.darkOf(id, name, group, accent, base: darkBase ?? const Color(0xFF15181D));
}

abstract final class Looks {
  static const families = [
    LookFamily('blue', 'Pharmacy Blue', 'Clinic', Color(0xFF2B6FD6)),
    LookFamily('teal', 'Mint Teal', 'Clinic', Color(0xFF0E8C7F), darkBase: Color(0xFF111B22)),
    LookFamily('contrast', 'High contrast', 'Clinic', Color(0xFF0040C0)),
    LookFamily('sky', 'Sky Blue', 'Blues', Color(0xFF1E88E5)),
    LookFamily('cyan', 'Ocean Cyan', 'Blues', Color(0xFF00838F)),
    LookFamily('steel', 'Steel Blue', 'Blues', Color(0xFF41698F)),
    LookFamily('navy', 'Midnight Navy', 'Blues', Color(0xFF4F7DF0), darkBase: Color(0xFF0E1526), darkFirst: true),
    LookFamily('green', 'Pharmacy Green', 'Greens', Color(0xFF1B873F)),
    LookFamily('emerald', 'Emerald Mint', 'Greens', Color(0xFF0E9F6E)),
    LookFamily('sage', 'Sage', 'Greens', Color(0xFF5B7F5E)),
    LookFamily('purple', 'Royal Purple', 'Purples', Color(0xFF6B3FC9)),
    LookFamily('indigo', 'Alabaster Indigo', 'Purples', Color(0xFF4B4FC4)),
    LookFamily('violet', 'Twilight Violet', 'Purples', Color(0xFF9B7BF0), darkBase: Color(0xFF17131F), darkFirst: true),
    LookFamily('terracotta', 'Sandstone and Terracotta', 'Warm', Color(0xFFB5532E)),
    LookFamily('amber', 'Pharmacy Amber', 'Warm', Color(0xFFB86E00)),
    LookFamily('graphite', 'Graphite Amber', 'Warm', Color(0xFFF0A030), darkBase: Color(0xFF1A1A1A), darkFirst: true),
    LookFamily('scarlet', 'Monochrome and Scarlet', 'Neutral', Color(0xFFC62828)),
    LookFamily('lime', 'Graphite and Lime', 'Neutral', Color(0xFF8BC34A), darkBase: Color(0xFF1B1D1A), darkFirst: true),
  ];

  static LookFamily family(String id) => families.firstWhere((f) => f.id == id, orElse: () => families.first);

  static final light = families.first.light;

  static final contrastLight = Look(
    id: 'contrast', name: 'High contrast', group: 'Clinic', dark: false,
    ink: Colors.black, quiet: const Color(0xFF262626), faint: const Color(0xFF4A4A4A), line: const Color(0xFF5A5A5A), rail: const Color(0xFFF0F0F0),
    page: Colors.white, accent: const Color(0xFF0040C0), accentSoft: const Color(0xFFC9D8F7), accentWash: const Color(0xFFE6EDFB),
    good: const Color(0xFF006B12), goodSoft: const Color(0xFFDDF0DF), warn: const Color(0xFFB00000), amber: const Color(0xFF8A4B00),
    amberSoft: const Color(0xFFFFEBC7), bad: const Color(0xFFB00000), badSoft: const Color(0xFFFBE0DE), keyCap: const Color(0xFFF2F2F2),
  );

  static final contrastDark = Look(
    id: 'contrast', name: 'High contrast', group: 'Clinic', dark: true,
    ink: Colors.white, quiet: const Color(0xFFE0E0E0), faint: const Color(0xFFBDBDBD), line: const Color(0xFFA0A0A0), rail: const Color(0xFF0D0D0D),
    page: Colors.black, accent: const Color(0xFF8AB4FF), accentSoft: const Color(0xFF1E3566), accentWash: const Color(0xFF13213F),
    good: const Color(0xFF7CE08A), goodSoft: const Color(0xFF12301A), warn: const Color(0xFFFF8A80), amber: const Color(0xFFFFC266),
    amberSoft: const Color(0xFF3A2A0C), bad: const Color(0xFFFF8A80), badSoft: const Color(0xFF3D1512), keyCap: const Color(0xFF1C1C1C),
  );
}

/// The colours in use now. Read through getters, so a change of look repaints every page.
abstract final class Palette {
  static Look _now = Looks.light;
  static Look get now => _now;
  static void use(Look l) => _now = l;

  static Color get ink => _now.ink;
  static Color get quiet => _now.quiet;
  static Color get faint => _now.faint;
  static Color get line => _now.line;
  static Color get rail => _now.rail;
  static Color get page => _now.page;
  static Color get accent => _now.accent;
  static Color get accentSoft => _now.accentSoft;
  static Color get accentWash => _now.accentWash;
  static Color get good => _now.good;
  static Color get goodSoft => _now.goodSoft;
  static Color get warn => _now.warn;
  static Color get amber => _now.amber;
  static Color get amberSoft => _now.amberSoft;
  static Color get bad => _now.bad;
  static Color get badSoft => _now.badSoft;
  static Color get keyCap => _now.keyCap;
  static Color get onAccent => _now.onAccent;
}

/// Paper is always white with black ink, whatever the look: receipts, labels and statements shown on screen.
abstract final class Paper {
  static const white = Colors.white;
  static const ink = Color(0xFF1B1B1B);
  static const quiet = Color(0xFF5E5E5B);
  static const line = Color(0xFFD9D9D5);
}

ThemeData buildTheme([Look? look]) {
  final l = look ?? Palette.now;
  final brightness = l.dark ? Brightness.dark : Brightness.light;
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(seedColor: l.accent, brightness: brightness, surface: l.page)
        .copyWith(primary: l.accent, onPrimary: l.onAccent, error: l.warn, onSurface: l.ink, outline: l.line, outlineVariant: l.line),
    scaffoldBackgroundColor: l.page,
    canvasColor: l.page,
    dividerColor: l.line,
    splashFactory: NoSplash.splashFactory, // no ripples: the till answers at once, without slow ink
    visualDensity: VisualDensity.compact,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: l.ink, displayColor: l.ink),
    dividerTheme: DividerThemeData(color: l.line, space: 1, thickness: 1),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    popupMenuTheme: PopupMenuThemeData(color: l.dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.06), l.page) : null),
    dialogTheme: DialogThemeData(backgroundColor: l.dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.05), l.page) : null),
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

  /// [d], or no motion at all when Windows is set not to show animations (Accessibility, Visual effects).
  static Duration of(BuildContext context, Duration d) => MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : d;
}
