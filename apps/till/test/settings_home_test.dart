import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/page_frame.dart';
import 'package:rxpos_pro/ui/widgets/table.dart' show keep, recall;

import 'support/fonts.dart';

/// Batch 38: Settings laid out as RxPOS's (Quick switches and groups) and This Device & Updates.
void main() {
  final now = DateTime(2026, 12, 14, 9);

  testWidgets('Settings: Quick switches save at once and are audited; each group opens its page', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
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

    c.read(pageProvider.notifier).open('settings.home');
    await settle();
    expect(find.text('Quick switches'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/114-settings-home.png'));
    autoUpdateGoldenFiles = false;
    final list = find.descendant(of: find.byType(PageFrame), matching: find.byType(Scrollable)).first;
    for (final g in ['PHARMACY', 'SELLING & STOCK', 'ALERTS & MESSAGES', 'ONLINE & DATA', 'MORE']) {
      for (var i = 0; i < 10 && find.text(g).evaluate().isEmpty; i++) {
        await tester.drag(list, const Offset(0, -300), warnIfMissed: false);
        await settle();
      }
      expect(find.text(g), findsOneWidget, reason: g);
    }
    await tester.scrollUntilVisible(find.text('Blind cash-up'), -300, scrollable: list);
    await settle();

    expect(Settings.read(db).blindCashUp, isFalse);
    final blind = find.ancestor(of: find.text('Blind cash-up'), matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: blind, matching: find.byType(Switch)));
    await settle();
    expect(Settings.read(db).blindCashUp, isTrue);
    expect(db.select("SELECT 1 FROM audit_log WHERE action = 'settings_change' AND summary = 'Blind cash-up: on'"), isNotEmpty);

    await tester.scrollUntilVisible(find.byKey(const Key('settings-Menu')), 200, scrollable: list);
    await tester.tap(find.byKey(const Key('settings-Menu')));
    await settle();
    expect(c.read(pageProvider), 'settings.modules');

    // This Device & Updates: app version, keyboard, and a layout reset that forgets each page's tab.
    keep('shifts.everyone', true);
    c.read(pageProvider.notifier).open('settings.tills');
    await settle();
    for (var i = 0; i < 6 && find.byKey(const Key('reset-layout')).evaluate().isEmpty; i++) {
      await tester.drag(find.text('Receipt printer'), const Offset(0, -600), warnIfMissed: false);
      await settle();
    }
    expect(find.text('App version'), findsOneWidget);
    expect(find.text('See every key'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('reset-layout')));
    await settle();
    await tester.tap(find.byKey(const Key('reset-layout')));
    await settle();
    expect(recall('shifts.everyone', false), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
