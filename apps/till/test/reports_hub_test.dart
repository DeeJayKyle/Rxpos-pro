import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/reports/report_pages.dart' show DashboardPage, dashboardTopByProvider;
import 'package:rxpos_pro/ui/reports/reports_hub.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Reports > Reports as in RxPOS: Sales, Money and Stock, each with RxPOS's views (batch 36).
void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('the groups and views are RxPOS\'s, in its order, with RxPos Pro\'s own after them', () {
    expect([for (final (g, views) in reportGroups) '$g: ${[for (final v in views) v.name].join(', ')}'], [
      'Sales: Sales Report, Sales lines, Sales by Product, Consumption (ABC), Returns & refunds, Busy hours, Staff sales board, Other tills',
      'Money: Purchase Report, Expenses Report, Profit & margins, Income Statement, Balance sheet, Cash flow',
      'Stock: Stock Valuation, Stock losses, Stock health, Daily stock sheet',
    ]);
  });

  testWidgets('every view of the Reports page opens without a problem', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final owner = SampleData.firstSession(db, role: 'owner');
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
    final hub = find.byType(ReportsHubPage);
    for (final (group, views) in reportGroups) {
      await tester.tap(find.descendant(of: hub, matching: find.text(group)).first);
      await settle();
      for (final v in views) {
        if (views.length > 1) {
          await tester.tap(find.byKey(Key('report-${v.id}')));
          await settle();
        }
        expect(find.descendant(of: hub, matching: find.text(v.name)), findsWidgets, reason: v.name);
        expect(tester.takeException(), isNull, reason: v.name);
        if (v.id == 'sales' || v.id == 'income') {
          autoUpdateGoldenFiles = true; // pictures to look at, never a comparison
          await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/112-reports-${v.id}.png'));
          autoUpdateGoldenFiles = false;
        }
      }
    }
    // the Dashboard's best sellers by Amount, Quantity or Profit, as in RxPOS
    c.read(pageProvider.notifier).open('reports.dashboard');
    await settle();
    await tester.scrollUntilVisible(find.byKey(const Key('top-by')), 300,
        scrollable: find.descendant(of: find.byType(DashboardPage), matching: find.byType(Scrollable)).first);
    await settle();
    for (final (label, key) in [('Quantity', 'qty'), ('Profit', 'profit'), ('Amount', 'amount')]) {
      await tester.tap(find.descendant(of: find.byKey(const Key('top-by')), matching: find.text(label)));
      await settle();
      expect(c.read(dashboardTopByProvider), key);
      expect(tester.takeException(), isNull, reason: label);
    }
    await tester.pump(const Duration(seconds: 10));
  });
}
