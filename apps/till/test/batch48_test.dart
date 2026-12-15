import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/rxpos_records.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/settings/cloud_page.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// Batch 48: everything the RxPOS cloud sends is kept, and RxPOS app sales are analysed (docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 10);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String iso(int hoursAgo) => now.subtract(Duration(hours: hoursAgo)).toUtc().toIso8601String();
  void keep(String t, String id, Map<String, Object?> rec, {int hoursAgo = 1, bool deleted = false}) =>
      keepRxposRecord(db, {'t': t, 'id': id, 'at': iso(hoursAgo), if (!deleted) 'rec': {...rec, 'updatedAt': iso(hoursAgo)}, 'deleted': deleted});
  void sale(String id, int hoursAgo, {required int total, int tax = 0, String payment = 'Cash', int? paid, List<Map<String, Object?>>? payments,
          String cashier = 'Ann', String branch = 'main', List<Map<String, Object?>> items = const [], Map<String, Object?> extra = const {}}) =>
      keep('sales', id, {
        'id': id, 'number': 'R-$id', 'date': iso(hoursAgo), 'total': total, 'tax': tax, 'discount': 0, 'payment': payments == null ? payment : 'Split',
        'paid': paid ?? total, 'payments': ?payments, 'cashier': cashier, 'branchId': branch, 'status': 'completed', 'items': items,
        'customerName': 'Walk-in Customer', ...extra,
      }, hoursAgo: hoursAgo);

  group('Kept as RxPOS sent it', () {
    test('passwords, PINs, hashes and keys are left out, at any depth', () {
      keep('users', 'u1', {'name': 'Ann', 'email': 'ann@x.rx', 'passwordHash': 'abc', 'pin': '1234', 'pinHash': 'x', 'salt': 's',
        'totpSecret': 't', 'recoveryCodes': ['a'], 'role': 'admin'});
      keep('settings', 'pharmacy', {'name': 'Kept', 'sms': {'apiKey': 'k', 'sender': 'KEPT'}, 'efris': {'privateKey': 'p', 'tin': '100'},
        'smtpPass': 'x', 'mail': {'token': 't'}});
      final user = RxposRecords(db).item('users', 'u1')!.rec;
      expect(user.keys.toSet(), {'name', 'email', 'role', 'updatedAt'});
      final settings = RxposRecords(db).item('settings', 'pharmacy')!.rec;
      expect(jsonEncode(settings), isNot(matches(RegExp('apiKey|privateKey|smtpPass|token'))));
      expect((settings['sms']! as Map)['sender'], 'KEPT');
      expect((settings['efris']! as Map)['tin'], '100');
    });

    test('the newest copy wins; a deletion keeps the record, marked', () {
      keep('events', 'e1', {'title': 'Inspection'}, hoursAgo: 2);
      keep('events', 'e1', {'title': 'Older copy'}, hoursAgo: 5);
      expect(RxposRecords(db).item('events', 'e1')!.title, 'Inspection');
      keep('events', 'e1', const {}, hoursAgo: 1, deleted: true);
      final e = RxposRecords(db).item('events', 'e1')!;
      expect(e.deleted, isTrue);
      expect(e.title, 'Inspection');
      expect(RxposRecords(db).items('events'), isEmpty, reason: 'deleted records are not listed');
      expect(RxposRecords(db).items('events', withDeleted: true), hasLength(1));
    });

    test('every kind is listed in RxPOS\'s order, with a kind RxPOS adds later at the end', () {
      keep('shifts', 's1', {'user': 'Ann'});
      keep('sales', 'x1', {'number': 'R1', 'date': iso(1), 'total': 100});
      keep('newKindFromRxpos', 'n1', {'name': 'Something new'});
      final kinds = RxposRecords(db).kinds();
      expect(kinds.map((k) => k.t), ['sales', 'shifts', 'newKindFromRxpos']);
      expect(kinds.first.label, 'Sales and credit notes');
      expect(kinds.last.label, 'newKindFromRxpos');
      expect(kinds[1].usedHere, isFalse);
      expect(RxposRecords(db).items('shifts', query: 'ann'), hasLength(1));
      expect(RxposRecords(db).items('shifts', query: 'zzz'), isEmpty);
    });
  });

  group('RxPOS app sales, analysed', () {
    test('split, part-paid and credit sales; VAT, cost and profit; branches by name; this till\'s own sales left out', () {
      keep('branches', 'b2', {'name': 'Ntinda'});
      sale('a', 3, total: 11800, tax: 1800, payments: [{'method': 'Cash', 'amount': 5000}, {'method': 'MTN MoMo', 'amount': 6800}],
          items: [{'id': 'p1', 'name': 'Amoxicillin 500 mg', 'price': 5900, 'qty': 2, 'cost': 3000}]);
      sale('b', 2, total: 4000, paid: 1000, cashier: 'Ben', branch: 'b2',
          items: [{'id': 'p2', 'name': 'Paracetamol 500 mg', 'price': 500, 'qty': 8, 'cost': 200}]);
      sale('c', 1, total: 2000, payment: 'Credit', paid: 0, items: [{'id': 'p2', 'name': 'Paracetamol 500 mg', 'price': 500, 'qty': 4, 'cost': 200}]);
      sale('old', 24 * 40, total: 9999); // outside the days
      // This till's own sale, as another device would have sent it back: left out.
      final hit = Catalog(db).search('Paracetamol', today).first;
      final cart = const Cart().add(hit, 1);
      final mine = Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner, settings: const Settings(), now: now).id;
      sale(mine, 1, total: 777);
      final sum = RxposRecords(db).summary(from: dayOf(now.subtract(const Duration(days: 6))), to: today);
      expect(sum.sales, 3);
      expect(sum.takings, 11800 + 4000 + 2000);
      expect(sum.vat, 1800);
      expect(sum.cost, 2 * 3000 + 12 * 200);
      expect(sum.profit, (11800 - 1800 + 4000 + 2000) - (6000 + 2400));
      expect({for (final p in sum.payments) p.name: p.takings}, {'Cash': 6000, 'MTN MoMo': 6800, 'Credit': 3000 + 2000});
      expect({for (final b in sum.branches) b.name: b.sales}, {'Main branch': 2, 'Ntinda': 1});
      expect({for (final c in sum.cashiers) c.name: c.takings}, {'Ann': 13800, 'Ben': 4000});
      final meds = {for (final m in sum.medicines) m.name: m};
      expect(meds['Paracetamol 500 mg']!.qty, 12);
      expect(meds['Paracetamol 500 mg']!.takings, 6000);
      expect(meds['Amoxicillin 500 mg']!.profit, 10000 - 6000);
      expect(sum.medicines.fold(0, (a, m) => a + m.takings), sum.takings, reason: 'the medicines add up to the takings');
      expect(sum.days.map((d) => d.name), [today]);
      expect(sum.average, (17800 / 3).round());
    });
  });

  testWidgets('Other tills in Reports and Everything in the cloud on screen', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    keep('branches', 'b2', {'name': 'Ntinda'});
    var n = 0;
    for (final (h, total, cashier, branch, med, qty, price, cost) in [
      (2, 11800, 'Ann Admin', 'main', 'Amoxicillin 500 mg', 2, 5900, 3000),
      (5, 4000, 'Ben Cashier', 'b2', 'Paracetamol 500 mg', 8, 500, 200),
      (26, 7500, 'Ann Admin', 'main', 'Cetirizine 10 mg', 5, 1500, 800),
      (50, 2400, 'Ben Cashier', 'b2', 'ORS sachets', 6, 400, 250),
      (75, 9000, 'Ann Admin', 'main', 'Metformin 500 mg', 3, 3000, 1900),
    ]) {
      n++;
      sale('w$n', h, total: total, cashier: cashier, branch: branch, payment: n.isEven ? 'MTN MoMo' : 'Cash',
          items: [{'id': 'm$n', 'name': med, 'price': price, 'qty': qty, 'cost': cost}]);
    }
    keep('shifts', 'sh1', {'user': 'Ann Admin', 'openedAt': iso(10), 'closedAt': iso(2), 'float': 20000, 'counted': 41800}, hoursAgo: 2);
    keep('shifts', 'sh2', {'user': 'Ben Cashier', 'openedAt': iso(30), 'closedAt': iso(22), 'float': 20000, 'counted': 26400}, hoursAgo: 22);
    keep('banks', 'bk1', {'name': 'Stanbic current', 'balance': 1250000});
    keep('employees', 'em1', {'name': 'Moses Dispenser', 'salary': 600000});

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
    await tester.ensureVisible(find.byKey(const Key('report-tills')));
    await settle();
    await tester.tap(find.byKey(const Key('report-tills')));
    await settle();
    expect(find.text('Takings'), findsWidgets);
    expect(find.text('UGX 34,700'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rxpos-view')));
    await settle();
    await tester.tap(find.text('By medicine').last);
    await settle();
    expect(find.text('Amoxicillin 500 mg'), findsOneWidget);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/118-other-tills.png'));
    autoUpdateGoldenFiles = false;

    c.read(pageProvider.notifier).open('settings.cloud');
    await settle();
    final everything = find.byKey(const Key('rxpos-everything'));
    await tester.scrollUntilVisible(everything, 250,
        scrollable: find.descendant(of: find.byType(CloudPage), matching: find.byType(Scrollable)).first);
    await settle();
    await tester.tap(everything);
    await settle();
    await tester.tap(find.text('Shifts'));
    await settle();
    expect(find.text('Ben Cashier'), findsOneWidget);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/119-everything-in-the-cloud.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.byKey(const Key('rxpos-everything-close')));
    await settle();
  });
}
