import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/import.dart';
import 'package:rxpos_pro/data/names.dart';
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

  void bring(String csv) {
    final rows = parseCsv(csv);
    MedicineImport(db).apply(owner, MedicineImport(db).plan(rows, autoMap(rows[headerRow(rows)]), today: today), mode: ImportMode.update, now: now);
  }

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stockOf(String id) => db.select('SELECT COALESCE(SUM(qty), 0) n FROM batch WHERE product_id = ?', [id]).first['n']! as int;
  int moved(String id) => db.select('SELECT COALESCE(SUM(qty), 0) n FROM stock_movement WHERE product_id = ?', [id]).first['n']! as int;

  group('the house style', () {
    test('strengths, capitals, form words and stray marks', () {
      expect(tidyMedicineName('paracetamol 500mg tabs'), 'Paracetamol 500 mg tablets');
      expect(tidyMedicineName('AMOXICILLIN 250MG/5ML SUSP'), 'Amoxicillin 250 mg/5 ml suspension');
      expect(tidyMedicineName('ARTEMETHER/LUMEFANTRINE 20/120MG'), 'Artemether/Lumefantrine 20/120 mg');
      expect(tidyMedicineName('SEPTRIN DS  960 MG'), 'Septrin DS 960 mg');
      expect(tidyMedicineName('ORS SACHET'), 'ORS sachet', reason: 'a word already written out stays as it is, one sachet or many');
      expect(tidyMedicineName('ORS sach'), 'ORS sachets');
      expect(tidyMedicineName('Vitamin C 100mg *'), 'Vitamin C 100 mg');
      expect(tidyMedicineName('Insulin 100iu/ml'), 'Insulin 100 IU/ml');
      expect(tidyMedicineName('Amoxicillin 500 mg'), 'Amoxicillin 500 mg', reason: 'already in the house style');
    });

    test('a rename never changes a number or the medicine', () {
      expect(safeRename('Paracetamol 500mg', 'Paracetamol 500 mg'), isTrue);
      expect(safeRename('Paracetamol 500mg', 'Paracetamol 1000 mg'), isFalse);
      expect(safeRename('Paracetamol 500mg', 'Ibuprofen 500 mg'), isFalse);
      expect(safeRename('Zinc 20mg', ''), isFalse);
    });

    test('suggestions, renaming and leaving a name', () {
      bring('Name,Price\nIBUPROFEN 200MG TABS,300\nchlorphenamine syrup 100ml,4000\nIbuprofen 400MG,500\n');
      final check = NameCheck(db);
      final fixes = check.suggestions();
      final byFrom = {for (final f in fixes) f.from: f};
      expect(byFrom['IBUPROFEN 200MG TABS']!.to, 'Ibuprofen 200 mg tablets');
      expect(byFrom['chlorphenamine syrup 100ml']!.to, 'Chlorphenamine syrup 100 ml');
      expect(byFrom.containsKey('Ibuprofen 400MG'), isFalse, reason: 'Ibuprofen 400 mg is already on the list: that is a merge');

      final id = idOf('IBUPROFEN 200MG TABS');
      expect(check.rename(owner, [byFrom['IBUPROFEN 200MG TABS']!], now: now), 1);
      final row = db.select('SELECT name, aliases FROM product WHERE id = ?', [id]).first;
      expect(row['name'], 'Ibuprofen 200 mg tablets');
      expect(row['aliases'], 'IBUPROFEN 200MG TABS');
      expect(Catalog(db).search('IBUPROFEN 200MG', today).any((h) => h.id == id), isTrue, reason: 'the old name still finds it');
      expect(db.select("SELECT COUNT(*) n FROM change_record WHERE entity = 'product' AND entity_id = ?", [id]).first['n'], greaterThan(1));

      check.dismiss([byFrom['chlorphenamine syrup 100ml']!]);
      expect(check.suggestions().where((f) => f.from == 'chlorphenamine syrup 100ml'), isEmpty);
      final cashier = SampleData.firstSession(db, role: 'cashier');
      expect(() => check.rename(cashier, check.suggestions(), now: now), throwsA(isA<StockRefused>()));
    });
  });

  group('on the list twice', () {
    test('same words, strength and form group together; another strength or form never does', () {
      NameItem it(String id, String name, String form, {int stock = 0, String? barcode}) => NameItem(id, name, form, barcode, stock, const []);
      final groups = mergeGroups([
        it('a', 'Paracetamol 500 mg', 'Tablets', stock: 10),
        it('b', 'PARACETAMOL 500MG TABS', '', stock: 40),
        it('c', 'Paracetamo 500mg', 'Tablets', barcode: '123'),
        it('d', 'Paracetamol 1000 mg', 'Tablets'),
        it('e', 'Paracetamol 500 mg', 'Syrup'),
        it('f', 'Amoxicillin 500 mg', 'Capsules'),
      ]);
      expect(groups.length, 1);
      expect(groups.single.items.map((p) => p.id).toSet(), {'a', 'b', 'c'});
      expect(groups.single.keep, 'b', reason: 'the most stock is kept');
      expect(wordLike('paracetamol', 'paracetamo'), greaterThan(0.8));
      expect(wordLike('amoxil', 'amoxicillin'), lessThan(0.8));
    });

    test('a merge moves every batch, keeps the history and cannot be undone', () {
      bring('Name,Form,Price,Cost,Stock,Batch,Expiry,Barcode,Shelf\n'
          'Loratadine 10 mg,Tablets,1500,800,30,L1,2027-05-31,,\n'
          'LORATADINE 10MG TABS,,1400,,12,L2,2027-08-31,6009876543210,C4\n'
          'Loratidine 10mg,Tablets,1500,800,5,L1,2027-05-31,,\n');
      final keep = idOf('Loratadine 10 mg');
      final b = idOf('LORATADINE 10MG TABS');
      final c = idOf('Loratidine 10mg');
      final groups = mergeGroups(NameCheck(db).items()).where((g) => g.items.any((p) => p.id == keep)).toList();
      expect(groups.single.items.length, 3);

      final done = NameCheck(db).merge(owner, keep, [b, c], now: now);
      expect(done.units, 17);
      expect(done.numbers.length, 2);
      expect(stockOf(keep), 47);
      expect(stockOf(b), 0);
      expect(stockOf(c), 0);
      expect(moved(keep), 47, reason: 'batch quantities still equal the sum of movements');
      expect(moved(b), 0);
      expect(db.select("SELECT COUNT(*) n FROM batch WHERE product_id = ? AND batch_no = 'L1'", [keep]).first['n'], 1,
          reason: 'the same batch at the same cost from two names becomes one batch');

      final kept = db.select('SELECT aliases, barcode, shelf FROM product WHERE id = ?', [keep]).first;
      expect(splitAliases(kept['aliases']! as String), containsAll(['LORATADINE 10MG TABS', 'Loratidine 10mg']));
      expect(kept['barcode'], '6009876543210');
      expect(kept['shelf'], 'C4');
      final gone = db.select('SELECT active, merged_into, barcode FROM product WHERE id = ?', [b]).first;
      expect(gone['active'], 0);
      expect(gone['merged_into'], keep);
      expect(gone['barcode'], isNull);
      expect(Catalog(db).search('6009876543210', today).single.id, keep);
      expect(Catalog(db).search('Loratidine', today).map((h) => h.id), [keep]);
      expect(Medicines(db).list(query: 'Lorat').map((p) => p.id), [keep]);
      expect(Medicines(db).list(query: 'Lorat', filter: 'inactive'), isEmpty);
      expect(() => Medicines(db).save(owner, ProductInput.from(Medicines(db).byId(b)!), now: now), throwsA(isA<StockRefused>()));

      expect(db.select("SELECT COUNT(*) n FROM change_record WHERE entity = 'product_merge'").first['n'], 2);
      expect(db.select("SELECT COUNT(*) n FROM audit_log WHERE action = 'medicines_merged'").first['n'], 1);
      final m = db.select('SELECT id FROM product_merge WHERE gone_id = ?', [b]).first['id'];
      expect(() => db.execute('DELETE FROM product_merge WHERE id = ?', [m]), throwsA(anything));
      expect(() => db.execute("DELETE FROM stock_movement WHERE doc_type = 'merge'"), throwsA(anything));
      expect(() => NameCheck(db).merge(owner, keep, [b], now: now), throwsA(isA<StockRefused>()), reason: 'already merged');
    });

    test('a cashier may not merge, and kits point at the kept medicine', () {
      bring('Name,Price,Stock\nZinc 20mg,500,10\n');
      final keep = idOf('Zinc 20 mg');
      final dup = idOf('Zinc 20mg');
      final cashier = SampleData.firstSession(db, role: 'cashier');
      expect(() => NameCheck(db).merge(cashier, keep, [dup], now: now), throwsA(isA<StockRefused>()));
      expect(() => NameCheck(db).merge(owner, keep, [keep], now: now), throwsA(isA<StockRefused>()));

      final kit = db.select('SELECT kit_id FROM kit_item WHERE product_id IS NOT NULL LIMIT 1');
      if (kit.isNotEmpty) {
        final part = db.select('SELECT product_id FROM kit_item WHERE kit_id = ? AND product_id IS NOT NULL LIMIT 1', [kit.first['kit_id']]).first['product_id']!;
        db.execute('UPDATE kit_item SET product_id = ? WHERE kit_id = ? AND product_id = ?', [dup, kit.first['kit_id'], part]);
        NameCheck(db).merge(owner, keep, [dup], now: now);
        expect(db.select('SELECT COUNT(*) n FROM kit_item WHERE product_id = ?', [dup]).first['n'], 0);
        expect(db.select('SELECT COUNT(*) n FROM kit_item WHERE product_id = ?', [keep]).first['n'], greaterThan(0));
      } else {
        NameCheck(db).merge(owner, keep, [dup], now: now);
      }
      expect(stockOf(keep), greaterThanOrEqualTo(10));
    });
  });
}
