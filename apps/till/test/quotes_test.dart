import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/quotes.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Sales sales;
  late Quotes quotes;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    sales = Sales(db);
    quotes = Quotes(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name, [String? day]) => catalog.search(name, day ?? today).firstWhere((p) => p.name == name);
  int count(String table) => db.select('SELECT COUNT(*) AS n FROM $table').first['n'] as int;
  Tender cash(Cart c) => Tender(c.figures.total, [PaymentPart(PayMethod.cash, c.figures.total)]);
  void raisePrice(String name, int to) => db.execute('UPDATE product SET retail_price = ? WHERE name = ?', [to, name]);

  test('a quotation is numbered per till and moves no stock and no money', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 4).add(find('Cetirizine 10 mg'), 2);
    final stockBefore = find('Paracetamol 500 mg').stock;
    final movesBefore = count('stock_movement');
    final (id, number) = quotes.save(cart, cashier, now: now);
    expect(number, 'W1-Q000001');
    expect(quotes.save(cart, cashier, now: now).$2, 'W1-Q000002');

    expect(find('Paracetamol 500 mg').stock, stockBefore);
    expect(count('stock_movement'), movesBefore);
    expect(count('sale'), 0);
    expect(count('payment'), 0);

    final row = db.select('SELECT * FROM quote WHERE id = ?', [id]).first;
    expect(row['total'], cart.figures.total);
    expect(row['valid_until'], dayOf(now.add(const Duration(days: 7))));
    final lines = db.select('SELECT SUM(total) AS t, COUNT(*) AS n FROM quote_line WHERE quote_id = ?', [id]).first;
    expect(lines['t'], cart.figures.total);
    expect(lines['n'], 2);
    expect(db.select("SELECT COUNT(*) AS n FROM change_record WHERE entity = 'quote' AND entity_id = ?", [id]).first['n'], 1);
    expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE entity = 'quote' AND entity_id = ?", [id]).first['n'], 1);
  });

  test('how long a quotation holds comes from the settings', () {
    db.setSetting('quote.valid_days', 14);
    final (id, _) = quotes.save(const Cart().add(find('Paracetamol 500 mg'), 1), cashier, now: now);
    expect(db.select('SELECT valid_until FROM quote WHERE id = ?', [id]).first['valid_until'], '2026-12-27');
  });

  test('while valid it sells at the quoted prices, once, and is marked sold', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 4).withSaleDiscount(500);
    final (id, number) = quotes.save(cart, cashier, now: now);
    raisePrice('Paracetamol 500 mg', 99999);

    final back = quotes.toCart(id, today: today, current: (p) => catalog.byId(p, today));
    expect(back.quoteId, id);
    expect(back.figures.total, cart.figures.total);
    final sale = sales.complete(cart: back, tender: cash(back), session: cashier, settings: settings, now: now);

    final q = quotes.list().single;
    expect(q.number, number);
    expect(q.status, 'sold');
    expect(q.saleNumber, sale.number);
    expect(() => quotes.toCart(id, today: today, current: (p) => catalog.byId(p, today)), throwsA(isA<QuoteRefused>()));
    // The same cart cannot sell the quotation a second time.
    expect(() => sales.complete(cart: back, tender: cash(back), session: cashier, settings: settings, now: now),
        throwsA(isA<SaleRefused>()));
    expect(count('sale'), 1);
  });

  test('once expired it comes back at today\'s prices without the old discount', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 4).withSaleDiscount(500);
    final (id, _) = quotes.save(cart, cashier, now: now);
    raisePrice('Paracetamol 500 mg', 1200);
    final later = dayOf(now.add(const Duration(days: 8)));
    expect(quotes.list().single.expiredOn(later), isTrue);
    expect(quotes.list().single.expiredOn(today), isFalse);

    final back = quotes.toCart(id, today: later, current: (p) => catalog.byId(p, later));
    expect(back.quoteId, id);
    expect(back.lines.single.qty, 4);
    expect(back.figures.discount, 0);
    expect(back.figures.total, 4800);
  });

  test('cancelling keeps the quotation, once, and it can no longer be sold', () {
    final (id, _) = quotes.save(const Cart().add(find('Paracetamol 500 mg'), 1), cashier, now: now);
    quotes.cancel(id, owner, now: now);
    expect(quotes.list().single.status, 'cancelled');
    expect(() => quotes.cancel(id, owner, now: now), throwsA(isA<QuoteRefused>()));
    expect(() => quotes.toCart(id, today: today, current: (p) => catalog.byId(p, today)), throwsA(isA<QuoteRefused>()));
    expect(count('quote'), 1);
  });

  test('quotations and their lines cannot be edited, deleted or reopened', () {
    final (id, _) = quotes.save(const Cart().add(find('Paracetamol 500 mg'), 2), cashier, now: now);
    expect(() => db.execute('UPDATE quote_line SET qty = 9 WHERE quote_id = ?', [id]), throwsA(anything));
    expect(() => db.execute('DELETE FROM quote_line WHERE quote_id = ?', [id]), throwsA(anything));
    expect(() => db.execute('DELETE FROM quote WHERE id = ?', [id]), throwsA(anything));
    expect(() => db.execute('UPDATE quote SET total = 1 WHERE id = ?', [id]), throwsA(anything));
    expect(() => db.execute("UPDATE quote SET valid_until = '2030-01-01' WHERE id = ?", [id]), throwsA(anything));
    expect(() => db.execute("UPDATE quote SET status = 'sold' WHERE id = ?", [id]), throwsA(anything)); // sold needs a sale
    quotes.cancel(id, owner, now: now);
    expect(() => db.execute("UPDATE quote SET status = 'open' WHERE id = ?", [id]), throwsA(anything));
  });

  test('an empty till or a role without quotations is refused', () {
    expect(() => quotes.save(const Cart(), cashier, now: now), throwsA(isA<QuoteRefused>()));
    People(db).setPermissions('cashier', {'sell'}, byUserId: owner.userId);
    final limited = Session.forUser(db, cashier.userId);
    expect(() => quotes.save(const Cart().add(find('Paracetamol 500 mg'), 1), limited, now: now), throwsA(isA<QuoteRefused>()));
    expect(count('quote'), 0);
  });
}
