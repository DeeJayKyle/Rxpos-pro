import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/look.dart';
import 'package:rxpos_pro/ui/settings/look_page.dart' show hex;
import 'package:rxpos_pro/ui/theme.dart';

// Looks: every light and dark twin is readable, and the pharmacy's choices hold.
void main() {
  test('every look reads well: text, quiet text, the accent and the text on it', () {
    for (final f in Looks.families) {
      for (final l in [f.light, f.dark]) {
        final name = '${f.name} ${l.dark ? 'dark' : 'light'}';
        expect(contrast(l.ink, l.page), greaterThanOrEqualTo(7), reason: '$name text');
        expect(contrast(l.quiet, l.page), greaterThanOrEqualTo(4.5), reason: '$name quiet text');
        expect(contrast(l.accent, l.page), greaterThanOrEqualTo(4.5), reason: '$name accent');
        expect(contrast(l.onAccent, l.accent), greaterThanOrEqualTo(4.5), reason: '$name button text');
        expect(contrast(l.bad, l.page), greaterThanOrEqualTo(3), reason: '$name warnings');
      }
    }
    expect({for (final f in Looks.families) f.id}, hasLength(Looks.families.length));
  });

  test('only the five looks of the colour collection, each keeping its three colours in use and readable', () {
    final collection = Looks.families;
    expect([for (final f in collection) f.id], ['midnight-luxe', 'cobalt-horizon', 'botanical-atelier', 'violet-current', 'bordeaux-studio']);
    expect([for (final c in Looks.family('midnight-luxe').core) hex(c)], ['#142544', '#14B8A6', '#E8B86D']);
    expect([for (final c in Looks.family('bordeaux-studio').core) hex(c)], ['#60283F', '#E8A8B4', '#9DC8D7']);
    for (final f in collection) {
      for (final l in [f.light, f.dark]) {
        final name = '${f.name} ${l.dark ? 'dark' : 'light'}';
        expect(l.swatches, f.core, reason: '$name keeps its three colours unchanged');
        expect(contrast(l.menuInk, l.menu), greaterThanOrEqualTo(7), reason: '$name menu text');
        expect(contrast(l.menuQuiet, l.menu), greaterThanOrEqualTo(4.5), reason: '$name quiet menu text');
        expect(contrast(l.menuSelInk, l.menuSel), greaterThanOrEqualTo(4.5), reason: '$name chosen page');
        expect(contrast(l.menuMark, l.menu), greaterThanOrEqualTo(3), reason: '$name menu marker');
        // The three colours are all at work: main (or, in dark, the secondary lifted to read) on buttons, secondary on
        // the chosen page and chart bars, accent on the highlight.
        expect(l.menuSel, f.core[1], reason: '$name chosen page in the secondary colour');
        expect(l.chart, f.core[1], reason: '$name chart bars in the secondary colour');
        expect(l.chartHi, f.core[2], reason: '$name highlight in the accent colour');
        expect(l.menuMark, f.core[2], reason: '$name menu marker in the accent colour');
        if (!l.dark) expect(l.accent, f.core[0], reason: '$name buttons in the main colour');
        if (!l.dark) expect(l.hero, f.core[0], reason: '$name hero card in the main colour');
        expect(contrast(l.onHero, l.hero), greaterThanOrEqualTo(4.5), reason: '$name text on the hero card');
        expect(contrast(l.chartHi, l.chart), greaterThan(1.05), reason: '$name highlight bar differs from the others');
        expect(contrast(l.ink, l.accentSoft), greaterThanOrEqualTo(4.5), reason: '$name text on a chosen row');
        for (final (c, soft, what) in [(l.good, l.goodSoft, 'good'), (l.amber, l.amberSoft, 'attention'), (l.bad, l.badSoft, 'danger')]) {
          expect(contrast(c, soft), greaterThanOrEqualTo(4.5), reason: '$name $what text on its fill');
          expect(contrast(c, l.page), greaterThanOrEqualTo(4.5), reason: '$name $what text on the page');
        }
        expect(contrast(l.line, l.page), greaterThan(1.1), reason: '$name lines show');
      }
    }
  });

  test('the pharmacy chooses which looks are allowed and where new computers start', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: DateTime(2026, 10, 1));
    var p = PharmacyLooks.read(db);
    expect(p.allowed, isEmpty);
    expect(p.allows('bordeaux-studio'), isTrue);
    expect(p.defaultId, 'midnight-luxe', reason: 'the recommended look');
    expect(PharmacyLooks.save(db, const [], 'midnight-luxe'), isNotNull);
    expect(PharmacyLooks.save(db, const ['cobalt-horizon', 'violet-current'], 'midnight-luxe'), isNotNull);
    expect(PharmacyLooks.save(db, const ['violet-current', 'cobalt-horizon', 'nonsense'], 'violet-current'), isNull);
    p = PharmacyLooks.read(db);
    expect(p.allowed, ['cobalt-horizon', 'violet-current']);
    expect(p.allows('midnight-luxe'), isFalse);
    expect(p.defaultId, 'violet-current');
    // Allowing every look stores no list, so looks added later are allowed too.
    expect(PharmacyLooks.save(db, [for (final f in Looks.families) f.id], 'violet-current'), isNull);
    expect(PharmacyLooks.read(db).allowed, isEmpty);
    // A look chosen before, that no longer exists, falls back to the recommended one.
    db.setSetting('look.default', 'blue');
    expect(PharmacyLooks.read(db).defaultId, 'midnight-luxe');
  });

  test('the palette follows the look in use', () {
    final before = Palette.now;
    addTearDown(() => Palette.use(before));
    Palette.use(Looks.family('violet-current').dark);
    expect(Palette.page, Looks.family('violet-current').dark.page);
    expect(buildTheme().brightness.name, 'dark');
  });
}
