// Stock rules that keep RxPos Pro in step with RxPOS when tills share one pharmacy (gaps found 15 Dec 2026):
// a sale the shelf cannot cover is refused unless the owner switches selling below zero on, and a stock count books its
// difference from the ledger as it stands when it is posted (RxPOS src/stockcount.ts countDiff), so a sale made at
// another till before the count but synced after it is not taken off twice.
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  final now = DateTime(2026, 12, 15, 9);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;
  late StockControl control;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    control = StockControl(db);
  });
  tearDown(() => db.close());

  ({String batch, String product, int qty}) aBatch(String name) {
    final r = db.select(
      'SELECT b.id, b.product_id, b.qty FROM batch b JOIN product p ON p.id = b.product_id '
      'WHERE p.name = ? AND b.qty > 0 AND b.expiry >= ? ORDER BY b.expiry LIMIT 1',
      [name, today],
    ).first;
    return (batch: r['id']! as String, product: r['product_id']! as String, qty: r['qty']! as int);
  }

  int qtyOf(String batchId) => db.select('SELECT qty FROM batch WHERE id = ?', [batchId]).first['qty']! as int;

  /// A sale made at another till at [at], as the RxPOS link writes it when it comes down.
  void otherTillSale(String batchId, String productId, int qty, DateTime at) => db.execute(
    'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
    "VALUES (?, ?, ?, ?, ?, ?, 'sale', 'rxpos', 'R-1', ?, 'Sale R-1 at another till')",
    [newId(), at.millisecondsSinceEpoch, dayOf(at), batchId, productId, -qty, owner.userId],
  );

  test('selling below zero is off unless the owner switches it on; the old setting saved as on is not read', () {
    db.setSetting('stock.allow_negative', true);
    expect(Settings.read(db).allowNegativeStock, isFalse);
    final cat = Catalog(db);
    final p = cat.search('Paracetamol 500 mg', today).first;
    final cart = const Cart().add(p, p.stock + 1);
    Tender pay(Cart c) => Tender(c.clientDue, [PaymentPart(PayMethod.cash, c.clientDue)]);
    expect(
      () => Sales(db).complete(cart: cart, tender: pay(cart), session: owner, settings: Settings.read(db), now: now),
      throwsA(isA<SaleRefused>()),
    );
    expect(db.select('SELECT COUNT(*) AS n FROM sale').first['n'], 0);
    db.setSetting('stock.sell_below_zero', true);
    final saved = Sales(db).complete(cart: cart, tender: pay(cart), session: owner, settings: Settings.read(db), now: now);
    expect(saved.short, ['Paracetamol 500 mg']);
  });

  test('a sale made at another till before the count but synced after it is taken off once', () {
    final b = aBatch('Paracetamol 500 mg');
    final count = control.startCount(owner, name: 'Shelf A1', now: now);
    // 10 o'clock: the shelf is counted. Another till sold 5 at 9:30, which reaches this till only at 11.
    final counted = b.qty - 5;
    control.enter(owner, count, b.batch, counted, now: now.add(const Duration(hours: 1)));
    otherTillSale(b.batch, b.product, 5, now.add(const Duration(minutes: 30)));
    expect(qtyOf(b.batch), b.qty - 5);
    final line = control.lines(count).single;
    expect(line.systemQty, b.qty, reason: 'the figure shown when it was counted');
    expect(line.expected, b.qty - 5, reason: 'what the shelf should have held, with the late sale');
    expect(line.diff, 0);
    control.post(owner, count, now: now.add(const Duration(hours: 2)));
    expect(qtyOf(b.batch), counted, reason: 'the stock is what was counted, the sale not taken off a second time');
    expect(db.select("SELECT COUNT(*) AS n FROM stock_movement WHERE doc_id = ? AND kind = 'count'", [count]).first['n'], 0);
  });

  test('a sale after the count stays sold; a second count of the same batch does not book its difference again', () {
    final b = aBatch('Paracetamol 500 mg');
    final first = control.startCount(owner, name: 'Front', now: now);
    control.enter(owner, first, b.batch, b.qty - 3, now: now.add(const Duration(minutes: 10))); // 3 missing
    // 9:20, after the count: 2 sold at another till.
    otherTillSale(b.batch, b.product, 2, now.add(const Duration(minutes: 20)));
    final line = control.lines(first).single;
    expect(line.movedAfter, -2);
    expect(line.diff, -3);
    control.post(owner, first, now: now.add(const Duration(minutes: 30)));
    expect(qtyOf(b.batch), b.qty - 5, reason: '3 missing and 2 sold since');
    // A second person counted the same batch at 9:15, before the first count was posted, and posts after it.
    final second = control.startCount(owner, name: 'Back', now: now);
    control.enter(owner, second, b.batch, b.qty - 3, now: now.add(const Duration(minutes: 15)));
    expect(control.lines(second).single.diff, 0, reason: 'the shortage is already booked by the first count');
    control.post(owner, second, now: now.add(const Duration(minutes: 40)));
    expect(qtyOf(b.batch), b.qty - 5);
  });

  test('with nothing moving after it, a count books counted minus the figure shown, as before', () {
    final b = aBatch('Ibuprofen 400 mg');
    final count = control.startCount(owner, name: 'Shelf', now: now);
    control.enter(owner, count, b.batch, b.qty + 4, now: now);
    expect(control.lines(count).single.diff, 4);
    final summary = control.post(owner, count, now: now.add(const Duration(minutes: 5)));
    expect(summary['unitsUp'], 4);
    expect(qtyOf(b.batch), b.qty + 4);
  });
}
