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
    Color? menu,
    Color? menuInk,
    Color? menuQuiet,
    Color? menuSel,
    Color? menuSelInk,
    Color? menuMark,
    this.swatches = const [],
  })  : _menu = menu,
        _menuInk = menuInk,
        _menuQuiet = menuQuiet,
        _menuSel = menuSel,
        _menuSelInk = menuSelInk,
        _menuMark = menuMark;
  final String id;
  final String name;
  final String group;
  final bool dark;
  final Color ink, quiet, faint, line, rail, page, accent, accentSoft, accentWash, good, goodSoft, warn, amber, amberSoft, bad, badSoft, keyCap;

  // The side menu. Most looks draw it in the page's own colours; the colour collection gives it a branded colour of
  // its own, in light and dark alike.
  final Color? _menu, _menuInk, _menuQuiet, _menuSel, _menuSelInk, _menuMark;
  Color get menu => _menu ?? rail;
  Color get menuInk => _menuInk ?? ink;
  Color get menuQuiet => _menuQuiet ?? quiet;
  Color get menuSel => _menuSel ?? accentSoft; // the chosen page
  Color get menuSelInk => _menuSelInk ?? ink;
  Color get menuMark => _menuMark ?? accent; // the edge of the chosen page and section icons

  /// A look's own named colours (main, secondary, accent), kept exactly as approved. Empty for looks built from one accent.
  final List<Color> swatches;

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

  /// A look of the colour collection, from its approved table: three exact core colours (main, secondary, accent) and
  /// its own surfaces and side menu. Text colours are kept to the readable ones; the pale core colours are used only
  /// as fills, never as small text.
  factory Look.collection(String id, String name, String group, CollectionTones t, {required bool dark, required List<Color> core}) {
    final main = core[0], second = core[1], mark = core[2];
    // Light: the deep main colour carries links and buttons. Dark: the main colour would vanish, so the secondary,
    // lifted until it reads, takes its place.
    final a = dark ? _lift(second, t.bg) : _deepen(main, t.bg);
    final over = dark ? t.bg : Colors.white;
    final good = dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
    final amber = dark ? const Color(0xFFFFC078) : const Color(0xFFC2410C);
    final bad = dark ? const Color(0xFFFF9AAA) : const Color(0xFFBE123C);
    // Status colours: the specification's light set (each at least 4.5:1 on its fill) and its set for the deep dark surfaces.
    Color soft(Color c) => Color.alphaBlend(c.withValues(alpha: dark ? 0.12 : 0.14), over);
    return Look(
      id: id, name: name, group: group, dark: dark,
      ink: t.text, quiet: t.muted, faint: Color.alphaBlend(t.muted.withValues(alpha: 0.75), t.bg), line: t.border,
      rail: t.surface2, page: t.bg,
      accent: a, accentSoft: Color.alphaBlend(second.withValues(alpha: dark ? 0.26 : 0.24), over),
      accentWash: Color.alphaBlend(second.withValues(alpha: dark ? 0.13 : 0.11), over),
      good: good, goodSoft: dark ? soft(good) : const Color(0xFFD1FAE5), warn: bad, amber: amber,
      amberSoft: dark ? soft(amber) : const Color(0xFFFFEDD5), bad: bad, badSoft: dark ? soft(bad) : const Color(0xFFFFE4E6),
      keyCap: t.surface,
      menu: t.sidebar, menuInk: t.sidebarText, menuQuiet: Color.alphaBlend(t.sidebarText.withValues(alpha: 0.78), t.sidebar),
      menuSel: Color.alphaBlend(second.withValues(alpha: 0.24), t.sidebar2), menuSelInk: Colors.white, menuMark: mark,
      swatches: core,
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

/// The surfaces of one mode of a colour-collection look, from its table: background, cards, borders, text and side menu.
class CollectionTones {
  const CollectionTones(this.bg, this.surface, this.surface2, this.border, this.text, this.muted, this.sidebar, this.sidebar2, this.sidebarText);
  final Color bg, surface, surface2, border, text, muted, sidebar, sidebar2, sidebarText;
}

/// A look family: a name and an accent, with a light and a dark twin. Some looks are dark first.
class LookFamily {
  const LookFamily(this.id, this.name, this.group, this.accent, {this.darkBase, this.darkFirst = false})
      : core = const [],
        lightTones = null,
        darkTones = null;

  /// A family of the colour collection: three exact core colours and a table of tones for each mode.
  const LookFamily.collection(this.id, this.name, this.core, this.lightTones, this.darkTones)
      : group = 'Colour collection',
        accent = const Color(0x00000000),
        darkBase = null,
        darkFirst = false;
  final List<Color> core;
  final CollectionTones? lightTones, darkTones;
  final String id;
  final String name;
  final String group;
  final Color accent;
  final Color? darkBase;
  final bool darkFirst;

  Look get light => lightTones != null
      ? Look.collection(id, name, group, lightTones!, dark: false, core: core)
      : id == 'contrast'
          ? Looks.contrastLight
          : Look.light(id, name, group, accent);
  Look get dark => darkTones != null
      ? Look.collection(id, name, group, darkTones!, dark: true, core: core)
      : id == 'contrast'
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
    // The colour collection: five looks from the approved theme specification, each with its exact three core colours.
    LookFamily.collection('midnight-luxe', 'Midnight Luxe', [Color(0xFF142544), Color(0xFF14B8A6), Color(0xFFE8B86D)],
        CollectionTones(Color(0xFFF6F8FC), Color(0xFFFFFFFF), Color(0xFFF1F5FA), Color(0xFFDDE5EF), Color(0xFF142033), Color(0xFF526177), Color(0xFF142544), Color(0xFF1C3153), Color(0xFFD7E2F2)),
        CollectionTones(Color(0xFF0F1D33), Color(0xFF142544), Color(0xFF192D4A), Color(0xFF293B57), Color(0xFFF1F5FA), Color(0xFFAAB7C9), Color(0xFF0A1629), Color(0xFF10203A), Color(0xFFCAD6E7))),
    LookFamily.collection('cobalt-horizon', 'Cobalt Horizon', [Color(0xFF1D3E8A), Color(0xFF55B6DA), Color(0xFFF4A36B)],
        CollectionTones(Color(0xFFF4F7FC), Color(0xFFFFFFFF), Color(0xFFEEF3FA), Color(0xFFDCE5F1), Color(0xFF142033), Color(0xFF526177), Color(0xFF1D3E8A), Color(0xFF284D9E), Color(0xFFE2EAFA)),
        CollectionTones(Color(0xFF102855), Color(0xFF17366F), Color(0xFF20417F), Color(0xFF304F88), Color(0xFFF2F6FC), Color(0xFFB5C5E0), Color(0xFF0B1F47), Color(0xFF142D60), Color(0xFFD9E5FA))),
    LookFamily.collection('botanical-atelier', 'Botanical Atelier', [Color(0xFF164E46), Color(0xFFA2C9AF), Color(0xFFD58C62)],
        CollectionTones(Color(0xFFF4F8F5), Color(0xFFFFFFFF), Color(0xFFEDF4EF), Color(0xFFDCE9DF), Color(0xFF14251F), Color(0xFF52665C), Color(0xFF164E46), Color(0xFF20635A), Color(0xFFDCEFE7)),
        CollectionTones(Color(0xFF0C302B), Color(0xFF103D37), Color(0xFF174B43), Color(0xFF285B52), Color(0xFFF0F7F2), Color(0xFFB7CFC2), Color(0xFF082822), Color(0xFF0E3831), Color(0xFFD5E9DE))),
    LookFamily.collection('violet-current', 'Violet Current', [Color(0xFF382462), Color(0xFFA69BF0), Color(0xFF68DDBB)],
        CollectionTones(Color(0xFFF7F5FC), Color(0xFFFFFFFF), Color(0xFFF0EDFA), Color(0xFFE3DDF0), Color(0xFF211A32), Color(0xFF5B536E), Color(0xFF382462), Color(0xFF49347B), Color(0xFFEAE3FF)),
        CollectionTones(Color(0xFF20133A), Color(0xFF2A1A4D), Color(0xFF382462), Color(0xFF49356D), Color(0xFFF5F2FC), Color(0xFFC2B9D7), Color(0xFF190F30), Color(0xFF251741), Color(0xFFE4DDF5))),
    LookFamily.collection('bordeaux-studio', 'Bordeaux Studio', [Color(0xFF60283F), Color(0xFFE8A8B4), Color(0xFF9DC8D7)],
        CollectionTones(Color(0xFFFAF5F7), Color(0xFFFFFFFF), Color(0xFFF4EDF0), Color(0xFFEBDDE3), Color(0xFF2C1B23), Color(0xFF66535B), Color(0xFF60283F), Color(0xFF713B53), Color(0xFFF5E3E8)),
        CollectionTones(Color(0xFF351422), Color(0xFF4B1D30), Color(0xFF60283F), Color(0xFF713A52), Color(0xFFFAF1F4), Color(0xFFD0B5C0), Color(0xFF2A101C), Color(0xFF3D1728), Color(0xFFEEDBE3))),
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
  static Color get menu => _now.menu;
  static Color get menuInk => _now.menuInk;
  static Color get menuQuiet => _now.menuQuiet;
  static Color get menuSel => _now.menuSel;
  static Color get menuSelInk => _now.menuSelInk;
  static Color get menuMark => _now.menuMark;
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
