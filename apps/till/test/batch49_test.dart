import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/analysis.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/day_checks.dart';
import 'package:rxpos_pro/data/insights.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart' show expectedCashIn;
import 'package:rxpos_pro/data/vat.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/reports/reports_hub.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/tills_switch.dart';

import 'support/fonts.dart';

/// Batch 49: one product (no screen names another app), and the sales of the pharmacy's other tills in the main
/// reports as its own, with "This till / All tills" (docs/HANDOFF.md).
void main() {
  test('no screen, message or stored note names RxPOS: the words in quotes in lib/ are checked', () {
    final quoted = RegExp('\'(?:[^\'\\\\\\n]|\\\\.)*\'|"(?:[^"\\\\\\n]|\\\\.)*"');
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (f.path.endsWith('schema.dart')) continue; // the migrations' own notes, for developers
      var n = 0;
      for (final line in f.readAsLinesSync()) {
        n++;
        final code = line.trimLeft();
        if (code.startsWith('//')) continue;
        final cut = code.indexOf(' // ');
        final text = cut < 0 ? code : code.substring(0, cut);
        for (final m in quoted.allMatches(text)) {
          if (m.group(0)!.contains('RxPOS')) found.add('${f.path}:$n ${m.group(0)}');
        }
      }
    }
    expect(found, isEmpty);
    // The migration's one user-facing message too: a voucher used at another till.
    expect(File('../../packages/schema/migrations/038-one-product.sql').readAsStringSync(), contains('already used at another till'));
  });

  final now = DateTime(2026, 12, 15, 10);
  final today = dayOf(now);
  final weekAgo = dayOf(now.subtract(const Duration(days: 6)));
  late AppDatabase db;
  late Session owner;
  late String paraId, clientId;

  String iso(int hoursAgo) => now.subtract(Duration(hours: hoursAgo)).toUtc().toIso8601String();
  void keep(String t, String id, Map<String, Object?> rec, {int hoursAgo = 1}) =>
      keepRxposRecord(db, {'t': t, 'id': id, 'at': iso(hoursAgo), 'rec': {...rec, 'updatedAt': iso(hoursAgo)}});
  void sale(String id, int hoursAgo, {required int total, int tax = 0, int discount = 0, String payment = 'Cash', String cashier = 'Ann',
          String customer = 'walk-in', String? returnOf, String status = 'completed', String type = 'retail',
          List<Map<String, Object?>> items = const [], List<Map<String, Object?>>? vat}) =>
      keep('sales', id, {
        'id': id, 'number': 'R-$id', 'date': iso(hoursAgo), 'total': total, 'tax': tax, 'discount': discount, 'payment': payment,
        'paid': total, 'cashier': cashier, 'branchId': 'main', 'status': status, 'items': items, 'customerId': customer, 'type': type,
        'returnOf': ?returnOf, 'taxBreakdown': ?vat,
      }, hoursAgo: hoursAgo);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    paraId = Catalog(db).search('Paracetamol', today).first.id;
    clientId = db.select('SELECT id FROM customer ORDER BY name LIMIT 1').first['id']! as String;
  });
  tearDown(() => db.close());

  /// One sale at this till: a paracetamol, cash.
  String sellHere() {
    final hit = Catalog(db).search('Paracetamol', today).first;
    final cart = const Cart().add(hit, 1);
    return Sales(db)
        .complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner,
            settings: const Settings(), now: now.subtract(const Duration(hours: 1)))
        .id;
  }

  /// Other tills: a paracetamol sale with VAT, a MoMo sale of a medicine not known here, a return, and one refunded whole.
  void otherTills() {
    sale('o1', 3, total: 11800, tax: 1800, cashier: 'Ann Admin', customer: clientId,
        items: [{'id': paraId, 'name': 'Paracetamol', 'price': 5900, 'qty': 2, 'cost': 3000}],
        vat: [{'category': 'standard', 'rate': 18, 'net': 10000, 'tax': 1800}]);
    sale('o2', 2, total: 6000, discount: 500, payment: 'MTN MoMo', cashier: 'Ben', type: 'wholesale',
        items: [{'id': 'elsewhere-1', 'name': 'Herbal syrup', 'price': 3250, 'qty': 2, 'cost': 1000}]);
    sale('o3', 1, total: -5900, tax: -900, returnOf: 'o1', cashier: 'Ann Admin', customer: clientId,
        items: [{'id': paraId, 'name': 'Paracetamol', 'price': 5900, 'qty': -1, 'cost': 3000}],
        vat: [{'category': 'standard', 'rate': 18, 'net': -5000, 'tax': -900}]);
    sale('o4', 2, total: 9000, status: 'refunded', cashier: 'Ben', items: [{'id': paraId, 'name': 'Paracetamol', 'price': 9000, 'qty': 1, 'cost': 3000}]);
    sale('old', 24 * 40, total: 99999); // outside the week
  }

  group('All tills in the reports', () {
    test('totals, days, medicines, people, payments, hours, VAT, price lists and the average add the other tills', () {
      final mine = sellHere();
      otherTills();
      sale(mine, 1, total: 123456); // this till's own sale, as the cloud sends it back: never counted twice
      final here = Reports(db), all = Reports(db, allTills: true);
      final h = here.totals(from: weekAgo, to: today), a = all.totals(from: weekAgo, to: today);
      expect(a.sales, h.sales + 2, reason: 'o1 and o2; the return is a credit note, the refunded sale counts for nothing');
      expect(a.salesValue, h.salesValue + 11800 + 6000);
      expect(a.salesVat, h.salesVat + 1800);
      expect(a.discounts, h.discounts + 500);
      expect(a.returns, h.returns + 1);
      expect(a.returnsValue, h.returnsValue + 5900);
      expect(a.returnsVat, h.returnsVat + 900);
      expect(a.cost, h.cost + 2 * 3000 + 2 * 1000 - 3000);
      expect(a.profit, h.profit + (10000 + 6000 - 5000) - (6000 + 2000 - 3000));

      final day = {for (final d in all.byDay(from: weekAgo, to: today)) d.day: d};
      final dayHere = {for (final d in here.byDay(from: weekAgo, to: today)) d.day: d};
      expect(day[today]!.sales, (dayHere[today]?.sales ?? 0) + 2);
      expect(day[today]!.net, (dayHere[today]?.net ?? 0) + 10000 + 6000 - 5000);

      final items = {for (final i in all.byItem(from: weekAgo, to: today)) i.productId: i};
      final itemsHere = {for (final i in here.byItem(from: weekAgo, to: today)) i.productId: i};
      expect(items[paraId]!.qty, itemsHere[paraId]!.qty + 2 - 1, reason: 'the same medicine at every till is one line');
      expect(items[paraId]!.net, itemsHere[paraId]!.net + 10000 - 5000);
      expect(items['elsewhere-1']!.name, 'Herbal syrup', reason: 'a medicine not known here keeps its name');
      expect(items['elsewhere-1']!.net, 6000);
      expect(items.values.fold(0, (s, i) => s + i.net), a.netWithoutVat, reason: 'the medicines add up to the sales without VAT');

      final people = {for (final p in all.byPerson(from: weekAgo, to: today)) p.name: p};
      expect(people['Ben']!.sales, 1);
      expect(people['Ben']!.discounts, 500);
      final ownerName = db.select('SELECT name FROM app_user WHERE id = ?', [owner.userId]).first['name']! as String;
      expect(people[ownerName]!.sales, here.byPerson(from: weekAgo, to: today).firstWhere((p) => p.name == ownerName).sales);

      final m = all.byMethod(from: weekAgo, to: today), mHere = here.byMethod(from: weekAgo, to: today);
      expect(m['cash'], (mHere['cash'] ?? 0) + 11800 - 5900);
      expect(m['mobile_money'], 6000);
      expect(all.byMethod(from: weekAgo, to: today, named: true)['MTN MoMo'], 6000);

      final hours = all.byHour(from: weekAgo, to: today), hoursHere = here.byHour(from: weekAgo, to: today);
      expect(hours.fold(0, (s, n) => s + n), hoursHere.fold(0, (s, n) => s + n) + 2);

      final vat = {for (final r in all.vatByCategory(from: weekAgo, to: today)) r.category: r};
      final vatHere = {for (final r in here.vatByCategory(from: weekAgo, to: today)) r.category: r};
      expect(vat[TaxCategory.standard]!.tax, (vatHere[TaxCategory.standard]?.tax ?? 0) + 1800 - 900);
      expect(vat[null]!.net, (vatHere[null]?.net ?? 0) + 6000, reason: 'a sale with no breakdown shows as not classified');

      final lists = {for (final (k, v) in all.byPriceList(from: weekAgo, to: today)) k: v};
      expect(lists['wholesale'], 6000);
      expect(all.averageSale(from: weekAgo, to: today), ((h.salesValue + 17800) / (h.sales + 2)).round());
      expect(all.dailySales(from: weekAgo, to: today).last.$2, here.dailySales(from: weekAgo, to: today).last.$2 + 17800);
      expect(all.profitBy(from: weekAgo, to: today).any((p) => p.name == 'Herbal syrup'), isTrue);
    });

    test('this till alone is as before, and its cash-up never counts the other tills', () {
      sellHere();
      final before = Reports(db).totals(from: weekAgo, to: today);
      final shift = db.select('SELECT id FROM shift ORDER BY opened_at DESC LIMIT 1').firstOrNull?['id'] as String?;
      final drawer = shift == null ? null : expectedCashIn(db, shift);
      otherTills();
      final after = Reports(db).totals(from: weekAgo, to: today);
      expect((after.sales, after.salesValue, after.cost), (before.sales, before.salesValue, before.cost));
      if (shift != null) expect(expectedCashIn(db, shift), drawer);
    });

    test('busy hours, the staff board and a client\'s history', () {
      otherTills();
      final b = busyHours(db, from: weekAgo, to: today), ball = busyHours(db, from: weekAgo, to: today, allTills: true);
      int count(BusyHours x) => x.cells.expand((d) => d).fold(0, (s, c) => s + c.sales);
      expect(count(ball), count(b) + 2);

      final month = today.substring(0, 7);
      final board = {for (final s in staffBoard(db, month, allTills: true)) s.name: s};
      expect(board['Ben']!.sales, 1);
      expect(board['Ben']!.voids, 1, reason: 'a sale refunded whole at another till shows as a void');
      expect(board['Ann Admin']!.returns, 5900);
      expect(staffBoard(db, month).any((s) => s.name == 'Ben'), isFalse);

      final c = Customers(db);
      final here = c.list(withInactive: true).firstWhere((r) => r.id == clientId);
      final all = c.list(withInactive: true, allTills: true).firstWhere((r) => r.id == clientId);
      expect(all.bought, here.bought + 11800 - 5900);
      final history = c.purchases(clientId, allTills: true);
      expect(history.where((p) => p.elsewhere).map((p) => p.number), ['R-o3', 'R-o1'], reason: 'newest first');
      expect(history.firstWhere((p) => p.number == 'R-o3').isReturn, isTrue);
      expect(c.purchases(clientId).where((p) => p.elsewhere), isEmpty);
    });
  });

  testWidgets('the Sales Report starts on All tills and switches to This till', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    sellHere();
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

    c.read(pageProvider.notifier).open('reports.sales');
    await settle();
    expect(find.byKey(const Key('tills-switch')), findsNothing, reason: 'no other tills yet: nothing to choose');
    expect(reportGroups.expand((g) => g.$2).any((v) => v.name == 'Other tills'), isFalse, reason: 'their sales are in the reports now');

    otherTills();
    c.read(dataVersionProvider.notifier).bump();
    await settle();
    expect(find.byKey(const Key('tills-switch')), findsOneWidget);
    expect(c.read(allTillsProvider), isTrue);
    final all = Reports(db, allTills: true).totals(from: weekAgo, to: today);
    final here = Reports(db).totals(from: weekAgo, to: today);
    expect(find.text('UGX ${shillings(all.salesValue)}'), findsWidgets);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/120-all-tills-sales.png'));
    autoUpdateGoldenFiles = false;

    await tester.tap(find.text('This till'));
    await settle();
    expect(c.read(allTillsProvider), isFalse);
    expect(find.text('UGX ${shillings(here.salesValue)}'), findsWidgets);
    expect(find.text('UGX ${shillings(all.salesValue)}'), findsNothing);
    await tester.tap(find.text('All tills'));
    await settle();

    c.read(pageProvider.notifier).open('sales.customers');
    await settle();
    final name = db.select('SELECT name FROM customer WHERE id = ?', [clientId]).first['name']! as String;
    await tester.tap(find.text(name).first);
    await settle();
    await tester.tap(find.descendant(of: find.byKey(const Key('client-history')), matching: find.text('Purchases')));
    await settle();
    expect(find.textContaining('another till'), findsWidgets);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/121-client-purchases.png'));
    autoUpdateGoldenFiles = false;
  });
}
