// RxPOS's keys (its keymap.ts) work the same in RxPos Pro: F2 and F3 open the retail and wholesale tills, F4 Add Stock,
// F6 Sales History, F7 Inventory, "G then a letter" the other pages, and Alt+Left and Alt+Right step back and forward.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/ui/shell.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('page keys, G then a letter, and back and forward, as in RxPOS', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is wider than the app's, so some labels overflow here; that is the screen tests' business, not the keys'.
    final shown = FlutterError.onError;
    FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? null : shown!(d);
    addTearDown(() => FlutterError.onError = shown);
    final now = DateTime(2026, 12, 15, 10);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => now)],
      child: const RxPosApp(),
    ));
    await _settle(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    final owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String;
    c.read(sessionProvider.notifier).switchTo(owner);
    await _settle(tester);
    String page() => c.read(pageProvider);

    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await _settle(tester);
    }

    await press(LogicalKeyboardKey.f3);
    expect(page(), 'sell.wholesale');
    expect(c.read(cartProvider).priceList, PriceList.wholesale, reason: 'the wholesale till sells at wholesale prices');
    await press(LogicalKeyboardKey.f2);
    expect(page(), 'sell.till');
    expect(c.read(cartProvider).priceList, PriceList.retail);
    await press(LogicalKeyboardKey.f6);
    expect(page(), 'sales.history');
    await press(LogicalKeyboardKey.f4);
    expect(page(), 'stock.receive');
    await press(LogicalKeyboardKey.f7);
    expect(page(), 'stock.medicines');
    // In a text box the letters type; RxPOS's G keys work when the cursor is not in one.
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    await press(LogicalKeyboardKey.keyG);
    await press(LogicalKeyboardKey.keyE);
    expect(page(), 'money.expenses');
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    await press(LogicalKeyboardKey.keyG);
    await press(LogicalKeyboardKey.keyP);
    expect(page(), 'stock.purchases');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(page(), 'money.expenses', reason: 'Alt+Left goes back');
    await press(LogicalKeyboardKey.arrowLeft);
    expect(page(), 'stock.medicines');
    await press(LogicalKeyboardKey.arrowRight);
    expect(page(), 'money.expenses', reason: 'Alt+Right goes forward');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  });
}
