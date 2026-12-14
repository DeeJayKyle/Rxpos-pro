import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/alerts.dart';
import 'package:rxpos_pro/data/audit.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/safety.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final yesterday = DateTime(2026, 12, 12, 10);
  final now = DateTime(2026, 12, 13, 9);
  late AppDatabase db;
  late Session owner, cashier;

  /// Yesterday: a plain sale, a 15% discount, a 5% one, a void, a part refund, and a shift 1,000 short.
  void day() {
    String sell(Session who, String name, int qty, {int pct = 0, int minutes = 0}) {
      final t = yesterday.add(Duration(minutes: minutes));
      var cart = const Cart().add(Catalog(db).search(name, dayOf(t)).firstWhere((p) => p.name == name), qty);
      if (pct > 0) cart = cart.setPctOff(0, pct);
      final due = cart.clientDue;
      return Sales(db).complete(cart: cart, tender: Tender(due, [PaymentPart(PayMethod.cash, due)]), session: who, settings: const Settings(), now: t).id;
    }

    final shift = Shifts(db).start(cashier, float: 50000, now: yesterday.subtract(const Duration(hours: 1)));
    sell(cashier, 'Paracetamol 500 mg', 2);
    sell(owner, 'Amoxicillin 500 mg', 10, pct: 15, minutes: 5);
    sell(cashier, 'Cetirizine 10 mg', 2, pct: 5, minutes: 10);
    final v = sell(cashier, 'ORS sachet', 2, minutes: 20);
    Returns(db).voidSale(saleId: v, reason: 'Wrong client', session: owner, settings: const Settings(), now: yesterday.add(const Duration(minutes: 30)));
    final r = sell(cashier, 'Ibuprofen 400 mg', 4, minutes: 40);
    final line = db.select('SELECT id FROM sale_line WHERE sale_id = ?', [r]).single['id']! as String;
    Returns(db).save(saleId: r, qty: {line: 1}, reason: returnReasons.first, session: owner, settings: const Settings(),
        now: yesterday.add(const Duration(minutes: 50)));
    Shifts(db).close(cashier, shiftId: shift.id, counted: 45000, now: yesterday.add(const Duration(hours: 8)));
  }

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: yesterday.subtract(const Duration(days: 1)));
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  test('the safety check finds voids, discounts over the limit, refunds and drawers off; voids are not counted as refunds', () {
    day();
    final c = safetyCheck(db, dayOf(yesterday));
    expect(c.voids.single.who, owner.userName);
    expect(c.voids.single.detail, contains('Wrong client'));
    expect(c.voids.single.detail, contains('sold by ${cashier.userName}'));
    expect(c.discounts.single.who, owner.userName, reason: 'the 5% discount is under 10%');
    expect(c.discounts.single.detail, startsWith('15% off'));
    expect(c.refunds.single.detail, contains(returnReasons.first), reason: 'the void is not a refund as well');
    final expected = db.select('SELECT expected_cash FROM shift').single['expected_cash']! as int;
    expect(expected, greaterThan(45000));
    expect(c.cash.single.amount, 45000 - expected);
    expect(c.cash.single.detail, contains('counted'));
    expect(c.count, 4);
    expect(c.words, '1 void, 1 discount over 10%, 1 refund, 1 drawer off');
    expect(safetyCheck(db, dayOf(yesterday), overPct: 4).discounts.length, 2);
    expect(safetyCheck(db, dayOf(now)).clear, isTrue);
  });

  test('the owner\'s bell says when yesterday needs a look; a cashier\'s does not', () {
    day();
    final a = Alerts(db).today(owner, now: now, settings: const Settings()).where((a) => a.kind == 'safety').single;
    expect(a.title, 'Safety check: 4 things from yesterday');
    expect(a.why, '1 void, 1 discount over 10%, 1 refund, 1 drawer off. Look them over.');
    expect(a.page, 'reports.safety');
    expect(Alerts(db).today(cashier, now: now, settings: const Settings()).where((a) => a.kind == 'safety'), isEmpty);
    expect(Alerts(db).today(owner, now: now.add(const Duration(days: 1)), settings: const Settings()).where((a) => a.kind == 'safety'), isEmpty);
  });

  test('the audit log narrows by person, kind and risk', () {
    day();
    final d = dayOf(yesterday);
    final all = auditEntries(db, day: d);
    expect(all, isNotEmpty);
    expect(auditEntries(db, day: d, userId: cashier.userId).every((e) => e.userName == cashier.userName), isTrue);
    final sales = auditEntries(db, day: d, kind: AuditKind.sales);
    expect(sales.map((e) => e.action), containsAll(['void', 'return']));
    expect(sales.every((e) => e.kind == AuditKind.sales), isTrue);
    final money = auditEntries(db, day: d, kind: AuditKind.money);
    expect(money.map((e) => e.action), containsAll(['shift_open', 'shift_close']));
    final risky = auditEntries(db, day: d, riskyOnly: true);
    expect(risky.map((e) => e.action).toSet(), {'void', 'return'});
    expect(auditEntries(db, day: d, kind: AuditKind.other).every((e) => e.kind == AuditKind.other), isTrue);
    expect(AuditKind.of('void'), AuditKind.sales);
    expect(AuditKind.of('something_new'), AuditKind.other);
    expect(auditPeople(db).map((p) => p.$2), containsAll([owner.userName, cashier.userName]));
  });

  testWidgets('the safety check page opens on yesterday, and the audit log filters', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    day();
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    c.read(pageProvider.notifier).open('reports.safety');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Yesterday'), findsOneWidget);
    for (final t in ['Void', 'Discount', 'Refund', 'Drawer short']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.textContaining('Short UGX'), findsOneWidget);
    await tester.tap(find.byTooltip('Day after'));
    await tester.pump();
    expect(find.textContaining('Nothing to look at'), findsOneWidget);

    c.read(pageProvider.notifier).open('reports.audit');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byTooltip('Day before'));
    await tester.pump();
    final before = find.byIcon(Icons.flag).evaluate().length;
    final risky = auditEntries(db, day: dayOf(yesterday), riskyOnly: true).length;
    expect(before, risky, reason: 'each risky line has a flag');
    await tester.tap(find.text('Risky only'));
    await tester.pump();
    expect(find.text('$risky lines'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pump();
    expect(find.text('Risky only'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
