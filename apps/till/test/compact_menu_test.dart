import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('the menu is one short list: 12 entries for the owner, every page in exactly one', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final entries = visibleSections(owner);
    expect(entries.map((s) => s.title), ['Dashboard', 'Till', 'Sales', 'Customers', 'Medicines', 'Buying', 'Stock checks', 'Money',
      'Reports', 'Owner checks', 'Team', 'Settings']);
    final all = [for (final e in entries) ...e.pages.map((p) => p.id)];
    expect(all.toSet().length, all.length);
    expect(all.length, 55);
    expect(sectionOf('team.reminders').id, 'customers');
    expect(sectionOf('team.board').id, 'checks');
    expect(tabsOf(owner, 'stock.labels').map((p) => p.id), contains('stock.medicines'));
    expect(tabsOf(owner, 'sell.till'), isEmpty);
    expect(tabsOf(owner, 'reports.dashboard'), isEmpty);
  });

  test('a cashier sees a shorter list still, with only the tabs they may open', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final cashier = SampleData.firstSession(db, role: 'cashier');
    final entries = visibleSections(cashier);
    expect(entries.length, lessThan(12));
    expect(entries.map((s) => s.id), isNot(contains('settings')));
    for (final s in entries) {
      for (final p in s.pages) {
        expect(p.needs.isEmpty || cashier.can(p.needs), isTrue, reason: p.id);
      }
    }
  });

  testWidgets('an entry with tabs shows them; a tab opens its page and the menu remembers it', (tester) async {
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
    c.read(pageProvider.notifier).open('stock.medicines');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    final tabs = find.byType(HubTabs);
    expect(tabs, findsOneWidget);
    for (final t in ['Medicines and prices', 'Kits', 'Shelf labels', 'Shelves', 'Tidy names', 'Import', 'Drug information']) {
      expect(find.descendant(of: tabs, matching: find.text(t)), findsOneWidget, reason: t);
    }
    // the menu shows the entry, not its seven pages
    expect(find.text('Medicines'), findsWidgets);
    expect(find.text('Buying'), findsOneWidget);
    expect(find.text('Receive'), findsNothing);
    await tester.tap(find.descendant(of: tabs, matching: find.text('Kits')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'stock.kits');
    await tester.tap(find.text('Buying'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'stock.reorder');
    expect(find.text('Receive'), findsOneWidget);
    await tester.tap(find.text('Medicines').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'stock.kits');
    // the till stands alone: no tabs
    c.read(pageProvider.notifier).open('sell.till');
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.byType(HubTabs), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
