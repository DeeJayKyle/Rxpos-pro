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

  test('the menu: RxPOS\'s headings, 21 entries with related pages as tabs; every page in exactly one', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final entries = visibleSections(owner);
    // RxPOS's headings, with related pages sharing one entry so the menu is short
    expect([for (final e in entries) '${e.group ?? ''}|${e.title}'], [
      '|Dashboard',
      'Sell|POS – Retail', 'Sell|POS – Wholesale', 'Sell|Shifts & Cash-up', 'Sell|Sales', 'Sell|Prescriptions',
      'Stock|Medicines', 'Stock|Kits & Labels', 'Stock|Purchases', 'Stock|Stock Checks', 'Stock|Reorder & Dead Stock', 'Stock|Branches',
      'People|Customers', 'People|Suppliers', 'People|Messages & Notes',
      'Money|Expenses & Payroll', 'Money|Banks & Cash', 'Money|Debtors & Creditors',
      'Reports|Reports',
      'Settings|Settings', 'Settings|Get help',
    ]);
    final all = [for (final e in entries) ...e.pages.map((p) => p.id)];
    expect(all.toSet().length, all.length);
    expect(all.length, 71);
    List<String> titles(String page) => tabsOf(owner, page).map((p) => p.title).toList();
    expect(titles('sales.history'), ['Sales History', 'Proformas', 'Drafts', 'Returns & Refunds']);
    expect(titles('sales.prescriptions'), ['Prescriptions & Refills', 'Controlled Drugs & Recalls', 'Drug Information', 'Drug Quiz']);
    expect(titles('stock.kits'), ['Kits', 'Shelves', 'Barcode Labels', 'Import Medicines']);
    expect(titles('stock.receive'), ['Add Stock', 'Purchase History', 'Returns to Supplier']);
    expect(titles('stock.count'), ['Stock Count', 'Expiring / Expired', 'Weather & Storage']);
    expect(titles('stock.reorder'), ['Reorder suggestions', 'Dead stock', 'Purchase orders']);
    expect(titles('sales.customers'), ['Customers', 'Insurers', 'Loyalty & Vouchers']);
    expect(titles('team.chat'), ['Chat', 'Messages & SMS', 'Reminders', 'Notes & SOPs', 'Calendar']);
    expect(titles('money.expenses'), ['Expenses', 'Expense Categories', 'Payroll & HR']);
    expect(titles('money.accounts'), ['Banks', 'Deposits & Withdrawals', 'Cash Book', 'Loans']);
    expect(titles('money.debts'), ['Debtors', 'Creditors']);
    expect(titles('reports.sales'), ['Reports', 'Weekly Summary', 'Audit Log']);
    expect(titles('settings.home'), ['Settings', 'Users & Roles', 'This Device & Updates']);
    // RxPos Pro's extra pages open from inside their entry and show as a tab only while open
    expect(titles('reports.busy'), ['Reports', 'Weekly Summary', 'Audit Log', 'Busy Hours']);
    expect(sectionOf('team.board').id, 'reports');
    expect(tabsOf(owner, 'sell.wholesale'), isEmpty);
    expect(tabsOf(owner, 'reports.dashboard'), isEmpty);
    expect(tabsOf(owner, 'money.suppliers'), isEmpty);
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
    for (final t in ['Reports', 'Weekly Summary', 'Audit Log']) {
      expect(find.descendant(of: tabs, matching: find.text(t)), findsOneWidget, reason: t);
    }
    expect(find.descendant(of: tabs, matching: find.text('Sales Lines')), findsNothing);
    // the menu shows RxPOS's headings and the entry, not its pages
    for (final h in ['SELL', 'STOCK']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.text('Weekly Summary'), findsOneWidget, reason: 'only as a tab');
    await tester.tap(find.descendant(of: tabs, matching: find.text('Weekly Summary')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'reports.weekly');
    final salesEntry = find.descendant(of: find.byType(SideMenu), matching: find.text('Sales'));
    await tester.tap(salesEntry);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'sales.history');
    await tester.tap(find.descendant(of: find.byType(HubTabs), matching: find.text('Proformas')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'sell.quotes');
    c.read(pageProvider.notifier).open('reports.dashboard');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    final reportsEntry = find.descendant(of: find.byType(SideMenu), matching: find.text('Reports'));
    await tester.scrollUntilVisible(reportsEntry, 200, scrollable: find.descendant(of: find.byType(SideMenu), matching: find.byType(Scrollable)).first);
    await tester.tap(reportsEntry);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'reports.weekly', reason: 'the entry remembers its last tab');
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
