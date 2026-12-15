import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/till/till_page.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  final today = dayOf(now);
  String idOf(AppDatabase db, String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;

  test('the strength in a name, made comparable', () {
    expect(Catalog.strengthOf('Amoxicillin 500 mg'), '500mg');
    expect(Catalog.strengthOf('AMOXIL 500MG caps'), '500mg');
    expect(Catalog.strengthOf('Amoxicillin 250 mg/5 ml'), '250mg/5ml');
    expect(Catalog.strengthOf('Coartem 20/120 mg'), '20/120mg');
    expect(Catalog.strengthOf('ORS sachets'), isNull);
  });

  test('a cheaper medicine is offered only when it is the same thing, and in stock', () {
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    final c = Catalog(db);
    final cheaper = c.cheaperSame(idOf(db, 'Amoxil 500 mg'), 2, today);
    expect(cheaper?.name, 'Amoxicillin 500 mg', reason: 'same generic, form, pack and strength, and 2,000 less a strip');
    expect(c.cheaperSame(idOf(db, 'Amoxicillin 500 mg'), 2, today), isNull, reason: 'nothing cheaper');
    expect(c.cheaperSame(idOf(db, 'Amoxil 500 mg'), 100000, today), isNull, reason: 'not enough in stock');
    // A different strength or form is not the same thing.
    db.execute("UPDATE product SET name = 'Amoxicillin 250 mg' WHERE name = 'Amoxicillin 500 mg'");
    expect(c.cheaperSame(idOf(db, 'Amoxil 500 mg'), 2, today), isNull);
    db.execute("UPDATE product SET name = 'Amoxicillin 500 mg', form = 'Tablets' WHERE name = 'Amoxicillin 250 mg'");
    expect(c.cheaperSame(idOf(db, 'Amoxil 500 mg'), 2, today), isNull);
    db.close();
  });

  test('swapping a line keeps the amount and directions, and drops its discount', () {
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    final c = Catalog(db);
    final dear = c.byId(idOf(db, 'Amoxil 500 mg'), today)!;
    final cheap = c.byId(idOf(db, 'Amoxicillin 500 mg'), today)!;
    final cart = const Cart().add(dear, 3).setPctOff(0, 5);
    final swapped = cart.swapLine(0, cheap);
    expect(swapped.lines.single.name, 'Amoxicillin 500 mg');
    expect(swapped.lines.single.units, 3);
    expect(swapped.lines.single.pctOff, 0);
    expect(swapped.figures.total, 3 * 3000);
    db.close();
  });

  Future<(AppDatabase, ProviderContainer)> open(WidgetTester tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    return (db, ProviderScope.containerOf(tester.element(find.byType(Shell))));
  }

  testWidgets('a line\'s quantity and price change in place; Esc puts them back; too low a price is refused', (tester) async {
    final (db, c) = await open(tester);
    final p = Catalog(db).byId(idOf(db, 'Amoxicillin 500 mg'), today)!;
    c.read(cartProvider.notifier).set(const Cart().add(p, 1));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('line qty')), '3');
    await tester.enterText(find.byKey(const ValueKey('line price')), '2,700');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final line = c.read(cartProvider).lines.single;
    expect(line.qty, 3);
    expect(line.pctOff, 10, reason: '2,700 is 10% off 3,000');
    // Esc puts the boxes back without a change.
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('line qty')), '9');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(c.read(cartProvider).lines.single.qty, 3);
    expect(find.byKey(const ValueKey('line qty')), findsNothing);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, tester.state<TillPageState>(find.byType(TillPage)).searchFocus,
        reason: 'the keys go back to the till\'s search');
    // Far below the cashier's limit is refused, and said why.
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('line price')), '500');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.textContaining('your limit is'), findsOneWidget);
    expect(c.read(cartProvider).lines.single.pctOff, 10);
    await tester.enterText(find.byKey(const ValueKey('line price')), '9,000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Higher prices are set in Medicines and prices'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // still in the box after a refusal, so Esc puts it back
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('line price')), findsNothing);
    expect(c.read(cartProvider).lines.single.pctOff, 10);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the pack switch shows on every line; the cheaper same medicine swaps in one click', (tester) async {
    final (db, c) = await open(tester);
    db.execute("INSERT INTO product_pack (id, product_id, name, size) VALUES ('pk1', ?, 'Box', 10)", [idOf(db, 'Amoxicillin 500 mg')]);
    final cat = Catalog(db);
    final dear = cat.byId(idOf(db, 'Amoxil 500 mg'), today)!;
    final packed = cat.byId(idOf(db, 'Amoxicillin 500 mg'), today)!;
    c.read(cartProvider.notifier).set(const Cart().add(packed, 1).add(dear, 2));
    await tester.pump();
    expect(find.text('Strip'), findsOneWidget, reason: 'Amoxicillin is sold by the strip or the box, on its line even when not chosen');
    expect(find.text('Box'), findsOneWidget);
    expect(find.textContaining('Cheaper: Amoxicillin 500 mg, 4,000 less'), findsOneWidget);
    await tester.tap(find.textContaining('Cheaper: Amoxicillin 500 mg'));
    await tester.pump();
    final lines = c.read(cartProvider).lines;
    expect(lines.map((l) => l.name), everyElement('Amoxicillin 500 mg'));
    expect(lines.last.units, 2);
    expect(find.textContaining('Cheaper:'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('holding a sale asks for a short name, shown on Held sales', (tester) async {
    final (db, c) = await open(tester);
    final p = Catalog(db).byId(idOf(db, 'Amoxicillin 500 mg'), today)!;
    c.read(cartProvider.notifier).set(const Cart().add(p, 2));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Hold this sale'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('hold name')), 'Lady in red');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.read(cartProvider).isEmpty, isTrue);
    expect(Sales(db).held().single.label, startsWith('Lady in red · 1 item'));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an out-of-stock result shows in-stock medicines with the same generic right under it', (tester) async {
    final (_, c) = await open(tester);
    await tester.enterText(find.byType(TextField).first, 'amoxil');
    await tester.pump();
    expect(find.text('Amoxil 500 mg'), findsOneWidget);
    expect(find.text('In stock instead of Amoxil 500 mg'), findsWidgets);
    expect(find.text('Amoxicillin 500 mg'), findsWidgets);
    // Down onto the first stand-in, Enter adds it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final line = c.read(cartProvider).lines.single;
    expect(line.name, isNot('Amoxil 500 mg'));
    expect(line.name, startsWith('Amox'));
    await tester.pump(const Duration(seconds: 6));
  });
}
