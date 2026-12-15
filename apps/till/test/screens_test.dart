// Renders the main screens to PNG files in test/screens/, with the real fonts, so each build can be looked at
// without a Windows PC. CI uploads them with the build. They are pictures, not comparisons: this test never fails
// because a screen looks different.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/calendar.dart';
import 'package:rxpos_pro/data/crash_log.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/device_prefs.dart';
import 'package:rxpos_pro/data/help.dart';
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/kits.dart';
import 'package:rxpos_pro/data/loyalty.dart';
import 'package:rxpos_pro/data/notes.dart';
import 'package:rxpos_pro/data/orders.dart';
import 'package:rxpos_pro/data/quiz.dart';
import 'package:rxpos_pro/data/quotes.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/storage_log.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/supplier_returns.dart';
import 'package:rxpos_pro/data/team_chat.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/look.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/backup.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/sales/quiz_page.dart' show quizRandomProvider;
import 'package:rxpos_pro/ui/sales/reminders_page.dart' show linkOpenerProvider;
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/drug_info_page.dart' show drugInfoFetchProvider;
import 'package:rxpos_pro/ui/stock/labels_page.dart' show labelsToPrintProvider;
import 'package:rxpos_pro/ui/stock/receive_page.dart' show orderToReceiveProvider;
import 'package:rxpos_pro/ui/stock/storage_page.dart' show weatherFetchProvider;
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/ui/till/pay_panel.dart';

import 'support/fonts.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  autoUpdateGoldenFiles = true;

  testWidgets('screens', (tester) async {
    await loadFonts();
    // Real soft shadows in the pictures, as Windows draws them (tests draw hard bands by default).
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 13, 10, 42);
    final backupDir = Directory.systemTemp.createTempSync('rxpos-screens');
    addTearDown(() => backupDir.deleteSync(recursive: true));
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);

    Shifts(db).start(SampleData.firstSession(db), float: 50000, now: DateTime(2026, 12, 13, 8, 2));
    const PrinterSetup(mode: PrinterMode.windows, name: 'EPSON TM-T20III Receipt').save(db);
    final printer = RecordingPrinterService(printers: const [
      InstalledPrinter('EPSON TM-T20III Receipt', likely: true, isDefault: true),
      InstalledPrinter('Microsoft Print to PDF'),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(printer),
        backupFolderProvider.overrideWithValue(backupDir),
        drugInfoFetchProvider.overrideWithValue((_) async => _sampleLabel),
        weatherFetchProvider.overrideWithValue((_) async => _sampleWeather),
        linkOpenerProvider.overrideWithValue((_) async => true),
        quizRandomProvider.overrideWithValue(Random(5)),
      ],
      child: const RxPosApp(),
    ));
    await _settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));

    // 1. The menu open, on a page from the plan
    container.read(pageProvider.notifier).open('sales.customers');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/1-menu.png'));

    // 2. The till, with the sale from the approved picture and "amox" typed
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    final catalog = container.read(catalogProvider);
    final today = '2026-12-13';
    final p = {for (final n in ['Paracetamol 500 mg', 'ORS sachet', 'Cetirizine 10 mg', 'Amoxicillin 500 mg'])
      n: catalog.search(n, today).firstWhere((h) => h.name == n)};
    container.read(cartProvider.notifier).set(const Cart()
        .add(p['Paracetamol 500 mg']!, 2)
        .add(p['ORS sachet']!, 3)
        .add(p['Cetirizine 10 mg']!, 1)
        .setPctOff(2, 10)
        .add(p['Amoxicillin 500 mg']!, 2));
    await tester.enterText(find.byType(TextField).first, 'amox');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/2-till.png'));

    // 3. Pay: 20,000 cash handed over
    await tester.sendKeyEvent(LogicalKeyboardKey.escape); // clears "amox"
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await _settle(tester);
    // Amoxicillin is prescription only: the seller confirms the prescription was checked
    await tester.tap(find.text('Yes, I checked it'));
    await _settle(tester);
    final amount = find.descendant(of: find.byType(PayPanel), matching: find.byType(TextField));
    await tester.enterText(amount, '20000');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/3-pay.png'));

    // 4. Sale complete
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    expect(printer.sent, hasLength(1)); // the receipt, with the drawer kick in front
    expect(find.text('Receipt printed on EPSON TM-T20III Receipt'), findsOneWidget);
    expect(find.text('Drawer opened'), findsOneWidget, reason: 'the drawer has its own line, not repeated in the receipt line');
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/4-sale-done.png'));

    // 5. Sales history shows it
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    container.read(pageProvider.notifier).open('sales.history');
    await _settle(tester);
    expect(find.text('W1-000001'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/5-sales-history.png'));

    // 6. Ctrl+K search
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'cet');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/6-search.png'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);

    // 7 and 8. Settings, as the owner: printers, then the receipt with its preview
    final owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String;
    container.read(sessionProvider.notifier).switchTo(owner);
    container.read(pageProvider.notifier).open('settings.tills');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/7-printers.png'));
    container.read(pageProvider.notifier).open('settings.receipt');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/8-receipt-settings.png'));

    // 9 and 10. Settings: staff and roles, then the audit log of the morning
    container.read(pageProvider.notifier).open('settings.people');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/9-people.png'));
    container.read(pageProvider.notifier).open('reports.audit');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/10-audit.png'));

    // 11 and 12. Returns: the page, then the sheet with one item coming back
    container.read(pageProvider.notifier).open('sell.returns');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/11-returns.png'));
    await tester.tap(find.text('Return').first);
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.tap(find.text('Customer returned it'));
    await _settle(tester);
    expect(find.text('Return and give back UGX 1,000'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/12-return-sheet.png'));
    await tester.tap(find.text('Keep the sale'));
    await _settle(tester);

    // 14. F10 on the till: save the sale as a proforma
    final cat = Catalog(db);
    final day = dayOf(now);
    ProductHit hit(String name) => cat.search(name, day).firstWhere((p) => p.name == name);
    final session = container.read(sessionProvider);
    final old = const Cart().add(hit('Cetirizine 10 mg'), 2);
    final (oldId, _) = Quotes(db).save(old, session, now: now.subtract(const Duration(days: 9)));
    Quotes(db).cancel(Quotes(db).save(old, session, now: now.subtract(const Duration(days: 3))).$1, session, now: now);
    expect(oldId, isNotEmpty);
    container.read(pageProvider.notifier).open('sell.till');
    container.read(cartProvider.notifier).set(const Cart().add(hit('Amoxicillin 500 mg'), 3).add(hit('Paracetamol 500 mg'), 2));
    await _settle(tester);
    await tester.tap(find.text('Quote')); // the F10 key on the bar under the till
    await _settle(tester);
    expect(find.text('Save as a proforma?'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/14-save-quote.png'));
    await tester.tap(find.text('Save proforma'));
    await _settle(tester);
    expect(container.read(cartProvider).isEmpty, isTrue);

    // 15. The proformas list: open, expired and cancelled
    container.read(pageProvider.notifier).open('sell.quotes');
    await _settle(tester);
    expect(find.text('W1-Q000003'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/15-quotes.png'));

    // 16. Shifts and day close, as the owner: Amina's shift open, with cash paid out
    Shifts(db).cash(session, paidIn: false, amount: 5000, reason: 'Petty expense', note: 'Milk and sugar', now: now);
    container.read(pageProvider.notifier).open('money.shifts');
    await _settle(tester);
    expect(find.textContaining('Shift open since 08:02'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/16-shifts.png'));

    // 17. Counting the drawer to close the shift
    await tester.tap(find.text('Close shift'));
    await _settle(tester);
    final boxes = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(boxes.at(0), '1'); // 1 x 50,000
    await tester.enterText(boxes.at(1), '1'); // 1 x 20,000
    await tester.enterText(boxes.at(3), '1'); // 1 x 5,000
    await tester.enterText(boxes.at(4), '2'); // 2 x 2,000
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/17-close-shift.png'));
    await tester.tap(find.text('Keep the shift open'));
    await _settle(tester);

    // 18. Cloud & Backups, as the owner: connected, everything sent, two backups on this PC
    container.read(sessionProvider.notifier).switchTo(owner);
    const CloudSetup(url: 'https://rxpos-pro.example.workers.dev', pharmacy: 'kampala-road', token: 'tttttttttttttttttttttttttttttttt')
        .save(db);
    db.execute('UPDATE change_record SET sent_at = ? WHERE sent_at IS NULL', [now.millisecondsSinceEpoch]);
    db.setSetting('cloud.last_sync', now.subtract(const Duration(minutes: 2)).millisecondsSinceEpoch);
    final backups = Backups(db, backupDir);
    backups.make(now: DateTime(2026, 12, 12, 21, 5));
    backups.make(now: DateTime(2026, 12, 13, 8, 0));
    db.setSetting('backup.last_cloud', DateTime(2026, 12, 13, 8, 0).millisecondsSinceEpoch);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('settings.cloud');
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/18-cloud.png'));

    // 19 to 31. Stock, back office and reports, as the owner
    final ownerSession = container.read(sessionProvider);
    Expenses(db).add(ownerSession, category: 'Transport', amount: 15000, method: 'cash', payee: 'Boda rider', note: 'Delivery from the wholesaler', now: now);
    Expenses(db).add(ownerSession, category: 'Electricity and water', amount: 85000, method: 'mobile_money', payee: 'UMEME', reference: 'Token', now: now);
    final supplierId = Purchasing(db).saveSupplier(ownerSession, name: 'Quality Chemicals', phone: '0772 000 111', now: now);
    expect(supplierId, isNotEmpty);
    String pid(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
    Purchasing(db).receive(ownerSession, Delivery(supplierId: supplierId, invoiceNo: 'QC-20417', invoiceDate: dayOf(now), paid: 100000,
        paidWith: 'bank', lines: [
          ReceiveLine(productId: pid('Amoxil 500 mg'), packs: 5, packSize: 10, total: 165000, batchNo: 'AX2611', expiry: '2028-06-30'),
          ReceiveLine(productId: pid('Paracetamol 500 mg'), packs: 2, packSize: 100, total: 140000, batchNo: 'PC8812', expiry: '2029-01-31'),
        ]), now: now);
    final grace = db.select("SELECT id FROM customer WHERE name = 'Nakato Grace'").first['id']! as String;
    db.execute('UPDATE customer SET credit_limit = 200000 WHERE id = ?', [grace]);
    final onCredit = const Cart().add(hit('Metformin 500 mg'), 3).copyWith(customer: Customer(grace, 'Nakato Grace'));
    Sales(db).complete(cart: onCredit, tender: Tender(onCredit.figures.total, [PaymentPart(PayMethod.credit, onCredit.figures.total)]),
        session: ownerSession, settings: const Settings(), now: now);
    db.execute("UPDATE product SET reorder_level = 100 WHERE name IN ('Cetirizine 10 mg', 'Zinc 20 mg', 'ORS sachet')");
    container.read(dataVersionProvider.notifier).bump();
    final problems = <String>[];
    for (final (n, page) in [
      (19, 'reports.dashboard'), (20, 'stock.medicines'), (21, 'stock.receive'), (22, 'stock.count'), (23, 'stock.expiry'),
      (24, 'stock.reorder'), (25, 'sales.customers'), (26, 'sales.prescriptions'), (27, 'sales.controlled'), (28, 'money.expenses'),
      (29, 'money.suppliers'), (30, 'reports.sales'), (31, 'reports.stock'), (32, 'settings.modules'),
    ]) {
      container.read(pageProvider.notifier).open(page);
      await _settle(tester);
      final problem = tester.takeException();
      if (problem != null) problems.add('$page: $problem');
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$n-${page.replaceAll('.', '-')}.png'));
    }
    expect(problems, isEmpty);

    // 36. The till selling syringes by the box of 100 and ORS one sachet at a time
    savePacks(db, pid('Syringe 5 ml'), const [Pack('Box', 100, retailPrice: 45000)]);
    container.read(dataVersionProvider.notifier).bump();
    final syringe = container.read(catalogProvider).search('Syringe 5 ml', dayOf(now)).firstWhere((h) => h.name == 'Syringe 5 ml');
    expect(syringe.packs, hasLength(1));
    container.read(cartProvider.notifier).set(const Cart()
        .add(syringe, 1, pack: syringe.packs.first)
        .add(syringe, 5)
        .add(hit('ORS sachet'), 2));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/36-till-packs.png'));

    // 37. Purchase orders: one sent to Quality Chemicals, one draft for Abacus with a line still unpriced; the sent one open
    final abacus = Purchasing(db).saveSupplier(ownerSession, name: 'Abacus Pharma', now: now);
    final po = PurchaseOrders(db);
    final made = po.createMany(ownerSession, {
      supplierId: [OrderLineInput(pid('Amoxil 500 mg'), 300, 330), OrderLineInput(pid('Paracetamol 500 mg'), 500, 70),
        OrderLineInput(pid('Cetirizine 10 mg'), 100, 160)],
      abacus: [OrderLineInput(pid('Zinc 20 mg'), 200, 80), OrderLineInput(pid('ORS sachet'), 150)],
    }, now: now);
    po.markSent(ownerSession, made.first.$1, now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('stock.orders');
    await _settle(tester);
    await tester.tap(find.text(made.first.$2));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/37-purchase-orders.png'));

    // 38. Receiving the sent order: supplier and lines filled from it, ready for batch and expiry
    container.read(orderToReceiveProvider.notifier).set(made.first.$1);
    container.read(pageProvider.notifier).open('stock.receive');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/38-receive-from-order.png'));

    // 39. Shelf labels: three medicines, two copies of one, on 50 x 30 mm labels with the price and expiry
    container.read(labelsToPrintProvider.notifier).set([pid('Paracetamol 500 mg'), pid('Cetirizine 10 mg'), pid('ORS sachet')]);
    container.read(pageProvider.notifier).open('stock.labels');
    await _settle(tester);
    await tester.tap(find.byTooltip('One more').first);
    await tester.tap(find.text('Show the next expiry'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/39-shelf-labels.png'));

    // 40. Insurers: two insurers, one insured sale billed to Jubilee, Jubilee open with its schemes and sales
    final ins = Insurers(db);
    final jubilee = ins.save(ownerSession, name: 'Jubilee Health', phone: '0414 123456', email: 'claims@jubilee.example',
        schemes: const [SchemeInput(name: 'Corporate', copayBp: 1000), SchemeInput(name: 'Family', copayBp: 2000, copayFixed: 5000, limit: 300000)],
        now: now);
    ins.save(ownerSession, name: 'AAR Insurance', schemes: const [SchemeInput(name: 'Gold', copayBp: 0)], now: now);
    final corporate = ins.forTill().firstWhere((s) => s.insurerId == jubilee && s.schemeName == 'Corporate');
    final insured = const Cart()
        .add(hit('Amoxil 500 mg'), 21)
        .add(hit('Paracetamol 500 mg'), 10)
        .copyWith(customer: Customer(grace, 'Nakato Grace'))
        .copyWith(insurance: corporate.withMemberNo('JUB-20931'));
    Sales(db).complete(
        cart: insured,
        tender: Tender(insured.clientDue, [PaymentPart(PayMethod.cash, insured.clientDue)]),
        session: ownerSession,
        settings: const Settings(),
        now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('sales.insurers');
    await _settle(tester);
    await tester.tap(find.text('Jubilee Health').first);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/40-insurers.png'));

    // 41. The till with an insured sale: the client pays the 10% co-pay, Jubilee is billed the rest
    container.read(cartProvider.notifier).set(insured.copyWith(insurance: corporate.withMemberNo('JUB-20931')));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/41-till-insured.png'));

    // 42. Kits: two kits, the diarrhoea kit open with what it holds and how many can be made
    container.read(cartProvider.notifier).set(const Cart());
    final kitBook = Kits(db);
    kitBook.save(
        ownerSession,
        KitInput(name: 'Diarrhoea kit', color: 1, warning: 'Mix each sachet in a litre of clean water', ack: true, parts: [
          KitPart(productId: hit('ORS sachet').id, name: 'ORS sachet', qty: 3),
          KitPart(productId: hit('Paracetamol 500 mg').id, name: 'Paracetamol 500 mg', qty: 1),
          const KitPart(name: 'Consultation', price: 2000),
        ]),
        now: now);
    kitBook.save(
        ownerSession,
        KitInput(name: 'Cold and flu kit', color: 3, parts: [
          KitPart(productId: hit('Cetirizine 10 mg').id, name: 'Cetirizine 10 mg', qty: 1),
          KitPart(productId: hit('Paracetamol 500 mg').id, name: 'Paracetamol 500 mg', qty: 2),
        ]),
        now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('stock.kits');
    await _settle(tester);
    await tester.tap(find.text('Diarrhoea kit').first);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/42-kits.png'));

    // 43. The till with a kit: its medicines listed with Swap, and the warning the cashier ticks
    container.read(cartProvider.notifier).set(const Cart().add(hit('Diarrhoea kit'), 1).add(hit('Paracetamol 500 mg'), 2));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/43-till-kit.png'));

    // 44. Returns to supplier: two returns, the credit note open with its lines
    container.read(cartProvider.notifier).set(const Cart());
    final rt = SupplierReturns(db);
    final qcBatches = rt.batches().where((b) => b.supplierId == supplierId).toList();
    rt.save(ownerSession,
        supplierId: supplierId,
        lines: [SupplierReturnLine(batchId: qcBatches.first.batchId, qty: 6, unitCredit: qcBatches.first.cost, reason: 'Damaged')],
        settled: 'credit',
        creditNoteNo: 'QC-CN-118',
        now: now);
    final ors = rt.batches(query: 'ORS sachet').first;
    rt.save(ownerSession,
        supplierId: abacus,
        lines: [SupplierReturnLine(batchId: ors.batchId, qty: 20, unitCredit: ors.cost, reason: 'Short expiry')],
        settled: 'refund',
        refundMethod: 'bank',
        now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('stock.returns');
    await _settle(tester);
    await tester.tap(find.text('Quality Chemicals').first);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/44-supplier-returns.png'));

    // 45. Training mode: the banner across the till, a practice sale in the cart
    container.read(trainingProvider.notifier).set(true);
    container.read(cartProvider.notifier).set(const Cart().add(hit('Paracetamol 500 mg'), 2).add(hit('ORS sachet'), 3));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/45-training.png'));
    container.read(cartProvider.notifier).set(const Cart());
    container.read(trainingProvider.notifier).set(false);
    await _settle(tester);

    // 48. Safety check at the till: a client with a penicillin allergy, amoxicillin and ibuprofen in the sale
    final allergic = Customers(db).save(ownerSession, name: 'Grace Nansubuga', phone: '0772100200', allergies: 'Penicillin (rash)', now: now);
    container.read(cartProvider.notifier).set(const Cart()
        .add(hit('Amoxicillin 500 mg'), 1)
        .add(hit('Ibuprofen 400 mg'), 1)
        .copyWith(customer: Customer(allergic, 'Grace Nansubuga')));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    await tester.tap(find.textContaining('safety check'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/48-till-safety.png'));
    container.read(cartProvider.notifier).set(const Cart());
    await _settle(tester);

    // 49. Loyalty at the till: Grace has points and a voucher; both are taken off the sale
    db.setSetting('loyalty.spend', 100);
    db.setSetting('loyalty.min', 20);
    final earning = const Cart().add(hit('Paracetamol 500 mg'), 60).copyWith(customer: Customer(allergic, 'Grace Nansubuga'));
    Sales(db).complete(
        cart: earning,
        tender: Tender(earning.clientDue, [PaymentPart(PayMethod.cash, earning.clientDue)]),
        session: ownerSession,
        settings: Settings.read(db),
        now: now);
    final issued = Loyalty(db).issue(session: ownerSession, worth: 2000, count: 3, expires: '2027-03-13', note: 'Christmas offer', now: now, random: Random(3));
    Loyalty(db).issue(session: ownerSession, worth: 5000, count: 1, customerId: allergic, note: 'Thank you for 20 visits', now: now, random: Random(4));
    container.read(dataVersionProvider.notifier).bump();
    final voucher = Loyalty(db).check(issued.first, customer: Customer(allergic, 'Grace Nansubuga'), today: dayOf(now));
    container.read(cartProvider.notifier).set(const Cart()
        .add(hit('Metformin 500 mg'), 30)
        .add(hit('ORS sachet'), 2)
        .copyWith(customer: Customer(allergic, 'Grace Nansubuga'))
        .withVoucher(voucher)
        .withPoints(20, 10));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/49-till-loyalty.png'));
    container.read(cartProvider.notifier).set(const Cart());
    await _settle(tester);

    // 50. Loyalty and vouchers page
    container.read(pageProvider.notifier).open('sales.loyalty');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/50-loyalty.png'));

    // 51. Directions for a line, with the label preview
    container.read(cartProvider.notifier).set(const Cart()
        .add(catalog.search('Amoxicillin', today).firstWhere((p) => p.name == 'Amoxicillin 500 mg'), 2)
        .copyWith(customer: Customer(allergic, 'Grace Nansubuga')));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    await tester.tap(find.text('Directions / label'));
    await _settle(tester);
    await tester.tap(find.text('1 capsule'));
    await tester.tap(find.text('3 times a day').first);
    final dirBoxes = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(dirBoxes.at(2), '5');
    await tester.tap(find.text('Complete the full course'));
    await tester.tap(find.text('Take after meals'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/51-directions.png'));

    // 52. Back on the till: the line shows its directions
    await tester.tap(find.text('Done'));
    await _settle(tester);
    expect(container.read(cartProvider).lines.single.directions?.days, 5);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/52-till-directions.png'));
    container.read(cartProvider.notifier).set(const Cart());
    await _settle(tester);

    // 53. Drug information for a medicine picked from the list
    container.read(pageProvider.notifier).open('stock.druginfo');
    await _settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Medicine or generic name'), 'amox');
    await _settle(tester);
    await tester.tap(find.widgetWithText(ActionChip, 'Amoxicillin 500 mg'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/53-drug-info.png'));

    // 54. Cold chain: a day of fridge and room readings, one out of range, with the weather
    final me = SampleData.firstSession(db);
    final log = StorageLog(db);
    for (final (h, f, r) in [(7, 52, 228), (10, 61, 236), (13, 89, 251), (16, 66, 247), (19, 48, 233)]) {
      log.add(me, place: 'fridge', tempTenths: f, now: DateTime(2026, 12, 12, h));
      log.add(me, place: 'room', tempTenths: r, humidity: 58, now: DateTime(2026, 12, 12, h, 5));
    }
    log.add(me, place: 'fridge', tempTenths: 55, note: 'Door closed properly', now: DateTime(2026, 12, 13, 8));
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('stock.storage');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/54-cold-chain.png'));

    // 55. Reminders: a chronic medicine due for Joseph, and money owed
    final metformin = Medicines(db).list(query: 'Metformin 500 mg').first;
    Medicines(db).save(ownerSession, ProductInput(id: metformin.id, name: metformin.name, generic: metformin.generic, form: metformin.form,
        pack: metformin.pack, unit: metformin.unit, barcode: metformin.barcode, retailPrice: metformin.retailPrice,
        wholesalePrice: metformin.wholesalePrice, reorderLevel: metformin.reorderLevel, shelf: metformin.shelf, category: metformin.category,
        packs: packsOf(db, [metformin.id])[metformin.id] ?? const [], loose: metformin.loose, sellAs: metformin.sellAs, refillDays: 30), now: now);
    final graceId = Customers(db).save(me, name: 'Joseph Kato', phone: '0701555123', creditLimit: 300000, now: now);
    final metHit = catalog.search('Metformin 500 mg', '2026-11-11').firstWhere((h) => h.name == 'Metformin 500 mg');
    final refillCart = const Cart().add(metHit, 30).copyWith(customer: Customer(graceId, 'Joseph Kato'));
    container.read(salesProvider).complete(cart: refillCart, session: me, settings: const Settings(), now: DateTime(2026, 11, 11, 10),
        tender: Tender(refillCart.figures.total, [PaymentPart(PayMethod.credit, refillCart.figures.total)]));
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.reminders');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/55-reminders.png'));

    // 56. Calendar: a weekly staff meeting, an inspection, refills and expiries
    final cal = TeamCalendar(db);
    cal.save(me, title: 'Staff meeting', day: '2026-12-07', start: '08:00', end: '08:30', repeat: 'weekly', now: now);
    cal.save(me, title: 'NDA inspection', day: '2026-12-17', start: '10:00', now: now);
    cal.save(me, title: 'Pay rent', day: '2026-12-31', repeat: 'monthly', now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.calendar');
    await _settle(tester);
    await tester.tap(find.text('17').first);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/56-calendar.png'));

    // 57. Notes and SOPs: an opening checklist half done, with SOPs under a page
    final notes = NotePages(db);
    final opening = notes.create(me, template: noteTemplates.first, now: now);
    final sops = notes.create(me, title: 'SOPs', now: now);
    notes.create(me, parentId: sops, template: noteTemplates[1], now: now);
    notes.create(me, parentId: sops, template: noteTemplates[3], now: now);
    notes.create(me, template: noteTemplates[2], now: now);
    final page = notes.byId(opening)!;
    var ticked = 0;
    notes.save(me, page.copyWith(blocks: [for (final b in page.blocks) b.type == 'todo' && ticked++ < 3 ? b.copyWith(checked: true) : b]),
        now: now);
    setDevicePref(db, 'notes.open', opening);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.notes');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('3/6 done'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/57-notes.png'));

    // 58. Drug quiz: the second question answered wrongly, with two team-mates on the board
    final cashierMe = SampleData.firstSession(db, role: 'cashier');
    DrugQuiz(db).save(cashierMe, score: 6, total: 8, now: now);
    DrugQuiz(db).save(me, score: 7, total: 8, now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.quiz');
    await _settle(tester);
    await tester.tap(find.text('Start a quiz'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('quiz-option-0')));
    await _settle(tester);
    await tester.tap(find.text('Next question'));
    await _settle(tester);
    expect(find.text('Question 2 of 8'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quiz-option-2')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/58-quiz.png'));

    // 59. Get help: support details set, a search that opens two answers, and a problem kept on this computer
    SupportDetails.save(db, const SupportDetails(phone: '0772 123456', email: 'help@example.com', hours: 'Mon to Sat, 8 am to 8 pm'));
    CrashLog(db).record(StateError('The printer did not answer'), null, now: now);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.help');
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'drawer');
    await _settle(tester);
    expect(find.text('The cash drawer does not open.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/59-help.png'));

    // 61 to 74. The pages with no picture of their own yet, so each is checked for overflow and errors
    final more = <String>[];
    for (final (n, page) in [
      (61, 'sell.held'), (62, 'money.debts'), (63, 'money.accounts'), (64, 'money.cashbook'), (65, 'money.payroll'),
      (66, 'reports.lines'), (67, 'reports.weekly'), (68, 'reports.sheet'), (69, 'reports.statements'), (70, 'stock.names'),
      (71, 'stock.import'), (72, 'stock.transfers'), (73, 'stock.shelves'), (74, 'settings.look'),
    ]) {
      container.read(pageProvider.notifier).open(page);
      await _settle(tester);
      final problem = tester.takeException();
      if (problem != null) more.add('$page: $problem');
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$n-${page.replaceAll('.', '-')}.png'));
    }
    expect(more, isEmpty);

    // 75 to 78. Busy pages in the dark look, and one in a warm look, to check every colour reads on its background
    container.read(lookChoiceProvider.notifier).setMode(LookMode.dark);
    for (final (n, page) in [(75, 'reports.dashboard'), (76, 'stock.medicines'), (77, 'reports.sales'), (78, 'team.calendar')]) {
      container.read(pageProvider.notifier).open(page);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: page);
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$n-dark-${page.replaceAll('.', '-')}.png'));
    }
    container.read(lookChoiceProvider.notifier).setMode(LookMode.light);
    container.read(lookChoiceProvider.notifier).pick('bordeaux-studio');
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/79-bordeaux-till.png'));
    // 80 to 89. The colour collection: the dashboard in each look, light then dark
    container.read(pageProvider.notifier).open('reports.dashboard');
    var shot = 80;
    for (final mode in [LookMode.light, LookMode.dark]) {
      container.read(lookChoiceProvider.notifier).setMode(mode);
      for (final id in ['midnight-luxe', 'cobalt-horizon', 'botanical-atelier', 'violet-current', 'bordeaux-studio']) {
        container.read(lookChoiceProvider.notifier).pick(id);
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: id);
        await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/${shot++}-$id-${mode.name}.png'));
      }
    }
    container.read(lookChoiceProvider.notifier).setMode(LookMode.light);
    container.read(lookChoiceProvider.notifier).pick('midnight-luxe');

    // 100 to 103. Shared with the RxPOS apps: the link on the Cloud page, a slip on Held sales, the team chat, and the
    // pay screen asking the client's phone for Mobile Money
    const RxposAccount(url: 'https://rxpos.example.workers.dev', pharmacy: 'kampala-road', email: 'herbert@example.com',
            token: 'rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr', name: 'Sample Pharmacy', branch: 'main')
        .save(db);
    db.setSetting('rxpos.last_sync', now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch);
    db.setSetting('rxpos.started', now.subtract(const Duration(days: 2)).millisecondsSinceEpoch);
    db.setSetting('rxpos.sent_seq', db.select('SELECT COALESCE(MAX(seq), 0) AS s FROM change_record').first['s']);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('settings.cloud');
    await _settle(tester);
    // As RxPOS's Settings > Online & data: the online sync, Mobile Money & SMS, the version, the backup and the spreadsheets
    expect(find.text('Online & data'), findsOneWidget);
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.text('Mobile Money & SMS'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/100-rxpos-link.png'));
    final held = Sales(db).hold(
        const Cart().add(catalog.search('ORS sachet', today).first, 4).add(catalog.search('Paracetamol 500 mg', today).first, 2),
        container.read(sessionProvider), 'Lady in blue · 2 items · UGX 4,000');
    db.execute('UPDATE held_sale SET held_by = ? WHERE id = ?', ['Pat Admin at another till', held.id]);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('sell.held');
    await _settle(tester);
    expect(find.text('Slip ${held.slip}'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/101-held-slips.png'));
    final chat = TeamChat(db);
    chat.send(container.read(sessionProvider), 'Amoxicillin delivery is in, shelf B1', now: now.subtract(const Duration(minutes: 20)));
    db.execute("INSERT INTO team_message (id, at, from_id, from_name, text, updated_at, sent_at) VALUES ('rx1', ?, 'pat', 'Pat Admin', "
        "'Thanks, I will count it after lunch', ?, ?)", [for (var i = 0; i < 3; i++) now.subtract(const Duration(minutes: 12)).millisecondsSinceEpoch]);
    container.read(dataVersionProvider.notifier).bump();
    container.read(pageProvider.notifier).open('team.chat');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/102-team-chat.png'));
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    container.read(cartProvider.notifier).set(const Cart().add(catalog.search('ORS sachet', today).first, 4));
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await _settle(tester);
    await tester.tap(find.text('Mobile money').first);
    await _settle(tester);
    expect(find.text('Ask the client’s phone'), findsOneWidget);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/103-pay-ask-phone.png'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    container.read(cartProvider.notifier).clear();
    RxposAccount.forget(db);
    await _settle(tester);

    // 60. The till in the dark look
    container.read(lookChoiceProvider.notifier).setMode(LookMode.dark);
    container.read(pageProvider.notifier).open('sell.till');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/60-dark-till.png'));
    container.read(lookChoiceProvider.notifier).setMode(LookMode.light);
    await _settle(tester);

    // 13. Locked: Amina picked, two digits of her PIN typed
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _settle(tester);
    expect(find.text('Who is signing in?'), findsOneWidget);
    await tester.tap(find.text('Amina'));
    await _settle(tester);
    await tester.tap(find.text('1'));
    await tester.tap(find.text('3'));
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/13-sign-in.png'));
    debugDisableShadows = true; // as the test framework expects to find it
  });
}

/// An Open-Meteo answer for a warm, humid afternoon in Kampala.
final _sampleWeather = jsonEncode({
  'current': {'temperature_2m': 28.4, 'relative_humidity_2m': 71, 'apparent_temperature': 30.9, 'weather_code': 2, 'wind_speed_10m': 11.2},
  'daily': {'temperature_2m_max': [29.6, 28.1], 'temperature_2m_min': [18.2, 18.9], 'precipitation_probability_max': [35, 70]},
});

/// A short openFDA-style answer for the drug information screens.
final _sampleLabel = jsonEncode({
  'results': [
    {
      'openfda': {'generic_name': ['AMOXICILLIN'], 'brand_name': ['AMOXIL']},
      'indications_and_usage': ['1 INDICATIONS AND USAGE Amoxicillin is a penicillin-class antibacterial used for infections of the ear, nose, '
          'throat, urinary tract, skin and lower airways caused by susceptible bacteria.'],
      'dosage_and_administration': ['2 DOSAGE AND ADMINISTRATION Adults: 500 mg every 8 hours, or 875 mg every 12 hours. Children over 3 months: '
          '25 to 45 mg/kg/day in divided doses. Take at the start of a meal to lessen stomach upset.'],
      'contraindications': ['4 CONTRAINDICATIONS A serious allergic reaction to amoxicillin or to other beta-lactams such as penicillins and cephalosporins.'],
      'warnings_and_cautions': ['5 WARNINGS AND PRECAUTIONS Serious allergic reactions can happen. Diarrhoea caused by C. difficile has been reported.'],
      'adverse_reactions': ['6 ADVERSE REACTIONS The most common are diarrhoea, nausea, vomiting and rash.'],
      'drug_interactions': ['7 DRUG INTERACTIONS Probenecid raises amoxicillin levels. Amoxicillin may raise the effect of warfarin.'],
      'storage_and_handling': ['Store below 25 °C in a dry place.'],
    },
  ],
});
