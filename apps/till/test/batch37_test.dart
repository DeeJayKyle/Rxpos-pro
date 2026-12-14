import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/kits.dart';
import 'package:rxpos_pro/data/money.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/adjust_dialog.dart';
import 'package:rxpos_pro/ui/stock/supplier_returns_page.dart' show returnsOutputProvider;

import 'support/fonts.dart';

/// Batch 37: what the RxPOS audit found missing (see docs/RXPOS_AUDIT.md).
void main() {
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int one(String sql, [List<Object?> a = const []]) => db.select(sql, a).first.values.first! as int;

  test('Delete kit takes it off the list and the till, keeps its history and is audited', () {
    final kits = Kits(db);
    final id = kits.save(owner, KitInput(name: 'Malaria kit', parts: [
      KitPart(productId: idOf('Paracetamol 500 mg'), name: 'Paracetamol 500 mg', qty: 2),
    ]), now: now);
    expect(kits.list(today).map((k) => k.name), contains('Malaria kit'));
    kits.delete(owner, id, now: now);
    expect(kits.list(today).map((k) => k.name), isNot(contains('Malaria kit')));
    expect(one('SELECT deleted FROM kit WHERE product_id = ?', [id]), 1);
    expect(one('SELECT active FROM product WHERE id = ?', [id]), 0);
    expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'kit_delete'"), 1);
  });

  test('Debtors payment history lists what customers paid, newest first', () {
    final c = db.select('SELECT id, name FROM customer ORDER BY name LIMIT 1').first;
    final customer = Customer(c['id']! as String, c['name']! as String);
    final p = Catalog(db).search('Paracetamol 500 mg', today).firstWhere((x) => x.name == 'Paracetamol 500 mg');
    final cart = const Cart().add(p, 5).copyWith(customer: customer);
    Sales(db).complete(
        cart: cart,
        tender: Tender(cart.figures.total, [PaymentPart(PayMethod.credit, cart.figures.total)]),
        session: owner,
        settings: const Settings(),
        now: now);
    final before = Money(db).paymentHistory(received: true).length;
    Customers(db).pay(owner, customerId: customer.id, amount: 2000, method: 'mobile_money', now: now.add(const Duration(minutes: 5)));
    final history = Money(db).paymentHistory(received: true);
    expect(history.length, before + 1);
    expect(history.first.name, customer.name);
    expect(history.first.amount, 2000);
    expect(history.first.kind, 'customer');
  });

  test('Stock by formulation adds up to the stock worth at cost', () {
    final (cost, _, _) = Medicines(db).stockValue();
    final forms = Reports(db).stockByFormulation();
    expect(forms, isNotEmpty);
    expect(forms.fold<int>(0, (a, f) => a + f.$2), cost);
  });

  testWidgets('Sales History ticks sales for Print receipts and Export; Count / adjust takes a physical count', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final p = Catalog(db).search('Paracetamol 500 mg', today).firstWhere((x) => x.name == 'Paracetamol 500 mg');
    for (var i = 0; i < 2; i++) {
      final cart = const Cart().add(p, 1);
      Sales(db).complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner,
          settings: const Settings(),
          now: now.add(Duration(minutes: i)));
    }
    final exported = <String>[];
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now.add(const Duration(hours: 1))),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      returnsOutputProvider.overrideWithValue((name, csv) async {
        exported.add(csv);
        return name;
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('sales.history');
    await settle();
    expect(find.text('Status'), findsOneWidget);
    expect(find.byKey(const Key('sales-bulk-bar')), findsNothing);
    final boxes = find.byType(Checkbox);
    expect(boxes, findsNWidgets(2));
    await tester.tap(boxes.first);
    await tester.tap(boxes.last);
    await settle();
    expect(find.text('2 sales ticked'), findsOneWidget);
    expect(find.text('Print receipts'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/113-sales-history-ticked.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.text('Export'));
    await settle();
    expect(exported, hasLength(1));
    expect(exported.single.trim().split('\n'), hasLength(3), reason: 'a heading and the two ticked sales');
    await tester.tap(find.text('Clear'));
    await settle();
    expect(find.byKey(const Key('sales-bulk-bar')), findsNothing);

    // Count / adjust opens on Physical count, filled with what the till holds.
    final id = idOf('Paracetamol 500 mg');
    final held = one('SELECT SUM(qty) FROM batch WHERE product_id = ?', [id]);
    final shell = tester.element(find.byType(Shell));
    showAdjust(shell, shell as WidgetRef, id);
    await settle();
    expect(find.text('Physical count'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    final counted = find.widgetWithText(TextField, 'Counted');
    expect(counted, findsWidgets);
    final first = tester.widget<TextField>(counted.first).controller!.text;
    await tester.enterText(counted.first, '${int.parse(first) - 3}');
    await tester.pump();
    await tester.tap(find.text('Save adjustment'));
    await settle();
    expect(one('SELECT SUM(qty) FROM batch WHERE product_id = ?', [id]), held - 3);
    expect(one("SELECT COUNT(*) FROM stock_movement WHERE product_id = ? AND kind = 'adjust'", [id]), greaterThan(0));
    expect(one("SELECT COUNT(*) FROM stock_adjust WHERE reason = 'Correction' AND note = 'Physical count'"), greaterThan(0));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
