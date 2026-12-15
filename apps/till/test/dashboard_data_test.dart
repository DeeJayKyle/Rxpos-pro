import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/dashboard.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

/// The RxPOS apps' dashboard figures, from RxPos Pro's records (batch 45).
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 14, 15); // a Monday
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now.subtract(const Duration(days: 60)));
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  ProductHit hit(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, DateTime at) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner,
      settings: const Settings(), now: at);

  test('periods: today against yesterday, 30 days against the 30 before, 6 and 12 months, the year so far', () {
    expect(DashPeriod.today.range(now), ('2026-12-14', '2026-12-14', '2026-12-13', '2026-12-13'));
    expect(DashPeriod.m1.range(now), ('2026-11-15', '2026-12-14', '2026-10-16', '2026-11-14'));
    expect(DashPeriod.m6.range(now), ('2026-06-15', '2026-12-14', '2025-12-15', '2026-06-14'));
    expect(DashPeriod.m12.range(now), ('2025-12-15', '2026-12-14', '2024-12-15', '2025-12-14'));
    expect(DashPeriod.ytd.range(now), ('2026-01-01', '2026-12-14', '2025-01-01', '2025-12-14'));
    expect(DashPeriod.m6.range(DateTime(2026, 8, 31)).$1, '2026-03-01', reason: 'six months back from the 31st lands on the last day');
  });

  test('the period figures: sales, gross profit, expenses and receipts, and the change against the period before', () {
    final a = sell(const Cart().add(hit('Paracetamol 500 mg'), 5), now);
    final b = sell(const Cart().add(hit('Diclofenac gel 30 g'), 1), now);
    final y = sell(const Cart().add(hit('Paracetamol 500 mg'), 2), now.subtract(const Duration(days: 1)));
    Expenses(db).add(owner, category: 'Rent', amount: 50000, method: 'bank', now: now);
    final (f, t, pf, pt) = DashPeriod.today.range(now);
    final cur = periodSums(db, from: f, to: t), prev = periodSums(db, from: pf, to: pt);
    expect(cur.receipts, 2);
    expect(cur.sales, a.total + b.total);
    expect(cur.expenses, 50000);
    final tot = Reports(db).totals(from: today, to: today);
    expect(cur.grossProfit, tot.profit);
    expect(prev.sales, y.total);
    expect(changePct(cur.sales, prev.sales), closeTo((a.total + b.total - y.total) * 100 / y.total, 0.001));
    expect(changePct(5, 0), isNull, reason: 'nothing to compare with');
  });

  test('stock health scores usable stock and medicines short, and says the biggest problem', () {
    var h = stockHealth(db, today: today);
    expect(h.score, inInclusiveRange(0, 100));
    expect(h.good + h.soon + h.expired, greaterThan(0));
    // Every batch of the gel expires: the expired share drives it down and it is named.
    final before = h.score;
    db.execute("UPDATE batch SET expiry = '2026-01-31' WHERE product_id = (SELECT id FROM product WHERE name = 'Diclofenac gel 30 g')");
    h = stockHealth(db, today: today);
    expect(h.expired, greaterThan(0));
    expect(h.score, lessThan(before));
    expect(h.drivers.first, startsWith('Expired'));
    // Only the gel expired, and nothing expires soon: expired is the biggest loss.
    db.execute("UPDATE batch SET expiry = '2030-12-31' WHERE expiry >= '2026-12-14'");
    h = stockHealth(db, today: today);
    expect(h.title, 'Expired stock is the biggest loss');
    // Nothing expired or expiring and nothing short: good shape, 100.
    db.execute("UPDATE batch SET expiry = '2030-12-31'");
    db.execute('UPDATE product SET reorder_level = 0');
    h = stockHealth(db, today: today);
    expect(h.score, 100);
    expect(h.title, 'Stock is in good shape');
  });

  test('sell these first: batches expiring within the warning days, soonest first', () {
    db.execute("UPDATE batch SET expiry = '2030-12-31'");
    db.execute("UPDATE batch SET expiry = '2027-01-10' WHERE product_id = (SELECT id FROM product WHERE name = 'Vitamin C 500 mg')");
    db.execute("UPDATE batch SET expiry = '2026-12-20' WHERE product_id = (SELECT id FROM product WHERE name = 'Cetirizine 10 mg')");
    final list = sellFirst(db, today: today, warnDays: 90);
    expect(list.map((b) => b.name).toSet(), {'Cetirizine 10 mg', 'Vitamin C 500 mg'});
    expect(list.first.name, 'Cetirizine 10 mg');
    expect(list.first.days, 6);
    expect(sellFirst(db, today: today, warnDays: 3), isEmpty);
  });

  test('the latest sales say Paid, Owing or Refunded', () {
    final a = sell(const Cart().add(hit('Paracetamol 500 mg'), 1), now.subtract(const Duration(minutes: 5)));
    sell(const Cart().add(hit('Cetirizine 10 mg'), 1), now);
    final list = latestSales(db);
    expect(list.first.at.isAfter(list.last.at) || list.length == 1, isTrue);
    expect(list.map((r) => r.status).toSet(), {'Paid'});
    expect(list.firstWhere((r) => r.id == a.id).client, 'Walk-in');
  });

  test('stock controls: shrinkage this month, deliveries against sales, and the reminders', () {
    sell(const Cart().add(hit('Paracetamol 500 mg'), 10), now);
    final b = Medicines(db).batches(db.select("SELECT id FROM product WHERE name = 'Paracetamol 500 mg'").single['id']! as String)
        .firstWhere((x) => x.qty > 5);
    StockControl(db).adjust(owner, reason: 'Damaged', lines: [AdjustLine(b.id, -2)], now: now);
    var c = stockControls(db, now: now, orderDay: 0);
    expect(c.weeks, hasLength(8));
    expect(c.weeks.last.monday, '2026-12-14');
    expect(c.sold, greaterThan(0));
    expect(c.losses.takenOff, 2 * b.cost);
    expect(c.losses.shrinkagePct, isNotNull);
    // The sample deliveries were 60 days ago and there were sales since: has every delivery been entered?
    final gap = c.deliveryGap;
    expect(gap, isNotNull);
    expect(gap!.$1, greaterThanOrEqualTo(7));
    db.setSetting('stock.delivery_gap_days', 0);
    expect(stockControls(db, now: now, orderDay: 0).deliveryGap, isNull, reason: '0 turns it off');
    // Monday is order day and medicines are low: the order is due until one is made.
    db.execute("UPDATE product SET reorder_level = 1000000 WHERE name = 'Paracetamol 500 mg'");
    c = stockControls(db, now: now, orderDay: 1);
    expect(c.orderDue, today);
    expect(stockControls(db, now: now, orderDay: 0).orderDue, isNull, reason: 'no order day');
    // Expired stock on the shelf and nothing written off for a month.
    db.execute("UPDATE batch SET expiry = '2026-01-31' WHERE product_id = (SELECT id FROM product WHERE name = 'Vitamin C 500 mg')");
    expect(stockControls(db, now: now, orderDay: 0).expiryCheckDue, isTrue);
    // A batch sold below nothing is named.
    db.execute('UPDATE batch SET qty = -3 WHERE id = ?', [b.id]);
    expect(stockControls(db, now: now, orderDay: 0).oversold.single.$3, -3);
  });
}
