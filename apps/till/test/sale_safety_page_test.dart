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

  testWidgets('a prescription-only medicine asks whether the prescription was checked; Cancel keeps the sale', (tester) async {
    final (db, c) = await open(tester);
    c.read(cartProvider.notifier).set(const Cart().add(hit(db, 'Amoxicillin 500 mg'), 1));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await settle(tester);
    expect(find.text('Prescription checked?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Cancel has the focus: a scanner's Enter cannot confirm
    await settle(tester);
    expect(find.text('Prescription checked?'), findsNothing);
    expect(tester.state<TillPageState>(find.byType(TillPage)).mode, TillMode.selling);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await settle(tester);
    await tester.tap(find.text('Yes, I checked it'));
    await settle(tester);
    expect(tester.state<TillPageState>(find.byType(TillPage)).mode, TillMode.paying);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a controlled medicine asks for the register details before payment, filled from the client', (tester) async {
    final (db, c) = await open(tester);
    db.execute("UPDATE product SET controlled = 1 WHERE name = 'Prednisolone 5 mg'");
    db.execute("INSERT INTO customer (id, name, phone, updated_at) VALUES ('c1', 'Okello John', '0772123123', 1)");
    final client = db.select("SELECT id, name, phone FROM customer WHERE id = 'c1'").first;
    c.read(cartProvider.notifier).set(const Cart()
        .add(hit(db, 'Prednisolone 5 mg'), 1)
        .copyWith(customer: Customer(client['id']! as String, client['name']! as String)));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await settle(tester);
    expect(find.text('Controlled drug: register details'), findsOneWidget);
    expect(find.text(client['name']! as String), findsWidgets);
    expect(find.text(client['phone']! as String), findsOneWidget);
    await tester.tap(find.text('Go on to payment'));
    await settle(tester);
    expect(find.text('Controlled drug: register details'), findsOneWidget, reason: 'the prescriber and number are still empty');
    final fields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(2), 'Dr Nambi');
    await tester.enterText(fields.at(4), 'A12');
    await tester.pump();
    await tester.tap(find.text('Go on to payment'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Controlled drug: register details'), findsNothing);
    expect(c.read(cartProvider).register?.rxNo, 'A12');
    expect(tester.state<TillPageState>(find.byType(TillPage)).mode, TillMode.paying);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('expired stock asks to be sold with a reason; the safe answer is first', (tester) async {
    final (db, c) = await open(tester, (db) {
      db.setSetting('stock.allow_expired', true);
      db.setSetting('stock.sell_below_zero', false);
    });
    // Prednisolone has an expired batch of 15 besides 40 in date
    c.read(cartProvider.notifier).set(const Cart().add(hit(db, 'Prednisolone 5 mg'), 42));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await settle(tester);
    expect(find.text('Sell expired stock?'), findsOneWidget);
    expect(find.text('2 strips of Prednisolone 5 mg'), findsOneWidget);
    final sellIt = find.widgetWithText(FilledButton, 'Sell expired');
    expect(tester.widget<FilledButton>(sellIt).onPressed, isNull, reason: 'a reason first');
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), 'Doctor agreed');
    await tester.pump();
    await tester.tap(sellIt);
    await settle(tester);
    expect(c.read(cartProvider).expiredReason, 'Doctor agreed');
    await tester.pump(const Duration(seconds: 10));
  });
}
