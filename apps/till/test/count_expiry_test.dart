import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insights.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shelves.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/expiry_timeline.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;
  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  test('a count by shelf walks A1, A2, A3, B1 … then named places, then medicines with no shelf, and keeps progress', () {
    db.execute("UPDATE product SET shelf = 'Fridge' WHERE name = 'Cough syrup 100 ml'");
    db.execute("UPDATE product SET shelf = '' WHERE name = 'Surgical gloves'");
    db.execute("UPDATE product SET shelf = 'a 10' WHERE name = 'Vitamin C 500 mg'");
    final control = StockControl(db);
    final id = control.startCount(owner, name: 'Whole shop', now: now);
    final shelves = countByShelf(db, id);
    final keys = shelves.map((s) => s.label).toList();
    expect(keys.first, 'A1');
    expect(keys.indexOf('A2'), lessThan(keys.indexOf('A3')));
    expect(keys.indexOf('A3'), lessThan(keys.indexOf('A10')), reason: 'by number, not by letters');
    expect(keys.indexOf('A10'), lessThan(keys.indexOf('B1')));
    expect(keys.sublist(keys.length - 2), ['Fridge', 'No shelf']);
    final a1 = shelves.first;
    expect(a1.medicines.map((m) => m.name), containsAll(['Paracetamol 500 mg', 'Ibuprofen 400 mg']));
    expect(a1.counted, 0);
    expect(a1.done, isFalse);
    for (final m in a1.medicines) {
      for (final b in m.batches) {
        control.enter(owner, id, b.id, b.qty, now: now);
      }
    }
    final again = countByShelf(db, id);
    expect(again.first.done, isTrue);
    expect(again.first.counted, a1.batches);
    expect(again[1].counted, 0);
  });

  test('expiry by month: what has expired, then this month and the next eleven, empty months kept', () {
    final rows = StockControl(db).expiring('9999-12-31');
    final months = expiryMonths(rows, today);
    expect(months, hasLength(13));
    expect(months.first.month, isNull);
    expect(months[1].month, DateTime(2026, 12));
    expect(months.last.month, DateTime(2027, 11));
    final inYear = rows.where((r) => r.expiry.compareTo('2027-12') < 0).toList();
    expect(months.fold(0, (a, m) => a + m.rows.length), inYear.length, reason: 'later expiries fall outside the twelve months');
    expect(months.first.rows.every((r) => r.expiry.compareTo(today) < 0), isTrue);
  });

  test('a till line sells from the batch that expires first; two lines of one medicine take in turn', () {
    final para = idOf('Paracetamol 500 mg');
    final qc = Purchasing(db).saveSupplier(owner, name: 'QC', now: now);
    Purchasing(db).receive(owner, Delivery(supplierId: qc, invoiceDate: today, lines: [
      ReceiveLine(productId: para, packs: 5, total: 250, expiry: '2027-02-28'),
    ]), now: now);
    final batches = db.select("SELECT expiry, qty FROM batch WHERE product_id = ? AND qty > 0 ORDER BY expiry", [para]);
    final firstExpiry = batches.first['expiry'] as String;
    final firstQty = batches.first['qty']! as int;
    expect(firstExpiry, '2027-02-28', reason: 'the new batch expires soonest');
    final c = Catalog(db);
    final takes = c.takesFrom([(para, 3), (para, 4), (idOf('Amoxil 500 mg'), 2), ('kit', 0)], today);
    expect(takes[0], [('2027-02-28', 3)]);
    expect(takes[1], [('2027-02-28', firstQty - 3), (batches[1]['expiry'], 4 - (firstQty - 3))], reason: 'the second line takes after the first');
    expect(takes[2], isEmpty, reason: 'no stock');
    expect(takes[3], isEmpty);
  });

  Future<ProviderContainer> open(WidgetTester tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    return c;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a blind count, shelf by shelf: progress moves, the next shelf is offered, the figures show only at posting', (tester) async {
    final c = await open(tester);
    c.read(pageProvider.notifier).open('stock.count');
    await settle(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue, reason: 'blind is the default');
    await tester.tap(find.text('Start a count'));
    await settle(tester);
    expect(find.text('Shelf by shelf'), findsOneWidget);
    expect(find.textContaining(' · system '), findsNothing, reason: 'blind');
    final id = StockControl(db).openCount()!.id;
    final a1 = countByShelf(db, id).first;
    final boxes = find.byType(TextFormField);
    expect(boxes, findsNWidgets(a1.batches));
    for (var i = 0; i < a1.batches; i++) {
      await tester.enterText(boxes.at(i), i == 0 ? '1' : '${a1.medicines.expand((m) => m.batches).elementAt(i).qty}');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await settle(tester);
    }
    expect(find.textContaining('${a1.batches} of '), findsWidgets);
    expect(find.text('Next: shelf A2'), findsOneWidget);
    await tester.tap(find.text('Next: shelf A2'));
    await settle(tester);
    expect(find.text('Shelf A2'), findsOneWidget);
    await tester.tap(find.text('Post the count'));
    await settle(tester);
    expect(find.text('The system figures, now the counting is done:'), findsOneWidget);
    expect(find.textContaining('counted 1, system'), findsOneWidget);
    await tester.tap(find.text('Keep counting'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the expiry timeline has a bar a month, and a bar lists its batches', (tester) async {
    final c = await open(tester);
    c.read(pageProvider.notifier).open('stock.expiry');
    await settle(tester);
    await tester.tap(find.byTooltip('Timeline: value expiring each month'));
    await settle(tester);
    expect(find.byType(ExpiryTimeline), findsOneWidget);
    expect(find.text('Already expired'), findsOneWidget);
    expect(find.text('Next 12 months'), findsOneWidget);
    await tester.tap(find.text('Expired'));
    await settle(tester);
    expect(find.textContaining('Already expired · '), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a till line shows the expiry it sells from', (tester) async {
    final c = await open(tester);
    final para = Catalog(db).byId(idOf('Paracetamol 500 mg'), today)!;
    c.read(cartProvider.notifier).set(const Cart().add(para, 2));
    await settle(tester);
    final e = para.nextExpiry!;
    expect(find.text('Exp ${e.substring(5, 7)}/${e.substring(2, 4)}'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
