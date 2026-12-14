import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/delivery_drafts.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Purchase History > Drafts as in RxPOS: an unfinished delivery is kept, carried on with, or discarded; stock never
/// moves until the delivery itself is saved (batch 36).
void main() {
  final now = DateTime(2026, 12, 14, 9);
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stockOf(String id) => db.select('SELECT COALESCE(SUM(qty), 0) AS n FROM batch WHERE product_id = ?', [id]).first['n']! as int;
  Map<String, Object?> data(String productId) => {
        'supplierId': null, 'invoiceNo': 'INV-77', 'invoiceDate': '2026-12-14', 'paid': '0', 'paidWith': 'cash', 'note': '',
        'invoiceTotal': '', 'orderId': null, 'orderNumber': '',
        'lines': [
          {'productId': productId, 'name': 'Paracetamol 500 mg', 'packs': '5', 'size': '10', 'total': '35,000', 'batch': 'B9', 'expiry': '06/2029', 'price': '', 'ordered': null},
        ],
      };

  test('a draft is kept, seen by its owner and supervisors, saved over, and discarded into the audit log', () {
    final owner = SampleData.firstSession(db, role: 'owner');
    final cashier = SampleData.firstSession(db);
    final para = idOf('Paracetamol 500 mg');
    final before = stockOf(para);
    final drafts = DeliveryDrafts(db);
    final id = drafts.save(owner, data(para), now: now);
    expect(stockOf(para), before, reason: 'a draft does not move stock');
    final d = drafts.list(owner).single;
    expect(d.lines.single['batch'], 'B9');
    expect(d.total, 35000);
    expect(d.invoiceNo, 'INV-77');
    expect(drafts.list(cashier), isEmpty, reason: 'a cashier sees only their own');
    expect(drafts.save(owner, {...data(para), 'invoiceNo': 'INV-78'}, id: id, now: now), id);
    expect(drafts.list(owner).single.invoiceNo, 'INV-78');
    expect(() => drafts.remove(cashier, id, discarded: true), throwsArgumentError);
    drafts.remove(owner, id, discarded: true, now: now);
    expect(drafts.list(owner), isEmpty);
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'delivery_draft_discard'").single['summary'], contains('1 line'));
  });

  testWidgets('Purchase History > Drafts carries a draft back into Add Stock', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final owner = SampleData.firstSession(db, role: 'owner');
    DeliveryDrafts(db).save(owner, data(idOf('Paracetamol 500 mg')), now: now);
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
    c.read(pageProvider.notifier).open('stock.purchases');
    await settle();
    await tester.tap(find.text('Drafts (1)'));
    await settle();
    expect(find.text('INV-77'), findsOneWidget);
    await tester.tap(find.text('INV-77'));
    await settle();
    expect(c.read(pageProvider), 'stock.receive');
    expect(find.text('Paracetamol 500 mg'), findsWidgets);
    expect(find.widgetWithText(TextField, 'B9'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'INV-77'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
