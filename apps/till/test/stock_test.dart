import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Medicines meds;
  late Purchasing buying;
  late StockControl control;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    meds = Medicines(db);
    buying = Purchasing(db);
    control = StockControl(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  int one(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;
  String productId(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stockOf(String name) => one('SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = ?', [productId(name)]);
  int movementsOf(String name) => one('SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE product_id = ?', [productId(name)]);
  int changes(String entity) => one('SELECT COUNT(*) FROM change_record WHERE entity = ?', [entity]);
  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  String supplier() => buying.saveSupplier(owner, name: 'Quality Chemicals', phone: '0772 000 111', now: now);

  /// Every batch total must equal the sum of its movements: the ledger is the only source of stock.
  void ledgerHolds() {
    final bad = db.select('''
      SELECT b.id FROM batch b WHERE b.qty <> (SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE batch_id = b.id) OR b.qty < 0''');
    expect(bad, isEmpty, reason: 'a batch disagrees with its movements or went below zero');
  }

  group('medicines', () {
    test('a new medicine is saved with an audit line and a change record', () {
      final before = changes('product');
      final id = meds.save(owner, const ProductInput(name: '  Loratadine   10 mg ', form: 'Tablets', pack: 'strip of 10', unit: 'strip',
          retailPrice: 1500, wholesalePrice: 1200, reorderLevel: 5, shelf: 'B2', rxOnly: false), now: now);
      final p = meds.byId(id)!;
      expect(p.name, 'Loratadine 10 mg');
      expect(p.retailPrice, 1500);
      expect(p.shelf, 'B2');
      expect(changes('product'), before + 1);
      expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'product_add' AND entity_id = ?", [id]), 1);
    });

    test('names, prices and barcodes are checked', () {
      ProductInput input({String name = 'Test 1 mg', int price = 100, int? wholesale, String? barcode}) => ProductInput(
          name: name, form: 'Tablets', pack: 'strip of 10', unit: 'strip', retailPrice: price, wholesalePrice: wholesale, barcode: barcode);
      expect(() => meds.save(owner, input(name: 'x'), now: now), throwsA(isA<StockRefused>()));
      expect(() => meds.save(owner, input(price: -1), now: now), throwsA(isA<StockRefused>()));
      expect(() => meds.save(owner, input(price: 100, wholesale: 200), now: now), throwsA(isA<StockRefused>()));
      expect(() => meds.save(owner, input(name: 'Paracetamol 500 mg'), now: now), throwsA(isA<StockRefused>()),
          reason: 'same name and form');
      expect(() => meds.save(owner, input(barcode: '6001234500011'), now: now), throwsA(isA<StockRefused>()),
          reason: 'barcode already on Paracetamol');
      expect(() => meds.save(cashier, input(), now: now), throwsA(isA<StockRefused>()), reason: 'cashier may not edit stock');
    });

    test('a price change is audited with old and new price', () {
      final id = productId('Ibuprofen 400 mg');
      final p = meds.byId(id)!;
      meds.save(owner, ProductInput.from(p).copyWithPrice(1800), now: at(1));
      expect(meds.byId(id)!.retailPrice, 1800);
      final a = db.select("SELECT summary FROM audit_log WHERE action = 'price_change' AND entity_id = ?", [id]);
      expect(a, hasLength(1));
      expect(a.first['summary'], contains('1,500'));
      expect(a.first['summary'], contains('1,800'));
    });

    test('the stock card runs a balance that ends on the stock figure', () {
      final para = find('Paracetamol 500 mg');
      Sales(db).complete(
          cart: const Cart().add(para, 7),
          tender: Tender(7000, [const PaymentPart(PayMethod.cash, 7000)]),
          session: cashier,
          settings: settings,
          now: at(5));
      final card = meds.card(para.id);
      expect(card, isNotEmpty);
      final newest = card.reduce((a, b) => a.at.isAfter(b.at) ? a : b);
      expect(newest.balance, stockOf('Paracetamol 500 mg'));
      expect(card.any((l) => l.kind == 'sale' && l.qty == -7), isTrue);
    });
  });

  group('deliveries', () {
    test('receiving puts stock up batch by batch, sets cost and owes the supplier the rest', () {
      final sid = supplier();
      final amox = productId('Amoxicillin 500 mg');
      final before = stockOf('Amoxicillin 500 mg');
      final (id, number) = buying.receive(
          owner,
          Delivery(supplierId: sid, invoiceNo: 'INV-77', invoiceDate: today, paid: 20000, paidWith: 'bank', lines: [
            ReceiveLine(productId: amox, packs: 5, packSize: 10, total: 100000, batchNo: 'AX1', expiry: '2028-06-30', newPrice: 3200),
          ]),
          now: at(1));
      expect(number, contains('GRN'));
      expect(stockOf('Amoxicillin 500 mg'), before + 50);
      final p = meds.byId(amox)!;
      expect(p.cost, 2000, reason: '100,000 over 50 strips');
      expect(p.retailPrice, 3200);
      expect(buying.owedTo(sid), 80000);
      expect(one('SELECT COUNT(*) FROM purchase_line WHERE purchase_id = ?', [id]), 1);
      expect(changes('purchase'), 1);
      expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'price_change' AND entity_id = ?", [amox]), 1);
      ledgerHolds();
    });

    test('the same batch number and expiry adds to the same batch', () {
      final sid = supplier();
      final orsId = productId('ORS sachet');
      ReceiveLine line(int packs) => ReceiveLine(productId: orsId, packs: packs, total: packs * 400, batchNo: 'OR-9', expiry: '2028-01-31');
      buying.receive(owner, Delivery(supplierId: sid, invoiceDate: today, lines: [line(10)]), now: at(1));
      buying.receive(owner, Delivery(supplierId: sid, invoiceDate: today, lines: [line(15)]), now: at(2));
      final b = db.select("SELECT qty FROM batch WHERE product_id = ? AND batch_no = 'OR-9'", [orsId]);
      expect(b, hasLength(1));
      expect(b.first['qty'], 25);
      ledgerHolds();
    });

    test('a delivery is refused when it is not whole', () {
      final sid = supplier();
      final pid = productId('ORS sachet');
      Delivery d({String date = '2026-12-13', String? expiry = '2028-01-31', int packs = 1, int paid = 0, String paidWith = ''}) => Delivery(
          supplierId: sid, invoiceDate: date, paid: paid, paidWith: paidWith,
          lines: [ReceiveLine(productId: pid, packs: packs, total: 1000, expiry: expiry)]);
      expect(() => buying.receive(owner, d(expiry: null), now: now), throwsA(isA<StockRefused>()), reason: 'no expiry');
      expect(() => buying.receive(owner, d(expiry: '2026-12-01'), now: now), throwsA(isA<StockRefused>()), reason: 'expired');
      expect(() => buying.receive(owner, d(date: '2026-12-20'), now: now), throwsA(isA<StockRefused>()), reason: 'future invoice');
      expect(() => buying.receive(owner, d(packs: 0), now: now), throwsA(isA<StockRefused>()), reason: 'no quantity');
      expect(() => buying.receive(owner, d(paid: 2000, paidWith: 'bank'), now: now), throwsA(isA<StockRefused>()), reason: 'paid > total');
      expect(() => buying.receive(owner, d(paid: 500), now: now), throwsA(isA<StockRefused>()), reason: 'paid with nothing');
      expect(() => buying.receive(cashier, d(), now: now), throwsA(isA<StockRefused>()), reason: 'cashier may not receive');
      expect(() => buying.receive(owner, d(paid: 500, paidWith: 'cash'), now: now), throwsA(isA<StockRefused>()), reason: 'no open shift');
      expect(one('SELECT COUNT(*) FROM purchase'), 0, reason: 'nothing half-saved');
      ledgerHolds();
    });

    test('cash paid on delivery leaves the drawer and the cash-up expects it gone', () {
      final shifts = Shifts(db);
      final s = shifts.start(owner, float: 50000, now: now);
      final sid = supplier();
      final pid = productId('ORS sachet');
      buying.receive(owner,
          Delivery(supplierId: sid, invoiceDate: today, paid: 30000, paidWith: 'cash',
              lines: [ReceiveLine(productId: pid, packs: 100, total: 40000, expiry: '2028-01-31')]),
          now: at(1));
      expect(expectedCashIn(db, s.id), 20000);
      expect(buying.owedTo(sid), 10000);
      expect(() => buying.pay(owner, supplierId: sid, amount: 10000, method: 'cash', now: at(2)), returnsNormally);
      expect(expectedCashIn(db, s.id), 10000);
      expect(buying.owedTo(sid), 0);
      expect(() => buying.receive(owner,
          Delivery(supplierId: sid, invoiceDate: today, paid: 15000, paidWith: 'cash',
              lines: [ReceiveLine(productId: pid, packs: 100, total: 40000, expiry: '2028-01-31')]),
          now: at(3)), throwsA(isA<StockRefused>()), reason: 'only 10,000 in the drawer');
      expect(one('SELECT COUNT(*) FROM purchase'), 1);
    });

    test('a supplier cannot be paid more than is owed', () {
      final sid = supplier();
      final pid = productId('ORS sachet');
      buying.receive(owner, Delivery(supplierId: sid, invoiceDate: today, lines: [ReceiveLine(productId: pid, packs: 10, total: 4000, expiry: '2028-01-31')]),
          now: at(1));
      expect(() => buying.pay(owner, supplierId: sid, amount: 4001, method: 'bank', now: at(2)), throwsA(isA<StockRefused>()));
      expect(() => buying.pay(cashier, supplierId: sid, amount: 100, method: 'bank', now: at(2)), throwsA(isA<StockRefused>()));
      buying.pay(owner, supplierId: sid, amount: 4000, method: 'bank', now: at(2));
      expect(buying.owedTo(sid), 0);
      // The database itself refuses an over-payment, whatever the code above does.
      expect(
          () => db.execute(
              'INSERT INTO supplier_payment (id, number, supplier_id, amount, method, reference, at, day, user_id, note) '
              "VALUES ('x', 'W1-SP-999', ?, 1, 'bank', '', ?, ?, ?, '')",
              [sid, at(3).millisecondsSinceEpoch, today, owner.userId]),
          throwsA(anything));
    });

    test('warnings point out a doubled cost, a short expiry and a repeated invoice', () {
      final sid = supplier();
      final pid = productId('Cetirizine 10 mg'); // sample cost 1,600
      db.execute('UPDATE product SET cost = 1600 WHERE id = ?', [pid]);
      final d = Delivery(supplierId: sid, invoiceNo: 'A1', invoiceDate: today,
          lines: [ReceiveLine(productId: pid, packs: 10, total: 40000, expiry: '2027-02-01')]);
      final w = buying.warnings(d, now: now);
      expect(w.any((x) => x.contains('twice')), isTrue);
      expect(w.any((x) => x.contains('6 months')), isTrue);
      expect(w.any((x) => x.contains('below its cost')), isTrue);
      buying.receive(owner, d, now: at(1));
      expect(buying.warnings(d, now: at(2)).any((x) => x.contains('already received')), isTrue);
    });

    test('a received delivery cannot be changed or deleted', () {
      final sid = supplier();
      final pid = productId('ORS sachet');
      final (id, _) = buying.receive(owner,
          Delivery(supplierId: sid, invoiceDate: today, lines: [ReceiveLine(productId: pid, packs: 10, total: 4000, expiry: '2028-01-31')]),
          now: at(1));
      expect(() => db.execute('UPDATE purchase SET total = 1 WHERE id = ?', [id]), throwsA(anything));
      expect(() => db.execute('DELETE FROM purchase WHERE id = ?', [id]), throwsA(anything));
      expect(() => db.execute('UPDATE purchase_line SET qty = 1 WHERE purchase_id = ?', [id]), throwsA(anything));
      expect(() => db.execute("DELETE FROM stock_movement WHERE kind = 'receive'"), throwsA(anything));
    });
  });

  group('adjustments and expiry', () {
    test('an adjustment takes stock off with a reason and never below zero', () {
      final b = meds.batches(productId('Cetirizine 10 mg')).first; // 48 strips
      expect(() => control.adjust(owner, reason: 'Damaged', lines: [AdjustLine(b.id, -(b.qty + 1))], now: at(1)), throwsA(isA<StockRefused>()));
      expect(() => control.adjust(owner, reason: 'Correction', lines: [AdjustLine(b.id, -1)], now: at(1)), throwsA(isA<StockRefused>()),
          reason: 'a correction needs a note');
      expect(() => control.adjust(owner, reason: 'Because', lines: [AdjustLine(b.id, -1)], now: at(1)), throwsA(isA<StockRefused>()));
      expect(() => control.adjust(cashier, reason: 'Damaged', lines: [AdjustLine(b.id, -1)], now: at(1)), throwsA(isA<StockRefused>()));
      final number = control.adjust(owner, reason: 'Damaged', lines: [AdjustLine(b.id, -3)], note: 'Box wet', now: at(1));
      expect(number, contains('ADJ'));
      expect(stockOf('Cetirizine 10 mg'), 45);
      expect(changes('stock_adjust'), 1);
      ledgerHolds();
    });

    test('expired batches are written off in one adjustment', () {
      // Prednisolone has a batch that expired yesterday in the sample data.
      final rows = control.expiring(dayOf(now.subtract(const Duration(days: 1))));
      expect(rows, isNotEmpty);
      final pred = productId('Prednisolone 5 mg');
      final expired = rows.where((r) => r.productId == pred).single;
      final number = control.writeOffExpired(owner, now: at(1));
      expect(number, isNotNull);
      expect(one('SELECT qty FROM batch WHERE id = ?', [expired.batchId]), 0);
      expect(one("SELECT COUNT(*) FROM stock_movement WHERE kind = 'expire' AND batch_id = ?", [expired.batchId]), 1);
      expect(control.writeOffExpired(owner, now: at(2)), isNull, reason: 'nothing left to write off');
      ledgerHolds();
    });
  });

  group('stock counts', () {
    test('a count posts counted minus the figure at counting, even if sales happen meanwhile', () {
      final para = find('Paracetamol 500 mg');
      final first = meds.batches(para.id).first; // FEFO batch, 60 strips
      final countId = control.startCount(owner, name: 'Shelf A', now: at(1));
      expect(() => control.startCount(owner, name: 'Another', now: at(1)), throwsA(isA<StockRefused>()), reason: 'one open at a time');
      control.enter(owner, countId, first.id, 58, now: at(2)); // 2 strips missing
      // A sale of 5 from the same batch after it was counted.
      Sales(db).complete(
          cart: const Cart().add(para, 5),
          tender: Tender(5000, [const PaymentPart(PayMethod.cash, 5000)]),
          session: cashier,
          settings: settings,
          now: at(3));
      expect(one('SELECT qty FROM batch WHERE id = ?', [first.id]), 55);
      final summary = control.post(owner, countId, now: at(4));
      expect(summary['changed'], 1);
      expect(summary['unitsDown'], 2);
      expect(one('SELECT qty FROM batch WHERE id = ?', [first.id]), 53, reason: '58 counted, 5 sold since');
      expect(() => control.post(owner, countId, now: at(5)), throwsA(isA<StockRefused>()), reason: 'posts once');
      expect(() => control.enter(owner, countId, first.id, 1, now: at(5)), throwsA(anything), reason: 'lines frozen after posting');
      expect(changes('stock_count'), 1);
      final s = jsonDecode(db.select('SELECT summary FROM stock_count WHERE id = ?', [countId]).first['summary']! as String) as Map<String, Object?>;
      expect(s['value'], -2 * first.cost);
      ledgerHolds();
    });

    test('uncounted batches of a counted medicine can be set to nought', () {
      final amox = productId('Amoxicillin 500 mg'); // two batches: 24 and 100
      final bs = meds.batches(amox);
      expect(bs, hasLength(2));
      final countId = control.startCount(owner, name: 'Amox', now: at(1));
      control.enter(owner, countId, bs.first.id, 24, now: at(2));
      control.post(owner, countId, zeroUncounted: true, now: at(3));
      expect(stockOf('Amoxicillin 500 mg'), 24);
      ledgerHolds();
    });

    test('a batch found on the shelf is made and counted in', () {
      final pid = productId('Zinc 20 mg');
      final before = stockOf('Zinc 20 mg');
      final countId = control.startCount(owner, name: 'Zinc', now: at(1));
      control.foundBatch(owner, countId, productId: pid, batchNo: 'ZN-X', expiry: '2028-03-31', counted: 12, now: at(2));
      control.post(owner, countId, now: at(3));
      expect(stockOf('Zinc 20 mg'), before + 12);
      ledgerHolds();
    });

    test('a cancelled count changes no stock', () {
      final b = meds.batches(productId('Zinc 20 mg')).first;
      final countId = control.startCount(owner, name: 'Zinc', now: at(1));
      control.enter(owner, countId, b.id, 0, now: at(2));
      control.cancelCount(owner, countId, now: at(3));
      expect(one('SELECT qty FROM batch WHERE id = ?', [b.id]), b.qty);
      expect(control.openCount(), isNull);
      expect(() => control.post(owner, countId, now: at(4)), throwsA(isA<StockRefused>()));
    });
  });

  test('reorder lists medicines at or under their level, and sold-out ones that sell', () {
    db.execute('UPDATE product SET reorder_level = 100 WHERE name = ?', ['Cetirizine 10 mg']); // 48 in stock
    final rows = control.reorder(today: today);
    final cet = rows.where((r) => r.name == 'Cetirizine 10 mg').single;
    expect(cet.stock, 48);
    expect(cet.qty, greaterThanOrEqualTo(52));
    expect(cet.stock + cet.qty, greaterThan(100), reason: 'the order lifts it clear of its level, or it is listed again at once');
    expect(rows.where((r) => r.name == 'Syringe 5 ml'), isEmpty, reason: '400 in stock, no level, no sales');
  });

  test('every stock path leaves the ledger and the batches agreeing', () {
    final sid = supplier();
    final pid = productId('Metformin 500 mg');
    buying.receive(owner, Delivery(supplierId: sid, invoiceDate: today, lines: [ReceiveLine(productId: pid, packs: 30, total: 36000, expiry: '2029-01-31')]),
        now: at(1));
    final b = meds.batches(pid).first;
    control.adjust(owner, reason: 'Damaged', lines: [AdjustLine(b.id, -4)], now: at(2));
    final c = control.startCount(owner, name: 'Metformin', now: at(3));
    control.enter(owner, c, b.id, b.qty - 4 + 1, now: at(4));
    control.post(owner, c, now: at(5));
    expect(stockOf('Metformin 500 mg'), movementsOf('Metformin 500 mg'));
    ledgerHolds();
  });
}

extension on ProductInput {
  ProductInput copyWithPrice(int price) => ProductInput(
        id: id, name: name, generic: generic, form: form, pack: pack, unit: unit, barcode: barcode, retailPrice: price,
        wholesalePrice: wholesalePrice, vatRateBp: vatRateBp, reorderLevel: reorderLevel, shelf: shelf, category: category,
        rxOnly: rxOnly, controlled: controlled, active: active);
}
