import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/stock_sheet.dart';
import 'package:rxpos_pro/state/cart.dart';

// The daily stock sheet is read from the same documents as the other reports, so it must agree with them, and each
// day's stock must follow from the day before.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final day1 = DateTime(2026, 12, 11, 9, 0);
  final day2 = DateTime(2026, 12, 12, 10, 0);
  final day3 = DateTime(2026, 12, 13, 15, 0);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 12, 1, 8, 0));
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name, DateTime t) => Catalog(db).search(name, dayOf(t)).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, DateTime t, {PayMethod method = PayMethod.cash}) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(method, cart.figures.total, reference: 'TX1001')]), session: cashier, settings: settings, now: t);

  test('names a day the sheet way', () {
    expect(sheetDayName('2026-10-22'), 'Thur 22nd Oct');
    expect(sheetDayName('2026-12-01'), 'Tue 1st Dec');
    expect(sheetDayName('2026-12-13'), 'Sun 13th Dec');
    expect(sheetDayName('2026-12-11'), 'Fri 11th Dec');
    expect(sheetDayName('2026-12-23'), 'Wed 23rd Dec');
  });

  test('each day starts where the day before ended, and the figures agree with the other reports', () {
    final s1 = sell(const Cart().add(find('Paracetamol 500 mg', day1), 3), day1);
    sell(const Cart().add(find('Amoxicillin 500 mg', day1), 2), day1.add(const Duration(hours: 2)), method: PayMethod.mobileMoney);
    sell(const Cart().add(find('Ibuprofen 400 mg', day2), 1), day2);
    final line = db.select('SELECT id FROM sale_line WHERE sale_id = ?', [s1.id]).first['id']! as String;
    Returns(db).save(saleId: s1.id, qty: {line: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: day3);
    Expenses(db).add(owner, category: expenseCategories.first, amount: 15000, method: 'bank', now: day2);
    final batch = db.select("SELECT b.id FROM batch b JOIN product p ON p.id = b.product_id WHERE p.name = 'Zinc 20 mg' AND b.qty > 0").first['id']! as String;
    StockControl(db).adjust(owner, reason: 'Damaged', lines: [AdjustLine(batch, -2)], now: day2);

    final sheet = StockSheet(db);
    final days = sheet.days(from: '2026-12-11', to: '2026-12-13');
    expect(days.map((d) => d.day), ['2026-12-11', '2026-12-12', '2026-12-13']);
    for (var i = 1; i < days.length; i++) {
      expect(days[i].opening, days[i - 1].closing, reason: 'opening is the day before\'s closing');
    }
    for (final d in days) {
      expect(d.closing, d.opening + d.purchases - d.soldCost + d.other, reason: 'the day balances');
    }

    final r = Reports(db);
    final t = r.totals(from: '2026-12-11', to: '2026-12-13');
    expect(days.fold(0, (a, d) => a + d.sales), t.salesValue - t.returnsValue);
    expect(days.fold(0, (a, d) => a + d.soldCost), t.cost);
    expect(days.fold(0, (a, d) => a + d.profit), t.profit);
    expect(days.fold(0, (a, d) => a + d.count), 3);
    expect(days[0].count, 2);
    expect(days[1].expenses, 15000);
    expect(days[1].other, lessThan(0), reason: 'two damaged packs came off');
    expect(days[2].sales, lessThan(0), reason: 'a return on its own day takes money off');
    expect(days.fold(0, (a, d) => a + d.cash + d.mobileMoney + d.cardBank + d.insurance + d.credit), t.salesValue - t.returnsValue);
    expect(days[0].mobileMoney, greaterThan(0));
    final expired = db.select("SELECT COALESCE(SUM(qty * cost), 0) v FROM batch WHERE qty > 0 AND expiry < '2026-12-13'").first['v']! as int;
    expect(expired, greaterThan(0), reason: 'the sample list has an expired batch of prednisolone');
    expect(days.last.closing, r.stockValueOn('2026-12-13') - expired, reason: 'the same as the stock value report, less what has expired');
  });

  test('a batch that expires drops out of the closing stock on its day, as another change', () {
    final b = db.select('SELECT id, qty, cost FROM batch WHERE qty > 0 AND cost > 0 AND expiry > ? LIMIT 1', ['2026-12-13']).first;
    db.execute('UPDATE batch SET expiry = ? WHERE id = ?', ['2026-12-11', b['id']]);
    final days = StockSheet(db).days(from: '2026-12-11', to: '2026-12-12');
    expect(days[1].other, -((b['qty']! as int) * (b['cost']! as int)));
  });

  test('the CSV has the headings, one line a day, and the payment columns last', () {
    sell(const Cart().add(find('Paracetamol 500 mg', day1), 1), day1);
    final csv = StockSheet(db).csv(from: '2026-12-11', to: '2026-12-12');
    final lines = csv.trim().split('\r\n');
    expect(lines.first.split(','), sheetHeadings);
    expect(lines.length, 3);
    expect(lines[1], startsWith('2026-12-11,Fri 11th Dec,'));
    expect(sheetHeadings.last, 'On credit');
    expect(shillings(1), isNotEmpty);
  });
}
