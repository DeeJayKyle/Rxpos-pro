import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/device_prefs.dart';
import 'package:rxpos_pro/state/touch_state.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/sounds.dart';
import 'package:rxpos_pro/state/sounds_state.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// A whole sale from the keyboard alone: search, Enter, quantity, F12, exact cash, Enter.
void main() {
  testWidgets('a sale from the keyboard alone', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 13, 9);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      ],
      child: const RxPosApp(),
    ));
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    expect(container.read(pageProvider), 'sell.till'); // cashiers start on the till

    await tester.enterText(find.byType(TextField).first, 'ors');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // adds 1
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '4');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // makes it 4
    await tester.pump();
    expect(container.read(cartProvider).lines.single.qty, 4);

    // No shift is open yet, so F12 asks for the opening float first.
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Start your shift, Amina'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '20,000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(db.select('SELECT opening_float FROM shift').single['opening_float'], 20000);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // empty box: exact cash
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sale complete'), findsOneWidget);
    expect(db.select('SELECT total FROM sale').single['total'], 2000);
    expect(db.select('SELECT shift_id FROM sale').single['shift_id'], isNotNull);
    expect(container.read(cartProvider).isEmpty, isTrue);

    // typing the next item starts the next sale with it
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump(const Duration(milliseconds: 300));
    // the fade starts on the next frame, so let it run and end before looking
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).first).controller?.text, 'a');
    expect(container.read(pageProvider), 'sell.till');
    expect(find.text('Sale complete'), findsNothing);
  });

  testWidgets('a scan that adds a line beeps; one that matches nothing sounds low; sounds can be turned off', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 13, 9);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final sounds = RecordingSounds();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(RecordingPrinterService()),
        tillSoundsProvider.overrideWithValue(sounds),
      ],
      child: const RxPosApp(),
    ));
    await tester.pump();
    Future<void> scan(String code) async {
      await tester.enterText(find.byType(TextField).first, code);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    final barcode = db.select("SELECT barcode FROM product WHERE barcode IS NOT NULL AND barcode <> '' LIMIT 1").first['barcode']! as String;
    await scan(barcode);
    await scan('zzqq9999');
    expect(sounds.played, ['found', 'not found']);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    container.read(scanSoundsProvider.notifier).set(false);
    await scan('zzqq9999');
    expect(sounds.played, ['found', 'not found'], reason: 'turned off on this computer');
    expect(container.read(scanSoundsProvider), isFalse);
    await tester.pump(const Duration(seconds: 6)); // let notices go
  });

  testWidgets('touch screen mode: roomier everywhere, and a number pad on Pay', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 13, 9);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    setDevicePref(db, 'touch', 'on');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      ],
      child: const RxPosApp(),
    ));
    await tester.pump();
    expect(Theme.of(tester.element(find.byType(Shell))).visualDensity, touchDensity);
    final barcode = db.select("SELECT barcode FROM product WHERE barcode IS NOT NULL AND barcode <> '' LIMIT 1").first['barcode']! as String;
    await tester.enterText(find.byType(TextField).first, barcode);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f12); // asks for the opening float first
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, '20,000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final amount = find.byWidgetPredicate((w) => w is TextField && w.style?.fontSize == 30);
    String typed() => tester.widget<TextField>(amount).controller!.text;
    for (final k in ['5', '00', '00']) {
      await tester.tap(find.byKey(ValueKey('pad $k')));
      await tester.pump();
    }
    expect(typed(), '50,000');
    await tester.tap(find.byKey(const ValueKey('pad back')));
    await tester.pump();
    expect(typed(), '5,000');
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    container.read(touchModeProvider.notifier).set(false);
    await tester.pump();
    expect(find.byIcon(Icons.backspace_outlined), findsNothing, reason: 'no pad with touch mode off');
    expect(devicePref(db, 'touch'), 'off');
    await tester.pump(const Duration(seconds: 6));
  });
}
