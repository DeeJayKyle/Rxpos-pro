import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/orders.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';

void main() {
  late AppDatabase db;
  late PurchaseOrders orders;
  late Purchasing buying;
  late Session owner;
  late Session cashier;
  late Session buyer; // may receive deliveries, may not approve
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    orders = PurchaseOrders(db);
    buying = Purchasing(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
    buyer = Session(branchId: cashier.branchId, pharmacy: cashier.pharmacy, branch: cashier.branch, tillCode: cashier.tillCode,
        userId: cashier.userId, userName: cashier.userName, role: 'pharmacist', maxDiscountPct: 0, permissions: const {'receive', 'stock_view'});
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  int one(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;
  String productId(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stockOf(String name) => one('SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = ?', [productId(name)]);
  String supplier(String name) => buying.saveSupplier(owner, name: name, now: now);
  Matcher refused(String part) => throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains(part)));

  test('an approver makes a draft; the rules on lines hold', () {
    final qc = supplier('Quality Chemicals');
    final para = productId('Paracetamol 500 mg');
    final zinc = productId('Zinc 20 mg');
    expect(() => orders.create(cashier, qc, [OrderLineInput(para, 10)], now: now), refused('may not make purchase orders'));
    expect(() => orders.create(owner, qc, [], now: now), refused('at least one'));
    expect(() => orders.create(owner, qc, [OrderLineInput(para, 0)], now: now), refused('1 to 10,000,000'));
    expect(() => orders.create(owner, qc, [OrderLineInput(para, 10000001)], now: now), refused('1 to 10,000,000'));
    expect(() => orders.create(owner, qc, [OrderLineInput(para, 5), OrderLineInput(para, 6)], now: now), refused('twice'));
    expect(() => orders.create(owner, qc, [OrderLineInput(para, 5, -1)], now: now), refused('less than zero'));

    final (id, number) = orders.create(owner, qc, [OrderLineInput(para, 500, 40), OrderLineInput(zinc, 100)], note: 'Before Friday', now: now);
    expect(number, '${owner.tillCode}-PO000001');
    final o = orders.byId(id)!;
    expect(o.status, 'draft');
    expect(o.lines, 2);
    expect(o.total, 20000, reason: 'only the priced line counts');
    expect(o.unpriced, 1);
    expect(orders.lines(id).map((l) => l.qty), [500, 100]);
    expect(orders.text(id, pharmacy: owner.pharmacy), contains('500'));
    final rec = jsonDecode(db.select("SELECT payload FROM change_record WHERE entity = 'purchase_order'").single['payload']! as String)
        as Map<String, Object?>;
    final data = rec['data']! as Map<String, Object?>;
    expect(data['status'], 'draft');
    expect((data['lines']! as List<Object?>).length, 2);
    expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'po_create'"), 1);

    db.execute('UPDATE supplier SET active = 0 WHERE id = ?', [qc]);
    expect(() => orders.create(owner, qc, [OrderLineInput(para, 5)], now: now), refused('no longer an active supplier'));
  });

  test('a request is approved, sent, and then cannot change; deleting keeps the row', () {
    final qc = supplier('Quality Chemicals');
    final para = productId('Paracetamol 500 mg');
    final (id, _) = orders.create(buyer, qc, [OrderLineInput(para, 50)], now: now);
    expect(orders.byId(id)!.status, 'requested');
    expect(() => orders.markSent(buyer, id, now: at(1)), refused('needs approval'));
    expect(() => orders.approve(buyer, id, now: at(1)), refused('Only someone who may approve'));
    orders.edit(buyer, id, [OrderLineInput(para, 60, 45)], now: at(2));
    expect(orders.lines(id).single.qty, 60);
    orders.approve(owner, id, now: at(3));
    expect(orders.byId(id)!.status, 'draft');
    expect(() => orders.approve(owner, id, now: at(4)), refused('not waiting for approval'));
    orders.markSent(buyer, id, now: at(5));
    final sent = orders.byId(id)!;
    expect(sent.status, 'sent');
    expect(sent.sentAt, at(5));
    expect(() => orders.markSent(buyer, id, now: at(6)), refused('sent already'));
    expect(() => orders.edit(buyer, id, [OrderLineInput(para, 70)], now: at(6)), refused('cannot change'));
    expect(() => db.execute('UPDATE purchase_order_line SET qty = 1'), throwsA(anything), reason: 'the database refuses too');

    orders.delete(buyer, id, now: at(7));
    expect(orders.byId(id)!.status, 'deleted');
    expect(orders.list(), isEmpty);
    expect(orders.list(show: 'deleted').single.id, id);
    expect(() => orders.delete(buyer, id, now: at(8)), refused('cannot be deleted'));
    expect(() => db.execute('DELETE FROM purchase_order'), throwsA(anything));
    expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'purchase_order'"), 5);
  });

  test('a delivery received against an order marks it received, in the same transaction', () {
    final qc = supplier('Quality Chemicals');
    final other = supplier('Abacus');
    final para = productId('Paracetamol 500 mg');
    final before = stockOf('Paracetamol 500 mg');
    final (req, _) = orders.create(buyer, qc, [OrderLineInput(para, 100, 40)], now: now);
    Delivery d(String orderId, String sid) => Delivery(supplierId: sid, invoiceDate: today, orderId: orderId,
        lines: [ReceiveLine(productId: para, packs: 100, total: 4000, batchNo: 'P1', expiry: '2029-06-30')]);

    expect(() => buying.receive(owner, d(req, qc), now: at(1)), refused('needs approval'));
    expect(stockOf('Paracetamol 500 mg'), before, reason: 'the refused delivery left no stock behind');
    expect(one('SELECT COUNT(*) FROM purchase'), 0);

    orders.approve(owner, req, now: at(2));
    expect(() => buying.receive(owner, d(req, other), now: at(3)), refused('another supplier'));
    expect(one('SELECT COUNT(*) FROM purchase'), 0);

    final (pid, number) = buying.receive(owner, d(req, qc), now: at(4));
    final o = orders.byId(req)!;
    expect(o.status, 'received');
    expect(o.delivery, number);
    expect(db.select('SELECT purchase_id FROM purchase_order WHERE id = ?', [req]).single['purchase_id'], pid);
    expect(stockOf('Paracetamol 500 mg'), before + 100);
    expect(() => orders.delete(owner, req, now: at(5)), refused('cannot be deleted'));
    expect(() => buying.receive(owner, d(req, qc), now: at(6)), refused('received already'));
    final rec = jsonDecode(db.select("SELECT payload FROM change_record WHERE entity = 'purchase' ").single['payload']! as String)
        as Map<String, Object?>;
    expect((rec['data']! as Map<String, Object?>)['orderId'], req);
  });

  test('orders from the reorder list: one a supplier, all or none, and units on order are not ordered twice', () {
    final qc = supplier('Quality Chemicals');
    final ab = supplier('Abacus');
    final cet = productId('Cetirizine 10 mg'); // 48 in stock
    final zinc = productId('Zinc 20 mg');
    db.execute('UPDATE product SET reorder_level = 100 WHERE id IN (?, ?)', [cet, zinc]);
    final first = StockControl(db).reorder(today: today).where((r) => r.productId == cet).single;
    expect(first.onOrder, 0);

    expect(() => orders.createMany(owner, {qc: [OrderLineInput(cet, 20)], ab: [OrderLineInput(zinc, 0)]}, now: at(1)), refused('1 to 10,000,000'));
    expect(one('SELECT COUNT(*) FROM purchase_order'), 0, reason: 'none are made when one is refused');

    final made = orders.createMany(owner, {qc: [OrderLineInput(cet, 20)], ab: [OrderLineInput(zinc, 30)]}, now: at(2));
    expect(made.map((m) => m.$2), ['${owner.tillCode}-PO000001', '${owner.tillCode}-PO000002']);
    final again = StockControl(db).reorder(today: today).where((r) => r.productId == cet).single;
    expect(again.onOrder, 20);
    expect(again.qty, first.qty - 20);

    orders.delete(owner, made.first.$1, now: at(3));
    expect(StockControl(db).reorder(today: today).where((r) => r.productId == cet).single.qty, first.qty, reason: 'a deleted order is not on its way');
  });

  test('what each supplier last charged, cheapest first', () {
    final qc = supplier('Quality Chemicals');
    final ab = supplier('Abacus');
    final para = productId('Paracetamol 500 mg');
    void deliver(String sid, int total, int minute) => buying.receive(owner,
        Delivery(supplierId: sid, invoiceDate: today, lines: [ReceiveLine(productId: para, packs: 100, total: total, expiry: '2029-06-30')]),
        now: at(minute));
    deliver(qc, 3000, 1); // 30 a unit
    deliver(ab, 4000, 2); // 40
    deliver(ab, 2500, 3); // 25, the newest from Abacus
    final prices = orders.pricesFor(para);
    expect(prices.map((p) => (p.supplier, p.unitCost)), [('Abacus', 25), ('Quality Chemicals', 30)]);
  });

  test('the timeline: asked for, approved, sent, then received in full', () {
    final qc = supplier('Quality Chemicals');
    final para = productId('Paracetamol 500 mg');
    final (id, _) = orders.create(buyer, qc, [OrderLineInput(para, 100, 40)], now: now);
    List<(String, bool)> steps() => [for (final s in orders.timeline(id)) (s.name, s.done)];
    expect(steps(), [('Asked for', true), ('Approved', false), ('Sent', false), ('Received', false)]);
    orders.approve(owner, id, now: at(1));
    orders.markSent(owner, id, now: at(2));
    expect(steps(), [('Asked for', true), ('Approved', true), ('Sent', true), ('Received', false)]);
    expect(orders.timeline(id)[2].at, at(2));
    expect(orders.timeline(id)[1].by, owner.userName);
    buying.receive(owner, Delivery(supplierId: qc, invoiceDate: today, orderId: id,
        lines: [ReceiveLine(productId: para, packs: 100, total: 4000, expiry: '2029-06-30')]), now: at(3));
    expect(steps().last, ('Received', true));
    expect(orders.byId(id)!.statusLabel, 'Received');
    expect(orders.shortLines(id), isEmpty);
    expect(() => orders.orderRest(owner, id, now: at(4)), refused('nothing is left'));

    final (made, _) = orders.create(owner, qc, [OrderLineInput(para, 5)], now: at(5));
    expect(steps2(orders, made), [('Made', true), ('Sent', false), ('Received', false)], reason: 'an approver needs no approval step');
    orders.delete(owner, made, now: at(6));
    expect(steps2(orders, made), [('Made', true), ('Deleted', true)]);
  });

  test('a short delivery makes the order part received, and the rest can be ordered again', () {
    final qc = supplier('Quality Chemicals');
    final para = productId('Paracetamol 500 mg');
    final cet = productId('Cetirizine 10 mg');
    final zinc = productId('Zinc 20 mg');
    final (id, number) = orders.create(owner, qc, [OrderLineInput(para, 100, 40), OrderLineInput(cet, 50, 120), OrderLineInput(zinc, 30)], now: now);
    orders.markSent(owner, id, now: at(1));
    buying.receive(owner, Delivery(supplierId: qc, invoiceDate: today, orderId: id, lines: [
      ReceiveLine(productId: para, packs: 100, total: 4000, expiry: '2029-06-30'),
      ReceiveLine(productId: cet, packs: 20, total: 2400, expiry: '2029-06-30'),
    ]), now: at(2));
    final o = orders.byId(id)!;
    expect(o.status, 'received');
    expect(o.short, 2);
    expect(o.partReceived, isTrue);
    expect(o.statusLabel, 'Part received');
    expect(orders.list(show: 'received').single.statusLabel, 'Part received');
    expect([for (final l in orders.shortLines(id)) (l.name, l.got, l.missing)], [('Cetirizine 10 mg', 20, 30), ('Zinc 20 mg', 0, 30)]);
    final steps = orders.timeline(id);
    expect(steps.map((s) => s.name), ['Made', 'Sent', 'Part received', 'Received in full']);
    expect(steps[2].detail, endsWith('2 lines short'));
    expect(steps.last.done, isFalse);

    expect(() => orders.orderRest(cashier, id, now: at(3)), refused('may not make'));
    final (rest, _) = orders.orderRest(owner, id, now: at(3));
    final r = orders.byId(rest)!;
    expect(r.supplierId, qc);
    expect(r.status, 'draft');
    expect(r.note, 'The rest of order $number');
    expect([for (final l in orders.lines(rest)) (l.productId, l.qty, l.unitCost)], [(cet, 30, 120), (zinc, 30, null)]);
    expect(orders.byId(id)!.status, 'received', reason: 'the first order stays closed');
  });
}

List<(String, bool)> steps2(PurchaseOrders orders, String id) => [for (final s in orders.timeline(id)) (s.name, s.done)];
