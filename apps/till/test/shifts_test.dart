import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Sales sales;
  late Shifts shifts;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    sales = Sales(db);
    shifts = Shifts(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, List<PaymentPart> parts, {int minute = 10}) =>
      sales.complete(cart: cart, tender: Tender(cart.figures.total, parts), session: cashier, settings: settings, now: at(minute));
  int count(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;

  test('expected cash is float + cash sales − cash given back + paid in − paid out', () {
    final s = shifts.start(cashier, float: 50000, now: now);
    expect(shifts.openOn(cashier.tillCode)!.id, s.id);
    final para = find('Paracetamol 500 mg'); // 1,000 a strip
    final a = sell(const Cart().add(para, 3), [const PaymentPart(PayMethod.cash, 3000)]);
    sell(const Cart().add(para, 2), [const PaymentPart(PayMethod.mobileMoney, 2000, reference: 'TX2001')], minute: 11);
    sell(const Cart().add(para, 5), [const PaymentPart(PayMethod.cash, 1500), const PaymentPart(PayMethod.card, 3500)], minute: 12);
    expect(count('SELECT COUNT(*) FROM sale WHERE shift_id = ?', [s.id]), 3);

    final line = SaleForReturn.load(db, a.id)!.lines.single;
    Returns(db).save(saleId: a.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: at(20));
    shifts.cash(cashier, paidIn: true, amount: 10000, reason: 'Change brought in', now: at(30));
    shifts.cash(cashier, paidIn: false, amount: 4000, reason: 'Petty expense', note: 'Milk', now: at(31));

    final f = shifts.figures(s.id);
    expect(f.salesCount, 3);
    expect(f.salesTotal, 10000);
    expect(f.byMethod, {'cash': 4500, 'mobile_money': 2000, 'card': 3500});
    expect(f.cashRefunds, 1000);
    expect(f.refundsCount, 1);
    expect(f.expected, 50000 + 4500 - 1000 + 10000 - 4000);
    expect(shifts.moves(s.id).map((m) => m.reason), ['Change brought in', 'Petty expense: Milk']);

    final closed = shifts.close(cashier, shiftId: s.id, counted: 59000, note: 'Coin short', now: at(600));
    expect(closed.expected, 59500);
    expect(closed.counted, 59000);
    expect(closed.difference, -500);
    expect(balanceWords(-500), 'short by UGX 500');
    expect(shifts.openOn(cashier.tillCode), isNull);
    expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'shift' AND entity_id = ?", [s.id]), 2);
    expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'cash_movement'"), 2);
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'shift_close'").single['summary'],
        'Shift closed: expected UGX 59,500, counted UGX 59,000, short by UGX 500');
  });

  test('one shift per till; nothing lands in a closed shift; a closed shift is never changed', () {
    final s = shifts.start(cashier, float: 0, now: now);
    expect(() => shifts.start(owner, float: 0, now: now), throwsA(isA<ShiftRefused>()));
    expect(() => db.execute('INSERT INTO shift (id, till_code, user_id, opened_at, day, opening_float) VALUES (?, ?, ?, 0, ?, 0)',
        [newId(), cashier.tillCode, cashier.userId, today]), throwsA(anything));
    shifts.close(cashier, shiftId: s.id, counted: 0, now: at(60));
    expect(() => shifts.close(cashier, shiftId: s.id, counted: 0, now: at(61)), throwsA(isA<ShiftRefused>()));
    expect(() => db.execute('UPDATE shift SET counted_cash = 5 WHERE id = ?', [s.id]), throwsA(anything));
    expect(() => db.execute('DELETE FROM shift WHERE id = ?', [s.id]), throwsA(anything));
    expect(() => db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, 0, ?, ?, 'paid_in', 5, 'x')",
        [newId(), s.id, today, cashier.userId]), throwsA(anything));
    expect(() => shifts.cash(cashier, paidIn: true, amount: 5, reason: 'Float top-up', now: at(62)), throwsA(isA<ShiftRefused>()));
    // A sale saved against the closed shift is refused by the database itself.
    expect(() => db.execute(
        'INSERT INTO sale (id, number, at, day, branch_id, user_id, price_list, subtotal, discount, vat, total, shift_id) '
        "VALUES (?, 'X1', 0, ?, (SELECT id FROM branch), ?, 'retail', 0, 0, 0, 0, ?)",
        [newId(), today, cashier.userId, s.id]), throwsA(anything));
    // With the shift closed, sales carry no shift.
    final sale = sell(const Cart().add(find('ORS sachet'), 1), [const PaymentPart(PayMethod.cash, 500)], minute: 70);
    expect(db.select('SELECT shift_id FROM sale WHERE id = ?', [sale.id]).single['shift_id'], isNull);
  });

  test('cash moves need a reason, a note for Other, and cannot take out more than is in the drawer', () {
    shifts.start(cashier, float: 20000, now: now);
    expect(() => shifts.cash(cashier, paidIn: true, amount: 0, reason: 'Float top-up', now: at(1)), throwsA(isA<ShiftRefused>()));
    expect(() => shifts.cash(cashier, paidIn: true, amount: 100, reason: 'Petty expense', now: at(1)), throwsA(isA<ShiftRefused>()));
    expect(() => shifts.cash(cashier, paidIn: false, amount: 100, reason: 'Other', now: at(1)), throwsA(isA<ShiftRefused>()));
    expect(() => shifts.cash(cashier, paidIn: false, amount: 100, reason: 'Other', note: 'x' * 201, now: at(1)), throwsA(isA<ShiftRefused>()));
    expect(() => shifts.cash(cashier, paidIn: false, amount: 20001, reason: 'Staff advance', now: at(1)), throwsA(isA<ShiftRefused>()));
    shifts.cash(cashier, paidIn: false, amount: 20000, reason: 'Cash taken to the bank or safe', now: at(1));
    expect(count('SELECT COUNT(*) FROM cash_movement'), 1);
    expect(() => db.execute('UPDATE cash_movement SET amount = 1'), throwsA(anything));
    expect(() => db.execute('DELETE FROM cash_movement'), throwsA(anything));
  });

  test('the count adds up notes and coins', () {
    expect(countedFrom({50000: 1, 20000: 2, 1000: 3, 500: 1, 50: 3}, 120), 50000 + 40000 + 3000 + 500 + 150 + 120);
    expect(() => countedFrom({1000: -1}, 0), throwsArgumentError);
    // Every random count adds up the same way, piece by piece.
    final r = Random(7);
    for (var i = 0; i < 200; i++) {
      final pieces = {for (final v in ugxCount) v: r.nextInt(40)};
      final coins = r.nextInt(500);
      var sum = coins;
      pieces.forEach((v, n) {
        for (var k = 0; k < n; k++) {
          sum += v;
        }
      });
      expect(countedFrom(pieces, coins), sum);
    }
  });

  test('closing the day needs every shift closed, keeps its figures and then takes nothing more', () {
    final day = DayClose(db);
    final s = shifts.start(cashier, float: 10000, now: now);
    final cart = const Cart().add(find('Paracetamol 500 mg'), 2);
    sell(cart, [const PaymentPart(PayMethod.cash, 2000)]);
    expect(() => day.close(owner, today, now: at(500)), throwsA(isA<ShiftRefused>()));
    expect(() => db.execute('INSERT INTO day_close (day, closed_at, user_id) VALUES (?, 0, ?)', [today, owner.userId]), throwsA(anything));
    expect(() => day.close(cashier, today, now: at(500)), throwsA(isA<ShiftRefused>())); // cashiers may not close the day

    shifts.close(cashier, shiftId: s.id, counted: 12000, now: at(490));
    expect(() => day.close(owner, dayOf(now.add(const Duration(days: 1))), now: at(500)), throwsA(isA<ShiftRefused>()));
    final snap = day.close(owner, today, now: at(500));
    expect(snap.salesCount, 1);
    expect(snap.salesTotal, 2000);
    expect(snap.cashNet, 2000);
    expect(() => day.close(owner, today, now: at(501)), throwsA(isA<ShiftRefused>()));

    final state = day.recent(today).first;
    expect(state.closed, isTrue);
    expect(state.closedBy, 'Owner');
    expect(state.snapshot.salesTotal, 2000);
    expect(day.recent(today), hasLength(7));

    // Nothing more lands on the closed day.
    expect(() => sell(cart, [const PaymentPart(PayMethod.cash, 2000)], minute: 510), throwsA(anything));
    expect(() => shifts.start(cashier, float: 0, now: at(520)), throwsA(isA<ShiftRefused>()));
    expect(() => db.execute('UPDATE day_close SET snapshot = ?', ['{}']), throwsA(anything));
    expect(() => db.execute('DELETE FROM day_close'), throwsA(anything));
    expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'day_close'"), 1);
    expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'day_close'"), 1);
    expect(sales.recheckStock(), isEmpty);
  });

  test('a role without shifts may not open one; settings decide when the till asks', () {
    People(db).setPermissions('cashier', {'sell'}, byUserId: owner.userId);
    final limited = Session.forUser(db, cashier.userId);
    expect(() => shifts.start(limited, float: 0, now: now), throwsA(isA<ShiftRefused>()));
    expect(Settings.read(db).shiftRequired, isTrue);
    expect(Settings.read(db).blindCashUp, isFalse);
    db.setSetting('shift.blind', true);
    db.setSetting('shift.required', false);
    expect(Settings.read(db).blindCashUp, isTrue);
    expect(Settings.read(db).shiftRequired, isFalse);
  });

  test('the shift report and day report print the drawer sums, and a blind report leaves them out', () {
    final s = shifts.start(cashier, float: 30000, now: now);
    sell(const Cart().add(find('Paracetamol 500 mg'), 2), [const PaymentPart(PayMethod.cash, 2000)]);
    shifts.close(cashier, shiftId: s.id, counted: 32000, now: at(300));
    const style = ReceiptStyle(width: 32);
    final z = plainText(layoutShiftReport(db, s.id, style)!, 32);
    expect(z, contains('SHIFT REPORT (Z)'));
    expect(z, contains('Expected'));
    expect(z, contains('32,000'));
    expect(z, contains('BALANCED'));
    final blind = plainText(layoutShiftReport(db, s.id, style, money: false)!, 32);
    expect(blind, isNot(contains('Expected')));
    expect(blind, isNot(contains('BALANCED')));
    DayClose(db).close(owner, today, now: at(400));
    final d = plainText(layoutDayReport(db, DayClose(db).state(today), style), 32);
    expect(d, contains('DAY REPORT 13/12/2026'));
    expect(d, contains('Cash for the day'));
  });

  test('the newest closed day can be reopened with a reason, keeps the close it undid, and closes again', () {
    final day = DayClose(db);
    final s = shifts.start(cashier, float: 0, now: now);
    final cart = const Cart().add(find('Paracetamol 500 mg'), 2);
    sell(cart, [const PaymentPart(PayMethod.cash, 2000)]);
    shifts.close(cashier, shiftId: s.id, counted: 2000, now: at(100));
    day.close(owner, today, now: at(110));

    expect(() => day.reopen(cashier, today, reason: 'Last customer'), throwsA(isA<ShiftRefused>())); // no permission
    expect(() => day.reopen(owner, today, reason: ' '), throwsA(isA<ShiftRefused>()));
    expect(() => day.reopen(owner, dayOf(now.subtract(const Duration(days: 1))), reason: 'Not closed'), throwsA(isA<ShiftRefused>()));
    expect(() => db.execute('DELETE FROM day_close'), throwsA(anything));

    day.reopen(owner, today, reason: 'Closed before the last customer paid', now: at(120));
    final open = day.state(today);
    expect(open.closed, isFalse);
    expect(open.reopens.single.reason, 'Closed before the last customer paid');
    expect(open.reopens.single.by, 'Owner');
    expect(count("SELECT COUNT(*) FROM day_reopen WHERE snapshot LIKE '%2000%'"), 1);
    expect(() => db.execute('DELETE FROM day_reopen'), throwsA(anything));

    // Selling goes on, then the day closes again with the new figures.
    final s2 = shifts.start(cashier, float: 0, now: at(130));
    sell(cart, [const PaymentPart(PayMethod.cash, 2000)], minute: 131);
    shifts.close(cashier, shiftId: s2.id, counted: 2000, now: at(140));
    final again = day.close(owner, today, now: at(150));
    expect(again.salesTotal, 4000);
    expect(day.state(today).closed, isTrue);
    expect(day.state(today).reopens, hasLength(1));
    expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'day_reopen'"), 1);
    expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'day_reopen'"), 1);

    // Only the newest closed day may be reopened.
    final tomorrow = now.add(const Duration(days: 1, hours: 12));
    day.close(owner, dayOf(tomorrow), now: tomorrow);
    expect(day.lastClosed(), dayOf(tomorrow));
    expect(() => day.reopen(owner, today, reason: 'Too late for this one', now: tomorrow), throwsA(isA<ShiftRefused>()));
  });

  test('checklists: what was left unticked goes in the audit log', () {
    shifts.start(cashier, float: 50000, now: at(1));
    recordChecklist(db, userId: cashier.userId, opening: true, ticked: {openingChecklist[0], openingChecklist[1]}, now: at(1));
    final e = db.select("SELECT summary, detail FROM audit_log WHERE action = 'checklist_open'").single;
    expect(e['summary'], 'Opening checklist: 2 of 4 ticked');
    expect(e['detail'] as String, contains('fridge temperature'));
    recordChecklist(db, userId: cashier.userId, opening: false, ticked: closingChecklist.toSet(), now: at(60));
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'checklist_close'").single['summary'], 'Closing checklist: all 4 ticked');
  });

  test('on duty today: who signed in, from when, and their shift', () {
    db.execute("INSERT INTO audit_log (id, at, day, user_id, action, summary) VALUES ('a1', ?, ?, ?, 'sign_in', 'in')",
        [at(-30).millisecondsSinceEpoch, today, cashier.userId]);
    db.execute("INSERT INTO audit_log (id, at, day, user_id, action, summary) VALUES ('a2', ?, ?, ?, 'sign_in', 'in')",
        [at(-5).millisecondsSinceEpoch, today, owner.userId]);
    shifts.start(cashier, float: 50000, now: at(1));
    final duty = onDuty(db, today);
    expect(duty.map((d) => d.userId), [cashier.userId, owner.userId]);
    expect(duty.first.onShift, isTrue);
    expect(duty.first.firstIn, at(-30));
    expect(duty.last.shiftFrom, isNull);
  });
}
