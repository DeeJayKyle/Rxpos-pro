// RxPOS's keys (its keymap.ts) work the same in RxPos Pro: F2 and F3 open the retail and wholesale tills, F4 Add Stock,
// F6 Sales History, F7 Inventory, "G then a letter" the other pages, and Alt+Left and Alt+Right step back and forward.

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/ui/till/pay_panel.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/table.dart';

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

    // A right click on a page's empty space offers RxPOS's page menu.
    await tester.tapAt(const Offset(1300, 740), buttons: kSecondaryButton);
    await _settle(tester);
    for (final l in ['Back', 'Forward', 'Search', 'Sync now', 'Keyboard keys']) {
      expect(find.text(l), findsWidgets, reason: l);
    }
    await tester.tap(find.text('Back').last);
    await _settle(tester);
    expect(page(), 'stock.medicines');
  });

  testWidgets('right-click on a row: Open, Edit (E), Copy (Ctrl+C), Copy as CSV, Delete (Del) last in red', (tester) async {
    final done = <String>[];
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 900,
          height: 500,
          child: RowList<String>(
            cols: const [Col('Medicine'), Col('Price', right: true)],
            rows: const ['Panadol', 'Amoxil, 500 mg'],
            cells: (r) => [cellText(r), cellText(r == 'Panadol' ? '2,000' : '5,500', right: true)],
            onTap: (r) => done.add('open $r'),
            menu: (r) => [
              RowAction('Edit', (r) => done.add('edit $r'), icon: Icons.edit_outlined),
              RowAction('Delete', (r) => done.add('delete $r'), icon: Icons.delete_outline, danger: true),
            ],
          ),
        ),
      ),
    ));
    await tester.tapAt(tester.getCenter(find.text('Panadol')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final labels = ['Open', 'Edit', 'Copy', 'Copy as CSV', 'Delete'];
    final ys = [for (final l in labels) tester.getCenter(find.text(l).last).dy];
    expect(ys, [...ys]..sort(), reason: 'in RxPOS order, Delete last');
    expect(find.text('Del'), findsOneWidget);
    expect(find.text('E'), findsOneWidget);
    await tester.tap(find.text('Copy as CSV'));
    await tester.pumpAndSettle();
    expect(clip, 'Medicine,Price\nPanadol,"2,000"');

    // The row the right click was on keeps the cursor: E edits it, Delete deletes it, Ctrl+C copies it.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(done, ['edit Panadol', 'delete Panadol', 'open Amoxil, 500 mg']);
    expect(clip, 'Medicine: Amoxil, 500 mg, Price: 5,500');
  });

  testWidgets('The pay screen: Alt+1…9 picks the pharmacy\'s method in that place, and the till can open it on one', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    db.setSetting('pay.list', [
      {'name': 'Cash', 'type': 'cash'},
      {'name': 'MTN MoMo', 'type': 'mobile_money'},
      {'name': 'Airtel Money', 'type': 'mobile_money'},
    ]);
    Tender? saved;
    Widget panel(int start) => MaterialApp(
          home: Scaffold(
            body: PayPanel(
              key: ValueKey(start),
              number: 'W1-000001',
              total: 12000,
              hasCustomer: false,
              settings: Settings.read(db),
              onBack: () {},
              startWith: start,
              onComplete: (t, {required print, required drawer}) {
                saved = t;
                return null;
              },
            ),
          ),
        );
    await tester.pumpWidget(panel(1));
    await tester.pumpAndSettle();
    expect(find.text('MTN MoMo amount'), findsOneWidget, reason: 'Alt+2 at the till opens payment on the second method');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(find.text('Airtel Money amount'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(saved!.parts.single.label, 'Airtel Money');
  });
}
