import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

// A sale made here can be returned or refunded at another till that shares the pharmacy's cloud. What came back
// there counts here, so the same items are never handed back twice.
void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Session owner;
  final now = DateTime(2026, 12, 13, 10, 30);
  final later = now.add(const Duration(hours: 2));
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner, settings: settings, now: now);
  void keep(String id, Map<String, Object?> rec) =>
      db.execute("INSERT INTO rxpos_record (t, id, rec, at, deleted) VALUES ('sales', ?, ?, 1, 0)", [id, jsonEncode(rec)]);
  SavedReturn give(String saleId, Map<String, int> qty) =>
      Returns(db).save(saleId: saleId, qty: qty, reason: 'Customer returned it', session: owner, settings: settings, now: later);

  test('a credit note from another till counts against its line, and only what is left can come back here', () {
    final sale = sell(const Cart().add(find('Cetirizine 10 mg'), 3).add(find('Paracetamol 500 mg'), 7));
    final before = SaleForReturn.load(db, sale.id)!.lines;
    keep('cn-there', {
      'returnOf': sale.id,
      'items': [
        {'line': 1, 'id': before[1].productId, 'qty': -4},
      ],
    });
    final lines = SaleForReturn.load(db, sale.id)!.lines;
    expect(lines[0].left, 3);
    expect(lines[1].left, 3);
    expect(lines[1].returnedAmount, before[1].valueOf(4).$1);
    expect(() => give(sale.id, {lines[1].saleLineId: 4}), throwsA(isA<ReturnRefused>()));
    final rest = give(sale.id, {lines[0].saleLineId: 3, lines[1].saleLineId: 3});
    // The rest of the paracetamol line comes to exactly what it was sold for, less what the other till gave back.
    expect(rest.figures.amount, before[0].total + before[1].total - before[1].valueOf(4).$1);
    expect(SaleForReturn.load(db, sale.id)!.anythingLeft, isFalse);
    expect(Returns.whyNoVoid(SaleForReturn.load(db, sale.id)!, today), isNotNull);
  });

  test('this till\'s own credit notes, echoed back by the cloud, are not counted twice', () {
    final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 5));
    final line = SaleForReturn.load(db, sale.id)!.lines.single;
    final cn = give(sale.id, {line.saleLineId: 2});
    keep(cn.id, {
      'returnOf': sale.id,
      'items': [
        {'id': line.productId, 'qty': -2},
      ],
    });
    expect(SaleForReturn.load(db, sale.id)!.lines.single.left, 3);
  });

  test('a credit note without a line number is matched by product', () {
    final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 5));
    final line = SaleForReturn.load(db, sale.id)!.lines.single;
    keep('cn-old', {
      'returnOf': sale.id,
      'items': [
        {'id': line.productId, 'qty': -2},
      ],
    });
    expect(SaleForReturn.load(db, sale.id)!.lines.single.left, 3);
  });

  test('a sale refunded whole at another till cannot be returned or voided here', () {
    final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 5));
    keep(sale.id, {'id': sale.id, 'status': 'refunded'});
    final s = SaleForReturn.load(db, sale.id)!;
    expect(s.refundedElsewhere, isTrue);
    expect(s.anythingLeft, isFalse);
    expect(Returns.whyNoVoid(s, today), 'This sale was refunded at another till');
    expect(() => give(sale.id, {s.lines.single.saleLineId: 1}), throwsA(isA<ReturnRefused>()));
  });

  test('a sale voided here and so marked refunded in the cloud still reads as voided, not refunded elsewhere', () {
    final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 5));
    Returns(db).voidSale(saleId: sale.id, reason: 'Rang up by mistake', session: owner, settings: settings, now: later);
    keep(sale.id, {'id': sale.id, 'status': 'refunded'});
    final s = SaleForReturn.load(db, sale.id)!;
    expect(s.voided, isTrue);
    expect(s.refundedElsewhere, isFalse);
  });
}
