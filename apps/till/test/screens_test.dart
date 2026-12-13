// Renders the main screens to PNG files in test/screens/, with the real fonts, so each build can be looked at
// without a Windows PC. CI uploads them with the build. They are pictures, not comparisons: this test never fails
// because a screen looks different.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/till/pay_panel.dart';

Future<void> _loadFonts() async {
  final inter = FontLoader('Inter');
  for (final f in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    final bytes = File('assets/fonts/Inter-$f.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await inter.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
    }
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  autoUpdateGoldenFiles = true;

  testWidgets('screens', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 13, 10, 42);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => now)],
      child: const RxPosApp(),
    ));
    await _settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));

    // 1. The menu open, on a page from the plan
    container.read(pageProvider.notifier).open('sell.returns');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/1-menu.png'));

    // 2. The till, with the sale from the approved picture and "amox" typed
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    final catalog = container.read(catalogProvider);
    final today = '2026-12-13';
    final p = {for (final n in ['Paracetamol 500 mg', 'ORS sachet', 'Cetirizine 10 mg', 'Amoxicillin 500 mg'])
      n: catalog.search(n, today).firstWhere((h) => h.name == n)};
    container.read(cartProvider.notifier).set(const Cart()
        .add(p['Paracetamol 500 mg']!, 2)
        .add(p['ORS sachet']!, 3)
        .add(p['Cetirizine 10 mg']!, 1)
        .setPctOff(2, 10)
        .add(p['Amoxicillin 500 mg']!, 2));
    await tester.enterText(find.byType(TextField).first, 'amox');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/2-till.png'));

    // 3. Pay: 20,000 cash handed over
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // clears "amox"
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await _settle(tester);
    final amount = find.descendant(of: find.byType(PayPanel), matching: find.byType(TextField));
    await tester.enterText(amount, '20000');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/3-pay.png'));

    // 4. Sale complete
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/4-sale-done.png'));

    // 5. Sales history shows it
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    container.read(pageProvider.notifier).open('sales.history');
    await _settle(tester);
    expect(find.text('W1-000001'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/5-sales-history.png'));

    // 6. Ctrl+K search
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'cet');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/6-search.png'));
  });
}
