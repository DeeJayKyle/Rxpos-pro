import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/audit.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Sales sales;
  late Returns returns;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 10, 30);
  final later = now.add(const Duration(hours: 2));
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    sales = Sales(db);
    returns = Returns(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  int stockOf(String name) => find(name).stock;
  Tender cash(Cart c) => Tender(c.figures.total, [PaymentPart(PayMethod.cash, c.figures.total)]);
  SavedSale sell(Cart cart, {Tender? tender, Session? by}) =>
      sales.complete(cart: cart, tender: tender ?? cash(cart), session: by ?? cashier, settings: settings, now: now);
  List<ReturnableLine> linesOf(String saleId) => SaleForReturn.load(db, saleId)!.lines;
  SavedReturn give(String saleId, Map<String, int> qty, {Session? by, String reason = 'Customer returned it', String? approver, String? pin}) =>
      returns.save(saleId: saleId, qty: qty, reason: reason, session: by ?? owner, settings: settings, approverId: approver, approverPin: pin, now: later);

  test('returning a sale in parts brings it to exactly zero, with the discount taken back in proportion', () {
    final cart = const Cart().add(find('Cetirizine 10 mg'), 3).add(find('Paracetamol 500 mg'), 7).withSaleDiscount(1001);
    final sale = sell(cart);
    final cetBefore = stockOf('Cetirizine 10 mg') + 3;
    final lines = linesOf(sale.id);
    final cet = lines[0];
    final para = lines[1];

    final first = give(sale.id, {cet.saleLineId: 1, para.saleLineId: 2});
    expect(first.number, 'W1-CN000001');
    final second = give(sale.id, {cet.saleLineId: 1});
    final third = give(sale.id, {cet.saleLineId: 1, para.saleLineId: 5});
    expect(third.number, 'W1-CN000003');
    expect(third.figures.rest, isTrue);

    final returned = db.select('SELECT SUM(amount) AS a FROM sale_return').first['a'];
    expect(returned, sale.total);
    final back = db.select('SELECT SUM(amount) AS a FROM refund_payment').first['a'];
    expect(back, sale.total);
    expect(first.figures.amount + second.figures.amount + third.figures.amount, sale.total);
    for (final l in linesOf(sale.id)) {
      expect(l.left, 0);
      expect(l.returnedAmount, l.total);
    }
    expect(stockOf('Cetirizine 10 mg'), cetBefore);
    expect(sales.recheckStock(), isEmpty);
    expect(SaleForReturn.load(db, sale.id)!.anythingLeft, isFalse);
  });

  test('stock goes back to the batches it came from, the last batch first', () {
    final amox = find('Amoxicillin 500 mg'); // 24 expiring soon, then 100
    final sale = sell(const Cart().add(amox, 30));
    final line = linesOf(sale.id).single;
    give(sale.id, {line.saleLineId: 10});
    final rows = db.select('''
      SELECT b.expiry, m.qty FROM stock_movement m JOIN batch b ON b.id = m.batch_id
      WHERE m.kind = 'sale_return' ORDER BY b.expiry''');
    expect([for (final r in rows) r['qty']], [4, 6]); // 6 back to the later batch it last took from, then 4
    give(sale.id, {line.saleLineId: 20});
    final perBatch = db.select('''
      SELECT SUM(m.qty) AS net FROM stock_movement m WHERE m.line_id = ? GROUP BY m.batch_id''', [line.saleLineId]);
    expect([for (final r in perBatch) r['net']], everyElement(0));
    expect(sales.recheckStock(), isEmpty);
  });

  test('never more back than was sold, whether through the app or straight into the database', () {
    final sale = sell(const Cart().add(find('ORS sachet'), 2));
    final line = linesOf(sale.id).single;
    expect(() => give(sale.id, {line.saleLineId: 3}), throwsA(isA<ReturnRefused>()));
    give(sale.id, {line.saleLineId: 2});
    expect(() => give(sale.id, {line.saleLineId: 1}), throwsA(isA<ReturnRefused>()));
    final rid = db.select('SELECT id FROM sale_return').first['id'];
    expect(() => db.execute("INSERT INTO return_line (id, return_id, sale_line_id, qty, amount, vat) VALUES ('x', ?, ?, 1, 0, 0)",
        [rid, line.saleLineId]), throwsA(anything));
    expect(() => give(sale.id, {}), throwsA(isA<ReturnRefused>()));
  });

  test('a split payment is paid back in proportion, and never more than each tender took', () {
    final cart = const Cart().add(find('Cetirizine 10 mg'), 3); // 6,000
    final sale = sell(cart, tender: Tender(6000, [const PaymentPart(PayMethod.mobileMoney, 2000, reference: 'MM0001'), const PaymentPart(PayMethod.cash, 4000)]));
    final line = linesOf(sale.id).single;
    final r1 = give(sale.id, {line.saleLineId: 1}); // 2,000 back
    expect(r1.figures.back, [(PayMethod.mobileMoney, 666), (PayMethod.cash, 1334)]);
    give(sale.id, {line.saleLineId: 2});
    final byMethod = {
      for (final r in db.select('SELECT method, SUM(amount) AS a FROM refund_payment GROUP BY method')) r['method']: r['a'],
    };
    expect(byMethod, {'mobile_money': 2000, 'cash': 4000});
  });

  test('on a credit sale the return comes off what the customer owes first', () {
    final customer = db.select('SELECT id, name FROM customer LIMIT 1').first;
    final cart = const Cart().add(find('Ibuprofen 400 mg'), 4).copyWith(customer: Customer(customer['id'] as String, customer['name'] as String)); // 6,000
    final sale = sell(cart, tender: Tender(6000, [const PaymentPart(PayMethod.credit, 4000), const PaymentPart(PayMethod.cash, 2000)]));
    final line = linesOf(sale.id).single;
    final r1 = give(sale.id, {line.saleLineId: 2}); // 3,000: all off the credit
    expect(r1.figures.creditCancelled, 3000);
    expect(r1.figures.moneyBack, 0);
    final r2 = give(sale.id, {line.saleLineId: 2}); // 3,000: 1,000 credit left, then 2,000 cash
    expect(r2.figures.creditCancelled, 1000);
    expect(r2.figures.back, [(PayMethod.cash, 2000)]);
  });

  test('large refunds need a manager PIN, and wrong tries count even though nothing is saved', () {
    People(db).setPermissions('cashier', {...permissionsOf(db, 'cashier'), 'refund'}, byUserId: owner.userId, now: now);
    final staff = Session.forUser(db, cashier.userId);
    final sale = sell(const Cart().add(find('Amoxiclav 625 mg'), 7)); // 126,000
    final line = linesOf(sale.id).single;
    expect(() => give(sale.id, {line.saleLineId: 7}, by: staff), throwsA(isA<ReturnRefused>()));
    expect(() => give(sale.id, {line.saleLineId: 7}, by: staff, approver: owner.userId, pin: '1111'), throwsA(isA<ReturnRefused>()));
    expect(db.select('SELECT pin_failures FROM app_user WHERE id = ?', [owner.userId]).first['pin_failures'], 1);
    expect(db.select('SELECT COUNT(*) AS n FROM sale_return').first['n'], 0);
    final ok = give(sale.id, {line.saleLineId: 7}, by: staff, approver: owner.userId, pin: '2468');
    expect(db.select('SELECT approver_id FROM sale_return WHERE id = ?', [ok.id]).first['approver_id'], owner.userId);
    expect(auditEntries(db).first.summary, contains('approved by Owner'));
    // A small one needs no manager.
    final small = sell(const Cart().add(find('ORS sachet'), 1));
    give(small.id, {linesOf(small.id).single.saleLineId: 1}, by: staff);
  });

  test('someone whose role may not refund is refused; "Other" needs a note', () {
    final sale = sell(const Cart().add(find('ORS sachet'), 1));
    final line = linesOf(sale.id).single;
    expect(() => give(sale.id, {line.saleLineId: 1}, by: cashier), throwsA(isA<ReturnRefused>()));
    expect(() => give(sale.id, {line.saleLineId: 1}, reason: 'Other'), throwsA(isA<ReturnRefused>()));
    expect(() => give(sale.id, {line.saleLineId: 1}, reason: 'Because'), throwsA(isA<ReturnRefused>()));
  });

  test('a return is its own record: the sale is untouched, the return cannot be changed, and it is sent to the cloud', () {
    final sale = sell(const Cart().add(find('ORS sachet'), 2));
    final before = db.select('SELECT * FROM sale WHERE id = ?', [sale.id]).first.toString();
    final r = give(sale.id, {linesOf(sale.id).single.saleLineId: 1});
    expect(db.select('SELECT * FROM sale WHERE id = ?', [sale.id]).first.toString(), before);
    expect(() => db.execute('UPDATE sale_return SET amount = 0'), throwsA(anything));
    expect(() => db.execute('DELETE FROM refund_payment'), throwsA(anything));
    expect(db.select("SELECT COUNT(*) AS n FROM change_record WHERE entity = 'return' AND entity_id = ?", [r.id]).first['n'], 1);
    expect(auditEntries(db).first.action, 'return');
  });

  test('a closed day takes no return; a sale from a closed day can still be returned today', () {
    final sale = sell(const Cart().add(find('ORS sachet'), 2));
    final line = linesOf(sale.id).single;
    db.execute('INSERT INTO day_close (day, closed_at, user_id) VALUES (?, 0, ?)', [today, owner.userId]);
    expect(() => give(sale.id, {line.saleLineId: 1}), throwsA(anything));
    expect(db.select('SELECT COUNT(*) AS n FROM sale_return').first['n'], 0);
    returns.save(saleId: sale.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings,
        now: now.add(const Duration(days: 1)));
    expect(sales.recheckStock(), isEmpty);
  });

  test('splitting in proportion always adds up and never goes over a tender', () {
    final r = Random(7);
    for (var i = 0; i < 2000; i++) {
      final caps = [for (var j = 0; j < 1 + r.nextInt(4); j++) r.nextInt(50000)];
      final total = caps.fold(0, (a, c) => a + c);
      final amount = total == 0 ? 0 : r.nextInt(total + 1);
      final shares = splitInProportion(amount, caps);
      expect(shares.fold(0, (a, s) => a + s), amount);
      for (var j = 0; j < caps.length; j++) {
        expect(shares[j], inInclusiveRange(0, caps[j]));
      }
    }
  });

  test('a void takes the whole sale back today, needs a reason and a manager for staff, and then shows as voided', () {
    People(db).setPermissions('cashier', {...permissionsOf(db, 'cashier'), 'refund'}, byUserId: owner.userId, now: now);
    final staff = Session.forUser(db, cashier.userId);
    final cart = const Cart().add(find('Cetirizine 10 mg'), 2).add(find('Paracetamol 500 mg'), 3);
    final before = {'Cetirizine 10 mg': stockOf('Cetirizine 10 mg'), 'Paracetamol 500 mg': stockOf('Paracetamol 500 mg')};
    final sale = sell(cart, tender: Tender(cart.figures.total, [
      const PaymentPart(PayMethod.cash, 3000),
      PaymentPart(PayMethod.mobileMoney, cart.figures.total - 3000, reference: 'MM0002'),
    ]));
    SavedReturn v({Session? by, String reason = 'Rang up the wrong customer', String? approver, String? pin, DateTime? at}) =>
        returns.voidSale(saleId: sale.id, reason: reason, session: by ?? staff, settings: settings, approverId: approver,
            approverPin: pin, now: at ?? later);

    expect(() => v(reason: 'x'), throwsA(isA<ReturnRefused>()));
    expect(() => v(), throwsA(isA<ReturnRefused>())); // staff need a manager
    expect(() => v(approver: owner.userId, pin: '0000'), throwsA(isA<ReturnRefused>()));
    expect(() => v(by: owner, at: now.add(const Duration(days: 1))), throwsA(isA<ReturnRefused>())); // only on its own day
    expect(db.select('SELECT COUNT(*) AS n FROM sale_return').first['n'], 0);

    final done = v(approver: owner.userId, pin: '2468');
    expect(done.figures.amount, cart.figures.total);
    expect({for (final (m, a) in done.figures.back) m: a}, {PayMethod.cash: 3000, PayMethod.mobileMoney: cart.figures.total - 3000});
    expect(stockOf('Cetirizine 10 mg'), before['Cetirizine 10 mg']);
    expect(stockOf('Paracetamol 500 mg'), before['Paracetamol 500 mg']);
    final after = SaleForReturn.load(db, sale.id)!;
    expect(after.voided, isTrue);
    expect(after.anythingLeft, isFalse);
    final row = db.select('SELECT reason, return_id, approver_id FROM sale_void WHERE sale_id = ?', [sale.id]).single;
    expect(row['reason'], 'Rang up the wrong customer');
    expect(row['return_id'], done.id);
    expect(row['approver_id'], owner.userId);
    expect(db.select('SELECT reason, approver_id FROM sale_return WHERE id = ?', [done.id]).single['reason'], voidReason);
    expect(db.select("SELECT COUNT(*) AS n FROM change_record WHERE entity = 'sale_void'").first['n'], 1);
    expect(auditEntries(db).first.summary, contains('voided'));
    expect(sales.recheckStock(), isEmpty);

    // Once voided, never again, never returned, never changed.
    expect(() => v(by: owner), throwsA(isA<ReturnRefused>()));
    expect(() => give(sale.id, {after.lines.first.saleLineId: 1}), throwsA(isA<ReturnRefused>()));
    expect(() => db.execute('DELETE FROM sale_void'), throwsA(anything));
    expect(() => db.execute("UPDATE sale_void SET reason = 'x'"), throwsA(anything));
    // The void reason is not one a till worker can pick for an ordinary return.
    expect(returnReasons, isNot(contains(voidReason)));
  });

  test('a sale that has partly come back cannot be voided, and a manager voids without a second PIN', () {
    final a = sell(const Cart().add(find('ORS sachet'), 4));
    give(a.id, {linesOf(a.id).single.saleLineId: 1});
    expect(() => returns.voidSale(saleId: a.id, reason: 'Wrong customer', session: owner, settings: settings, now: later),
        throwsA(isA<ReturnRefused>()));
    final b = sell(const Cart().add(find('Amoxiclav 625 mg'), 7)); // well over the refund limit
    final done = returns.voidSale(saleId: b.id, reason: 'Customer changed their mind at the counter', session: owner, settings: settings,
        now: later);
    expect(done.figures.moneyBack, 126000);
    expect(SaleForReturn.load(db, b.id)!.voided, isTrue);
  });
}
