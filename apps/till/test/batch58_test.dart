import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/drug_class.dart';
import 'package:rxpos_pro/data/report_summary.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Batch 58: medicines sorted and grouped by drug class, therapeutic area, form or shelf, and the plain line each
/// report opens with (RxPOS src/drugclass.ts, src/medgroups.tsx, src/reportSummary.ts; docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 9);

  test('the class comes from the generic name, then the name; the medicine\'s own category wins', () {
    expect(drugClassOf(generic: 'Amoxicillin', name: 'Amoxil 500 mg'), ('Penicillins', 'Anti-infectives'));
    expect(drugClassOf(name: 'Ceftriaxone 1 g injection'), ('Cephalosporins', 'Anti-infectives'));
    expect(drugClassOf(name: 'Coartem 20/120', generic: 'Artemether/Lumefantrine'), ('Antimalarials', 'Antimalarials'));
    expect(drugClassOf(name: 'Panadol Extra'), ('Analgesics & antipyretics', 'Pain, fever & inflammation'));
    expect(drugClassOf(name: 'ORS sachets'), ('Oral rehydration & zinc', 'Fluids & electrolytes'));
    expect(drugClassOf(name: 'Doctors gloves'), ('Medical supplies', 'Medical supplies'), reason: 'glove, not "ors" inside a word');
    expect(drugClassOf(name: 'Mystery syrup'), (unclassified, otherArea));
    expect(drugClassOf(name: 'Amoxicillin 250 mg', category: 'Antibiotics'), ('Antibiotics', 'Anti-infectives'));
    expect(drugClassOf(name: 'Something', category: 'Statins'), ('Statins', 'Cardiovascular'), reason: 'a class name typed as the category');
    expect(drugClassOf(name: 'Amoxicillin', category: 'Odd shelf'), ('Odd shelf', 'Anti-infectives'), reason: 'the area from the name');
  });

  test('groups: areas in their set order, the "no group" ones last, medicines by name', () {
    Groupable m(String name, {String form = '', String shelf = ''}) => (name: name, generic: '', category: '', form: form, shelf: shelf);
    final list = [m('Zinc tablets'), m('Mystery syrup'), m('Amoxicillin 500 mg'), m('Ampicillin 250 mg'), m('Paracetamol 500 mg')];
    final byArea = groupMedicines(list, 'area', (g) => g);
    expect(byArea.map((g) => g.$1), ['Anti-infectives', 'Pain, fever & inflammation', 'Vitamins, minerals & nutrition', 'Other']);
    expect(byArea.first.$2.map((g) => g.name), ['Amoxicillin 500 mg', 'Ampicillin 250 mg']);
    final byShelf = groupMedicines([m('B', shelf: 'A2'), m('A'), m('C', shelf: 'A1')], 'shelf', (g) => g);
    expect(byShelf.map((g) => g.$1), ['A1', 'A2', 'No shelf']);
    expect(groupOf(m('X', form: ' Tablets '), 'form'), 'Tablets');
    expect(groupOf(m('X'), 'name'), '');
  });

  test('each report opens with one plain line', () {
    expect(salesSummary(sales: 1200000, prevSales: 1000000, receipts: 85, topProduct: 'Paracetamol 500 mg'),
        'UGX 1,200,000 from 85 sales, up 20% on the period before; Paracetamol 500 mg sold most.');
    expect(salesSummary(sales: 5000, prevSales: 0, receipts: 1), 'UGX 5,000 from 1 sale.');
    expect(salesSummary(sales: 0, prevSales: 10, receipts: 0), 'No sales in these dates.');
    expect(profitSummary(sales: 1000, profit: 250, margin: 25, prevProfit: 250), 'A profit of UGX 250 (25% of sales), level on the period before.');
    expect(profitSummary(sales: 1000, profit: -90, prevProfit: 0), 'A loss of UGX 90, the first period with figures.');
    expect(profitSummary(sales: 0, profit: 0), 'No sales in these dates, so no profit yet.');
    expect(stockSummary(stockValue: 4267900, expiredValue: 12000), 'UGX 4,267,900 of stock at cost; UGX 12,000 has expired.');
    expect(stockSummary(stockValue: 0, expiredValue: 0), 'No stock in hand.');
  });

  testWidgets('Inventory sorted by therapeutic area: headings fold; the sales report opens with its line', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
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

    c.read(pageProvider.notifier).open('stock.medicines');
    await settle();
    await tester.tap(find.byKey(const Key('medicine-order')));
    await settle();
    await tester.tap(find.text('Therapeutic area').last);
    await settle();
    final heading = find.text('Anti-infectives');
    expect(heading, findsOneWidget);
    expect(find.text('Amoxicillin 500 mg'), findsOneWidget);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/125-medicines-by-area.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(heading);
    await settle();
    expect(find.text('Amoxicillin 500 mg'), findsNothing, reason: 'folded');
    await tester.tap(heading);
    await settle();
    expect(find.text('Amoxicillin 500 mg'), findsOneWidget);

    c.read(pageProvider.notifier).open('reports.sales');
    await settle();
    expect(find.byKey(const Key('report-line')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // the order chosen stays for next time
    c.read(pageProvider.notifier).open('stock.medicines');
    await settle();
    expect(find.text('Anti-infectives'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
