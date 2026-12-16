import 'dart:convert';

import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'sales.dart';

/// Notes and coins counted when a shift closes, largest first. Anything else goes in "other coins".
const ugxCount = [50000, 20000, 10000, 5000, 2000, 1000, 500, 200, 100, 50];

const cashInReasons = ['Float top-up', 'Change brought in', 'Owner put cash in', 'Other'];
const cashOutReasons = ['Petty expense', 'Supplier paid in cash', 'Cash taken to the bank or safe', 'Staff advance', 'Other'];

class ShiftRefused implements Exception {
  ShiftRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

class ShiftInfo {
  const ShiftInfo({
    required this.id,
    required this.tillCode,
    required this.userId,
    required this.userName,
    required this.openedAt,
    required this.day,
    required this.float,
    this.closedAt,
    this.closedBy,
    this.expected,
    this.counted,
    this.note = '',
    this.elsewhere = false,
  });
  final String id;
  final String tillCode;
  final String userId;
  final String userName;
  final DateTime openedAt;
  final String day;
  final int float;
  final DateTime? closedAt;
  final String? closedBy;
  final int? expected;
  final int? counted;
  final String note;

  /// Worked at another of the pharmacy's tills: as the cloud last sent it, read-only here.
  final bool elsewhere;

  bool get open => closedAt == null;
  int? get difference => (counted == null || expected == null) ? null : counted! - expected!;
}

/// What a shift took and what should be in the drawer. Every figure is whole shillings.
class ShiftFigures {
  const ShiftFigures({
    required this.float,
    required this.salesCount,
    required this.salesTotal,
    required this.byMethod,
    required this.discounts,
    required this.refundsCount,
    required this.refundsTotal,
    required this.cashSales,
    required this.cashRefunds,
    required this.paidIn,
    required this.paidOut,
  });
  final int float;
  final int salesCount;
  final int salesTotal;
  final Map<String, int> byMethod; // cash, mobile_money, card, credit
  final int discounts;
  final int refundsCount;
  final int refundsTotal;
  final int cashSales;
  final int cashRefunds;
  final int paidIn;
  final int paidOut;

  /// Opening float + cash sales − cash given back + cash paid in − cash paid out.
  int get expected => float + cashSales - cashRefunds + paidIn - paidOut;

  Map<String, Object?> toJson() => {
        'float': float, 'salesCount': salesCount, 'salesTotal': salesTotal, 'byMethod': byMethod, 'discounts': discounts,
        'refundsCount': refundsCount, 'refundsTotal': refundsTotal, 'cashSales': cashSales, 'cashRefunds': cashRefunds,
        'paidIn': paidIn, 'paidOut': paidOut, 'expected': expected,
      };
}

class CashMove {
  const CashMove(this.at, this.kind, this.amount, this.reason, this.userName);
  final DateTime at;
  final String kind; // paid_in, paid_out
  final int amount;
  final String reason;
  final String userName;
}

/// Counted cash from the number of each note and coin, plus other coins as one sum.
int countedFrom(Map<int, int> pieces, int otherCoins) {
  var sum = otherCoins;
  pieces.forEach((value, n) {
    if (n < 0) throw ArgumentError('A count cannot be negative');
    sum += value * n;
  });
  if (otherCoins < 0) throw ArgumentError('A count cannot be negative');
  return sum;
}

/// Shifts on this till: open with a float, cash in and out, close with a count. One shift per till at a time.
class Shifts {
  Shifts(this.db);
  final AppDatabase db;

  ShiftInfo? openOn(String tillCode) {
    final r = db.select('$_select WHERE s.till_code = ? AND s.closed_at IS NULL', [tillCode]);
    return r.isEmpty ? null : _info(r.first);
  }

  ShiftInfo? byId(String id) {
    final r = db.select('$_select WHERE s.id = ?', [id]);
    return r.isEmpty ? null : _info(r.first);
  }

  List<ShiftInfo> recent({int limit = 60}) =>
      [for (final r in db.select('$_select ORDER BY s.opened_at DESC LIMIT ?', [limit])) _info(r)];

  /// The shifts closed at the pharmacy's other tills, newest first, as the cloud last sent them.
  List<ShiftInfo> otherTills({int limit = 60}) {
    final out = <ShiftInfo>[];
    for (final r in db.select("SELECT id, rec FROM rxpos_record WHERE t = 'shifts' AND deleted = 0 "
        "AND json_extract(rec, '\$.closedAt') IS NOT NULL AND id NOT IN (SELECT id FROM shift)")) {
      final Map<String, Object?> rec;
      try {
        rec = (jsonDecode(r['rec']! as String) as Map).cast<String, Object?>();
      } on FormatException {
        continue;
      }
      String str(Object? v) => v is String ? v : (v?.toString() ?? '');
      int? money(Object? v) => v is num ? v.round() : num.tryParse(str(v))?.round();
      final opened = DateTime.tryParse(str(rec['openedAt']))?.toLocal();
      final closed = DateTime.tryParse(str(rec['closedAt']))?.toLocal();
      if (opened == null || closed == null) continue;
      out.add(ShiftInfo(
        id: r['id']! as String, tillCode: str(rec['till']), userId: str(rec['userId']),
        userName: str(rec['user']).isEmpty ? 'Someone' : str(rec['user']), openedAt: opened, day: dayOf(opened),
        float: money(rec['float']) ?? 0, closedAt: closed, closedBy: str(rec['closedBy']), expected: money(rec['expected']),
        counted: money(rec['counted']), note: str(rec['note']), elsewhere: true,
      ));
    }
    out.sort((a, b) => b.openedAt.compareTo(a.openedAt));
    return out.take(limit).toList();
  }

  ShiftInfo start(Session session, {required int float, DateTime? now}) {
    if (!session.can('shifts')) throw ShiftRefused('Your role may not open a shift');
    if (float < 0) throw ShiftRefused('The float cannot be less than zero');
    final t = now ?? DateTime.now();
    final day = dayOf(t);
    return db.transaction(() {
      if (openOn(session.tillCode) != null) throw ShiftRefused('A shift is already open on this till');
      if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) throw ShiftRefused('Today is already closed');
      final id = newId();
      db.execute('INSERT INTO shift (id, till_code, user_id, opened_at, day, opening_float) VALUES (?, ?, ?, ?, ?, ?)',
          [id, session.tillCode, session.userId, t.millisecondsSinceEpoch, day, float]);
      _record(t, session.tillCode, 'shift', id, {
        'id': id, 'till': session.tillCode, 'userId': session.userId, 'openedAt': t.millisecondsSinceEpoch, 'day': day,
        'openingFloat': float,
      });
      audit(db, userId: session.userId, action: 'shift_open', summary: 'Shift opened, float UGX ${shillings(float)}',
          entity: 'shift', entityId: id, now: t);
      return byId(id)!;
    });
  }

  /// Cash put into ([paidIn] true) or taken out of the drawer during the open shift.
  void cash(Session session, {required bool paidIn, required int amount, required String reason, String note = '', DateTime? now}) {
    if (!session.can('shifts')) throw ShiftRefused('Your role may not move cash');
    if (amount <= 0) throw ShiftRefused('Enter an amount');
    final reasons = paidIn ? cashInReasons : cashOutReasons;
    if (!reasons.contains(reason)) throw ShiftRefused('Pick a reason');
    final n = note.trim();
    if (reason == 'Other' && n.isEmpty) throw ShiftRefused('Say what the cash was for');
    if (n.length > 200) throw ShiftRefused('Keep the note to 200 characters');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final s = openOn(session.tillCode);
      if (s == null) throw ShiftRefused('Open a shift first');
      if (!paidIn) {
        final inDrawer = figures(s.id).expected;
        if (amount > inDrawer) throw ShiftRefused('Only UGX ${shillings(inDrawer)} should be in the drawer');
      }
      final id = newId();
      final kind = paidIn ? 'paid_in' : 'paid_out';
      final why = n.isEmpty ? reason : '$reason: $n';
      db.execute('INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason, by_hand) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1)',
          [id, s.id, t.millisecondsSinceEpoch, dayOf(t), session.userId, kind, amount, why]);
      _record(t, session.tillCode, 'cash_movement', id, {
        'id': id, 'shiftId': s.id, 'at': t.millisecondsSinceEpoch, 'day': dayOf(t), 'userId': session.userId, 'kind': kind,
        'amount': amount, 'reason': why,
      });
      audit(db, userId: session.userId, action: kind, summary: '${paidIn ? 'Cash paid in' : 'Cash paid out'}: UGX ${shillings(amount)}, $why',
          entity: 'shift', entityId: s.id, now: t);
    });
  }

  List<CashMove> moves(String shiftId) => [
        for (final r in db.select(
            'SELECT m.at, m.kind, m.amount, m.reason, u.name FROM cash_movement m JOIN app_user u ON u.id = m.user_id '
            'WHERE m.shift_id = ? ORDER BY m.at', [shiftId]))
          CashMove(DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['kind']! as String, r['amount']! as int,
              r['reason']! as String, r['name']! as String),
      ];

  ShiftFigures figures(String shiftId) {
    final float = db.select('SELECT opening_float FROM shift WHERE id = ?', [shiftId]).first['opening_float']! as int;
    final sales = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(total), 0) AS t, COALESCE(SUM(discount - (SELECT COALESCE(SUM(w.amount), 0) FROM sale_reward w WHERE w.sale_id = sale.id)), 0) AS d '
        'FROM sale WHERE shift_id = ?', [shiftId]).first;
    final byMethod = <String, int>{
      for (final r in db.select('SELECT p.method, SUM(p.amount) AS a FROM payment p JOIN sale s ON s.id = p.sale_id '
          'WHERE s.shift_id = ? GROUP BY p.method', [shiftId]))
        r['method']! as String: r['a']! as int,
    };
    final billedShift = db.select('SELECT COALESCE(SUM(i.share), 0) AS a FROM sale_insurance i JOIN sale s ON s.id = i.sale_id '
        'WHERE s.shift_id = ?', [shiftId]).first['a']! as int;
    if (billedShift > 0) byMethod['insurance'] = billedShift;
    final refunds = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(amount), 0) AS t FROM sale_return WHERE shift_id = ?',
        [shiftId]).first;
    final cashBack = db.select('SELECT COALESCE(SUM(p.amount), 0) AS a FROM refund_payment p JOIN sale_return r ON r.id = p.return_id '
        "WHERE r.shift_id = ? AND p.method = 'cash'", [shiftId]).first['a']! as int;
    int moved(String kind) => db.select('SELECT COALESCE(SUM(amount), 0) AS a FROM cash_movement WHERE shift_id = ? AND kind = ?',
        [shiftId, kind]).first['a']! as int;
    return ShiftFigures(
      float: float,
      salesCount: sales['n']! as int,
      salesTotal: sales['t']! as int,
      byMethod: byMethod,
      discounts: sales['d']! as int,
      refundsCount: refunds['n']! as int,
      refundsTotal: refunds['t']! as int,
      cashSales: byMethod['cash'] ?? 0,
      cashRefunds: cashBack,
      paidIn: moved('paid_in'),
      paidOut: moved('paid_out'),
    );
  }

  /// Closes the open shift with the cash counted. The expected cash is worked out here, in the same transaction.
  ShiftInfo close(Session session, {required String shiftId, required int counted, String note = '', bool blind = false, DateTime? now}) {
    if (!session.can('shifts')) throw ShiftRefused('Your role may not close a shift');
    if (counted < 0) throw ShiftRefused('The count cannot be less than zero');
    final n = note.trim();
    if (n.length > 300) throw ShiftRefused('Keep the note to 300 characters');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final s = byId(shiftId);
      if (s == null || !s.open) throw ShiftRefused('That shift is already closed');
      final f = figures(shiftId);
      final expected = f.expected;
      final diff = counted - expected;
      db.execute('UPDATE shift SET closed_at = ?, closed_by = ?, expected_cash = ?, counted_cash = ?, note = ? WHERE id = ?',
          [t.millisecondsSinceEpoch, session.userId, expected, counted, n, shiftId]);
      _record(t, s.tillCode, 'shift', shiftId, {
        'id': shiftId, 'closedAt': t.millisecondsSinceEpoch, 'closedBy': session.userId, 'expectedCash': expected,
        'countedCash': counted, 'note': n, 'blind': blind, 'figures': f.toJson(),
      });
      audit(db,
          userId: session.userId,
          action: 'shift_close',
          summary: '${blind ? 'Shift closed (blind count)' : 'Shift closed'}: expected UGX ${shillings(expected)}, '
              'counted UGX ${shillings(counted)}, ${balanceWords(diff)}',
          entity: 'shift',
          entityId: shiftId,
          detail: f.toJson(),
          now: t);
      return byId(shiftId)!;
    });
  }

  /// Puts a closed shift's cash count right, with a reason. The shift is never changed: the recount stands in its
  /// place wherever the count is read. Not on a closed day: reopen the day first, so its figures are made again.
  void recount(Session session, {required String shiftId, required int counted, required String reason, DateTime? now}) {
    if (!session.can('day_close')) throw ShiftRefused('Your role may not change a shift count');
    if (counted < 0) throw ShiftRefused('The count cannot be less than zero');
    final why = reason.trim();
    if (why.length < 3) throw ShiftRefused('Say why the count is changed');
    if (why.length > 200) throw ShiftRefused('Keep the reason under 200 characters');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final s = byId(shiftId);
      if (s == null) throw ShiftRefused('That shift is not on this till');
      if (s.open) throw ShiftRefused('The shift is still open: close it with the count');
      if (db.select('SELECT 1 FROM day_close WHERE day = ?', [s.day]).isNotEmpty) {
        throw ShiftRefused('The day is closed. Reopen it first, then change the count.');
      }
      if (s.counted == counted) throw ShiftRefused('That is the count already');
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO shift_recount (id, shift_id, counted, reason, at, user_id) VALUES (?, ?, ?, ?, ?, ?)',
          [id, shiftId, counted, why, at, session.userId]);
      _record(t, s.tillCode, 'shift_recount', id,
          {'id': id, 'shiftId': shiftId, 'counted': counted, 'was': s.counted, 'reason': why, 'at': at, 'userId': session.userId});
      final diff = s.expected == null ? null : counted - s.expected!;
      audit(db,
          userId: session.userId,
          action: 'shift_recount',
          summary: 'Shift count changed from UGX ${shillings(s.counted ?? 0)} to UGX ${shillings(counted)}'
              '${diff == null ? '' : ', ${balanceWords(diff)}'}. Why: $why',
          entity: 'shift',
          entityId: shiftId,
          now: t);
    });
  }

  /// The recounts of a shift, newest first: (counted, why, when, who).
  List<(int, String, DateTime, String)> recounts(String shiftId) => [
        for (final r in db.select('''
          SELECT r.counted, r.reason, r.at, u.name FROM shift_recount r JOIN app_user u ON u.id = r.user_id
          WHERE r.shift_id = ? ORDER BY r.at DESC, r.rowid DESC''', [shiftId]))
          (r['counted']! as int, r['reason']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['name']! as String),
      ];

  static const _select = 'SELECT s.*, $countedSql AS counted_now, u.name AS user_name, c.name AS closed_name FROM shift s '
      'JOIN app_user u ON u.id = s.user_id LEFT JOIN app_user c ON c.id = s.closed_by';

  ShiftInfo _info(Map<String, Object?> r) => ShiftInfo(
        id: r['id']! as String,
        tillCode: r['till_code']! as String,
        userId: r['user_id']! as String,
        userName: r['user_name']! as String,
        openedAt: DateTime.fromMillisecondsSinceEpoch(r['opened_at']! as int),
        day: r['day']! as String,
        float: r['opening_float']! as int,
        closedAt: r['closed_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['closed_at']! as int),
        closedBy: r['closed_name'] as String?,
        expected: r['expected_cash'] as int?,
        counted: r['counted_now'] as int?,
        note: r['note'] as String? ?? '',
      );

  void _record(DateTime t, String till, String entity, String entityId, Map<String, Object?> data) {
    final id = newId();
    final at = t.millisecondsSinceEpoch;
    db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
      id, at, entity, entityId,
      jsonEncode({'id': id, 'at': at, 'till': till, 'entity': entity, 'entityId': entityId, 'schemaVersion': 1, 'data': data}),
    ]);
  }
}

/// A shift's cash count as it stands: the latest recount, or the count made when it closed. Reads a shift as `s`.
const countedSql = '(COALESCE((SELECT r.counted FROM shift_recount r WHERE r.shift_id = s.id ORDER BY r.at DESC, r.rowid DESC LIMIT 1), '
    's.counted_cash))';

/// "balanced", "over by UGX 500" or "short by UGX 2,000".
String balanceWords(int diff) => diff == 0
    ? 'balanced'
    : diff > 0
        ? 'over by UGX ${shillings(diff)}'
        : 'short by UGX ${shillings(-diff)}';

/// One day's figures, kept with the day when it is closed.
class DaySnapshot {
  const DaySnapshot({
    required this.day,
    required this.salesCount,
    required this.salesTotal,
    required this.byMethod,
    required this.returnsCount,
    required this.returnsTotal,
    required this.cashSales,
    required this.cashRefunds,
    required this.paidIn,
    required this.paidOut,
    required this.openShifts,
  });
  final String day;
  final int salesCount;
  final int salesTotal;
  final Map<String, int> byMethod;
  final int returnsCount;
  final int returnsTotal;
  final int cashSales;
  final int cashRefunds;
  final int paidIn;
  final int paidOut;
  final int openShifts;

  int get net => salesTotal - returnsTotal;
  int get cashNet => cashSales - cashRefunds + paidIn - paidOut;

  Map<String, Object?> toJson() => {
        'day': day, 'salesCount': salesCount, 'salesTotal': salesTotal, 'byMethod': byMethod, 'returnsCount': returnsCount,
        'returnsTotal': returnsTotal, 'net': net, 'cashSales': cashSales, 'cashRefunds': cashRefunds, 'paidIn': paidIn,
        'paidOut': paidOut, 'cashNet': cashNet,
      };

  static DaySnapshot fromJson(String day, Map<String, Object?> j) => DaySnapshot(
        day: day,
        salesCount: j['salesCount'] as int? ?? 0,
        salesTotal: j['salesTotal'] as int? ?? 0,
        byMethod: {for (final e in ((j['byMethod'] as Map<String, Object?>?) ?? const <String, Object?>{}).entries) e.key: e.value! as int},
        returnsCount: j['returnsCount'] as int? ?? 0,
        returnsTotal: j['returnsTotal'] as int? ?? 0,
        cashSales: j['cashSales'] as int? ?? 0,
        cashRefunds: j['cashRefunds'] as int? ?? 0,
        paidIn: j['paidIn'] as int? ?? 0,
        paidOut: j['paidOut'] as int? ?? 0,
        openShifts: 0,
      );
}

class DayState {
  const DayState(this.day, this.snapshot, {this.closedAt, this.closedBy, this.reopens = const []});
  final String day;
  final DaySnapshot snapshot;
  final DateTime? closedAt;
  final String? closedBy;
  final List<DayReopen> reopens; // oldest first
  bool get closed => closedAt != null;
}

/// A closed day opened again: who, when and why. The close it undid is kept with it.
class DayReopen {
  const DayReopen(this.at, this.by, this.reason, this.wasClosedAt);
  final DateTime at;
  final String by;
  final String reason;
  final DateTime wasClosedAt;
}

/// Closing the day: once every shift is closed, the day's figures are kept and nothing more can land on it.
class DayClose {
  DayClose(this.db);
  final AppDatabase db;

  DaySnapshot snapshot(String day) {
    final sales = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(total), 0) AS t FROM sale WHERE day = ?', [day]).first;
    final byMethod = <String, int>{
      for (final r in db.select('SELECT p.method, SUM(p.amount) AS a FROM payment p JOIN sale s ON s.id = p.sale_id '
          'WHERE s.day = ? GROUP BY p.method', [day]))
        r['method']! as String: r['a']! as int,
    };
    final billedDay = db.select('SELECT COALESCE(SUM(i.share), 0) AS a FROM sale_insurance i JOIN sale s ON s.id = i.sale_id '
        'WHERE s.day = ?', [day]).first['a']! as int;
    if (billedDay > 0) byMethod['insurance'] = billedDay;
    final returns = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(amount), 0) AS t FROM sale_return WHERE day = ?', [day]).first;
    final cashBack = db.select('SELECT COALESCE(SUM(p.amount), 0) AS a FROM refund_payment p JOIN sale_return r ON r.id = p.return_id '
        "WHERE r.day = ? AND p.method = 'cash'", [day]).first['a']! as int;
    int moved(String kind) =>
        db.select('SELECT COALESCE(SUM(amount), 0) AS a FROM cash_movement WHERE day = ? AND kind = ?', [day, kind]).first['a']! as int;
    final open = db.select('SELECT COUNT(*) AS n FROM shift WHERE day <= ? AND closed_at IS NULL', [day]).first['n']! as int;
    return DaySnapshot(
      day: day,
      salesCount: sales['n']! as int,
      salesTotal: sales['t']! as int,
      byMethod: byMethod,
      returnsCount: returns['n']! as int,
      returnsTotal: returns['t']! as int,
      cashSales: byMethod['cash'] ?? 0,
      cashRefunds: cashBack,
      paidIn: moved('paid_in'),
      paidOut: moved('paid_out'),
      openShifts: open,
    );
  }

  /// The last [days] days up to [today], newest first.
  List<DayState> recent(String today, {int days = 7}) {
    final t = DateTime.parse(today);
    return [for (var i = 0; i < days; i++) state(dayOf(DateTime(t.year, t.month, t.day - i)))];
  }

  DayState state(String day) {
    final reopens = [
      for (final x in db.select('SELECT r.at, r.reason, r.closed_at, u.name FROM day_reopen r JOIN app_user u ON u.id = r.user_id '
          'WHERE r.day = ? ORDER BY r.at', [day]))
        DayReopen(DateTime.fromMillisecondsSinceEpoch(x['at']! as int), x['name']! as String, x['reason']! as String,
            DateTime.fromMillisecondsSinceEpoch(x['closed_at']! as int)),
    ];
    final r = db.select('SELECT d.closed_at, d.snapshot, u.name FROM day_close d JOIN app_user u ON u.id = d.user_id WHERE d.day = ?',
        [day]);
    if (r.isEmpty) return DayState(day, snapshot(day), reopens: reopens);
    final row = r.first;
    return DayState(day, DaySnapshot.fromJson(day, jsonDecode(row['snapshot']! as String) as Map<String, Object?>),
        closedAt: DateTime.fromMillisecondsSinceEpoch(row['closed_at']! as int), closedBy: row['name'] as String?, reopens: reopens);
  }

  /// The newest closed day, the only one that may be reopened: a later day's figures stand on it.
  String? lastClosed() => db.select('SELECT MAX(day) AS d FROM day_close').first['d'] as String?;

  /// Opens a closed day again, for example one closed too early. Needs the reopen permission and a reason; the close it
  /// undoes is kept, and closing the day again keeps the new figures.
  void reopen(Session session, String day, {required String reason, DateTime? now}) {
    if (!session.can('day_reopen')) throw ShiftRefused('Your role may not reopen a closed day');
    final why = reason.trim();
    if (why.length < 3) throw ShiftRefused('Say why the day is being reopened');
    if (why.length > 200) throw ShiftRefused('Keep the reason under 200 characters');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final c = db.select('SELECT closed_at, user_id, snapshot FROM day_close WHERE day = ?', [day]);
      if (c.isEmpty) throw ShiftRefused('That day is not closed');
      if (lastClosed() != day) throw ShiftRefused('Only the newest closed day can be reopened');
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      final close = c.first;
      db.execute('INSERT INTO day_reopen (id, day, at, user_id, reason, closed_at, closed_by, snapshot) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, day, at, session.userId, why, close['closed_at'], close['user_id'], close['snapshot']]);
      final rec = newId();
      db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
        rec, at, 'day_reopen', day,
        jsonEncode({'id': rec, 'at': at, 'till': session.tillCode, 'entity': 'day_reopen', 'entityId': day, 'schemaVersion': 1,
          'data': {'id': id, 'day': day, 'at': at, 'userId': session.userId, 'reason': why, 'closedAt': close['closed_at'],
            'closedBy': close['user_id']}}),
      ]);
      audit(db, userId: session.userId, action: 'day_reopen', summary: 'Day $day reopened: $why', entity: 'day_close', entityId: day,
          now: t);
    });
  }

  DaySnapshot close(Session session, String day, {DateTime? now}) {
    if (!session.can('day_close')) throw ShiftRefused('Your role may not close the day');
    final t = now ?? DateTime.now();
    if (day.compareTo(dayOf(t)) > 0) throw ShiftRefused('That day has not come yet');
    return db.transaction(() {
      if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) throw ShiftRefused('That day is already closed');
      final s = snapshot(day);
      if (s.openShifts > 0) throw ShiftRefused('Close every open shift first');
      db.execute('INSERT INTO day_close (day, closed_at, user_id, snapshot) VALUES (?, ?, ?, ?)',
          [day, t.millisecondsSinceEpoch, session.userId, jsonEncode(s.toJson())]);
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
        id, at, 'day_close', day,
        jsonEncode({'id': id, 'at': at, 'till': session.tillCode, 'entity': 'day_close', 'entityId': day, 'schemaVersion': 1,
          'data': {'day': day, 'closedAt': at, 'userId': session.userId, 'snapshot': s.toJson()}}),
      ]);
      audit(db, userId: session.userId, action: 'day_close',
          summary: 'Day $day closed: ${s.salesCount} sales, UGX ${shillings(s.net)} after returns, cash UGX ${shillings(s.cashNet)}',
          entity: 'day_close', entityId: day, detail: s.toJson(), now: t);
      return s;
    });
  }
}

/// What to check when a shift opens and when it closes. Ticks are not required; what was left unticked goes in the
/// audit log, so a manager can see it.
const openingChecklist = [
  'The float is counted and in the drawer',
  'The receipt printer has paper',
  'The fridge temperature is written down',
  'Today\'s expiring stock is looked at',
];

const closingChecklist = [
  'The cash is counted',
  'The fridge temperature is written down',
  'The controlled-drugs cabinet is locked',
  'Held sales are finished or cleared',
];

/// Writes how much of a checklist was ticked into the audit log.
void recordChecklist(AppDatabase db, {required String userId, required bool opening, required Set<String> ticked, DateTime? now}) {
  final all = opening ? openingChecklist : closingChecklist;
  final missed = [for (final i in all) if (!ticked.contains(i)) i];
  final what = opening ? 'Opening' : 'Closing';
  db.transaction(() => audit(db,
      userId: userId,
      action: opening ? 'checklist_open' : 'checklist_close',
      summary: missed.isEmpty ? '$what checklist: all ${all.length} ticked' : '$what checklist: ${all.length - missed.length} of ${all.length} ticked',
      detail: {'missed': missed},
      now: now));
}
