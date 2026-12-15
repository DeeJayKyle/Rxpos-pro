import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/till/till_page.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);

  Future<(AppDatabase, ProviderContainer)> open(WidgetTester tester, [void Function(AppDatabase db)? before]) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    db.setSetting('shift.required', false);
    before?.call(db);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    return (db, c);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  ProductHit hit(AppDatabase db, String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);

  testWidgets('a new client is added from the till and goes on the sale', (tester) async {
    final (db, c) = await open(tester);
    c.read(cartProvider.notifier).set(const Cart().add(hit(db, 'ORS sachet'), 1));
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
    await tester.tap(find.text('Add a new client'));
    await settle(tester);
    expect(find.text('New client'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Atim Rose Kidega');
    await tester.enterText(find.widgetWithText(TextField, 'Phone (optional)'), '0772 555 123');
    await tester.enterText(find.widgetWithText(TextField, 'Allergies (optional)'), 'Penicillin');
    await tester.tap(find.text('Add and use'));
    await settle(tester);
    expect(c.read(cartProvider).customer?.name, 'Atim Rose Kidega');
    final row = db.select("SELECT phone, allergies FROM customer WHERE name = 'Atim Rose Kidega'").single;
    expect(row['phone'], '0772555123');
    expect(row['allergies'], 'Penicillin');
  });

  testWidgets('when every sale needs a client, paying a walk-in sale asks for one first', (tester) async {
    final (db, c) = await open(tester, (db) => db.setSetting('till.client_required', true));
    c.read(cartProvider.notifier).set(const Cart().add(hit(db, 'ORS sachet'), 1));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await settle(tester);
    expect(find.text('Walk-in'), findsOneWidget);
    await tester.tap(find.text('Walk-in'));
    await settle(tester);
    expect(tester.state<TillPageState>(find.byType(TillPage)).mode, TillMode.selling);
  });
}
