import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/deliveries.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';

void main() {
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;
  late Purchasing buying;
  late Deliveries deliveries;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    buying = Purchasing(db);
    deliveries = Deliveries(db);
  });

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  String productId(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stockOf(String id) => db.select('SELECT COALESCE(SUM(qty), 0) n FROM batch WHERE product_id = ?', [id]).first['n']! as int;
  int cost(String id) => db.select('SELECT cost FROM product WHERE id = ?', [id]).first['cost']! as int;
  void ledgerHolds() {
    final bad = db.select('''
      SELECT b.id FROM batch b WHERE b.qty <> (SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE batch_id = b.id) OR b.qty < 0''');
    expect(bad, isEmpty, reason: 'a batch disagrees with its movements or went below zero');
  }

  late String sid, amox, ors, cipro;
  (String, String) deliver({int paid = 0, String? supplier}) {
    amox = productId('Amoxicillin 500 mg');
    ors = productId('ORS sachet');
    cipro = productId('Ciprofloxacin 500 mg');
    return buying.receive(
        owner,
        Delivery(supplierId: supplier ?? sid, invoiceNo: 'INV-77', invoiceDate: today, paid: paid, paidWith: paid > 0 ? 'bank' : '', lines: [
          ReceiveLine(productId: amox, packs: 10, packSize: 10, total: 100000, batchNo: 'AM-1', expiry: '2028-03-31'),
          ReceiveLine(productId: ors, packs: 40, total: 16000, batchNo: 'OR-1', expiry: '2028-01-31'),
        ]),
        now: at(1));
  }

  setUp(() => sid = buying.saveSupplier(owner, name: 'Quality Chemicals', now: now));

  test('a delivery reads back as received until it is corrected', () {
    final (id, number) = deliver();
    final d = deliveries.detail(id)!;
    expect(d.number, number);
    expect(d.lines.length, 2);
    expect(d.total, 116000);
    expect(d.lines.first.qty, 100);
    expect(d.lines.first.corrected, isFalse);
    expect(d.corrections, isEmpty);
  });

  test('a short delivery: the quantity and cost come down, and so do the stock and what is owed', () {
    final (id, _) = deliver();
    final before = stockOf(amox);
    final line = deliveries.detail(id)!.lines.first;
    final (_, number) = deliveries.correct(owner, id, [LineFix(key: line.key, packs: 8, total: 80000)], reason: '8 boxes came, not 10', now: at(5));
    expect(number, contains('DC'));
    expect(stockOf(amox), before - 20);
    final d = deliveries.detail(id)!;
    expect(d.total, 96000);
    expect(d.receivedTotal, 116000, reason: 'the delivery itself never changes');
    expect(d.lines.first.qty, 80);
    expect(d.lines.first.corrected, isTrue);
    expect(d.corrections.single.totalChange, -20000);
    expect(buying.owedTo(sid), 96000);
    expect(cost(amox), 1000);
    expect(db.select("SELECT COUNT(*) n FROM change_record WHERE entity = 'purchase_correction'").first['n'], 1);
    expect(db.select("SELECT COUNT(*) n FROM audit_log WHERE action = 'purchase_correction'").first['n'], 1);
    expect(() => db.execute('DELETE FROM purchase_correction'), throwsA(anything));
    expect(() => db.execute('UPDATE purchase_correction_line SET qty = 1'), throwsA(anything));
    ledgerHolds();
  });

  test('a cost-only correction moves no stock and the cost follows only when no later delivery set it', () {
    final (id, _) = deliver();
    final movements = db.select('SELECT COUNT(*) n FROM stock_movement').first['n'];
    final line = deliveries.detail(id)!.lines.first;
    buying.receive(owner, Delivery(supplierId: sid, invoiceDate: today, lines: [
      ReceiveLine(productId: amox, packs: 1, packSize: 10, total: 12000, batchNo: 'AM-2', expiry: '2028-06-30'),
    ]), now: at(3));
    expect(cost(amox), 1200);
    deliveries.correct(owner, id, [LineFix(key: line.key, total: 90000)], reason: 'Price on the invoice was wrong', now: at(5));
    expect(db.select('SELECT COUNT(*) n FROM stock_movement').first['n'], (movements! as int) + 1, reason: 'only the later delivery moved stock');
    expect(cost(amox), 1200, reason: 'a later delivery set the cost since');
    expect(db.select("SELECT cost FROM batch WHERE batch_no = 'AM-1'").first['cost'], 900, reason: 'the batch cost is corrected');
    expect(buying.owedTo(sid), 116000 - 10000 + 12000);
  });

  test('the wrong medicine, the wrong batch, a line taken off and a line left off', () {
    final (id, _) = deliver();
    final d0 = deliveries.detail(id)!;
    final amoxLine = d0.lines[0], orsLine = d0.lines[1];
    final amoxBefore = stockOf(amox), ciproBefore = stockOf(cipro), orsBefore = stockOf(ors);
    final zinc = productId('Zinc 20 mg');
    final zincBefore = stockOf(zinc);
    deliveries.correct(owner, id, [
      LineFix(key: amoxLine.key, productId: cipro, batchNo: 'CP-4'),
      LineFix.remove(orsLine.key),
      LineFix(productId: zinc, packs: 6, packSize: 10, total: 30000, batchNo: 'ZN-1', expiry: '2028-02-29'),
    ], reason: 'Wrong medicine picked, ORS was not on the invoice, zinc was left off', now: at(5));
    expect(stockOf(amox), amoxBefore - 100);
    expect(stockOf(cipro), ciproBefore + 100);
    expect(stockOf(ors), orsBefore - 40);
    expect(stockOf(zinc), zincBefore + 60);
    final d = deliveries.detail(id)!;
    expect(d.lines.length, 3);
    expect(d.lines[0].name, 'Ciprofloxacin 500 mg');
    expect(d.lines[0].batchNo, 'CP-4');
    expect(d.lines[1].removed, isTrue);
    expect(d.lines[2].name, 'Zinc 20 mg');
    expect(d.total, 100000 + 30000);

    // an added line can be corrected again later under the same key
    deliveries.correct(owner, id, [LineFix(key: d.lines[2].key, packs: 5)], reason: 'Five boxes of zinc, not six', now: at(7));
    expect(stockOf(zinc), zincBefore + 50);
    expect(deliveries.detail(id)!.lines[2].qty, 50);
    expect(() => deliveries.correct(owner, id, [LineFix.remove(orsLine.key)], reason: 'again', now: at(8)), throwsA(isA<StockRefused>()));
    ledgerHolds();
  });

  test('units already sold are never taken back', () {
    final (id, _) = deliver();
    final line = deliveries.detail(id)!.lines[1]; // ORS, batch OR-1 holds 40
    db.execute('INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id) '
        "VALUES ('m-sold', ?, ?, ?, ?, -35, 'sale', 'sale', 'x', ?)", [at(2).millisecondsSinceEpoch, today, line.batchId, ors, owner.userId]);
    expect(() => deliveries.correct(owner, id, [LineFix(key: line.key, packs: 30)], reason: 'Only 30 came', now: at(5)), throwsA(isA<StockRefused>()));
    expect(() => deliveries.correct(owner, id, [LineFix.remove(line.key)], reason: 'Not ours', now: at(5)), throwsA(isA<StockRefused>()));
    expect(() => deliveries.correct(owner, id, [LineFix(key: line.key, batchNo: 'OR-2')], reason: 'Batch', now: at(5)), throwsA(isA<StockRefused>()));
    deliveries.correct(owner, id, [LineFix(key: line.key, packs: 36, total: 14400)], reason: 'Four short', now: at(5));
    expect(stockOf(ors) >= 0, isTrue);
    ledgerHolds();
  });

  test('refusals: no reason, nothing changed, a cashier, more than was paid, a closed day', () {
    final (id, _) = deliver(paid: 100000);
    final line = deliveries.detail(id)!.lines.first;
    expect(() => deliveries.correct(owner, id, [LineFix(key: line.key, packs: 9, total: 90000)], reason: '', now: at(5)), throwsA(isA<StockRefused>()));
    expect(() => deliveries.correct(owner, id, [LineFix(key: line.key, packs: 10)], reason: 'No change', now: at(5)), throwsA(isA<StockRefused>()));
    final cashier = SampleData.firstSession(db, role: 'cashier');
    expect(() => deliveries.correct(cashier, id, [LineFix(key: line.key, packs: 9, total: 90000)], reason: 'Short', now: at(5)),
        throwsA(isA<StockRefused>()));
    expect(() => deliveries.correct(owner, id, [LineFix(key: line.key, total: 50000)], reason: 'Cheaper', now: at(5)), throwsA(isA<StockRefused>()),
        reason: 'UGX 100,000 was paid on the day, above a corrected total of 66,000');
    expect(db.select('SELECT COUNT(*) n FROM purchase_correction').first['n'], 0);
    expect(db.select("SELECT COUNT(*) n FROM stock_movement WHERE doc_type = 'purchase_correction'").first['n'], 0);
  });

  test('supplier prices: only medicines from more than one supplier, the widest gap first', () {
    deliver();
    final other = buying.saveSupplier(owner, name: 'Abacus Pharma', now: now);
    buying.receive(owner, Delivery(supplierId: other, invoiceDate: today, lines: [
      ReceiveLine(productId: amox, packs: 10, packSize: 10, total: 125000, batchNo: 'AM-9', expiry: '2028-03-31'),
      ReceiveLine(productId: ors, packs: 10, total: 4100, batchNo: 'OR-9', expiry: '2028-03-31'),
    ]), now: at(2));
    final rows = deliveries.supplierPrices();
    expect(rows.map((r) => r.name), ['Amoxicillin 500 mg', 'ORS sachet']);
    expect(rows.first.prices.first.$1, 'Quality Chemicals');
    expect(rows.first.prices.first.$2, 1000);
    expect(rows.first.prices.last.$2, 1250);
    expect(rows.first.gapPct, 25);
    expect(rows.last.gapPct, 3);
    expect(deliveries.supplierPrices(query: 'ORS').single.name, 'ORS sachet');
  });
}
