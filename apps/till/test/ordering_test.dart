import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/orders.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  final today = dayOf(now);

  /// The app as the owner, with two suppliers who last delivered three medicines that are now under their reorder level.
  Future<(AppDatabase, ProviderContainer, Session)> open(WidgetTester tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final owner = SampleData.firstSession(db, role: 'owner');
    String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
    final buying = Purchasing(db);
    final qc = buying.saveSupplier(owner, name: 'Quality Chemicals', now: now);
    final ab = buying.saveSupplier(owner, name: 'Abacus Pharma', now: now);
    final earlier = now.subtract(const Duration(days: 20));
    void deliver(String s, String name, int total) => buying.receive(owner,
        Delivery(supplierId: s, invoiceDate: dayOf(earlier), lines: [ReceiveLine(productId: idOf(name), packs: 10, total: total, expiry: '2029-06-30')]),
        now: earlier);
    deliver(qc, 'Paracetamol 500 mg', 400);
    deliver(qc, 'Cetirizine 10 mg', 1200);
    deliver(ab, 'Zinc 20 mg', 800);
    db.execute("UPDATE product SET reorder_level = 1000 WHERE name IN ('Paracetamol 500 mg', 'Cetirizine 10 mg', 'Zinc 20 mg')");
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    return (db, c, owner);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('only ticked lines of the reorder list are ordered, after a preview by supplier', (tester) async {
    final (db, c, _) = await open(tester);
    c.read(pageProvider.notifier).open('stock.reorder');
    await settle(tester);
    expect(find.text('Make purchase orders'), findsOneWidget, reason: 'every line is ticked at first');
    await tester.tap(find.text('Zinc 20 mg'));
    await settle(tester);
    expect(find.textContaining('ticked line'), findsOneWidget);
    await tester.tap(find.textContaining('ticked line'));
    await settle(tester);
    expect(find.text('Quality Chemicals'), findsWidgets);
    expect(find.text('Abacus Pharma'), findsNothing, reason: 'the unticked line leaves its supplier out');
    expect(find.text('Expected'), findsOneWidget);
    await tester.tap(find.text('Make 1 order'));
    await settle(tester);
    final made = PurchaseOrders(db).list();
    expect(made.single.supplier, 'Quality Chemicals');
    expect(PurchaseOrders(db).lines(made.single.id).map((l) => l.name), containsAll(['Paracetamol 500 mg', 'Cetirizine 10 mg']));
    expect(PurchaseOrders(db).lines(made.single.id).map((l) => l.name), isNot(contains('Zinc 20 mg')));
    // The ordered lines are on order now; Zinc still needs ordering and is ticked again.
    expect(find.text('Make purchase orders'), findsOneWidget);
    await tester.tap(find.text('Untick all'));
    await settle(tester);
    expect(tester.widget<FilledButton>(find.ancestor(of: find.textContaining('ticked line'), matching: find.byType(FilledButton))).onPressed, isNull);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('an order shows its steps, and a part received one offers to order the rest', (tester) async {
    final (db, c, owner) = await open(tester);
    final orders = PurchaseOrders(db);
    final qc = db.select("SELECT id FROM supplier WHERE name = 'Quality Chemicals'").single['id']! as String;
    String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
    final (id, number) = orders.create(owner, qc, [OrderLineInput(idOf('Paracetamol 500 mg'), 100, 40), OrderLineInput(idOf('Cetirizine 10 mg'), 50, 120)],
        now: now.subtract(const Duration(days: 3)));
    orders.markSent(owner, id, now: now.subtract(const Duration(days: 2)));
    Purchasing(db).receive(owner, Delivery(supplierId: qc, invoiceDate: today, orderId: id,
        lines: [ReceiveLine(productId: idOf('Paracetamol 500 mg'), packs: 100, total: 4000, expiry: '2029-06-30')]), now: now);
    c.read(pageProvider.notifier).open('stock.orders');
    await settle(tester);
    await tester.tap(find.text('Received'));
    await settle(tester);
    expect(find.text('Part received'), findsOneWidget);
    await tester.tap(find.text(number));
    await settle(tester);
    for (final step in ['Made', 'Sent', 'Received in full']) {
      expect(find.text(step), findsOneWidget, reason: step);
    }
    expect(find.text('Part received'), findsNWidgets(3), reason: 'the list tag, the panel tag and the step');
    expect(find.textContaining('Cetirizine 10 mg: 0 of 50 '), findsOneWidget);
    await tester.tap(find.text('Order the rest'));
    await settle(tester);
    final rest = orders.list().single;
    expect(rest.note, 'The rest of order $number');
    expect(orders.lines(rest.id).single.qty, 50);
    await tester.pump(const Duration(seconds: 10));
  });
}
