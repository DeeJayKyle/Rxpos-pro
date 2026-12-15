import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/report_summary.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shelves.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/pdf_output.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/pins.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Batch 59: Stock Count and Shelves grouped as Inventory is, the line on the other reports, and Pin this page and
/// Print this page in the page menu (RxPOS src/medgroups.tsx, src/reportSummary.ts, App.tsx; docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 9);
  late AppDatabase db;
  late Session owner;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  test('a stock count can be walked by therapeutic area, class or form instead of shelf', () {
    final id = StockControl(db).startCount(owner, name: 'December count', now: now);
    final byShelf = countByShelf(db, id);
    final byArea = countByShelf(db, id, by: 'area');
    expect(byArea.every((g) => !g.isShelf), isTrue);
    expect(byShelf.every((g) => g.isShelf), isTrue);
    expect(byArea.first.label, 'Anti-infectives', reason: 'areas in their set order');
    expect(byArea.expand((g) => g.medicines).length, byShelf.expand((g) => g.medicines).length, reason: 'every medicine, once');
    expect(byArea.fold(0, (a, g) => a + g.batches), byShelf.fold(0, (a, g) => a + g.batches));
    final forms = countByShelf(db, id, by: 'form').map((g) => g.label).toList();
    expect(forms, contains('Tablets'));
    final classes = countByShelf(db, id, by: 'drugClass').map((g) => g.label).toList();
    expect(classes, contains('Antibiotics'), reason: 'the medicine\'s own category wins');
    final first = byArea.first.medicines.map((m) => m.name).toList();
    expect(first, [...first]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())), reason: 'by name in a group');
  });

  test('purchases, expenses, products and lines have their own line', () {
    expect(purchasesSummary(bought: 2400000, topSupplier: 'Abacus Pharma'), 'UGX 2,400,000 bought, most from Abacus Pharma.');
    expect(purchasesSummary(bought: 0), 'No deliveries received in these dates.');
    expect(expensesSummary(spent: 450000, topCategory: 'Rent'), 'UGX 450,000 spent; Rent the largest.');
    expect(expensesSummary(spent: 0), 'No expenses in these dates.');
    expect(productsSummary(topProduct: 'Paracetamol 500 mg', share: 12), 'Paracetamol 500 mg sold most: 12% of the sales.');
    expect(productsSummary(), 'Nothing sold in these dates.');
    expect(linesSummary(1), '1 medicine line sold in these dates.');
    expect(linesSummary(0), 'Nothing sold in these dates.');
  });

  testWidgets('Pin this page puts it at the top of the menu; Print this page saves a PDF; Shelves and reports group and say',
      (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final saved = <(String, String, Uint8List)>[];
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      pdfOutputProvider.overrideWithValue((folder, name, pdf) async {
        saved.add((folder, name, pdf));
        return 'Documents/RxPos Pro $folder/$name';
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('stock.shelves');
    await settle();
    await tester.tap(find.byKey(const Key('medicine-order')));
    await settle();
    await tester.tap(find.text('Therapeutic area').last);
    await settle();
    expect(find.text('Anti-infectives'), findsOneWidget);

    // Pin it from the page menu (a right click on the page's own space).
    await tester.tapAt(tester.getTopLeft(find.text('Shelves').last) + const Offset(400, 0), buttons: kSecondaryButton);
    await settle();
    await tester.tap(find.text('Pin this page'));
    await settle();
    expect(c.read(pinsProvider), ['stock.shelves']);
    expect(db.setting('till.pins'), ['stock.shelves'], reason: 'kept on this till');
    expect(find.text('PINNED'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/126-pinned-shelves-by-area.png'));
    autoUpdateGoldenFiles = false;

    c.read(pageProvider.notifier).open('reports.dashboard');
    await settle();
    await tester.tap(find.text('Shelves').first);
    await settle();
    expect(c.read(pageProvider), 'stock.shelves', reason: 'the pinned row opens the page');

    // Print this page.
    await tester.tapAt(tester.getTopLeft(find.text('Shelves').last) + const Offset(400, 0), buttons: kSecondaryButton);
    await settle();
    expect(find.text('Unpin this page'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Print this page'));
      for (var i = 0; i < 40 && saved.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    await settle();
    expect(saved.single.$1, 'pages');
    expect(saved.single.$2, startsWith('Shelves '));
    expect(String.fromCharCodes(saved.single.$3.take(5)), '%PDF-');

    for (final (page, start) in [
      ('reports.lines', ''),
      ('money.expenses', 'No expenses in these dates.'),
    ]) {
      c.read(pageProvider.notifier).open(page);
      await settle();
      expect(find.byKey(const Key('report-line')), findsOneWidget, reason: page);
      if (start.isNotEmpty) expect(find.text(start), findsOneWidget, reason: page);
    }
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
