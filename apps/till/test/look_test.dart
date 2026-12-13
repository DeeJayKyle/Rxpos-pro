import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/look.dart';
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
