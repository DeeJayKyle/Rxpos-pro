import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/analysis.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/reports/analysis_pages.dart';
import 'package:rxpos_pro/ui/reports/report_pages.dart' show SalesReportPage;
import 'package:rxpos_pro/ui/reports/reports_hub.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// The data analysis of the RxPOS apps' reports, worked out from RxPos Pro's records (batch 44).
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  ProductHit hit(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, {DateTime? at}) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner,
      settings: const Settings(), now: at ?? now);
  Reports reports() => Reports(db);

  test('Sales report figures: average sale, daily sales with quiet days, retail against wholesale less returns', () {
    final a = sell(const Cart().add(hit('Paracetamol 500 mg'), 4));
    final b = sell(const Cart(priceList: PriceList.wholesale).add(hit('Cetirizine 10 mg'), 10), at: now.subtract(const Duration(days: 2)));
    final from = dayOf(now.subtract(const Duration(days: 3)));
    expect(reports().averageSale(from: from, to: today), ((a.total + b.total) / 2).round());
    final days = reports().dailySales(from: from, to: today);
    expect(days.map((d) => d.$1), ['2026-12-11', '2026-12-12', '2026-12-13', '2026-12-14']);
    expect(days.map((d) => d.$2), [0, b.total, 0, a.total]);
    expect(reports().byPriceList(from: from, to: today), [('wholesale', b.total), ('retail', a.total)]..sort((x, y) => y.$2.compareTo(x.$2)));

    final line = SaleForReturn.load(db, a.id)!.lines.single;
    final back = Returns(db).save(saleId: a.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner,
        settings: const Settings(), now: now);
    expect(reports().byPriceList(from: from, to: today).firstWhere((l) => l.$1 == 'retail').$2, a.total - back.figures.amount);
  });

  test('profit by medicine and by category add up to the same, after the discount', () {
    sell(const Cart().add(hit('Paracetamol 500 mg'), 10).add(hit('Diclofenac gel 30 g'), 1).withSaleDiscount(500));
    final meds = reports().profitBy(from: today, to: today);
    final cats = reports().profitBy(from: today, to: today, byCategory: true);
    int sum(List<ProfitLine> l, int Function(ProfitLine) f) => l.fold(0, (a, r) => a + f(r));
    expect(sum(meds, (r) => r.revenue), sum(cats, (r) => r.revenue));
    expect(sum(meds, (r) => r.cost), sum(cats, (r) => r.cost));
    final t = reports().totals(from: today, to: today);
    expect(sum(meds, (r) => r.revenue), t.netWithoutVat, reason: 'without VAT, the discount taken off');
    expect(sum(meds, (r) => r.cost), t.cost);
    expect(meds.first.profit >= meds.last.profit, isTrue, reason: 'the biggest profit first');
    for (final r in meds) {
      expect(r.marginPct, closeTo(r.revenue == 0 ? 0 : r.profit * 100 / r.revenue, 0.001));
    }
  });

  test('consumption values units used at cost, classes A, B and C by where each starts, and finds stock not sold', () {
    sell(const Cart().add(hit('Amoxiclav 625 mg'), 3).add(hit('Paracetamol 500 mg'), 20).add(hit('Cetirizine 10 mg'), 2));
    final from = dayOf(now.subtract(const Duration(days: 9)));
    final c = reports().consumption(from: from, to: today);
    expect(c.days, 10);
    expect(c.rows.map((r) => r.name).toSet(), {'Amoxiclav 625 mg', 'Paracetamol 500 mg', 'Cetirizine 10 mg'});
    expect(c.rows.first.cls, 'A', reason: 'the biggest is always A, even past 80% alone');
    for (var i = 1; i < c.rows.length; i++) {
      expect(c.rows[i - 1].value >= c.rows[i].value, isTrue);
    }
    final para = c.rows.firstWhere((r) => r.name == 'Paracetamol 500 mg');
    expect(para.qty, 20);
    expect(para.perDay, 2.0);
    expect(para.value, 20 * para.unitCost);
    expect(para.daysLeft, closeTo(para.stock! / 2.0, 0.001));
    expect(c.rows.fold(0.0, (a, r) => a + r.sharePct), closeTo(100, 0.01));
    expect(c.value, c.rows.fold(0, (a, r) => a + r.value));
    expect(c.idle.any((r) => r.name == 'Paracetamol 500 mg'), isFalse);
    expect(c.idle, isNotEmpty);
    expect(c.idle.every((r) => r.stock > 0), isTrue);
    expect(c.csv().split('\n').first, startsWith('Class,Medicine,Form,Used in period'));
  });

  test('stock worth as RxPOS values it: expired batches apart, retail only for what can be sold', () {
    final w = reports().stockWorth(today: today);
    final all = db.select('SELECT SUM(b.qty * b.cost) AS c FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1').first['c']! as int;
    expect(w.cost + w.expired, all);
    expect(w.potentialProfit, w.retail - w.cost);
    // Every batch of one medicine expires: it leaves the cost and retail, and shows as expired.
    db.execute("UPDATE batch SET expiry = '2026-01-31' WHERE product_id = (SELECT id FROM product WHERE name = 'Vitamin C 500 mg')");
    final w2 = reports().stockWorth(today: today);
    expect(w2.expired, greaterThan(w.expired));
    expect(w2.cost + w2.expired, all);
    expect(w2.retail, lessThan(w.retail));
  });

  test('staff commission is a setting read as a percent', () {
    expect(Settings.read(db).commissionPct, 0);
    db.setSetting('staff.commission_pct', 2.5);
    expect(Settings.read(db).commissionPct, 2.5);
    db.setSetting('staff.commission_pct', 150);
    expect(Settings.read(db).commissionPct, 0, reason: 'nonsense falls back to none');
  });

  testWidgets('the Sales report, Profit & margins and Consumption open every tab without a problem', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    sell(const Cart().add(hit('Paracetamol 500 mg'), 10).add(hit('Diclofenac gel 30 g'), 1));
    db.setSetting('staff.commission_pct', 2);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    c.read(pageProvider.notifier).open('reports.sales');
    await settle();
    Future<void> tabs(Type page, List<String> labels) async {
      for (final l in labels) {
        await tester.tap(find.descendant(of: find.byType(page), matching: find.textContaining(l)).first);
        await settle();
        expect(tester.takeException(), isNull, reason: l);
      }
    }

    expect(find.text('Average sale'), findsOneWidget);
    expect(find.text('Discounts given'), findsWidgets);
    await tabs(SalesReportPage, ['By day', 'By person', 'By payment', 'Retail vs wholesale', 'VAT by category', 'By medicine']);
    await tester.tap(find.textContaining('By person').first);
    await settle();
    expect(find.text('Commission 2%'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(ReportsHubPage), matching: find.text('Money')).first);
    await settle();
    await tester.tap(find.byKey(const Key('report-profit')));
    await settle();
    expect(find.text('Gross margin'), findsOneWidget);
    await tabs(ProfitPage, ['Profit by category', 'Price check', 'Profit by medicine']);

    await tester.tap(find.descendant(of: find.byType(ReportsHubPage), matching: find.text('Sales')).first);
    await settle();
    await tester.tap(find.byKey(const Key('report-consumption')));
    await settle();
    expect(find.text('Consumption (at cost)'), findsOneWidget);
    await tabs(ConsumptionPage, ['Fast movers', 'In stock but not sold', 'By medicine']);
  });
}
