import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/import.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';

void main() {
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });

  ImportPlan planOf(String csv) {
    final rows = parseCsv(csv);
    return MedicineImport(db).plan(rows, autoMap(rows[headerRow(rows)]), today: today);
  }

  ProductHit? hit(String name) => Catalog(db).search(name, today).where((h) => h.name == name).firstOrNull;
  int movements(String productId) => db.select('SELECT COUNT(*) n FROM stock_movement WHERE product_id = ?', [productId]).first['n']! as int;

  group('reading the file', () {
    test('commas, semicolons, quotes and a byte order mark', () {
      expect(parseCsv('﻿Name,Price\n"Zinc, 20 mg",500\r\n'), [
        ['Name', 'Price'],
        ['Zinc, 20 mg', '500'],
      ]);
      expect(parseCsv('Name;Price\nZinc;500\n'), [
        ['Name', 'Price'],
        ['Zinc', '500'],
      ]);
      expect(parseCsv('Name,Note\nA,"says ""hi"""\n')[1][1], 'says "hi"');
    });

    test('headings are matched, a title line above them is skipped', () {
      final rows = parseCsv('Price list December\n\nItem Description,Selling Price,Qty,Exp Date,Batch No\nZinc,500,10,2027-01-31,Z1\n');
      final h = headerRow(rows);
      expect(rows[h].first, 'Item Description');
      final m = autoMap(rows[h]);
      expect(m[ImportField.name], 0);
      expect(m[ImportField.price], 1);
      expect(m[ImportField.stock], 2);
      expect(m[ImportField.expiry], 3);
      expect(m[ImportField.batch], 4);
    });

    test('expiry dates in the usual shapes', () {
      expect(parseExpiry('2027-03-15'), '2027-03-15');
      expect(parseExpiry('15/03/2027'), '2027-03-15');
      expect(parseExpiry('03/2027'), '2027-03-31');
      expect(parseExpiry('02/2028'), '2028-02-29');
      expect(parseExpiry('2027-08'), '2027-08-31', reason: 'year and month, as many stock lists have it');
      expect(parseExpiry('2027-13'), isNull);
      expect(parseExpiry('31/02/2027'), isNull);
      expect(parseExpiry('soon'), isNull);
    });
  });

  group('the plan', () {
    test('new, existing and rows with problems', () {
      final p = planOf('Name,Price,Stock,Expiry\n'
          'Loratadine 10 mg,500,40,2027-06-30\n'
          'Paracetamol 500 mg,150,,\n'
          'Ferrous sulphate,,,\n'
          ',200,5,\n'
          'Loratadine 10 mg,600,1,\n'
          'Vitamin C,abc,,\n'
          'Old syrup,3000,4,2025-01-31\n');
      final byLine = {for (final r in p.rows) r.line: r};
      expect(byLine[2]!.ok, isTrue);
      expect(byLine[2]!.matchId, isNull);
      expect(byLine[3]!.matchId, isNotNull, reason: 'Paracetamol 500 mg is on the sample list');
      expect(byLine[4]!.problems, contains('A new medicine needs a price'));
      expect(byLine[5]!.problems, contains('No name'));
      expect(byLine[6]!.problems, contains('Same name as an earlier row'));
      expect(byLine[7]!.problems.single, contains('not a number'));
      expect(byLine[8]!.expired, isTrue);
      expect(p.newOnes, 2);
      expect(p.existing, 1);
      expect(p.withStock, 1);
      expect(p.expiredRows, 1);
      expect(p.bad, 4);
    });

    test('a strength column is added to the name', () {
      final p = planOf('Medicine,Strength,Price\nZinc,20 mg,500\nZinc 10 mg,10 mg,400\n');
      expect(p.rows.map((r) => r.name), ['Zinc 20 mg', 'Zinc 10 mg']);
    });

    test('prices written with shillings and commas are read', () {
      final p = planOf('Name,Price,Cost\nLoratadine 10 mg,"UGX 1,500",900/=\n');
      expect(p.rows.single.price, 1500);
      expect(p.rows.single.cost, 900);
    });
  });

  group('importing', () {
    test('new medicines and opening stock go in as one adjustment that cannot be changed', () {
      final p = planOf('Name,Generic,Form,Price,Cost,Stock,Batch,Expiry,Shelf\n'
          'Loratadine 10 mg,Loratadine,Tablet,500,300,40,Z1,2027-06-30,B2\n'
          'Chlorphenamine syrup 100 ml,,Syrup,4500,,6,,06/2027,\n');
      final done = MedicineImport(db).apply(owner, p, mode: ImportMode.update, now: now);
      expect(done.added, 2);
      expect(done.stockRows, 2);
      expect(done.adjustNumber, isNotNull);

      final zinc = hit('Loratadine 10 mg')!;
      expect(zinc.stock, 40);
      final row = db.select('SELECT cost, shelf, generic FROM product WHERE id = ?', [zinc.id]).first;
      expect(row['cost'], 300);
      expect(row['shelf'], 'B2');
      expect(row['generic'], 'Loratadine');
      expect(db.select('SELECT batch_no, expiry FROM batch WHERE product_id = ?', [zinc.id]).first['expiry'], '2027-06-30');
      final syrup = hit('Chlorphenamine syrup 100 ml')!;
      expect(syrup.stock, 6);
      expect(db.select('SELECT batch_no, expiry FROM batch WHERE product_id = ?', [syrup.id]).first['batch_no'], 'IMPORT');

      final adj = db.select('SELECT id, reason FROM stock_adjust WHERE number = ?', [done.adjustNumber]).first;
      expect(adj['reason'], 'Opening stock (import)');
      expect(db.select("SELECT COUNT(*) n FROM stock_movement WHERE doc_type = 'adjust' AND doc_id = ?", [adj['id']]).first['n'], 2);
      expect(db.select("SELECT COUNT(*) n FROM change_record WHERE entity = 'stock_adjust' AND entity_id = ?", [adj['id']]).first['n'], 1);
      expect(db.select("SELECT COUNT(*) n FROM audit_log WHERE action = 'stock_import'").first['n'], 1);
      expect(() => db.execute('UPDATE stock_movement SET qty = 1 WHERE doc_id = ?', [adj['id']]), throwsA(anything));
      expect(() => db.execute('DELETE FROM stock_movement WHERE doc_id = ?', [adj['id']]), throwsA(anything));
    });

    test('a medicine already on the list is updated, or left alone', () {
      final before = hit('Paracetamol 500 mg')!;
      final csv = 'Name,Price,Shelf\nParacetamol 500 mg,999,Z9\n';
      MedicineImport(db).apply(owner, planOf(csv), mode: ImportMode.skip, now: now);
      expect(hit('Paracetamol 500 mg')!.retailPrice, before.retailPrice);

      final done = MedicineImport(db).apply(owner, planOf(csv), mode: ImportMode.update, now: now);
      expect(done.updated, 1);
      expect(hit('Paracetamol 500 mg')!.retailPrice, 999);
      final row = db.select('SELECT shelf, generic, aliases FROM product WHERE id = ?', [before.id]).first;
      expect(row['shelf'], 'Z9');
      expect(row['aliases'], contains('Panadol'), reason: 'cells left out of the file keep what was there');
      expect(row['generic'], isNot(''));
    });

    test('expired stock stays out unless asked for', () {
      final csv = 'Name,Price,Stock,Expiry\nOld syrup,3000,4,2025-01-31\n';
      final done = MedicineImport(db).apply(owner, planOf(csv), mode: ImportMode.update, now: now);
      final id = db.select("SELECT id FROM product WHERE name = 'Old syrup'").first['id']! as String;
      expect(done.adjustNumber, isNull);
      expect(movements(id), 0);

      final again = MedicineImport(db).apply(owner, planOf(csv), mode: ImportMode.update, withExpired: true, now: now);
      expect(again.adjustNumber, isNotNull);
      expect(movements(id), 1);
      expect(hit('Old syrup')?.stock ?? 0, 0, reason: 'expired batches are never sellable');
    });

    test('a cashier may not import, and a bad row stops the whole import', () {
      final cashier = SampleData.firstSession(db, role: 'cashier');
      final p = planOf('Name,Price,Stock\nLoratadine 10 mg,500,10\n');
      expect(() => MedicineImport(db).apply(cashier, p, mode: ImportMode.update, now: now), throwsA(isA<StockRefused>()));
      expect(hit('Loratadine 10 mg'), isNull);

      final bad = planOf('Name,Price,Stock,Barcode\nLoratadine 10 mg,500,10,9999000011111\nVitamin C 100 mg,300,5,9999000011111\n');
      expect(bad.good.length, 2);
      final count = db.select('SELECT COUNT(*) n FROM product').first['n'];
      expect(() => MedicineImport(db).apply(owner, bad, mode: ImportMode.update, now: now), throwsA(isA<StockRefused>()));
      expect(db.select('SELECT COUNT(*) n FROM product').first['n'], count, reason: 'nothing is saved when one row is refused');
      expect(db.select("SELECT COUNT(*) n FROM stock_adjust WHERE reason = 'Opening stock (import)'").first['n'], 0);
    });

    test('the template reads back as every field', () {
      final rows = parseCsv(MedicineImport.template);
      final m = autoMap(rows[headerRow(rows)]);
      expect(m.keys.toSet(), ImportField.values.toSet());
    });
  });
}
