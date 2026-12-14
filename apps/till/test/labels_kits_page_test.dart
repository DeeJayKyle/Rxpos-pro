import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/kits.dart';
import 'package:rxpos_pro/data/labels.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/label_face.dart';
import 'package:rxpos_pro/ui/stock/labels_page.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  final today = dayOf(now);

  Future<(AppDatabase, ProviderContainer, Session, List<String>)> open(WidgetTester tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final owner = SampleData.firstSession(db, role: 'owner');
    String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
    final qc = Purchasing(db).saveSupplier(owner, name: 'Quality Chemicals', now: now);
    Purchasing(db).receive(owner, Delivery(supplierId: qc, invoiceDate: today, lines: [
      ReceiveLine(productId: idOf('Paracetamol 500 mg'), packs: 10, total: 500, expiry: '2029-06-30', newPrice: 1200),
      ReceiveLine(productId: idOf('Cetirizine 10 mg'), packs: 10, total: 1200, expiry: '2028-03-31', newPrice: 1800),
    ]), now: now);
    Kits(db).save(owner, KitInput(name: 'Diarrhoea kit', parts: [
      KitPart(productId: idOf('ORS sachet'), name: 'ORS sachet', qty: 3),
      KitPart(productId: idOf('Zinc 20 mg'), name: 'Zinc 20 mg', qty: 10),
    ]), now: now);
    final pdfs = <String>[];
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      labelsOutputProvider.overrideWithValue((pdf, at) async {
        pdfs.add('labels.pdf');
        return 'labels.pdf';
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    return (db, c, owner, pdfs);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('changed prices are added in one click, shown at real size in each layout, and cleared by printing', (tester) async {
    final (db, c, _, pdfs) = await open(tester);
    c.read(pageProvider.notifier).open('stock.labels');
    await settle(tester);
    await tester.tap(find.text('Prices changed since the last print (2)'));
    await settle(tester);
    expect(find.text('Paracetamol 500 mg'), findsWidgets);
    expect(find.byType(LabelFace), findsNWidgets(2));
    final face = tester.getSize(find.byType(LabelFace).first);
    expect(face.width, closeTo(50 * realPxPerMm, 0.5), reason: 'a 50 × 30 mm label at real size');
    expect(face.height, closeTo(30 * realPxPerMm, 0.5));
    for (final l in LabelLayout.values) {
      await tester.tap(find.text(l.title));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: l.title);
    }
    expect(db.setting('labels.layout'), 'barcode');
    await tester.tap(find.text(LabelSize.sheet.title));
    await settle(tester);
    expect(find.byType(LabelSheet), findsOneWidget);
    await tester.ensureVisible(find.text('See the sheet larger'));
    await tester.pump();
    await tester.tap(find.text('See the sheet larger'));
    await settle(tester);
    expect(find.byType(LabelSheet), findsNWidgets(2));
    await tester.tap(find.text('Close'));
    await settle(tester);
    await tester.ensureVisible(find.text('Make the labels'));
    await tester.pump();
    await tester.tap(find.text('Make the labels'));
    await settle(tester);
    expect(pdfs, hasLength(1));
    expect(find.textContaining('Prices changed since the last print'), findsNothing, reason: 'printed, so up to date');
    expect(ShelfLabels(db).priceChanged(), isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('each kit says how many can be made and which part runs out first', (tester) async {
    final (db, c, _, _) = await open(tester);
    c.read(pageProvider.notifier).open('stock.kits');
    await settle(tester);
    expect(find.text('Runs out first'), findsOneWidget, reason: 'the column');
    final k = Kits(db).list(today).single;
    expect(find.text('  ${k.info.runsOutFirst}'), findsOneWidget);
    await tester.tap(find.text('Diarrhoea kit'));
    await settle(tester);
    expect(find.text('Runs out first'), findsOneWidget, reason: 'the tag on the part in the panel; the column hides');
    expect(find.textContaining('enough for ${k.info.canMake}'), findsOneWidget);
    expect(Catalog(db).byId(k.id, today), isNotNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
