import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/standard_catalogue.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// Batch 55: the standard medicines the other tills lay under the pharmacy's own (cat-1 … cat-9710) are known here by
/// their ids, with the list's names, prices, cost and barcode (docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 18);
  late AppDatabase db;
  late Session owner;
  late StandardCatalogue list;

  setUpAll(() async => list = await StandardCatalogue.load());
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  Map<String, Object?> product(String id) => db.select('SELECT * FROM product WHERE id = ?', [id]).single;

  test('the list is the cloud\'s, in its order: cat-N is row N, laid as the other tills lay it', () {
    expect(list.entries, hasLength(9710));
    final first = list.byId('cat-1')!;
    expect(first.name, '02-LON');
    expect(first.generic, 'ORNIDAZOLE');
    expect(first.price, 1000);
    expect(first.wholesalePrice, 600);
    expect(first.cost, 480, reason: 'no cost in the list: 80% of the wholesale price, as the cloud lays it');
    expect(first.barcode, '200000000001', reason: 'no barcode in the list: 2 and the number in 11 digits');
    final withBarcode = list.entries.firstWhere((e) => e.listBarcode.isNotEmpty);
    expect(withBarcode.barcode, withBarcode.listBarcode);
    final noWholesale = list.entries.firstWhere((e) => e.wholesale == 0 && e.price > 0);
    expect(noWholesale.wholesalePrice, noWholesale.price);
    expect(list.byId('cat-9710'), isNotNull);
    for (final bad in ['cat-0', 'cat-9711', 'cat-x', 'med-1', 'cat-1a']) {
      expect(list.byId(bad), isNull, reason: bad);
    }
  });

  test('a standard medicine another till moved comes in with the list\'s name, prices, cost and barcode', () {
    final e = list.byId('cat-25')!;
    final at = now.toUtc().toIso8601String();
    applyRxposChange(db, {'t': 'movements', 'id': 'mv-1', 'at': at,
      'rec': {'id': 'mv-1', 'productId': 'cat-25', 'qty': 12, 'type': 'Purchase', 'ref': 'GRN-1', 'branchId': 'main', 'date': at}});
    final p = product('cat-25');
    expect(p['name'], e.name);
    expect(p['generic'], e.generic);
    expect(p['form'], e.form);
    expect(p['retail_price'], e.price);
    expect(p['wholesale_price'], e.wholesalePrice);
    expect(p['cost'], e.cost);
    expect(p['barcode'], e.barcode);
    expect(p['updated_at'], 0, reason: 'unchanged: it is never sent back');
    expect(db.select("SELECT SUM(qty) AS q FROM stock_movement WHERE product_id = 'cat-25'").single['q'], 12);
  });

  test('medicines that came in before the list was known are filled in; one changed at a till is left alone', () {
    void placeholder(String id, String name, int at) => db.execute(
        "INSERT INTO product (id, name, unit, retail_price, cost, active, updated_at) VALUES (?, ?, 'pc', 0, 0, 1, ?)", [id, name, at]);
    placeholder('cat-7', 'Medicine cat-7', 0);
    placeholder('cat-8', 'Panadol from a sale line', 0);
    placeholder('cat-9', 'Renamed at a till', 1765800000000);
    expect(fillStandardMedicines(db, list), 2);
    expect(product('cat-7')['name'], list.byId('cat-7')!.name);
    expect(product('cat-7')['retail_price'], list.byId('cat-7')!.price);
    expect(product('cat-8')['name'], list.byId('cat-8')!.name);
    expect(product('cat-9')['name'], 'Renamed at a till');
    expect(fillStandardMedicines(db, list), 0, reason: 'once filled, nothing more to do');
  });

  test('a medicine added from the list on a shared till takes the list\'s id, once', () {
    final e = list.byId('cat-40')!;
    final meds = Medicines(db);
    final id = meds.save(owner, ProductInput(name: e.name, form: e.form, retailPrice: e.price, standardId: e.id), now: now);
    expect(id, 'cat-40');
    expect(product('cat-40')['updated_at'], greaterThan(0), reason: 'made here, so it goes to the cloud');
    expect(db.select("SELECT 1 FROM change_record WHERE entity = 'product' AND entity_id = 'cat-40'"), isNotEmpty);
    // The id is taken: a second one gets its own id; a made-up id is never used.
    final again = meds.save(owner, ProductInput(name: '${e.name} copy', form: e.form, retailPrice: 100, standardId: e.id), now: now);
    expect(again, isNot('cat-40'));
    final odd = meds.save(owner, const ProductInput(name: 'Odd one', retailPrice: 100, standardId: 'cat-40; DROP'), now: now);
    expect(odd, isNot(startsWith('cat-')));
  });
}
