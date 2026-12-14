import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/formulations.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/table.dart' show SearchBox;

import 'support/fonts.dart';

/// Stock > Medicines as in RxPOS: Inventory, Medicine List, Quick Edit, Stock Card and Formulations, and the Dead stock tab
/// of Reorder & Dead Stock (batch 35).
void main() {
  final now = DateTime(2026, 12, 14, 9);
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  Map<String, Object?> rowOf(String id) => db.select('SELECT * FROM product WHERE id = ?', [id]).first;

  test('Quick Edit saves many medicines at once, each column under its own right, every price change audited', () {
    final owner = SampleData.firstSession(db, role: 'owner');
    final meds = Medicines(db);
    final para = idOf('Paracetamol 500 mg');
    final ibu = idOf('Ibuprofen 400 mg');
    final audits = db.select('SELECT COUNT(*) AS n FROM audit_log').first['n']! as int;
    final changes = db.select('SELECT COUNT(*) AS n FROM change_record').first['n']! as int;
    final oldCost = rowOf(para)['cost']! as int;
    final n = meds.quickSave(owner, {
      para: const QuickChange(retail: 1200, cost: 650, reorder: 30, shelf: 'A3'),
      ibu: const QuickChange(clearWholesale: true, barcode: '6001234567890'),
    }, now: now);
    expect(n, 2);
    expect(rowOf(para)['retail_price'], 1200);
    expect(rowOf(para)['cost'], 650);
    expect(rowOf(para)['reorder_level'], 30);
    expect(rowOf(para)['shelf'], 'A3');
    expect(rowOf(ibu)['wholesale_price'], isNull);
    expect(rowOf(ibu)['barcode'], '6001234567890');
    final logged = [for (final r in db.select('SELECT action, summary FROM audit_log ORDER BY rowid LIMIT -1 OFFSET ?', [audits])) '${r['action']}: ${r['summary']}'];
    expect(logged, [
      'price_change: Price of Paracetamol 500 mg changed from UGX 1,000 to UGX 1,200 (Quick Edit)',
      'cost_change: Cost of Paracetamol 500 mg changed from UGX ${shillings(oldCost)} to UGX 650 (Quick Edit)',
      'price_change: Wholesale price of Ibuprofen 400 mg changed to none (Quick Edit)',
      'quick_edit: Quick Edit: 2 medicines changed',
    ]);
    expect(db.select('SELECT COUNT(*) AS n FROM change_record').first['n']! as int, changes + 2, reason: 'each medicine goes to the cloud');

    // the same values again change nothing
    expect(() => meds.quickSave(owner, {para: const QuickChange()}), throwsA(isA<StockRefused>()));
    expect(meds.quickSave(owner, {para: const QuickChange(retail: 1200)}, now: now), 0);

    // nothing is half saved: one bad line refuses the lot
    expect(() => meds.quickSave(owner, {para: const QuickChange(retail: 1500), ibu: const QuickChange(wholesale: 999999)}),
        throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('wholesale price cannot be more'))));
    expect(rowOf(para)['retail_price'], 1200);
    expect(() => meds.quickSave(owner, {para: const QuickChange(barcode: '6001234567890')}),
        throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('already on Ibuprofen'))));
    expect(() => meds.quickSave(owner, {para: const QuickChange(reorder: -1)}), throwsA(isA<StockRefused>()));
  });

  test('a cashier may not change prices or costs in Quick Edit', () {
    final cashier = SampleData.firstSession(db);
    final para = idOf('Paracetamol 500 mg');
    expect(cashier.can('price_set'), isFalse);
    expect(() => Medicines(db).quickSave(cashier, {para: const QuickChange(retail: 1)}),
        throwsA(isA<StockRefused>()));
    expect(() => Medicines(db).quickSave(cashier, {para: const QuickChange(cost: 1)}),
        throwsA(isA<StockRefused>()));
    expect(rowOf(para)['retail_price'], 1000);
  });

  test('formulations: the standard ones, the pharmacy\'s own, counts, renaming carries the medicines, removing', () {
    final owner = SampleData.firstSession(db, role: 'owner');
    final f = Formulations(db);
    final tablets = f.list().firstWhere((x) => x.name == 'Tablets');
    expect(tablets.standard, isTrue);
    expect(tablets.medicines, db.select("SELECT COUNT(*) AS n FROM product WHERE form = 'Tablets' AND is_kit = 0").first['n']);
    f.save(owner, name: 'Pessary', description: 'Inserted, not swallowed');
    expect(f.names(), contains('Pessary'));
    expect(() => f.save(owner, name: 'pessary'), throwsA(isA<StockRefused>()));
    expect(() => f.save(owner, was: 'Tablets', name: 'Tabs'), throwsA(isA<StockRefused>()), reason: 'a standard name stays');
    final para = idOf('Paracetamol 500 mg');
    db.execute("UPDATE product SET form = 'Pessary' WHERE id = ?", [para]);
    f.save(owner, was: 'Pessary', name: 'Vaginal pessary', description: 'Inserted');
    expect(rowOf(para)['form'], 'Vaginal pessary');
    expect(f.list().firstWhere((x) => x.name == 'Vaginal pessary').medicines, 1);
    expect(f.names(), isNot(contains('Pessary')));
    expect(() => f.remove(owner, 'Vaginal pessary'), throwsA(isA<StockRefused>()), reason: 'a medicine still has it');
    db.execute("UPDATE product SET form = 'Tablets' WHERE id = ?", [para]);
    f.remove(owner, 'Vaginal pessary');
    expect(f.names(), isNot(contains('Vaginal pessary')));
    expect(() => f.save(SampleData.firstSession(db), name: 'Lozenge'), throwsA(isA<StockRefused>()), reason: 'a cashier may not');
  });

  test('the Medicines entry holds RxPOS\'s tabs in its order; Reorder & Dead Stock holds the dead stock', () {
    final owner = SampleData.firstSession(db, role: 'owner');
    final medicines = visibleSections(owner).firstWhere((s) => s.title == 'Medicines');
    expect([for (final p in medicines.pages) p.title], ['Inventory', 'Medicine List', 'Quick Edit', 'Stock Card', 'Formulations', 'Tidy Names']);
    expect([for (final p in medicines.pages) if (p.tab) p.title], ['Inventory', 'Medicine List', 'Quick Edit', 'Stock Card', 'Formulations']);
    final reorder = visibleSections(owner).firstWhere((s) => s.title == 'Reorder & Dead Stock');
    expect([for (final p in reorder.pages) p.title], ['Reorder suggestions', 'Dead stock', 'Purchase orders']);
  });

  testWidgets('the Medicines tabs open, Quick Edit saves what was typed, the stock card lists every movement', (tester) async {
    await loadFonts();
    autoUpdateGoldenFiles = true; // pictures to look at, never a comparison
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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

    c.read(pageProvider.notifier).open('stock.list');
    await settle();
    final tabs = find.byType(HubTabs);
    for (final t in ['Inventory', 'Medicine List', 'Quick Edit', 'Stock Card', 'Formulations']) {
      expect(find.descendant(of: tabs, matching: find.text(t)), findsOneWidget, reason: t);
    }
    expect(find.text('Medicine List'), findsWidgets);
    expect(find.text('Formulation'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/108-medicine-list.png'));

    c.read(pageProvider.notifier).open('stock.quickedit');
    await settle();
    final para = idOf('Paracetamol 500 mg');
    await tester.enterText(find.descendant(of: find.byType(SearchBox), matching: find.byType(TextField)), 'Paracetamol');
    await settle();
    await tester.enterText(find.byKey(Key('qe-$para-retail')), '1100');
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
    expect(find.text('Save 1 change'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/109-quick-edit.png'));
    await tester.tap(find.byKey(const Key('qe-save')));
    await settle();
    expect(rowOf(para)['retail_price'], 1100);
    expect(find.text('Save changes'), findsOneWidget);

    c.read(pageProvider.notifier).open('stock.card');
    await settle();
    await tester.enterText(find.descendant(of: find.byType(SearchBox), matching: find.byType(TextField)), 'Paracetamol');
    await settle();
    await tester.tap(find.text('Paracetamol 500 mg').first);
    await settle();
    for (final h in ['Date', 'Type', 'Batch', 'Reference', 'By', 'In', 'Out', 'Balance']) {
      expect(find.text(h), findsWidgets, reason: h);
    }
    expect(find.text('In stock here'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/110-stock-card.png'));

    c.read(pageProvider.notifier).open('stock.formulations');
    await settle();
    expect(find.text('Capsules'), findsWidgets);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/111-formulations.png'));

    c.read(pageProvider.notifier).open('stock.dead');
    await settle();
    expect(find.text('Money tied up'), findsOneWidget);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = false;
    await tester.pump(const Duration(seconds: 10));
  });
}
