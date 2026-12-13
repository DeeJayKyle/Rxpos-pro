import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'backoffice.dart' show Expenses;
import 'database.dart';
import 'docs.dart';
import 'money.dart';
import 'sales.dart';

/// Staff pay: the people on the payroll, their attendance, pay given ahead, and each month's payroll. Paying a month
/// records the net pay and what is owed to URA and NSSF as ordinary expenses under Salaries, so the cash book, the
/// reports and the profit all include pay. Only people with the payroll permission see any of it.
class PayrollRefused extends MoneyRefused {
  PayrollRefused(super.message);
}

const nssfEmployeeBp = 500; // 5% of gross, taken off the person's pay
const nssfEmployerBp = 1000; // 10% of gross, paid by the pharmacy on top
const attendanceKinds = {'present': 'Present', 'absent': 'Absent', 'leave': 'Leave', 'sick': 'Sick', 'off': 'Day off'};
const paidByWords = {'cash': 'Cash', 'mobile_money': 'Mobile money', 'bank': 'Bank transfer', 'cheque': 'Cheque'};

int _pct(int amount, int bp) => (amount * bp + 5000) ~/ 10000;

/// Uganda PAYE on a resident's monthly taxable pay (Income Tax Act, Third Schedule), in whole shillings.
int payeUganda(int gross) {
  if (gross <= 235000) return 0;
  if (gross <= 335000) return ((gross - 235000) * 10 + 50) ~/ 100;
  if (gross <= 410000) return 10000 + ((gross - 335000) * 20 + 50) ~/ 100;
  var tenths = 250000 + (gross - 410000) * 3; // in tenths of a shilling: 25,000 + 30% over 410,000
  if (gross > 10000000) tenths += gross - 10000000; // and another 10% over 10 million
  return (tenths + 5) ~/ 10;
}

class StaffRow {
  const StaffRow({
    required this.id,
    required this.name,
    this.job = '',
    this.phone = '',
    this.started,
    required this.basic,
    this.allowances = 0,
    this.overtimeRate = 0,
    this.paye = true,
    this.nssf = true,
    this.nssfNo = '',
    this.tin = '',
    this.paidBy = 'cash',
    this.payTo = '',
    this.active = true,
  });
  final String id;
  final String name;
  final String job;
  final String phone;
  final String? started;
  final int basic;
  final int allowances;
  final int overtimeRate;
  final bool paye;
  final bool nssf;
  final String nssfNo;
  final String tin;
  final String paidBy;
  final String payTo;
  final bool active;

  String get deductions => paye && nssf ? 'PAYE and NSSF' : paye ? 'PAYE' : nssf ? 'NSSF' : 'None';
}

class AttendanceMark {
  const AttendanceMark(this.staffId, this.day, this.status, this.overtimeHours);
  final String staffId;
  final String day;
  final String status;
  final double overtimeHours;
}

class AdvanceRow {
  const AdvanceRow(this.id, this.number, this.staffId, this.name, this.amount, this.day, this.note, this.takenBackIn);
  final String id;
  final String number;
  final String staffId;
  final String name;
  final int amount;
  final String day;
  final String note;
  final String? takenBackIn; // the paid month that took it back, or null while open
}

/// One person's pay for a month.
class PayLine {
  const PayLine({
    required this.staffId,
    required this.name,
    required this.job,
    required this.basic,
    required this.allowances,
    required this.overtimeHours,
    required this.overtime,
    required this.unpaidDays,
    required this.absence,
    required this.paye,
    required this.nssfEmployee,
    required this.nssfEmployer,
    required this.advances,
    required this.advanceIds,
    required this.present,
    required this.leave,
  });
  final String staffId;
  final String name;
  final String job;
  final int basic;
  final int allowances;
  final double overtimeHours;
  final int overtime;
  final int unpaidDays;
  final int absence;
  final int paye;
  final int nssfEmployee;
  final int nssfEmployer;
  final int advances;
  final List<String> advanceIds;
  final int present;
  final int leave;
  int get gross => basic + allowances + overtime - absence;
  int get net => gross - paye - nssfEmployee - advances;
}

class PayrollTotals {
  const PayrollTotals(this.gross, this.paye, this.nssfEmployee, this.nssfEmployer, this.advances, this.net);
  final int gross;
  final int paye;
  final int nssfEmployee;
  final int nssfEmployer;
  final int advances;
  final int net;
  int get cost => gross + nssfEmployer; // what the month costs the pharmacy
  int get statutory => paye + nssfEmployee + nssfEmployer; // owed to URA and NSSF

  static PayrollTotals of(List<PayLine> lines) => PayrollTotals(
        lines.fold(0, (a, l) => a + l.gross),
        lines.fold(0, (a, l) => a + l.paye),
        lines.fold(0, (a, l) => a + l.nssfEmployee),
        lines.fold(0, (a, l) => a + l.nssfEmployer),
        lines.fold(0, (a, l) => a + l.advances),
        lines.fold(0, (a, l) => a + l.net),
      );
}

class PayrollRun {
  const PayrollRun(this.id, this.month, this.workingDays, this.deductAbsence, this.paid, this.paidDay, this.lines);
  final String id;
  final String month;
  final int workingDays;
  final bool deductAbsence;
  final bool paid;
  final String? paidDay;
  final List<PayLine> lines;
  PayrollTotals get totals => PayrollTotals.of(lines);
}

/// A person's pay for [month] from their attendance and their advances still open.
PayLine payLine(StaffRow s, List<AttendanceMark> marks, List<AdvanceRow> openAdvances, {int workingDays = 26, bool deductAbsence = false}) {
  final mine = marks.where((m) => m.staffId == s.id).toList();
  final unpaid = mine.where((m) => m.status == 'absent').length;
  final hours = mine.fold(0.0, (a, m) => a + m.overtimeHours);
  final overtime = (hours * s.overtimeRate).round();
  final absence = deductAbsence && workingDays > 0 ? ((s.basic * unpaid / workingDays).round()).clamp(0, s.basic) : 0;
  final gross = s.basic + s.allowances + overtime - absence;
  final adv = openAdvances.where((a) => a.staffId == s.id).toList();
  return PayLine(
    staffId: s.id,
    name: s.name,
    job: s.job,
    basic: s.basic,
    allowances: s.allowances,
    overtimeHours: hours,
    overtime: overtime,
    unpaidDays: deductAbsence ? unpaid : 0,
    absence: absence,
    paye: s.paye ? payeUganda(gross) : 0,
    nssfEmployee: s.nssf ? _pct(gross, nssfEmployeeBp) : 0,
    nssfEmployer: s.nssf ? _pct(gross, nssfEmployerBp) : 0,
    advances: adv.fold(0, (a, x) => a + x.amount),
    advanceIds: [for (final a in adv) a.id],
    present: mine.where((m) => m.status == 'present').length,
    leave: mine.where((m) => m.status == 'leave' || m.status == 'sick').length,
  );
}

class Payroll {
  Payroll(this.db);
  final AppDatabase db;

  void _may(Session session) {
    if (!session.can('payroll')) throw PayrollRefused('Your role may not see or change staff pay');
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Staff

  List<StaffRow> staff({bool withLeft = false}) => [
        for (final r in db.select('SELECT * FROM staff_member WHERE ? OR active = 1 ORDER BY active DESC, name COLLATE NOCASE', [withLeft ? 1 : 0]))
          StaffRow(
            id: r['id']! as String,
            name: r['name']! as String,
            job: r['job']! as String,
            phone: r['phone']! as String,
            started: r['started'] as String?,
            basic: r['basic']! as int,
            allowances: r['allowances']! as int,
            overtimeRate: r['overtime_rate']! as int,
            paye: r['paye'] == 1,
            nssf: r['nssf'] == 1,
            nssfNo: r['nssf_no']! as String,
            tin: r['tin']! as String,
            paidBy: r['paid_by']! as String,
            payTo: r['pay_to']! as String,
            active: r['active'] == 1,
          ),
      ];

  /// Adds a person (id empty) or changes one.
  String saveStaff(Session session, StaffRow s, {DateTime? now}) {
    _may(session);
    final name = s.name.trim();
    if (name.isEmpty) throw PayrollRefused('Enter the person\'s full name');
    if (name.length > 80) throw PayrollRefused('Keep the name to 80 characters');
    if (s.basic <= 0) throw PayrollRefused('Enter the basic salary a month');
    if (s.allowances < 0 || s.overtimeRate < 0) throw PayrollRefused('Allowances and overtime pay cannot be below 0');
    if (!paidByWords.containsKey(s.paidBy)) throw PayrollRefused('Say how they are paid');
    if (s.job.trim().length > 60 || s.phone.trim().length > 30 || s.nssfNo.trim().length > 30 || s.tin.trim().length > 30 || s.payTo.trim().length > 60) {
      throw PayrollRefused('One of the details is too long');
    }
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final isNew = s.id.isEmpty;
      final id = isNew ? newId() : s.id;
      final values = [name, s.job.trim(), s.phone.trim(), s.started, s.basic, s.allowances, s.overtimeRate, s.paye ? 1 : 0, s.nssf ? 1 : 0,
        s.nssfNo.trim(), s.tin.trim(), s.paidBy, s.payTo.trim(), s.active ? 1 : 0, at];
      if (isNew) {
        db.execute('INSERT INTO staff_member (name, job, phone, started, basic, allowances, overtime_rate, paye, nssf, nssf_no, tin, paid_by, '
            'pay_to, active, updated_at, id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [...values, id]);
      } else {
        if (db.select('SELECT 1 FROM staff_member WHERE id = ?', [id]).isEmpty) throw PayrollRefused('That person is gone');
        db.execute('UPDATE staff_member SET name = ?, job = ?, phone = ?, started = ?, basic = ?, allowances = ?, overtime_rate = ?, paye = ?, '
            'nssf = ?, nssf_no = ?, tin = ?, paid_by = ?, pay_to = ?, active = ?, updated_at = ? WHERE id = ?', [...values, id]);
      }
      recordChange(db, t, session.tillCode, 'staff_member', id, {
        'id': id, 'name': name, 'job': s.job.trim(), 'phone': s.phone.trim(), 'started': s.started, 'basic': s.basic, 'allowances': s.allowances,
        'overtimeRate': s.overtimeRate, 'paye': s.paye, 'nssf': s.nssf, 'nssfNo': s.nssfNo.trim(), 'tin': s.tin.trim(), 'paidBy': s.paidBy,
        'payTo': s.payTo.trim(), 'active': s.active, 'updatedAt': at,
      });
      audit(db, userId: session.userId, action: isNew ? 'staff_added' : 'staff_changed', entity: 'staff_member', entityId: id, now: t,
          summary: '${isNew ? 'Staff added' : 'Staff changed'}: $name, basic UGX ${shillings(s.basic)}${s.active ? '' : ', left'}');
      return id;
    });
  }

  String staffCsv() {
    final out = StringBuffer('Name,Job,Phone,Started,Basic,Allowances,Overtime an hour,PAYE,NSSF,NSSF number,TIN,Paid by,Account,On the payroll\n');
    for (final s in staff(withLeft: true)) {
      out.writeln([s.name, s.job, s.phone, s.started ?? '', s.basic, s.allowances, s.overtimeRate, s.paye ? 'yes' : 'no', s.nssf ? 'yes' : 'no',
        s.nssfNo, s.tin, paidByWords[s.paidBy], s.payTo, s.active ? 'yes' : 'no'].map(csvCell).join(','));
    }
    return out.toString();
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Attendance

  List<AttendanceMark> marks({required String from, required String to}) => [
        for (final r in db.select('SELECT staff_id, day, status, overtime_hours FROM attendance WHERE day BETWEEN ? AND ?', [from, to]))
          AttendanceMark(r['staff_id']! as String, r['day']! as String, r['status']! as String, (r['overtime_hours']! as num).toDouble()),
      ];

  List<AttendanceMark> monthMarks(String month) => marks(from: '$month-01', to: '$month-31');

  /// Marks one person for a day. Marking again replaces the mark. A paid month takes no more marks.
  void mark(Session session, String staffId, String day, String status, {double overtimeHours = 0, DateTime? now}) {
    _may(session);
    if (!attendanceKinds.containsKey(status)) throw PayrollRefused('Pick present, absent, leave, sick or day off');
    if (overtimeHours < 0 || overtimeHours > 24) throw PayrollRefused('Overtime is between 0 and 24 hours');
    final t = now ?? DateTime.now();
    if (day.compareTo(dayOf(t)) > 0) throw PayrollRefused('That day has not come yet');
    if (_paidMonth(day.substring(0, 7))) throw PayrollRefused('${day.substring(0, 7)} is paid, so its attendance stays as it is');
    db.transaction(() {
      final existing = db.select('SELECT id FROM attendance WHERE staff_id = ? AND day = ?', [staffId, day]);
      final id = existing.isEmpty ? newId() : existing.first['id']! as String;
      if (existing.isEmpty) {
        db.execute('INSERT INTO attendance (id, staff_id, day, status, overtime_hours, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
            [id, staffId, day, status, overtimeHours, t.millisecondsSinceEpoch]);
      } else {
        db.execute('UPDATE attendance SET status = ?, overtime_hours = ?, updated_at = ? WHERE id = ?', [status, overtimeHours, t.millisecondsSinceEpoch, id]);
      }
      recordChange(db, t, session.tillCode, 'attendance', id, {
        'id': id, 'staffId': staffId, 'day': day, 'status': status, 'overtimeHours': overtimeHours, 'updatedAt': t.millisecondsSinceEpoch,
      });
    });
  }

  /// Marks everyone on the payroll who has no mark for [day] as present. Returns how many were marked.
  int everyoneElsePresent(Session session, String day, {DateTime? now}) {
    _may(session);
    final marked = {for (final m in marks(from: day, to: day)) m.staffId};
    var n = 0;
    db.transaction(() {
      for (final s in staff()) {
        if (marked.contains(s.id)) continue;
        mark(session, s.id, day, 'present', now: now);
        n++;
      }
    });
    return n;
  }

  bool _paidMonth(String month) => db.select("SELECT 1 FROM payroll_run WHERE month = ? AND status = 'paid'", [month]).isNotEmpty;

  // -------------------------------------------------------------------------------------------------------------------
  // Salary advances

  List<AdvanceRow> advances() => [
        for (final r in db.select('''
          SELECT a.*, s.name, (SELECT r.month FROM payroll_advance pa JOIN payroll_run r ON r.id = pa.run_id
                               WHERE pa.advance_id = a.id AND r.status = 'paid') AS taken
          FROM salary_advance a JOIN staff_member s ON s.id = a.staff_id ORDER BY a.at DESC'''))
          AdvanceRow(r['id']! as String, r['number']! as String, r['staff_id']! as String, r['name']! as String, r['amount']! as int,
              r['day']! as String, r['note']! as String, r['taken'] as String?),
      ];

  List<AdvanceRow> openAdvances() => [for (final a in advances()) if (a.takenBackIn == null) a];

  /// Gives pay ahead: an expense under Salaries from the account chosen, taken back by the next payroll paid.
  String giveAdvance(Session session, String staffId, {required int amount, required String method, String? accountId, String note = '', DateTime? now}) {
    _may(session);
    final who = db.select('SELECT name, active FROM staff_member WHERE id = ?', [staffId]);
    if (who.isEmpty || who.first['active'] != 1) throw PayrollRefused('Pick someone on the payroll');
    if (amount <= 0) throw PayrollRefused('Enter the amount');
    if (note.trim().length > 200) throw PayrollRefused('Keep the note to 200 characters');
    final name = who.first['name']! as String;
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final expenseNo = Expenses(db).add(session,
          category: 'Salaries', amount: amount, method: method, payee: name, note: 'Salary advance: $name', accountId: accountId, now: t);
      final expenseId = db.select('SELECT id FROM expense WHERE number = ?', [expenseNo]).first['id']! as String;
      final id = newId();
      final number = takeNumber(db, 'salary_advance', session.tillCode, 'SA');
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO salary_advance (id, number, staff_id, amount, expense_id, at, day, user_id, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, staffId, amount, expenseId, at, dayOf(t), session.userId, note.trim()]);
      recordChange(db, t, session.tillCode, 'salary_advance', id, {
        'id': id, 'number': number, 'staffId': staffId, 'amount': amount, 'expenseId': expenseId, 'at': at, 'day': dayOf(t),
        'userId': session.userId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'salary_advance', entity: 'salary_advance', entityId: id, now: t,
          summary: 'Salary advance: UGX ${shillings(amount)} to $name ($number)');
      return number;
    });
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Payroll runs

  PayrollRun? run(String month) {
    final r = db.select('SELECT * FROM payroll_run WHERE month = ?', [month]);
    if (r.isEmpty) return null;
    final head = r.first;
    final id = head['id']! as String;
    final taken = <String, List<String>>{};
    for (final a in db.select('SELECT pa.advance_id, sa.staff_id FROM payroll_advance pa JOIN salary_advance sa ON sa.id = pa.advance_id WHERE pa.run_id = ?', [id])) {
      (taken[a['staff_id']! as String] ??= []).add(a['advance_id']! as String);
    }
    return PayrollRun(
      id,
      month,
      head['working_days']! as int,
      head['deduct_absence'] == 1,
      head['status'] == 'paid',
      head['paid_day'] as String?,
      [
        for (final l in db.select('SELECT * FROM payroll_line WHERE run_id = ? ORDER BY name COLLATE NOCASE', [id]))
          PayLine(
            staffId: l['staff_id']! as String,
            name: l['name']! as String,
            job: l['job']! as String,
            basic: l['basic']! as int,
            allowances: l['allowances']! as int,
            overtimeHours: (l['overtime_hours']! as num).toDouble(),
            overtime: l['overtime']! as int,
            unpaidDays: l['unpaid_days']! as int,
            absence: l['absence']! as int,
            paye: l['paye']! as int,
            nssfEmployee: l['nssf_employee']! as int,
            nssfEmployer: l['nssf_employer']! as int,
            advances: l['advances']! as int,
            advanceIds: taken[l['staff_id']] ?? const [],
            present: l['present']! as int,
            leave: l['leave']! as int,
          ),
      ],
    );
  }

  List<String> months() => [for (final r in db.select('SELECT month FROM payroll_run ORDER BY month DESC')) r['month']! as String];

  /// Works out a month's pay for everyone on the payroll as a draft. Run again to take in new attendance or advances.
  PayrollRun prepare(Session session, String month, {int workingDays = 26, bool deductAbsence = false, DateTime? now}) {
    _may(session);
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) throw PayrollRefused('Pick the month');
    if (workingDays < 1 || workingDays > 31) throw PayrollRefused('Working days are between 1 and 31');
    if (_paidMonth(month)) throw PayrollRefused('$month is paid and stays as it is');
    final people = staff();
    if (people.isEmpty) throw PayrollRefused('Add the staff first');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final marks = monthMarks(month);
    final open = openAdvances().where((a) => a.day.substring(0, 7).compareTo(month) <= 0).toList();
    db.transaction(() {
      final existing = db.select('SELECT id FROM payroll_run WHERE month = ?', [month]);
      final id = existing.isEmpty ? newId() : existing.first['id']! as String;
      if (existing.isEmpty) {
        db.execute('INSERT INTO payroll_run (id, month, working_days, deduct_absence, prepared_at, prepared_by, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
            [id, month, workingDays, deductAbsence ? 1 : 0, at, session.userId, at]);
      } else {
        db.execute('UPDATE payroll_run SET working_days = ?, deduct_absence = ?, prepared_at = ?, prepared_by = ?, updated_at = ? WHERE id = ?',
            [workingDays, deductAbsence ? 1 : 0, at, session.userId, at, id]);
        db.execute('DELETE FROM payroll_line WHERE run_id = ?', [id]);
        db.execute('DELETE FROM payroll_advance WHERE run_id = ?', [id]);
      }
      for (final s in people) {
        final l = payLine(s, marks, open, workingDays: workingDays, deductAbsence: deductAbsence);
        db.execute('INSERT INTO payroll_line (id, run_id, staff_id, name, job, basic, allowances, overtime_hours, overtime, unpaid_days, absence, '
            'gross, paye, nssf_employee, nssf_employer, advances, net, present, leave) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [
          newId(), id, s.id, s.name, s.job, l.basic, l.allowances, l.overtimeHours, l.overtime, l.unpaidDays, l.absence, l.gross, l.paye,
          l.nssfEmployee, l.nssfEmployer, l.advances, l.net, l.present, l.leave,
        ]);
        for (final a in l.advanceIds) {
          db.execute('INSERT INTO payroll_advance (run_id, advance_id) VALUES (?, ?)', [id, a]);
        }
      }
      audit(db, userId: session.userId, action: existing.isEmpty ? 'payroll_prepared' : 'payroll_recalculated', entity: 'payroll_run', entityId: id,
          now: t, summary: '${existing.isEmpty ? 'Payroll prepared' : 'Payroll recalculated'} for $month: ${people.length} staff');
    });
    return run(month)!;
  }

  /// Pays a prepared month: the net pay and the amounts for URA and NSSF become expenses under Salaries, the advances
  /// it takes back are closed, and the month never changes again.
  void pay(Session session, String month, {required String method, String? accountId, DateTime? now}) {
    _may(session);
    final r = run(month);
    if (r == null) throw PayrollRefused('Prepare $month first');
    if (r.paid) throw PayrollRefused('$month is already paid');
    if (r.lines.isEmpty) throw PayrollRefused('$month has nobody on it');
    final totals = r.totals;
    if (totals.net < 0) throw PayrollRefused('The advances are more than the pay. Prepare $month again or take some back later');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    db.transaction(() {
      final expenses = Expenses(db);
      String? salariesId, statutoryId;
      if (totals.net > 0) {
        final no = expenses.add(session, category: 'Salaries', amount: totals.net, method: method, payee: 'Staff',
            note: 'Salaries $month (${r.lines.length} staff)', accountId: accountId, now: t);
        salariesId = db.select('SELECT id FROM expense WHERE number = ?', [no]).first['id']! as String;
      }
      if (totals.statutory > 0) {
        final no = expenses.add(session, category: 'Salaries', amount: totals.statutory, method: method, payee: 'URA and NSSF',
            note: 'PAYE and NSSF $month', accountId: accountId, now: t);
        statutoryId = db.select('SELECT id FROM expense WHERE number = ?', [no]).first['id']! as String;
      }
      for (final a in r.lines.expand((l) => l.advanceIds)) {
        final elsewhere = db.select("SELECT r.month FROM payroll_advance pa JOIN payroll_run r ON r.id = pa.run_id "
            "WHERE pa.advance_id = ? AND r.status = 'paid'", [a]);
        if (elsewhere.isNotEmpty) throw PayrollRefused('An advance was already taken back in ${elsewhere.first['month']}. Prepare $month again');
      }
      db.execute("UPDATE payroll_run SET status = 'paid', paid_at = ?, paid_day = ?, paid_by = ?, salaries_expense_id = ?, statutory_expense_id = ?, "
          'updated_at = ? WHERE id = ?', [at, dayOf(t), session.userId, salariesId, statutoryId, at, r.id]);
      recordChange(db, t, session.tillCode, 'payroll_run', r.id, {
        'id': r.id, 'month': month, 'workingDays': r.workingDays, 'deductAbsence': r.deductAbsence, 'paidAt': at, 'paidDay': dayOf(t),
        'paidBy': session.userId, 'salariesExpenseId': salariesId, 'statutoryExpenseId': statutoryId,
        'lines': [
          for (final l in r.lines)
            {
              'staffId': l.staffId, 'name': l.name, 'basic': l.basic, 'allowances': l.allowances, 'overtimeHours': l.overtimeHours,
              'overtime': l.overtime, 'unpaidDays': l.unpaidDays, 'absence': l.absence, 'gross': l.gross, 'paye': l.paye,
              'nssfEmployee': l.nssfEmployee, 'nssfEmployer': l.nssfEmployer, 'advances': l.advances, 'advanceIds': l.advanceIds, 'net': l.net,
            },
        ],
      });
      audit(db, userId: session.userId, action: 'payroll_paid', entity: 'payroll_run', entityId: r.id, now: t,
          summary: 'Payroll paid for $month: UGX ${shillings(totals.net)} to ${r.lines.length} staff, UGX ${shillings(totals.statutory)} for URA and NSSF');
    });
  }

  String runCsv(PayrollRun r) {
    final out = StringBuffer('Name,Job,Basic,Allowances,Overtime,Unpaid days,Taken off for absence,Gross,PAYE,NSSF 5%,Advances,Net pay,NSSF 10% employer\n');
    for (final l in r.lines) {
      out.writeln([l.name, l.job, l.basic, l.allowances, l.overtime, l.unpaidDays, l.absence, l.gross, l.paye, l.nssfEmployee, l.advances, l.net,
        l.nssfEmployer].map(csvCell).join(','));
    }
    final x = r.totals;
    out.writeln(['Total', '', '', '', '', '', '', x.gross, x.paye, x.nssfEmployee, x.advances, x.net, x.nssfEmployer].map(csvCell).join(','));
    return out.toString();
  }
}
