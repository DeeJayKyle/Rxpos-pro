import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/sales_lines.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/weekly.dart';
import 'package:rxpos_pro/print/report_pdf.dart';
import 'package:rxpos_pro/state/cart.dart';

// The sales lines report shares each receipt's discount across its lines so the lines add up to the receipt, takes cost from
// the batches each line left, and shows returns as lines below zero. The weekly summary compares a week with the one before.
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 9, 10, 0); // a Wednesday
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 11, 20));
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  ProductHit find(String name, [String? day]) => Catalog(db).search(name, day ?? today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, DateTime at, [PayMethod method = PayMethod.cash]) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(method, cart.figures.total, reference: 'TX1001')]), session: owner, settings: settings, now: at);

  test('lines add up to the receipt after its discount (to the shilling), with cost from the batches and returns below zero', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 4).add(find('ORS sachet'), 3).withSaleDiscount(700);
    final sale = sell(cart, now);
    final rows = SalesLines(db).lines(from: today, to: today);
    expect(rows.length, 2);
    expect((rows.fold(0, (a, r) => a + r.amount) - cart.figures.total).abs(), lessThanOrEqualTo(1), reason: 'the discount is shared across the lines, to the shilling');
    final para = rows.firstWhere((r) => r.name == 'Paracetamol 500 mg');
    final cost = db.select('SELECT SUM(-m.qty * b.cost) AS c FROM stock_movement m JOIN batch b ON b.id = m.batch_id '
        "WHERE m.kind = 'sale' AND m.product_id = (SELECT id FROM product WHERE name = 'Paracetamol 500 mg')").first['c']! as int;
    expect(para.cost, cost);
    expect(para.profit, para.amount - cost);
    expect(para.payment, 'cash');

    final line = SaleForReturn.load(db, sale.id)!.lines.firstWhere((l) => l.name == 'Paracetamol 500 mg');
    Returns(db).save(saleId: sale.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings,
        now: now.add(const Duration(hours: 1)));
    final after = SalesLines(db).lines(from: today, to: today);
    final back = after.firstWhere((r) => r.isReturn);
    expect((back.qty < 0, back.amount < 0, back.cost < 0, back.receipt.contains('CN')), (true, true, true, true));
    expect(back.belowCost, isFalse);
  });

  test('filters narrow the lines and the CSV leaves profit out when asked', () {
    sell(const Cart().add(find('Paracetamol 500 mg'), 2), now);
    sell(const Cart().add(find('ORS sachet'), 1), now.add(const Duration(minutes: 5)), PayMethod.mobileMoney);
    final book = SalesLines(db);
    expect(book.lines(from: today, to: today, filter: const SalesLinesFilter(medicine: 'ors')).map((r) => r.name), ['ORS sachet']);
    expect(book.lines(from: today, to: today, filter: const SalesLinesFilter(method: 'mobile_money')).single.payment, 'mobile money');
    expect(book.lines(from: today, to: today, filter: const SalesLinesFilter(priceList: 'wholesale')), isEmpty);
    expect(book.lines(from: today, to: today, filter: SalesLinesFilter(cashierId: owner.userId)).length, 2);
    expect(book.lines(from: today, to: today, filter: const SalesLinesFilter(medicine: '100%_')), isEmpty, reason: 'signs in the search are plain text');
    final csv = book.csv(book.lines(from: today, to: today), withProfit: false);
    expect(csv.split('\n').first, 'Date,Customer,Dispenser,Receipt,Trade name,Generic name,Qty,Payment,Amount');
  });

  test('the weekly summary runs Monday to Sunday and compares with the week before', () {
    expect(mondayOf(now), '2026-12-07');
    expect(mondayOf(DateTime(2026, 12, 13)), '2026-12-07', reason: 'Sunday belongs to the week that began on Monday');
    expect(shiftDay('2026-12-07', -7), '2026-11-30');
    expect((changePct(0, 0), changePct(0, 5), changePct(200, 300), changePct(200, 100)), (0, 100, 50, -50));

    final lastWeek = DateTime(2026, 12, 2, 11); // Wednesday the week before
    sell(const Cart().add(find('Paracetamol 500 mg', '2026-12-02'), 2), lastWeek);
    sell(const Cart().add(find('ORS sachet', '2026-12-02'), 5), lastWeek);
    sell(const Cart().add(find('Paracetamol 500 mg'), 6), now);
    sell(const Cart().add(find('Paracetamol 500 mg'), 1), DateTime(2026, 12, 11, 9)); // Friday

    final w = Weekly(db).week('2026-12-07');
    expect(w.sunday, '2026-12-13');
    expect(w.now.count, 2);
    expect(w.before.count, 2);
    expect(w.bestDay, 2, reason: 'Wednesday took the most');
    expect(w.top.first.name, 'Paracetamol 500 mg');
    expect(w.stoodOut.map((c) => c.name), contains('Paracetamol 500 mg'));
    expect(w.slowed.map((c) => (c.name, c.now)), contains(('ORS sachet', 0)), reason: 'sold the week before and not at all this week');
    expect(w.now.dayValue(4), greaterThan(0));
    expect(w.empty, isFalse);
  });

  test('a report PDF is made, wide tables and all', () async {
    final pdf = await reportPdf(
      header: const ReportHeader(pharmacy: 'Kampala Road Pharmacy', address: 'Plot 4', phone: '0700000000'),
      title: 'Sales lines',
      subtitle: '2026-12-01 to 2026-12-07 · −5 signs',
      figures: const [('Amount', 'UGX 1,000')],
      tables: [
        ReportTable(heading: 'Lines', columns: List.generate(9, (i) => 'C$i'), rows: [List.generate(9, (i) => '$i')], right: const {8}, totals: List.generate(9, (_) => '')),
        const ReportTable(heading: 'Empty', columns: ['A'], rows: []),
      ],
      printed: now,
    );
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    expect(pdfText('−1,000 – done…'), '-1,000 - done...');
  });
}
