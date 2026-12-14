import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Pages RxPOS has no tab for open from inside its pages, and show as a tab only while open.
void main() {
  final now = DateTime(2026, 12, 14, 9);

  testWidgets('Tidy names, Safety check and Drafts open from Medicine List, Audit Log and Sales History', (tester) async {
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

    for (final (from, button, to, tab) in [
      ('stock.list', 'tidy-names', 'stock.names', 'Tidy Names'),
      ('reports.audit', 'safety-check', 'reports.safety', 'Safety Check'),
      ('sales.history', 'open-drafts', 'sell.held', 'Drafts'),
    ]) {
      c.read(pageProvider.notifier).open(from);
      await settle();
      expect(find.descendant(of: find.byType(HubTabs), matching: find.text(tab)), findsNothing, reason: '$tab is not a tab');
      await tester.tap(find.byKey(Key(button)));
      await settle();
      expect(c.read(pageProvider), to);
      expect(find.descendant(of: find.byType(HubTabs), matching: find.text(tab)), findsOneWidget, reason: '$tab shows while open');
      expect(tester.takeException(), isNull);
    }
    await tester.pump(const Duration(seconds: 10));
  });
}
