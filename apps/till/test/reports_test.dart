import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

// The reports read only what the documents wrote, so every way of slicing the same days must add up to the same
// totals, and the stock value must follow the movements exactly.
void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Session owner;
  late Session cashier;
  final day1 = DateTime(2026, 12, 11, 9, 0);
  final day3 = DateTime(2026, 12, 13, 15, 0);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 12, 1, 8, 0));
    catalog = Catalog(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name, DateTime t) => catalog.search(name, dayOf(t)).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, DateTime t, {PayMethod method = PayMethod.cash}) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(method, cart.figures.total, reference: 'TX1001')]), session: cashier, settings: settings, now: t);

  void addsUp(Reports r, String from, String to) {
    final t = r.totals(from: from, to: to);
    final items = r.byItem(from: from, to: to);
    final days = r.byDay(from: from, to: to);
    expect(items.fold(0, (a, i) => a + i.net), t.netWithoutVat, reason: 'medicines add up to the net');
    expect(items.fold(0, (a, i) => a + i.cost), t.cost, reason: 'medicines add up to the cost');
    expect(days.fold(0, (a, d) => a + d.net), t.netWithoutVat, reason: 'days add up to the net');
    expect(days.fold(0, (a, d) => a + d.profit), t.profit, reason: 'days add up to the profit');
    expect(r.byMethod(from: from, to: to).values.fold(0, (a, v) => a + v), t.salesValue - t.returnsValue,
        reason: 'payments less refunds add up to sales less returns');
    expect(r.byPerson(from: from, to: to).fold(0, (a, p) => a + p.net), t.salesValue, reason: 'people add up to sales');
    expect(r.byHour(from: from, to: to).fold(0, (a, n) => a + n), t.sales, reason: 'hours add up to the number of sales');
  }

  test('sales, returns and profit agree however they are sliced', () {
    final s1 = sell(const Cart().add(find('Paracetamol 500 mg', day1), 3), day1);
    sell(const Cart().add(find('Amoxicillin 500 mg', day1), 2).add(find('Cetirizine 10 mg', day1), 1), day1.add(const Duration(hours: 3)),
        method: PayMethod.mobileMoney);
    final day2 = day1.add(const Duration(days: 1));
    sell(const Cart().add(find('Paracetamol 500 mg', day2), 1), day2);
    final line = db.select('SELECT id FROM sale_line WHERE sale_id = ?', [s1.id]).first['id']! as String;
    Returns(db).save(saleId: s1.id, qty: {line: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: day3);

    final r = Reports(db);
    final t = r.totals(from: '2026-12-11', to: '2026-12-13');
    expect(t.sales, 3);
    expect(t.returns, 1);
    expect(t.salesValue, db.select('SELECT SUM(total) AS v FROM sale').first['v']);
    expect(t.cost, greaterThan(0));
    expect(t.profit, t.netWithoutVat - t.cost);
    final para = r.byItem(from: '2026-12-11', to: '2026-12-13').firstWhere((i) => i.name == 'Paracetamol 500 mg');
    expect(para.qty, 3, reason: '4 sold, 1 came back');
    for (final (from, to) in [('2026-12-11', '2026-12-11'), ('2026-12-12', '2026-12-13'), ('2026-12-11', '2026-12-13'), ('2026-12-01', '2026-12-31')]) {
      addsUp(r, from, to);
    }
    // Months: every month in the range appears, quiet ones as zeros, and December holds what the days hold.
    final months = r.byMonth(from: '2026-10', to: '2027-01');
    expect([for (final m in months) m.month], ['2026-10', '2026-11', '2026-12', '2027-01']);
    final dec = r.totals(from: '2026-12-01', to: '2026-12-31');
    expect(months[2].sales, dec.sales);
    expect(months[2].net, dec.netWithoutVat);
    expect(months[2].profit, dec.profit);
    expect(months[2].purchases, db.select("SELECT COALESCE(SUM(total), 0) AS v FROM purchase WHERE day LIKE '2026-12%'").first['v']);
    expect(months[0].sales + months[1].sales + months[3].sales, 0);
    // One day alone shows only that day.
    expect(r.totals(from: '2026-12-12', to: '2026-12-12').sales, 1);
    expect(r.totals(from: '2026-12-13', to: '2026-12-13').returnsValue, 1000);
  });

  test('stock value on any day is what the movements say, and today it matches the shelves', () {
    sell(const Cart().add(find('Paracetamol 500 mg', day1), 5), day1);
    final amox = db.select("SELECT b.id FROM batch b JOIN product p ON p.id = b.product_id WHERE p.name = 'Amoxicillin 500 mg' "
        'ORDER BY b.expiry LIMIT 1').first['id']! as String;
    StockControl(db).adjust(owner, reason: adjustReasons.first, lines: [AdjustLine(amox, -2)], note: 'test', now: day1.add(const Duration(hours: 1)));

    final r = Reports(db);
    final (cost, _, _) = Medicines(db).stockValue();
    expect(r.stockValueOn('2026-12-31'), cost, reason: 'the movements and the batches agree today');
    final before = r.stockValueOn('2026-12-10');
    final after = r.stockValueOn('2026-12-11');
    final moved = r.movements(from: '2026-12-11', to: '2026-12-11').fold(0, (a, m) => a + m.value);
    expect(after - before, moved, reason: 'the change in value is exactly the movements of the day');
    expect(moved, lessThan(0));
    expect(r.stockByCategory().fold(0, (a, c) => a + c.$2), cost, reason: 'categories add up to the stock value');
  });

  test('slow movers leave out what sold recently', () {
    final slowBefore = Reports(db).slowMovers(today: '2026-12-13').map((s) => s.$1).toSet();
    expect(slowBefore, contains('Paracetamol 500 mg'), reason: 'nothing has sold yet');
    sell(const Cart().add(find('Paracetamol 500 mg', day1), 1), day1);
    final slowAfter = Reports(db).slowMovers(today: '2026-12-13').map((s) => s.$1).toSet();
    expect(slowAfter, isNot(contains('Paracetamol 500 mg')));
  });
}
