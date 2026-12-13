import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/money.dart';
import 'package:rxpos_pro/data/payroll.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';

// Pay follows the same rules as RxPOS: Uganda PAYE bands, NSSF 5% from the person and 10% from the pharmacy, unpaid
// absence off the basic when asked, advances taken back once. A paid month never changes.
void main() {
  late AppDatabase db;
  late Payroll payroll;
  late Session owner;
  final now = DateTime(2026, 12, 13, 9);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    payroll = Payroll(db);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String add(String name, int basic, {int allowances = 0, int overtimeRate = 0, bool paye = true, bool nssf = true}) => payroll.saveStaff(
      owner, StaffRow(id: '', name: name, basic: basic, allowances: allowances, overtimeRate: overtimeRate, paye: paye, nssf: nssf, paidBy: 'bank'),
      now: now);

  test('PAYE follows the Uganda bands', () {
    expect(payeUganda(235000), 0);
    expect(payeUganda(300000), 6500);
    expect(payeUganda(335000), 10000);
    expect(payeUganda(400000), 23000);
    expect(payeUganda(1000000), 202000);
    expect(payeUganda(11000000), 3302000);
  });

  test('staff need a name and a basic salary; only people with the payroll permission see pay', () {
    expect(() => add('', 300000), throwsA(isA<PayrollRefused>()));
    expect(() => add('Opio Mark', 0), throwsA(isA<PayrollRefused>()));
    final cashier = SampleData.firstSession(db);
    expect(() => payroll.saveStaff(cashier, const StaffRow(id: '', name: 'X', basic: 1), now: now), throwsA(isA<PayrollRefused>()));
    final id = add('Opio Mark', 500000);
    expect(payroll.staff().single.deductions, 'PAYE and NSSF');
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'staff_added'").single['summary'], contains('Opio Mark'));
    expect(payroll.staffCsv(), contains('Opio Mark'));
    expect(id, isNotEmpty);
  });

  test('a month\'s pay: overtime in, unpaid absence off, PAYE, NSSF and open advances taken off', () {
    final opio = add('Opio Mark', 520000, allowances: 80000, overtimeRate: 3000);
    final akello = add('Akello Ruth', 300000, paye: false, nssf: false);
    payroll.mark(owner, opio, '2026-12-01', 'present', overtimeHours: 4, now: now);
    payroll.mark(owner, opio, '2026-12-02', 'absent', now: now);
    payroll.mark(owner, opio, '2026-12-02', 'absent', overtimeHours: 0, now: now); // marking again replaces
    expect(payroll.everyoneElsePresent(owner, '2026-12-02', now: now), 1);
    expect(() => payroll.mark(owner, opio, '2026-12-20', 'present', now: now), throwsA(isA<PayrollRefused>()), reason: 'not yet');

    payroll.giveAdvance(owner, akello, amount: 50000, method: 'bank', note: 'school fees', now: now);
    final advanceExpense = db.select('SELECT category, amount FROM expense').single;
    expect(advanceExpense['category'], 'Salaries');
    expect(advanceExpense['amount'], 50000);

    final run = payroll.prepare(owner, '2026-12', workingDays: 26, deductAbsence: true, now: now);
    final o = run.lines.firstWhere((l) => l.staffId == opio);
    expect(o.overtime, 12000);
    expect(o.unpaidDays, 1);
    expect(o.absence, 20000);
    expect(o.gross, 520000 + 80000 + 12000 - 20000);
    expect(o.paye, payeUganda(592000));
    expect(o.nssfEmployee, 29600);
    expect(o.nssfEmployer, 59200);
    expect(o.net, 592000 - o.paye - 29600);
    final a = run.lines.firstWhere((l) => l.staffId == akello);
    expect(a.paye + a.nssfEmployee, 0);
    expect(a.advances, 50000);
    expect(a.net, 250000);
    expect(run.totals.cost, run.totals.gross + run.totals.nssfEmployer);
    expect(payroll.runCsv(run), contains('Total'));

    // a draft can be worked out again
    final again = payroll.prepare(owner, '2026-12', deductAbsence: false, now: now);
    expect(again.lines.firstWhere((l) => l.staffId == opio).absence, 0);
  });

  test('paying a month records the pay as expenses, closes the advances, and locks the month', () {
    final opio = add('Opio Mark', 600000);
    payroll.giveAdvance(owner, opio, amount: 100000, method: 'bank', now: now);
    payroll.prepare(owner, '2026-12', now: now);
    final bankBefore = Money(db).balances()[bankAccount]!;
    payroll.pay(owner, '2026-12', method: 'bank', now: now);
    final run = payroll.run('2026-12')!;
    expect(run.paid, isTrue);
    final t = run.totals;
    expect(Money(db).balances()[bankAccount], bankBefore - t.net - t.statutory);
    expect(db.select("SELECT COUNT(*) n FROM expense WHERE category = 'Salaries'").first['n'], 3);
    expect(payroll.openAdvances(), isEmpty);
    expect(payroll.advances().single.takenBackIn, '2026-12');

    expect(() => payroll.pay(owner, '2026-12', method: 'bank', now: now), throwsA(isA<PayrollRefused>()));
    expect(() => payroll.prepare(owner, '2026-12', now: now), throwsA(isA<PayrollRefused>()));
    expect(() => payroll.mark(owner, opio, '2026-12-05', 'absent', now: now), throwsA(isA<PayrollRefused>()));
    expect(() => db.execute('UPDATE payroll_line SET net = 0'), throwsA(anything));
    expect(() => db.execute("INSERT INTO attendance (id, staff_id, day, status, updated_at) VALUES ('x', ?, '2026-12-06', 'absent', 0)", [opio]),
        throwsA(anything));
    expect(db.select("SELECT COUNT(*) n FROM audit_log WHERE action = 'payroll_paid'").first['n'], 1);

    // next month does not take the same advance back again
    final jan = payroll.prepare(owner, '2027-01', now: DateTime(2027, 1, 31, 9));
    expect(jan.lines.single.advances, 0);
  });

  test('pay that the advances would make negative is refused', () {
    final opio = add('Opio Mark', 200000, paye: false, nssf: false);
    payroll.giveAdvance(owner, opio, amount: 250000, method: 'bank', now: now);
    payroll.prepare(owner, '2026-12', now: now);
    expect(() => payroll.pay(owner, '2026-12', method: 'bank', now: now), throwsA(isA<PayrollRefused>()));
  });
}
