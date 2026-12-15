import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/delivery_check.dart';
import 'package:rxpos_pro/data/delivery_drafts.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Batch 57: a delivery checked by scanning each pack against its order lists what is short, over and not on the order
/// before it is saved (RxPOS's delivery check; docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 9);
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    db.execute("INSERT INTO supplier (id, name, updated_at) VALUES ('sup-1', 'Test Supplies', 0)");
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;

  test('short, over and not on the order; nothing when no pack was scanned or all match', () {
    const short = ScannedLine(name: 'Paracetamol 500 mg', onOrder: true, packs: 5, scanned: 3);
    const over = ScannedLine(name: 'Amoxicillin 500 mg', onOrder: true, packs: 2, scanned: 3);
    const extra = ScannedLine(name: 'ORS sachets', onOrder: false, packs: 1, scanned: 1);
    const right = ScannedLine(name: 'Cetirizine 10 mg', onOrder: true, packs: 4, scanned: 4);
    expect(scanCheck([short, over, extra, right]), [
      'Paracetamol 500 mg: 3 of 5 packs scanned, 2 short. Is a carton missing?',
      'Amoxicillin 500 mg: 3 scanned, more than the 2 packs on the line.',
      'ORS sachets: 1 pack scanned, not on the purchase order.',
    ]);
    expect(scanCheck([right]), isEmpty);
    expect(scanCheck([const ScannedLine(name: 'Paracetamol 500 mg', onOrder: true, packs: 5, scanned: 0)]), isEmpty,
        reason: 'checked by eye: no scan, nothing to say');
  });

  testWidgets('Add Stock shows the scan check before saving, and a draft keeps the packs scanned', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final owner = SampleData.firstSession(db, role: 'owner');
    DeliveryDrafts(db).save(owner, {
      'supplierId': 'sup-1', 'invoiceNo': 'INV-90', 'invoiceDate': '2026-12-15', 'paid': '0', 'paidWith': 'cash', 'note': '',
      'invoiceTotal': '', 'orderId': 'po-1', 'orderNumber': 'PO-1',
      'lines': [
        {'productId': idOf('Paracetamol 500 mg'), 'name': 'Paracetamol 500 mg', 'packs': '5', 'size': '10', 'total': '35,000',
          'batch': 'B9', 'expiry': '06/2029', 'price': '', 'ordered': 50, 'scanned': 3},
      ],
    }, now: now);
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
    await tester.tap(find.text('INV-90'));
    await settle();
    expect(c.read(pageProvider), 'stock.receive');
    expect(find.textContaining('3 checked'), findsOneWidget, reason: 'the draft kept the packs scanned');

    await tester.ensureVisible(find.byType(Checkbox).last);
    await tester.tap(find.byType(Checkbox).last);
    await settle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isTrue);
    await tester.tap(find.text('Save delivery'));
    await settle();
    expect(find.text('Look at these before saving'), findsOneWidget);
    expect(find.text('• Paracetamol 500 mg: 3 of 5 packs scanned, 2 short. Is a carton missing?'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/124-delivery-scan-check.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.text('Go back'));
    await settle();
    expect(DeliveryDrafts(db).list(owner), hasLength(1), reason: 'not saved: the draft is still there');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
