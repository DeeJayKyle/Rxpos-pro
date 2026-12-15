import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Sales sales;
  late Session session;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    sales = Sales(db);
    session = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  int stockOf(String name) => find(name).stock;
  Tender cash(Cart c, int handed) => Tender(c.figures.total, [PaymentPart(PayMethod.cash, handed)]);

  test('a sale saves everything together and takes the stock', () {
    final para = find('Paracetamol 500 mg');
    final before = para.stock;
    final cart = const Cart().add(para, 2).add(find('ORS sachet'), 3);
    final saved = sales.complete(cart: cart, tender: cash(cart, 5000), session: session, settings: const Settings(), now: now);

    expect(saved.number, 'W1-000001');
    expect(saved.total, 3500);
    expect(saved.change, 1500);
    expect(stockOf('Paracetamol 500 mg'), before - 2);
    expect(db.select('SELECT COUNT(*) AS n FROM sale_line').first['n'], 2);
    final pay = db.select('SELECT method, amount, tendered FROM payment').single;
    expect(pay['amount'], 3500);
    expect(pay['tendered'], 5000);
    expect(db.select('SELECT COUNT(*) AS n FROM change_record').first['n'], 1);
    expect(sales.recheckStock(), isEmpty);
  });

  test('numbers follow on without gaps, and the next one is shown before saving', () {
    final cart = const Cart().add(find('ORS sachet'), 1);
    expect(sales.peekNumber('W1'), 'W1-000001');
    sales.complete(cart: cart, tender: cash(cart, 500), session: session, settings: const Settings(), now: now);
    sales.complete(cart: cart, tender: cash(cart, 500), session: session, settings: const Settings(), now: now);
    expect(sales.peekNumber('W1'), 'W1-000003');
  });

  test('first to expire goes first', () {
    // Amoxicillin 500 mg: 24 expiring in 3 months, 100 in 15 months
    final amox = find('Amoxicillin 500 mg');
    final cart = const Cart().add(amox, 30);
    sales.complete(cart: cart, tender: cash(cart, 90000), session: session, settings: const Settings(), now: now);
    final rows = db.select('''
      SELECT b.expiry, m.qty FROM stock_movement m JOIN batch b ON b.id = m.batch_id
      WHERE m.kind = 'sale' ORDER BY b.expiry''');
    expect([for (final r in rows) r['qty']], [-24, -6]);
  });

  test('expired stock is never sold, and does not count as stock', () {
    // Prednisolone: 15 expired last month, 40 good
    expect(stockOf('Prednisolone 5 mg'), 40);
    final cart = const Cart().add(find('Prednisolone 5 mg'), 41);
    // Selling below zero is off by default, so the 41st is refused rather than taken from the expired batch.
    expect(() => sales.complete(cart: cart, tender: cash(cart, 41000), session: session, settings: const Settings(), now: now),
        throwsA(isA<SaleRefused>()));
    final saved = sales.complete(
        cart: cart, tender: cash(cart, 41000), session: session, settings: const Settings(allowNegativeStock: true), now: now);
    expect(saved.short, ['Prednisolone 5 mg']);
    final expired = db.select('SELECT qty FROM batch b JOIN product p ON p.id = b.product_id '
        "WHERE p.name = 'Prednisolone 5 mg' AND b.expiry < ?", [today]).single;
    expect(expired['qty'], 15);
  });

  test('when selling beyond the stock is switched off, nothing at all is saved', () {
    final cart = const Cart().add(find('ORS sachet'), 1).add(find('Cetirizine 10 mg'), 999);
    expect(
      () => sales.complete(
          cart: cart, tender: cash(cart, cart.figures.total), session: session,
          settings: const Settings(allowNegativeStock: false), now: now),
      throwsA(isA<SaleRefused>()),
    );
    expect(db.select('SELECT COUNT(*) AS n FROM sale').first['n'], 0);
    expect(db.select("SELECT COUNT(*) AS n FROM stock_movement WHERE kind = 'sale'").first['n'], 0);
    expect(sales.peekNumber('W1'), 'W1-000001');
    expect(stockOf('ORS sachet'), 150);
  });

  test('a sale is refused when it is not paid in full', () {
    final cart = const Cart().add(find('ORS sachet'), 2);
    expect(() => sales.complete(cart: cart, tender: cash(cart, 900), session: session, settings: const Settings(), now: now),
        throwsA(isA<SaleRefused>()));
  });

  test('credit needs a customer', () {
    final cart = const Cart().add(find('ORS sachet'), 2);
    final t = Tender(1000, [const PaymentPart(PayMethod.credit, 1000)]);
    expect(() => sales.complete(cart: cart, tender: t, session: session, settings: const Settings(), now: now),
        throwsA(isA<SaleRefused>()));
  });

  test('a split payment saves each part, and cash keeps what was handed over', () {
    final cart = const Cart().add(find('Amoxiclav 625 mg'), 1); // 18,000
    final t = Tender(18000, [const PaymentPart(PayMethod.mobileMoney, 10000, reference: 'MM123'), const PaymentPart(PayMethod.cash, 10000)]);
    final saved = sales.complete(cart: cart, tender: t, session: session, settings: const Settings(), now: now);
    expect(saved.change, 2000);
    final rows = db.select('SELECT method, amount, tendered FROM payment ORDER BY method');
    expect([for (final r in rows) [r['method'], r['amount'], r['tendered']]], [
      ['cash', 8000, 10000],
      ['mobile_money', 10000, 10000],
    ]);
  });

  test('saved sales and stock movements cannot be changed or deleted', () {
    final cart = const Cart().add(find('ORS sachet'), 1);
    sales.complete(cart: cart, tender: cash(cart, 500), session: session, settings: const Settings(), now: now);
    expect(() => db.execute('UPDATE sale SET total = 1'), throwsA(isA<SqliteException>()));
    expect(() => db.execute('DELETE FROM sale_line'), throwsA(isA<SqliteException>()));
    expect(() => db.execute('UPDATE stock_movement SET qty = 5'), throwsA(isA<SqliteException>()));
    expect(() => db.execute('DELETE FROM stock_movement'), throwsA(isA<SqliteException>()));
    expect(() => db.execute('UPDATE payment SET amount = 1'), throwsA(isA<SqliteException>()));
  });

  test('a closed day takes no more stock movements', () {
    final owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'];
    db.execute('INSERT INTO day_close (day, closed_at, user_id) VALUES (?, ?, ?)', [today, 0, owner]);
    final cart = const Cart().add(find('ORS sachet'), 1);
    expect(() => sales.complete(cart: cart, tender: cash(cart, 500), session: session, settings: const Settings(), now: now),
        throwsA(isA<SqliteException>()));
    expect(db.select('SELECT COUNT(*) AS n FROM sale').first['n'], 0);
  });

  test('a reversal must undo exactly one movement, once', () {
    final m = db.select('SELECT id, batch_id, product_id, qty, user_id FROM stock_movement LIMIT 1').first;
    void reverse(int qty) => db.execute(
          'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, reverses_id, user_id) '
          "VALUES (?, 0, ?, ?, ?, ?, 'reverse', 'test', 'x', ?, ?)",
          [newId(), today, m['batch_id'], m['product_id'], qty, m['id'], m['user_id']],
        );
    expect(() => reverse(m['qty'] as int), throwsA(isA<SqliteException>())); // same sign: refused
    reverse(-(m['qty'] as int));
    expect(() => reverse(-(m['qty'] as int)), throwsA(isA<SqliteException>())); // twice: refused
    expect(sales.recheckStock(), isEmpty);
  });

  test('a held sale touches no stock and comes back whole', () {
    final cart = const Cart().add(find('Cetirizine 10 mg'), 2).setPctOff(0, 10);
    sales.hold(cart, session, 'Walk-in');
    expect(stockOf('Cetirizine 10 mg'), 48);
    final held = sales.held().single;
    final back = sales.resume(held.id);
    expect(back.lines.single.qty, 2);
    expect(back.lines.single.pctOff, 10);
    expect(back.figures.total, cart.figures.total);
    expect(sales.heldCount, 0);
  });

  test('wholesale prices', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 10).withPriceList(PriceList.wholesale);
    expect(cart.figures.total, 8000);
  });

  test('settings fall back to their defaults', () {
    expect(Settings.read(db).allowNegativeStock, isFalse); // RxPOS refuses a sale the shelf cannot cover
    db.setSetting('stock.allow_negative', true); // the old key, saved as on by every settings save, is not read
    expect(Settings.read(db).allowNegativeStock, isFalse);
    db.setSetting('stock.sell_below_zero', true);
    expect(Settings.read(db).allowNegativeStock, isTrue);
    db.setSetting('stock.sell_below_zero', false);
    db.setSetting('till.quick_cash', [1000, 2000]);
    final s = Settings.read(db);
    expect(s.allowNegativeStock, isFalse);
    expect(s.quickCash, [1000, 2000]);
  });

  test('search: prefixes, generic names, barcodes, in stock first', () {
    final amox = catalog.search('amox', today).map((p) => p.name).toList();
    expect(amox.last, 'Amoxil 500 mg'); // out of stock goes last
    expect(amox, containsAll(['Amoxicillin 500 mg', 'Amoxicillin 250 mg/5 ml', 'Amoxiclav 625 mg']));
    expect(catalog.search('lumefantrine', today).single.name, 'Artemether/Lumefantrine 20/120 mg');
    expect(catalog.search('6001234500028', today).single.name, 'ORS sachet');
    expect(catalog.search('para 500', today).first.name, 'Paracetamol 500 mg');
    expect(catalog.search('"*', today), isEmpty);
  });
}
