import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/vat.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// VAT by category, as the RxPOS apps keep it: standard-rated, zero-rated or exempt medicines, one standard rate for
/// the pharmacy, and a default for medicines not classified yet.
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
  Map<String, Object?> product(String name) => db.select('SELECT * FROM product WHERE name = ?', [name]).single;
  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner,
      settings: const Settings(), now: now);

  test('a version 31 database classifies its medicines from their rates, so no price or VAT changes', () {
    final old = AppDatabase.memoryAt(31);
    addTearDown(old.close);
    old.execute("INSERT INTO product (id, name, form, unit, retail_price, vat_rate_bp, updated_at) VALUES ('a', 'A', 'Gel', 'tube', 100, 1800, 1)");
    old.execute("INSERT INTO product (id, name, form, unit, retail_price, vat_rate_bp, updated_at) VALUES ('b', 'B', 'Gel', 'tube', 100, 1800, 1)");
    old.execute("INSERT INTO product (id, name, form, unit, retail_price, vat_rate_bp, updated_at) VALUES ('c', 'C', 'Gel', 'tube', 100, 0, 1)");
    old.upgrade();
    final rows = {for (final r in old.select('SELECT id, tax_category, vat_rate_bp FROM product')) r['id']: (r['tax_category'], r['vat_rate_bp'])};
    expect(rows, {'a': ('standard', 1800), 'b': ('standard', 1800), 'c': ('exempt', 0)});
    expect(Vat(old).standardBp, 1800);
  });

  test('a medicine is saved with its category; its rate follows the standard rate and the default', () {
    final meds = Medicines(db);
    ProductInput input(String name, String category) =>
        ProductInput(name: name, form: 'Cream', pack: 'tube', unit: 'tube', retailPrice: 20000, taxCategory: category);
    final std = meds.save(owner, input('Sunscreen 50 ml', 'standard'), now: now);
    final zero = meds.save(owner, input('Mosquito net', 'zero'), now: now);
    final none = meds.save(owner, input('Plasters', ''), now: now);
    Map<String, Object?> row(String id) => db.select('SELECT tax_category, vat_rate_bp FROM product WHERE id = ?', [id]).single;
    expect(row(std), {'tax_category': 'standard', 'vat_rate_bp': 1800});
    expect(row(zero), {'tax_category': 'zero', 'vat_rate_bp': 0});
    expect(row(none), {'tax_category': null, 'vat_rate_bp': 0}, reason: 'not classified: exempt until the pharmacy says otherwise');

    Vat(db).set(standardBp: 1600, unclassified: TaxCategory.standard);
    expect(row(std)['vat_rate_bp'], 1600);
    expect(row(zero)['vat_rate_bp'], 0);
    expect(row(none)['vat_rate_bp'], 1600);
    expect(Vat(db).label(TaxCategory.standard), 'Standard rate (16%)');
    expect(() => Vat(db).set(standardBp: 10001), throwsArgumentError);
  });

  test('a medicine from before categories keeps its rate as the category it means', () {
    final id = Medicines(db).save(owner,
        const ProductInput(name: 'Old style 1 mg', form: 'Tablets', pack: 'strip', unit: 'strip', retailPrice: 500, vatRateBp: 1800), now: now);
    expect(db.select('SELECT tax_category, vat_rate_bp FROM product WHERE id = ?', [id]).single, {'tax_category': 'standard', 'vat_rate_bp': 1800});
  });

  test('changing many medicines sets their category and rate together', () {
    final ids = [idOf('Paracetamol 500 mg'), idOf('Diclofenac gel 30 g')];
    final n = Medicines(db).bulkChange(owner, ids, taxCategory: TaxCategory.zero, now: now);
    expect(n, 2, reason: 'paracetamol had no VAT already, but its category changes');
    for (final id in ids) {
      expect(db.select('SELECT tax_category, vat_rate_bp FROM product WHERE id = ?', [id]).single, {'tax_category': 'zero', 'vat_rate_bp': 0});
    }
  });

  test('each sale line keeps the category it was sold under, and the report adds VAT up by category after returns', () {
    final sale = sell(const Cart().add(find('Diclofenac gel 30 g'), 2).add(find('Paracetamol 500 mg'), 3));
    final lines = db.select('SELECT name, tax_category, vat, total FROM sale_line WHERE sale_id = ? ORDER BY line_no', [sale.id]);
    expect(lines.map((l) => l['tax_category']), ['standard', 'exempt']);
    final gelVat = lines[0]['vat']! as int, gel = lines[0]['total']! as int, para = lines[1]['total']! as int;
    expect(gelVat, greaterThan(0));
    expect(lines[1]['vat'], 0);

    var rows = Reports(db).vatByCategory(from: today, to: today);
    expect(rows.map((r) => r.label), ['VAT 18% (standard)', 'Exempt']);
    expect(rows[0].net + rows[0].tax, gel);
    expect(rows[0].tax, gelVat);
    expect(rows[1].net, para);
    expect(rows.fold(0, (a, r) => a + r.tax), Reports(db).totals(from: today, to: today).salesVat);

    // One tube comes back: its VAT comes off the standard row.
    final load = SaleForReturn.load(db, sale.id)!;
    final back = Returns(db).save(
        saleId: sale.id, qty: {load.lines[0].saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: const Settings(), now: now);
    rows = Reports(db).vatByCategory(from: today, to: today);
    expect(rows[0].gross, gel - back.figures.amount);
    final t = Reports(db).totals(from: today, to: today);
    expect(rows.fold(0, (a, r) => a + r.tax), t.salesVat - t.returnsVat);
    expect(rows.fold(0, (a, r) => a + r.net), t.netWithoutVat);

    // A sale from before categories shows as not classified, as in RxPOS. (Sales are never changed: the test lifts the
    // guard only to make one look like a sale from before.)
    db.execute('DROP TRIGGER sale_line_no_update');
    db.execute('UPDATE sale_line SET tax_category = NULL WHERE sale_id = ?', [sale.id]);
    expect(Reports(db).vatByCategory(from: today, to: today).single.label, 'Not classified (before VAT categories)');
  });

  test('the RxPOS apps get the category on a medicine and VAT by category on a sale, not a rate', () {
    final gel = rxposProduct(db, idOf('Diclofenac gel 30 g'))!;
    expect(gel['taxCategory'], 'standard');
    expect(gel.containsKey('taxRate'), isFalse, reason: 'RxPOS medicines carry no rate of their own');
    db.execute('UPDATE product SET tax_category = NULL WHERE id = ?', [idOf('Paracetamol 500 mg')]);
    expect(rxposProduct(db, idOf('Paracetamol 500 mg'))!.containsKey('taxCategory'), isFalse);

    final sale = sell(const Cart().add(find('Diclofenac gel 30 g'), 1).add(find('Cetirizine 10 mg'), 2));
    final out = rxposSale(db, sale.id, 'main')!;
    expect(out['taxRate'], 18);
    final items = (out['items']! as List).cast<Map<String, Object?>>();
    expect(items.map((i) => i['taxCategory']), ['standard', 'exempt']);
    final breakdown = (out['taxBreakdown']! as List).cast<Map<String, Object?>>();
    expect(breakdown.map((b) => (b['category'], b['efris'], b['rate'])), [('standard', '01', 18), ('exempt', '03', 0)]);
    expect(breakdown.fold<int>(0, (a, b) => a + (b['tax']! as int)), out['tax']);
    expect(breakdown.fold<int>(0, (a, b) => a + (b['net']! as int) + (b['tax']! as int)), out['total']);
  });

  test('a medicine from the RxPOS apps takes its category, and keeps the one here when the record has none', () {
    final at = DateTime(2026, 12, 14).toUtc().toIso8601String();
    bool apply(Map<String, Object?> rec, {String time = ''}) =>
        applyRxposChange(db, {'t': 'products', 'id': 'rx-1', 'at': time.isEmpty ? at : time, 'rec': {'id': 'rx-1', ...rec}});
    expect(apply({'name': 'Moisturiser', 'price': 12000, 'taxCategory': 'standard', 'updatedAt': at}), isTrue);
    Map<String, Object?> row() => db.select("SELECT tax_category, vat_rate_bp FROM product WHERE id = 'rx-1'").single;
    expect(row(), {'tax_category': 'standard', 'vat_rate_bp': 1800});
    final later = DateTime(2026, 12, 15).toUtc().toIso8601String();
    expect(apply({'name': 'Moisturiser', 'price': 13000, 'updatedAt': later}, time: later), isTrue);
    expect(row(), {'tax_category': 'standard', 'vat_rate_bp': 1800}, reason: 'no category in the record: it stays');
    final last = DateTime(2026, 12, 16).toUtc().toIso8601String();
    apply({'name': 'Moisturiser', 'price': 13000, 'taxCategory': 'nonsense', 'updatedAt': last}, time: last);
    expect(row(), {'tax_category': null, 'vat_rate_bp': 0}, reason: 'an unknown category is not classified');
  });

  test("the RxPOS apps' VAT settings come in: the standard rate and the default for unclassified medicines", () {
    db.execute('UPDATE product SET tax_category = NULL WHERE id = ?', [idOf('Paracetamol 500 mg')]);
    final at = DateTime(2026, 12, 14).toUtc().toIso8601String();
    Map<String, Object?> change(Map<String, Object?> rec) => {'t': 'settings', 'id': 'settings', 'at': at, 'rec': rec};
    // RxPOS treats medicines not classified as standard-rated unless the pharmacy chose otherwise.
    expect(applyRxposChange(db, change({'taxRate': 16, 'currency': 'UGX'})), isTrue);
    expect(Vat(db).standardBp, 1600);
    expect(Vat(db).unclassified, TaxCategory.standard);
    expect(product('Paracetamol 500 mg')['vat_rate_bp'], 1600);
    expect(product('Diclofenac gel 30 g')['vat_rate_bp'], 1600);
    expect(product('Cetirizine 10 mg')['vat_rate_bp'], 0);
    expect(applyRxposChange(db, change({'taxRate': 16, 'currency': 'UGX'})), isFalse, reason: 'nothing new');

    expect(applyRxposChange(db, change({'taxRate': '0', 'defaultTaxCategory': 'exempt'})), isTrue);
    expect(Vat(db).standardBp, 0, reason: 'not VAT-registered');
    expect(product('Diclofenac gel 30 g')['vat_rate_bp'], 0);
    expect(product('Paracetamol 500 mg')['vat_rate_bp'], 0);
  });

  test('VAT settings from another RxPos Pro till bring the medicines here in line', () {
    applyShared(db, {'entity': 'setting', 'at': now.millisecondsSinceEpoch + 1000,
      'data': {'key': 'vat.standard_bp', 'value': 1500, 'updatedAt': now.millisecondsSinceEpoch + 1000}});
    expect(product('Diclofenac gel 30 g')['vat_rate_bp'], 1500);
    expect(product('Paracetamol 500 mg')['vat_rate_bp'], 0);
  });
}
