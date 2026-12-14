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

  test('every page is in one entry, and the menu has 18 entries for the owner', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final entries = [for (final s in visibleSections(owner)) ...entriesOf(s)];
    expect(entries.length, 18);
    final all = [for (final e in entries) ...e.map((p) => p.id)];
    expect(all.toSet().length, all.length);
    expect(all.length, sections.expand((s) => s.pages).length);
    // pages with a hub sit together, so a hub is never split in two entries
    final hubs = [for (final e in entries) if (e.first.hub != null) e.first.hub];
    expect(hubs.toSet().length, hubs.length);
    expect(sectionOf('team.reminders').id, 'sales');
    expect(tabsOf(owner, 'stock.labels').map((p) => p.id), contains('stock.medicines'));
    expect(tabsOf(owner, 'sell.till'), isEmpty);
  });

  test('a cashier sees only the tabs they may open; one left becomes a plain page', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final cashier = SampleData.firstSession(db, role: 'cashier');
    for (final s in visibleSections(cashier)) {
      for (final e in entriesOf(s)) {
        for (final p in e) {
          expect(p.needs.isEmpty || cashier.can(p.needs), isTrue, reason: p.id);
        }
        if (e.length == 1) expect(entryTitle(e), e.first.title);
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
    expect(find.text('Receive a delivery'), findsNothing);
    await tester.tap(find.descendant(of: tabs, matching: find.text('Kits')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'stock.kits');
    await tester.tap(find.text('Buying'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(c.read(pageProvider), 'stock.reorder');
    expect(find.text('Receive a delivery'), findsOneWidget);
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
