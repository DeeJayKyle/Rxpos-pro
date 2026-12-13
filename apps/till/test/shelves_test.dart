import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/device_prefs.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shelves.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/ui/stock/expiry_calendar.dart';

void main() {
  final now = DateTime(2026, 12, 13, 10);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  String shelfOf(String name) => db.select('SELECT shelf FROM product WHERE name = ?', [name]).first['shelf']! as String;

  group('shelf codes', () {
    test('a letter and a number are a place on the map, written one way', () {
      expect(shelfSpot('A3')!.code, 'A3');
      expect(shelfSpot('b-12')!.code, 'B12');
      expect(shelfSpot('c 4')!.row, 'C');
      expect(shelfSpot('c 4')!.column, 4);
      expect(shelfSpot('AB7')!.row, 'AB');
      expect(shelfSpot('Fridge')!.named, isTrue);
      expect(shelfSpot('A123')!.named, isTrue);
      expect(shelfSpot('  '), isNull);
      expect(shelfKey('a-3'), shelfKey('A3'));
    });
  });

  group('the shelf map', () {
    test('draws rows and columns from the medicines, counts each shelf, and keeps other places apart', () {
      Shelves(db).put(owner, [idOf('Cetirizine 10 mg')], 'Fridge', now: now);
      final map = Shelves(db).map();
      expect(map.rows, ['A', 'B', 'C', 'D', 'E']);
      expect(map.columns, 3);
      expect(map.cells['A1']!.medicines, 3);
      expect(map.cells['B1']!.medicines, 8);
      expect(map.cells['A3']!.medicines, 1);
      expect(map.cells['C2'], isNull);
      expect(map.named.single.spot.code, 'Fridge');
      expect(map.unshelved, 0);
    });

    test('a shelf filter finds the medicines on it however the code was written', () {
      db.execute("UPDATE product SET shelf = 'a-1' WHERE name = 'Paracetamol 500 mg'");
      final onA1 = Shelves(db).items(shelf: 'A1').map((i) => i.name).toList();
      expect(onA1, containsAll(['Paracetamol 500 mg', 'Ibuprofen 400 mg', 'Diclofenac gel 30 g']));
      expect(Shelves(db).map().cells['A1']!.labels, {'A1', 'a-1'});
    });
  });

  group('putting medicines on a shelf', () {
    test('moves many at once in the tidy form, records each change, and writes one audit line', () {
      final ids = [idOf('Paracetamol 500 mg'), idOf('Ibuprofen 400 mg')];
      final changesBefore = db.select('SELECT COUNT(*) n FROM change_record').first['n']! as int;
      expect(Shelves(db).put(owner, ids, 'c - 7', now: now), 2);
      expect(shelfOf('Paracetamol 500 mg'), 'C7');
      expect(shelfOf('Ibuprofen 400 mg'), 'C7');
      expect(db.select('SELECT COUNT(*) n FROM change_record').first['n']! as int, changesBefore + 2);
      expect(db.select("SELECT summary FROM audit_log WHERE action = 'shelves_changed'").single['summary'], 'Put 2 medicines on shelf C7');
      expect(Shelves(db).put(owner, ids, 'C7', now: now), 0, reason: 'already there');
    });

    test('taking off a shelf leaves the medicine unshelved; named places keep their own words', () {
      final id = idOf('Zinc 20 mg');
      Shelves(db).put(owner, [id], '', now: now);
      expect(shelfOf('Zinc 20 mg'), '');
      expect(Shelves(db).map().unshelved, 1);
      expect(Shelves(db).items(unshelvedOnly: true).single.name, 'Zinc 20 mg');
      Shelves(db).put(owner, [id], 'Behind the counter', now: now);
      expect(shelfOf('Zinc 20 mg'), 'Behind the counter');
    });

    test('a cashier may not move medicines, and codes stay short', () {
      final cashier = SampleData.firstSession(db, role: 'cashier');
      expect(() => Shelves(db).put(cashier, [idOf('Zinc 20 mg')], 'A1', now: now), throwsA(isA<StockRefused>()));
      expect(() => Shelves(db).put(owner, [idOf('Zinc 20 mg')], 'x' * 31, now: now), throwsA(isA<StockRefused>()));
    });

    test('the CSV lists every medicine by shelf', () {
      final csv = Shelves(db).csv();
      final lines = csv.trim().split('\r\n');
      expect(lines.first, 'Shelf,Medicine,Category,Form,In stock,Unit');
      expect(lines[1], startsWith('A1,'));
    });
  });

  group('the expiry calendar', () {
    test('a month-only expiry shows on the 1st but counts as the end of the month', () {
      expect(calendarDay('2027-02'), DateTime(2027, 2, 1));
      expect(expiryDay('2027-02'), DateTime(2027, 2, 28));
      expect(calendarDay('2027-03-15'), DateTime(2027, 3, 15));
      expect(expiryTone('2026-12-12', now, 90), ExpiryTone.expired);
      expect(expiryTone('2026-12', now, 90), ExpiryTone.urgent, reason: 'December still has days left');
      expect(expiryTone('2027-02-01', now, 90), ExpiryTone.soon);
      expect(expiryTone('2027-09-01', now, 90), ExpiryTone.later);
    });

    test('opens on the month of the next batch to expire', () {
      final rows = StockControl(db).expiring('9999-12-31');
      final next = rows.firstWhere((r) => !expiryDay(r.expiry).isBefore(DateTime(2026, 12, 13)));
      final m = openingMonth(rows, now);
      expect((m.year, m.month), (calendarDay(next.expiry).year, calendarDay(next.expiry).month));
      expect(openingMonth(const [], now), DateTime(2026, 12));
    });

    test('the list or calendar choice is kept on this computer', () {
      expect(devicePref(db, 'expiry_view'), isNull);
      setDevicePref(db, 'expiry_view', 'calendar');
      expect(devicePref(db, 'expiry_view'), 'calendar');
      expect(db.select("SELECT COUNT(*) n FROM change_record WHERE entity = 'setting'").first['n'], 0);
    });
  });
}
