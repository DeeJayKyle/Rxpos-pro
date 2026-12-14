import 'package:flutter/material.dart';

/// One set of colours for the whole app. Each look comes from the colour collection: three exact core colours (main,
/// secondary, accent), worked through every part of the app, in a light and a dark twin.
///
/// Where the three colours go, as in the approved design:
/// - main: buttons, links and the dark hero card (light mode), and the side menu behind everything;
/// - secondary: the chosen page in the menu, chosen rows and segments, and chart bars;
/// - accent: the highlight: the newest chart bar, and the marker of the chosen page.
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
    required this.menu,
    required this.menuInk,
    required this.menuQuiet,
    required this.menuSel,
    required this.menuSelInk,
    required this.menuMark,
    required this.chart,
    required this.chartHi,
    required this.hero,
    required this.onHero,
    required this.swatches,
  });
  final String id;
  final String name;
  final String group;
  final bool dark;
  final Color ink, quiet, faint, line, rail, page, accent, accentSoft, accentWash, good, goodSoft, warn, amber, amberSoft, bad, badSoft, keyCap;

  /// The side menu, in the look's own colour in light and dark alike: its text, the chosen page (a pill in the
  /// secondary colour with text that reads on it) and the accent marker beside it.
  final Color menu, menuInk, menuQuiet, menuSel, menuSelInk, menuMark;

  /// Chart bars in the secondary colour; the one to look at (today, this week) in the accent.
  final Color chart, chartHi;

  /// The hero card at the top of the dashboard, and the text on it.
  final Color hero, onHero;

  /// The three core colours (main, secondary, accent), exactly as approved.
  final List<Color> swatches;

  /// A look of the colour collection, from its approved table. Text is only ever drawn in colours that read; the pale
  /// core colours are used as fills, never as small text.
  factory Look.collection(String id, String name, String group, CollectionTones t, {required bool dark, required List<Color> core}) {
    final main = core[0], second = core[1], third = core[2];
    // Light: the deep main colour carries links and buttons. Dark: the main colour would vanish, so the secondary,
    // lifted until it reads, takes its place.
    final a = dark ? _lift(second, t.bg) : _deepen(main, t.bg);
    final over = dark ? t.bg : Colors.white;
    // Status colours: the specification's light set (each at least 4.5:1 on its fill) and its set for the deep dark surfaces.
    final good = dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);
    final amber = dark ? const Color(0xFFFFC078) : const Color(0xFFC2410C);
    final bad = dark ? const Color(0xFFFF9AAA) : const Color(0xFFBE123C);
    Color soft(Color c) => Color.alphaBlend(c.withValues(alpha: 0.12), over);
    const nearBlack = Color(0xFF0B1220);
    final hero = dark ? t.surface2 : main;
    // Dark looks: body text a touch softer than pure white, and chart fills dimmed a little, so nothing glares.
    final ink = dark ? Color.lerp(t.text, t.muted, 0.14)! : t.text;
    Color dim(Color c) => dark ? Color.alphaBlend(c.withValues(alpha: 0.82), t.bg) : c;
    return Look(
      id: id, name: name, group: group, dark: dark,
      ink: ink, quiet: t.muted, faint: Color.alphaBlend(t.muted.withValues(alpha: 0.75), t.bg), line: t.border,
      rail: t.surface2, page: t.bg,
      accent: a, accentSoft: Color.alphaBlend(second.withValues(alpha: dark ? 0.26 : 0.24), over),
      accentWash: Color.alphaBlend(second.withValues(alpha: dark ? 0.13 : 0.11), over),
      good: good, goodSoft: dark ? soft(good) : const Color(0xFFD1FAE5), warn: bad, amber: amber,
      amberSoft: dark ? soft(amber) : const Color(0xFFFFEDD5), bad: bad, badSoft: dark ? soft(bad) : const Color(0xFFFFE4E6),
      keyCap: t.surface,
      menu: t.sidebar, menuInk: t.sidebarText, menuQuiet: Color.alphaBlend(t.sidebarText.withValues(alpha: 0.78), t.sidebar),
      menuSel: second, menuSelInk: contrast(main, second) >= 4.5 ? main : nearBlack, menuMark: third,
      chart: dim(second), chartHi: dim(third),
      hero: hero, onHero: contrast(Colors.white, hero) >= 4.5 ? Colors.white : nearBlack,
      swatches: core,
    );
  }

  /// Soft UI: cards and buttons sit on the plain white (or deep) surface, lifted by two faint shadows.
  Color get card => keyCap;
  List<BoxShadow> get softShadow => dark
      ? const [BoxShadow(color: Color(0x59000000), blurRadius: 14, offset: Offset(0, 5)), BoxShadow(color: Color(0x33000000), blurRadius: 2, offset: Offset(0, 1))]
      : [
          BoxShadow(color: swatches[0].withValues(alpha: 0.07), blurRadius: 16, offset: const Offset(0, 6)),
          BoxShadow(color: swatches[0].withValues(alpha: 0.05), blurRadius: 3, offset: const Offset(0, 1)),
        ];

  /// Light glass, for pop-ups only: the veil over the page, the frosted panel and its bright edge.
  // Dark looks: a deeper veil, and a faint light edge so the box stands off the page.
  Color get glassVeil => dark ? const Color(0x8C000000) : swatches[0].withValues(alpha: 0.20);
  // Dense enough that nothing behind a box can be read through it: the frost shows only at the edges and in colour.
  Color get glassFill => dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.09), page).withValues(alpha: 0.96) : Colors.white.withValues(alpha: 0.93);
  Color get glassEdge => dark ? Colors.white.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.85);

  /// Around paper on screen (receipt and label previews): the paper stays white; in dark looks the surround is dark.
  Color get paperSurround => dark ? Color.alphaBlend(Colors.black.withValues(alpha: 0.32), page) : rail;

  /// Fields in dark looks sit on a raised surface tone rather than the page.
  Color get fieldFill => dark ? card : page;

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

/// The surfaces of one mode of a look, from its table: background, cards, borders, text and side menu.
class CollectionTones {
  const CollectionTones(this.bg, this.surface, this.surface2, this.border, this.text, this.muted, this.sidebar, this.sidebar2, this.sidebarText);
  final Color bg, surface, surface2, border, text, muted, sidebar, sidebar2, sidebarText;
}

/// A look family: its three exact core colours and a table of tones for light and for dark.
class LookFamily {
  const LookFamily(this.id, this.name, this.core, this.lightTones, this.darkTones);
  final String id;
  final String name;
  final List<Color> core;
  final CollectionTones lightTones, darkTones;
  String get group => 'Colour collection';

  Look get light => Look.collection(id, name, group, lightTones, dark: false, core: core);
  Look get dark => Look.collection(id, name, group, darkTones, dark: true, core: core);
}

abstract final class Looks {
  /// The colour collection: the five looks of the approved theme specification. Midnight Luxe, the recommended one,
  /// is where a new computer starts.
  static const families = [
    LookFamily('midnight-luxe', 'Midnight Luxe', [Color(0xFF142544), Color(0xFF14B8A6), Color(0xFFE8B86D)],
        CollectionTones(Color(0xFFF6F8FC), Color(0xFFFFFFFF), Color(0xFFF1F5FA), Color(0xFFDDE5EF), Color(0xFF142033), Color(0xFF526177), Color(0xFF142544), Color(0xFF1C3153), Color(0xFFD7E2F2)),
        CollectionTones(Color(0xFF0F1D33), Color(0xFF142544), Color(0xFF192D4A), Color(0xFF293B57), Color(0xFFF1F5FA), Color(0xFFAAB7C9), Color(0xFF0A1629), Color(0xFF10203A), Color(0xFFCAD6E7))),
    LookFamily('cobalt-horizon', 'Cobalt Horizon', [Color(0xFF1D3E8A), Color(0xFF55B6DA), Color(0xFFF4A36B)],
        CollectionTones(Color(0xFFF4F7FC), Color(0xFFFFFFFF), Color(0xFFEEF3FA), Color(0xFFDCE5F1), Color(0xFF142033), Color(0xFF526177), Color(0xFF1D3E8A), Color(0xFF284D9E), Color(0xFFE2EAFA)),
        CollectionTones(Color(0xFF102855), Color(0xFF17366F), Color(0xFF20417F), Color(0xFF304F88), Color(0xFFF2F6FC), Color(0xFFB5C5E0), Color(0xFF0B1F47), Color(0xFF142D60), Color(0xFFD9E5FA))),
    LookFamily('botanical-atelier', 'Botanical Atelier', [Color(0xFF164E46), Color(0xFFA2C9AF), Color(0xFFD58C62)],
        CollectionTones(Color(0xFFF4F8F5), Color(0xFFFFFFFF), Color(0xFFEDF4EF), Color(0xFFDCE9DF), Color(0xFF14251F), Color(0xFF52665C), Color(0xFF164E46), Color(0xFF20635A), Color(0xFFDCEFE7)),
        CollectionTones(Color(0xFF0C302B), Color(0xFF103D37), Color(0xFF174B43), Color(0xFF285B52), Color(0xFFF0F7F2), Color(0xFFB7CFC2), Color(0xFF082822), Color(0xFF0E3831), Color(0xFFD5E9DE))),
    LookFamily('violet-current', 'Violet Current', [Color(0xFF382462), Color(0xFFA69BF0), Color(0xFF68DDBB)],
        CollectionTones(Color(0xFFF7F5FC), Color(0xFFFFFFFF), Color(0xFFF0EDFA), Color(0xFFE3DDF0), Color(0xFF211A32), Color(0xFF5B536E), Color(0xFF382462), Color(0xFF49347B), Color(0xFFEAE3FF)),
        CollectionTones(Color(0xFF20133A), Color(0xFF2A1A4D), Color(0xFF382462), Color(0xFF49356D), Color(0xFFF5F2FC), Color(0xFFC2B9D7), Color(0xFF190F30), Color(0xFF251741), Color(0xFFE4DDF5))),
    LookFamily('bordeaux-studio', 'Bordeaux Studio', [Color(0xFF60283F), Color(0xFFE8A8B4), Color(0xFF9DC8D7)],
        CollectionTones(Color(0xFFFAF5F7), Color(0xFFFFFFFF), Color(0xFFF4EDF0), Color(0xFFEBDDE3), Color(0xFF2C1B23), Color(0xFF66535B), Color(0xFF60283F), Color(0xFF713B53), Color(0xFFF5E3E8)),
        CollectionTones(Color(0xFF351422), Color(0xFF4B1D30), Color(0xFF60283F), Color(0xFF713A52), Color(0xFFFAF1F4), Color(0xFFD0B5C0), Color(0xFF2A101C), Color(0xFF3D1728), Color(0xFFEEDBE3))),
  ];

  static const defaultId = 'midnight-luxe';

  static LookFamily family(String id) => families.firstWhere((f) => f.id == id, orElse: () => families.first);

  static final light = families.first.light;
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
  static Color get chart => _now.chart;
  static Color get chartHi => _now.chartHi;
  static Color get hero => _now.hero;
  static Color get onHero => _now.onHero;
  static Color get onAccent => _now.onAccent;

  static Color get card => _now.card;
  static List<BoxShadow> get softShadow => _now.softShadow;
  static Color get glassVeil => _now.glassVeil;
  static Color get glassFill => _now.glassFill;
  static Color get glassEdge => _now.glassEdge;
  static Color get paperSurround => _now.paperSurround;
  static bool get dark => _now.dark;

  /// A soft card: the surface colour, a clear border and a faint shadow.
  static BoxDecoration softBox({double radius = 12, Color? fill, Color? border}) => BoxDecoration(
        color: fill ?? card,
        border: Border.all(color: border ?? line),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: softShadow,
      );

  /// The look's three core colours: main, secondary and accent.
  static List<Color> get core => _now.swatches;

  /// Text that reads on a solid [fill]: white, or near-black.
  static Color inkOn(Color fill) => contrast(Colors.white, fill) >= 4.5 ? Colors.white : const Color(0xFF0B1220);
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
  // Soft UI buttons: raised a little off the page, with a clear edge; they settle back when pressed.
  WidgetStateProperty<double> lift(double rest) => WidgetStateProperty.resolveWith((s) =>
      s.contains(WidgetState.disabled) || s.contains(WidgetState.pressed) ? 0 : s.contains(WidgetState.hovered) ? rest + 2 : rest);
  final shadow = WidgetStatePropertyAll(l.dark ? Colors.black : l.swatches[0].withValues(alpha: 0.45));
  final round = WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)));
  OutlineInputBorder edge(Color c, [double w = 1]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c, width: w));
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: l.ink, displayColor: l.ink),
    dividerTheme: DividerThemeData(color: l.line, space: 1, thickness: 1),
    // An "off" switch keeps a clear outline and thumb: the pale line colour alone was hard to see.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) || s.contains(WidgetState.disabled) ? null : l.quiet),
      trackOutlineColor:
          WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) || s.contains(WidgetState.disabled) ? null : l.quiet),
    ),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    // Notices float at the bottom on the same light glass as pop-ups.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 560,
      backgroundColor: l.glassFill,
      elevation: 6,
      contentTextStyle: TextStyle(fontSize: 15, color: l.ink, fontFamily: 'Inter'),
      actionTextColor: l.accent,
      closeIconColor: l.quiet,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: l.dark ? l.glassEdge : l.line)),
    ),
    // Light glass for what floats over a page: pop-ups and menus.
    popupMenuTheme: PopupMenuThemeData(
      color: l.card,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black38,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: l.line)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: l.glassFill,
      surfaceTintColor: Colors.transparent,
      // No drawn shadow: through a see-through panel it shows as a grey ring. The frosted veil sets the box apart.
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: l.glassEdge, width: 1.2)),
    ),
    // Soft UI cards and buttons.
    cardTheme: CardThemeData(
      color: l.card,
      surfaceTintColor: Colors.transparent,
      elevation: 1.5,
      shadowColor: l.dark ? Colors.black : l.swatches[0].withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: l.line)),
    ),
    filledButtonTheme: FilledButtonThemeData(style: ButtonStyle(elevation: lift(1.5), shadowColor: shadow, shape: round)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ButtonStyle(elevation: lift(1.5), shadowColor: shadow, shape: round)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        elevation: lift(1),
        shadowColor: shadow,
        shape: round,
        backgroundColor: WidgetStatePropertyAll(l.card),
        side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.disabled) ? l.line.withValues(alpha: 0.5) : l.line)),
      ),
    ),
    // Flat forms: a clear edge, no shadow, the accent when a box has the cursor.
    // In dark looks the box with the cursor glows softly in the accent.
    inputDecorationTheme: InputDecorationTheme(
      filled: l.dark,
      fillColor: l.fieldFill,
      border: edge(l.line),
      enabledBorder: edge(l.line),
      focusedBorder: l.dark ? GlowBorder(l.accent) : edge(l.accent, 1.6),
      errorBorder: edge(l.bad),
      focusedErrorBorder: edge(l.bad, 1.6),
      disabledBorder: edge(l.line.withValues(alpha: 0.5)),
    ),
    // Scrollbars and pickers in the look's own surface tones.
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => l.quiet.withValues(alpha: s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged) ? 0.6 : 0.35)),
      radius: const Radius.circular(8),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: l.dark ? l.card : null,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: l.dark ? l.rail : null,
      headerForegroundColor: l.dark ? l.ink : null,
      dividerColor: l.line,
    ),
    timePickerTheme: TimePickerThemeData(backgroundColor: l.dark ? l.card : null),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}

/// Short, smooth motion everywhere: nothing on the till waits for an animation.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 180);

  /// Charts growing into place: once, when a page opens.
  static const slow = Duration(milliseconds: 420);
  static const curve = Curves.easeOutCubic;

  /// [d], or no motion at all when Windows is set not to show animations (Accessibility, Visual effects).
  static Duration of(BuildContext context, Duration d) => MediaQuery.maybeDisableAnimationsOf(context) == true ? Duration.zero : d;
}

/// The focused field in dark looks: the accent edge with a soft glow outside it.
class GlowBorder extends OutlineInputBorder {
  const GlowBorder(this.glow, {super.borderSide = const BorderSide(width: 1.6), super.borderRadius = const BorderRadius.all(Radius.circular(8))})
      : super();
  final Color glow;

  @override
  BorderSide get borderSide => super.borderSide.copyWith(color: glow);

  @override
  GlowBorder copyWith({BorderSide? borderSide, BorderRadius? borderRadius, double? gapPadding}) =>
      GlowBorder(glow, borderSide: borderSide ?? super.borderSide, borderRadius: borderRadius ?? this.borderRadius);

  @override
  void paint(Canvas canvas, Rect rect,
      {double? gapStart, double gapExtent = 0.0, double gapPercentage = 0.0, TextDirection? textDirection}) {
    canvas.drawRRect(
      borderRadius.toRRect(rect),
      Paint()
        ..color = glow.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    super.paint(canvas, rect, gapStart: gapStart, gapExtent: gapExtent, gapPercentage: gapPercentage, textDirection: textDirection);
  }
}
