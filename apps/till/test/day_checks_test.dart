import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/day_checks.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner, cashier;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  String sell(Session who, String name, int qty, {PayMethod method = PayMethod.cash, String ref = '', DateTime? at}) {
    final t = at ?? now;
    final cart = const Cart().add(Catalog(db).search(name, dayOf(t)).firstWhere((p) => p.name == name), qty);
    final due = cart.clientDue;
    return Sales(db).complete(
        cart: cart, tender: Tender(due, [PaymentPart(method, due, reference: ref)]), session: who, settings: const Settings(), now: t).id;
  }

  test('a mobile money statement is read by its column names, money in only', () {
    const csv = 'Merchant statement,,,,\n'
        'Account,Sample Pharmacy,,,\n'
        'Date,Transaction ID,From,Type,Amount\n'
        '13/12/2026 09:05,MP261213A1,0772 100200,Payment received,"3,000"\n'
        '13/12/2026 10:15,MP261213B2,0701 555000,Payment received,UGX 6000\n'
        '13/12/2026 11:00,MP261213C3,,Withdrawal,20000\n'
        '2026-12-12 18:00,MP261212Z9,0700 000111,Payment received,1500\n';
    final lines = parseMomoStatement(csv)!;
    expect(lines.map((l) => l.amount), [3000, 6000, 1500]);
    expect(lines.first.reference, 'MP261213A1');
    expect(lines.first.from, '0772 100200');
    expect(lines.first.at, DateTime(2026, 12, 13, 9, 5));
    expect(lines.last.at, DateTime(2026, 12, 12, 18));
    expect(parseMomoStatement('Name,Phone\nA,1\n'), isNull);
    expect(parseMomoStatement(''), isNull);
  });

  test('matching: by reference first, then by amount at the nearest time; the rest is flagged on each side', () {
    final till = [
      TillMomo('W1-000001', DateTime(2026, 12, 13, 9, 4), 3000, 'MP261213A1'), // reference matches
      TillMomo('W1-000002', DateTime(2026, 12, 13, 10, 14), 6000, ''), // amount and time match
      TillMomo('W1-000003', DateTime(2026, 12, 13, 12, 0), 9000, ''), // nothing came in for it
    ];
    final statement = [
      MomoLine(DateTime(2026, 12, 13, 9, 5), 3000, 'MP261213A1', ''),
      MomoLine(DateTime(2026, 12, 13, 8, 0), 6000, 'X1', ''), // same amount, further off in time
      MomoLine(DateTime(2026, 12, 13, 10, 15), 6000, 'X2', ''),
      MomoLine(DateTime(2026, 12, 13, 16, 0), 4000, 'X3', ''), // no sale for it
      MomoLine(DateTime(2026, 12, 12, 16, 0), 9000, 'X4', ''), // yesterday: left out
    ];
    final m = matchMomo(till, statement, day: '2026-12-13');
    expect(m.matched.map((p) => (p.$1.document, p.$2.reference)), [('W1-000001', 'MP261213A1'), ('W1-000002', 'X2')]);
    expect(m.onlyTill.map((t) => t.document), ['W1-000003']);
    expect(m.onlyStatement.map((s) => s.reference), ['X1', 'X3']);
    expect(m.clean, isFalse);
    expect(m.tillTotal, 18000);
    expect(m.statementTotal, 3000 + 6000 + 6000 + 4000);
    expect(matchMomo(const [], const [], day: '2026-12-13').clean, isTrue);
  });

  test('the till\'s mobile money for a day leaves voided sales out', () {
    sell(cashier, 'Paracetamol 500 mg', 2, method: PayMethod.mobileMoney, ref: 'MP0001');
    final voided = sell(owner, 'ORS sachet', 2, method: PayMethod.mobileMoney, ref: 'MP0002');
    sell(cashier, 'Cetirizine 10 mg', 1);
    Returns(db).voidSale(saleId: voided, reason: 'Wrong client', session: owner, settings: const Settings(), now: now);
    final m = tillMomo(db, today);
    expect(m.map((t) => t.reference), ['MP0001']);
    expect(m.single.amount, 2000);
  });

  test('shift counts for the day, and the checks kept in the audit log', () {
    final s = Shifts(db).start(cashier, float: 50000, now: now);
    sell(cashier, 'Paracetamol 500 mg', 2);
    Shifts(db).close(cashier, shiftId: s.id, counted: 51000, now: now.add(const Duration(hours: 8)));
    final counts = shiftCounts(db, today);
    expect(counts.single.expected, 52000);
    expect(counts.single.diff, -1000);
    recordDayChecks(db, userId: owner.userId, day: today, cashDiff: -1000, momoTill: 0, cardTill: 5000, cardSettled: 5000, note: 'Coin missing', now: now);
    final a = db.select("SELECT summary FROM audit_log WHERE action = 'day_checks'").single['summary']! as String;
    expect(a, contains('cash short UGX 1,000'));
    expect(a, contains('card right'));
    expect(a, contains('Coin missing'));
  });

  test('a handover note is shown once to each other person in the next day', () {
    expect(writeHandover(db, userId: cashier.userId, text: '   ', now: now), isEmpty);
    writeHandover(db, userId: cashier.userId, text: 'Fridge door sticks. Mrs Okello collects her insulin at 9.', now: now);
    expect(handoverFor(db, cashier.userId, now), isNull, reason: 'not to the person who wrote it');
    final h = handoverFor(db, owner.userId, now.add(const Duration(hours: 2)))!;
    expect(h.text, startsWith('Fridge door sticks'));
    expect(h.from, cashier.userName);
    expect(handoverFor(db, owner.userId, now.add(const Duration(hours: 25))), isNull, reason: 'a day later it is old news');
    markHandoverRead(db, handoverId: h.id, userId: owner.userId, now: now);
    expect(handoverFor(db, owner.userId, now.add(const Duration(hours: 3))), isNull);
  });

  test('the staff board counts each person\'s month, voided sales apart', () {
    sell(cashier, 'Paracetamol 500 mg', 2);
    sell(cashier, 'Cetirizine 10 mg', 1);
    final v = sell(owner, 'ORS sachet', 2);
    sell(owner, 'Amoxicillin 500 mg', 3, at: DateTime(2026, 11, 30, 12));
    Returns(db).voidSale(saleId: v, reason: 'Wrong client', session: owner, settings: const Settings(), now: now);
    final board = staffBoard(db, '2026-12');
    expect(board.first.name, cashier.userName);
    expect(board.first.sales, 2);
    expect(board.first.total, 4000);
    expect(board.first.average, 2000);
    final o = board.firstWhere((s) => s.userId == owner.userId);
    expect(o.sales, 0);
    expect(o.voids, 1);
    expect(staffBoard(db, '2026-11').single.total, 9000);
    expect(staffBoard(db, '2026-10'), isEmpty);
  });
}
