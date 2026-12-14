import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/catalog.dart' show PriceList;
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('the menu is the RxPOS apps\' menu: the same headings, entries, names and order; every page in exactly one', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final entries = visibleSections(owner);
    // RxPOS src/App.tsx: NAV, with HUBS folded into one entry each
    expect([for (final e in entries) '${e.group ?? ''}|${e.title}'], [
      '|Dashboard',
      'Sell|POS – Retail', 'Sell|POS – Wholesale', 'Sell|Shifts & Cash-up', 'Sell|Proformas', 'Sell|Prescriptions', 'Sell|Drug Information',
      'Stock|Medicines', 'Stock|Add Stock', 'Stock|Purchase History', 'Stock|Returns to Supplier', 'Stock|Stock Count',
      'Stock|Expiring / Expired', 'Stock|Reorder & Dead Stock', 'Stock|Controlled Drugs & Recalls', 'Stock|Kits', 'Stock|Shelves',
      'Stock|Barcode Labels', 'Stock|Import Medicines', 'Stock|Weather & Storage', 'Stock|Branches',
      'People|Customers', 'People|Suppliers', 'People|Insurers', 'People|Loyalty & Vouchers', 'People|Messages', 'People|Notes & Calendar',
      'Money|Expenses', 'Money|Banks', 'Money|Loans', 'Money|Debtors', 'Money|Creditors', 'Money|Cash Book', 'Money|Payroll & HR',
      'Reports|Reports', 'Reports|Audit Log',
      'Settings|Settings', 'Settings|Users & Roles', 'Settings|This Device & Updates', 'Settings|Get help',
    ]);
    final all = [for (final e in entries) ...e.pages.map((p) => p.id)];
    expect(all.toSet().length, all.length);
    expect(all.length, 71);
    // RxPOS's tabs on its shared entries
    // RxPOS's tabs exactly; RxPos Pro's own pages open from inside them and show as a tab only while open
    expect(tabsOf(owner, 'reports.sales').map((p) => p.title), ['Reports', 'Sales History', 'Weekly Summary']);
    expect(tabsOf(owner, 'reports.busy').map((p) => p.title), ['Reports', 'Sales History', 'Weekly Summary', 'Busy Hours']);
    expect(tabsOf(owner, 'reports.audit'), isEmpty, reason: 'Audit Log stands alone, as in RxPOS');
    expect(tabsOf(owner, 'settings.home'), isEmpty, reason: 'Settings stands alone, as in RxPOS');
    expect(tabsOf(owner, 'stock.reorder').map((p) => p.title), ['Reorder suggestions', 'Dead stock', 'Purchase orders']);
    expect(tabsOf(owner, 'stock.purchases'), isEmpty);
    expect(tabsOf(owner, 'money.accounts').map((p) => p.title), ['Banks', 'Deposits & Withdrawals']);
    expect(tabsOf(owner, 'team.chat').map((p) => p.title), ['Chat', 'Messages & SMS', 'Reminders']);
    expect(tabsOf(owner, 'team.notes').map((p) => p.title), ['Notes & SOPs', 'Calendar']);
    expect(tabsOf(owner, 'stock.druginfo').map((p) => p.title), ['Drug Information', 'Drug Quiz']);
    expect(sectionOf('team.board').id, 'audit');
    expect(tabsOf(owner, 'sell.wholesale'), isEmpty);
    expect(tabsOf(owner, 'reports.dashboard'), isEmpty);
    expect(isTill('sell.wholesale'), isTrue);
  });

  test('a cashier sees a shorter list still, with only the tabs they may open', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final cashier = SampleData.firstSession(db, role: 'cashier');
    final entries = visibleSections(cashier);
    expect(entries.length, lessThan(40));
    expect(entries.map((s) => s.id), isNot(contains('settings')));
    for (final s in entries) {
      for (final p in s.pages) {
        expect(p.needs.isEmpty || cashier.can(p.needs), isTrue, reason: p.id);
      }
    }
  });

  testWidgets('RxPOS\'s headings, shared entries as tabs, the entry remembers its tab, and the wholesale till', (tester) async {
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
    c.read(pageProvider.notifier).open('reports.sales');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    final tabs = find.byType(HubTabs);
    expect(tabs, findsOneWidget);
    for (final t in ['Reports', 'Sales History', 'Weekly Summary']) {
      expect(find.descendant(of: tabs, matching: find.text(t)), findsOneWidget, reason: t);
    }
    expect(find.descendant(of: tabs, matching: find.text('Sales Lines')), findsNothing);
    // the menu shows RxPOS's headings and the entry, not its pages
    for (final h in ['SELL', 'STOCK']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.text('Weekly Summary'), findsOneWidget, reason: 'only as a tab');
    await tester.tap(find.descendant(of: tabs, matching: find.text('Sales History')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'sales.history');
    await tester.tap(find.text('Proformas').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'sell.quotes');
    c.read(pageProvider.notifier).open('reports.dashboard');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    final reportsEntry = find.descendant(of: find.byType(SideMenu), matching: find.text('Reports'));
    await tester.scrollUntilVisible(reportsEntry, 200, scrollable: find.descendant(of: find.byType(SideMenu), matching: find.byType(Scrollable)).first);
    await tester.tap(reportsEntry);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'sales.history', reason: 'the entry remembers its last tab');
    // POS – Wholesale is the till on wholesale prices; POS – Retail puts retail back
    c.read(pageProvider.notifier).open('sell.wholesale');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(cartProvider).priceList, PriceList.wholesale);
    c.read(pageProvider.notifier).open('sell.till');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(cartProvider).priceList, PriceList.retail);
    // the till stands alone: no tabs
    c.read(pageProvider.notifier).open('sell.till');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.byType(HubTabs), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
