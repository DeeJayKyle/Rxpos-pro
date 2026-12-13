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

  test('the colour collection keeps its exact core colours, a branded side menu and readable status text', () {
    final collection = [for (final f in Looks.families) if (f.core.isNotEmpty) f];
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
    expect(p.allows('lime'), isTrue);
    expect(p.defaultId, 'blue');
    expect(PharmacyLooks.save(db, const [], 'blue'), isNotNull);
    expect(PharmacyLooks.save(db, const ['teal', 'green'], 'blue'), isNotNull);
    expect(PharmacyLooks.save(db, const ['green', 'teal', 'nonsense'], 'green'), isNull);
    p = PharmacyLooks.read(db);
    expect(p.allowed, ['teal', 'green']);
    expect(p.allows('blue'), isFalse);
    expect(p.defaultId, 'green');
    // Allowing every look stores no list, so looks added later are allowed too.
    expect(PharmacyLooks.save(db, [for (final f in Looks.families) f.id], 'green'), isNull);
    expect(PharmacyLooks.read(db).allowed, isEmpty);
  });

  test('the palette follows the look in use', () {
    final before = Palette.now;
    addTearDown(() => Palette.use(before));
    Palette.use(Looks.family('violet').dark);
    expect(Palette.page, Looks.family('violet').dark.page);
    expect(buildTheme().brightness.name, 'dark');
  });
}
