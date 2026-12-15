import 'dart:convert';

import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'shifts.dart' show countedSql;
import 'database.dart';
import 'import.dart' show parseCsv;
import 'rxpos_records.dart';
import 'sales.dart' show newId;

// ---------------------------------------------------------------------------------------------------------------------
// Day close in steps: what each shift counted, mobile money against the statement, card against the machine.

/// One shift of the day as it was closed: what the drawer should have held and what was counted.
class ShiftCount {
  const ShiftCount(this.who, this.till, this.expected, this.counted);
  final String who;
  final String till;
  final int expected;
  final int counted;
  int get diff => counted - expected;
}

List<ShiftCount> shiftCounts(AppDatabase db, String day) => [
      for (final r in db.select('''
        SELECT u.name, s.till_code, s.expected_cash, $countedSql AS counted_cash FROM shift s JOIN app_user u ON u.id = s.user_id
        WHERE s.day = ? AND s.closed_at IS NOT NULL ORDER BY s.opened_at''', [day]))
        ShiftCount(r['name']! as String, r['till_code']! as String, (r['expected_cash'] as int?) ?? 0, (r['counted_cash'] as int?) ?? 0),
    ];

/// A mobile money payment the till took: on a sale, or a customer paying off credit.
class TillMomo {
  const TillMomo(this.document, this.at, this.amount, this.reference);
  final String document;
  final DateTime at;
  final int amount;
  final String reference;
}

List<TillMomo> tillMomo(AppDatabase db, String day) => [
      for (final r in db.select('''
        SELECT s.number, s.at, p.amount, p.reference FROM payment p JOIN sale s ON s.id = p.sale_id
        WHERE s.day = ? AND p.method = 'mobile_money' AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)
        UNION ALL
        SELECT number, at, amount, reference FROM customer_payment WHERE day = ? AND method = 'mobile_money'
        ORDER BY 2''', [day, day]))
        TillMomo(r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['amount']! as int, r['reference']! as String),
    ];

/// One money-in line of a mobile money statement.
class MomoLine {
  const MomoLine(this.at, this.amount, this.reference, this.from);
  final DateTime? at;
  final int amount;
  final String reference;
  final String from;
}

/// Reads a mobile money statement saved as CSV (MTN or Airtel, from the merchant portal or app). The columns are found
/// by their names: a date or time, an amount (or "credit"/"received"), a transaction id or reference, and who sent it.
/// Only money coming in is kept. Returns null when no amount column can be found.
List<MomoLine>? parseMomoStatement(String text) {
  final rows = parseCsv(text).where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  if (rows.isEmpty) return null;
  // The header is the first row with an amount-like name in it: some statements start with a few lines about the account.
  final h = rows.indexWhere((r) => r.any((c) => _isAmount(c.toLowerCase())));
  if (h < 0) return null;
  final head = [for (final c in rows[h]) c.trim().toLowerCase()];
  int col(bool Function(String) test) => head.indexWhere(test);
  final amount = col((c) => c == 'credit' || c.contains('credit amount') || c.contains('received') || c == 'amount' || c.contains('amount'));
  final when = col((c) => c.contains('date') || c.contains('time'));
  final timeOnly = col((c) => c == 'time');
  final ref = col((c) => c.contains('transaction id') || c.contains('txn') || c.contains('reference') || c.contains('ref') || c == 'id' ||
      c.contains('external id') || c.contains('financial transaction'));
  final from = col((c) => c.contains('from') || c.contains('sender') || c.contains('name') || c.contains('msisdn') || c.contains('phone'));
  final type = col((c) => c == 'type' || c.contains('transaction type') || c.contains('direction'));
  if (amount < 0) return null;
  String at(List<String> r, int i) => i >= 0 && i < r.length ? r[i].trim() : '';
  final out = <MomoLine>[];
  for (final r in rows.skip(h + 1)) {
    final kind = at(r, type).toLowerCase();
    if (kind.contains('debit') || kind.contains('out') || kind.contains('withdraw') || kind.contains('transfer to')) continue;
    final a = _amount(at(r, amount));
    if (a == null || a <= 0) continue;
    var stamp = at(r, when);
    if (timeOnly >= 0 && timeOnly != when) stamp = '$stamp ${at(r, timeOnly)}';
    out.add(MomoLine(_when(stamp), a, at(r, ref), at(r, from)));
  }
  return out;
}

bool _isAmount(String c) => c.contains('amount') || c == 'credit' || c.contains('received');

int? _amount(String s) {
  final clean = s.replaceAll(RegExp(r'[^0-9.\-]'), '');
  if (clean.isEmpty) return null;
  final v = double.tryParse(clean);
  return v?.round();
}

/// Dates as statements write them: 2026-12-13 10:42, 13/12/2026 10:42, 13-12-2026 10:42:05 or 13 Dec 2026 10:42.
DateTime? _when(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final iso = DateTime.tryParse(t.replaceFirst(' ', 'T'));
  if (iso != null) return iso;
  final m = RegExp(r'^(\d{1,2})[/\-. ]([A-Za-z]{3}|\d{1,2})[/\-. ](\d{2,4})(?:[ T,]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?').firstMatch(t);
  if (m == null) return null;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final mo = int.tryParse(m[2]!) ?? (months.indexOf(m[2]!.toLowerCase()) + 1);
  var y = int.parse(m[3]!);
  if (y < 100) y += 2000;
  if (mo < 1 || mo > 12) return null;
  return DateTime(y, mo, int.parse(m[1]!), int.tryParse(m[4] ?? '') ?? 0, int.tryParse(m[5] ?? '') ?? 0, int.tryParse(m[6] ?? '') ?? 0);
}

/// The till's mobile money set against the statement: pairs that match, and what is on only one side.
class MomoMatch {
  const MomoMatch(this.matched, this.onlyTill, this.onlyStatement);
  final List<(TillMomo, MomoLine)> matched;
  final List<TillMomo> onlyTill; // taken on the till but not on the statement: look into these
  final List<MomoLine> onlyStatement; // came in but no sale says so
  bool get clean => onlyTill.isEmpty && onlyStatement.isEmpty;
  int get tillTotal => [...matched.map((m) => m.$1.amount), ...onlyTill.map((t) => t.amount)].fold(0, (a, b) => a + b);
  int get statementTotal => [...matched.map((m) => m.$2.amount), ...onlyStatement.map((s) => s.amount)].fold(0, (a, b) => a + b);
}

/// Matches first on the transaction reference typed at the till, then on the amount at the nearest time (within three
/// hours). Statement lines dated on another day are left out.
MomoMatch matchMomo(List<TillMomo> till, List<MomoLine> statement, {required String day}) {
  final lines = [for (final s in statement) if (s.at == null || dayOf(s.at!) == day) s];
  final left = [...lines];
  final matched = <(TillMomo, MomoLine)>[];
  final unmatched = <TillMomo>[];
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final rest = <TillMomo>[];
  for (final t in till) {
    final r = norm(t.reference);
    final i = r.length < 4 ? -1 : left.indexWhere((s) => s.amount == t.amount && norm(s.reference).isNotEmpty &&
        (norm(s.reference) == r || norm(s.reference).endsWith(r) || r.endsWith(norm(s.reference))));
    if (i >= 0) {
      matched.add((t, left.removeAt(i)));
    } else {
      rest.add(t);
    }
  }
  for (final t in rest) {
    var best = -1;
    var gap = const Duration(hours: 3);
    for (var i = 0; i < left.length; i++) {
      if (left[i].amount != t.amount) continue;
      final at = left[i].at;
      if (at == null) {
        if (best < 0) best = i;
        continue;
      }
      final d = at.difference(t.at).abs();
      if (d <= gap) {
        gap = d;
        best = i;
      }
    }
    if (best >= 0) {
      matched.add((t, left.removeAt(best)));
    } else {
      unmatched.add(t);
    }
  }
  return MomoMatch(matched, unmatched, left);
}

/// What was checked before the day was closed, kept in the audit log beside the close itself.
void recordDayChecks(AppDatabase db,
    {required String userId,
    required String day,
    required int cashDiff,
    required int momoTill,
    int? momoStatement,
    int momoOnlyTill = 0,
    int momoOnlyStatement = 0,
    required int cardTill,
    int? cardSettled,
    String note = '',
    DateTime? now}) {
  final parts = [
    cashDiff == 0 ? 'cash right' : 'cash ${cashDiff > 0 ? 'over' : 'short'} UGX ${shillings(cashDiff.abs())}',
    if (momoStatement == null) 'mobile money not matched'
    else if (momoOnlyTill + momoOnlyStatement == 0) 'mobile money matched'
    else 'mobile money: $momoOnlyTill not on the statement, $momoOnlyStatement not on the till',
    if (cardSettled != null) cardSettled == cardTill ? 'card right' : 'card off by UGX ${shillings((cardSettled - cardTill).abs())}',
  ];
  audit(db, userId: userId, action: 'day_checks', entity: 'day_close', entityId: day, now: now,
      summary: 'Checks before closing $day: ${parts.join(', ')}${note.trim().isEmpty ? '' : '. ${note.trim()}'}',
      detail: {
        'cashDiff': cashDiff, 'momoTill': momoTill, 'momoStatement': momoStatement, 'momoOnlyTill': momoOnlyTill,
        'momoOnlyStatement': momoOnlyStatement, 'cardTill': cardTill, 'cardSettled': cardSettled, 'note': note.trim(),
      });
}

// ---------------------------------------------------------------------------------------------------------------------
// Handover notes: the person closing a shift leaves a note; the next person to sign in sees it once.

class Handover {
  const Handover(this.id, this.from, this.at, this.text);
  final String id;
  final String from;
  final DateTime at;
  final String text;
}

/// Leaves a note for whoever signs in next. Up to 500 characters.
String writeHandover(AppDatabase db, {required String userId, required String text, DateTime? now}) {
  final t = text.trim();
  if (t.isEmpty) return '';
  final id = newId();
  audit(db, userId: userId, action: 'handover', entity: 'handover', entityId: id, now: now,
      summary: 'Handover note: ${t.length > 500 ? t.substring(0, 500) : t}', detail: {'text': t.length > 500 ? t.substring(0, 500) : t});
  return id;
}

/// The newest note from someone else in the last day that [userId] has not marked as read.
Handover? handoverFor(AppDatabase db, String userId, DateTime now) {
  final r = db.select('''
    SELECT a.entity_id, a.at, a.detail, u.name FROM audit_log a JOIN app_user u ON u.id = a.user_id
    WHERE a.action = 'handover' AND a.user_id <> ? AND a.at >= ?
      AND NOT EXISTS (SELECT 1 FROM audit_log r WHERE r.action = 'handover_read' AND r.entity_id = a.entity_id AND r.user_id = ?)
    ORDER BY a.at DESC LIMIT 1''', [userId, now.subtract(const Duration(hours: 24)).millisecondsSinceEpoch, userId]);
  if (r.isEmpty) return null;
  final detail = jsonDecode(r.first['detail']! as String) as Map<String, Object?>;
  return Handover(r.first['entity_id']! as String, r.first['name']! as String, DateTime.fromMillisecondsSinceEpoch(r.first['at']! as int),
      (detail['text'] as String?) ?? '');
}

void markHandoverRead(AppDatabase db, {required String handoverId, required String userId, DateTime? now}) =>
    audit(db, userId: userId, action: 'handover_read', entity: 'handover', entityId: handoverId, now: now, summary: 'Read the handover note');

// ---------------------------------------------------------------------------------------------------------------------
// Staff sales board

class StaffMonth {
  const StaffMonth(this.userId, this.name, this.role, this.sales, this.total, this.discount, this.returns, this.voids);
  final String userId;
  final String name;
  final String role;
  final int sales;
  final int total;
  final int discount;
  final int returns; // value of returns this person took
  final int voids;
  int get average => sales == 0 ? 0 : total ~/ sales;
}

/// Each person's sales in a month ("2026-12"), most sold first. Voided sales do not count, and are shown on their own.
/// With [allTills], what each person sold at the pharmacy's other tills counts too (a sale refunded whole there shows
/// as a void); a person is the same person by name.
List<StaffMonth> staffBoard(AppDatabase db, String month, {bool allTills = false}) {
  final from = '$month-01', to = '$month-31';
  final here = [
    for (final r in db.select('''
      SELECT u.id, u.name, COALESCE(u.custom_role, u.role) AS role,
        (SELECT COUNT(*) FROM sale s WHERE s.user_id = u.id AND s.day BETWEEN ?1 AND ?2
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)) AS n,
        (SELECT COALESCE(SUM(s.total), 0) FROM sale s WHERE s.user_id = u.id AND s.day BETWEEN ?1 AND ?2
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)) AS t,
        (SELECT COALESCE(SUM(s.discount), 0) FROM sale s WHERE s.user_id = u.id AND s.day BETWEEN ?1 AND ?2
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)) AS d,
        (SELECT COALESCE(SUM(r.amount), 0) FROM sale_return r WHERE r.user_id = u.id AND r.day BETWEEN ?1 AND ?2
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = r.sale_id)) AS ret, -- a void shows under Voids only
        (SELECT COUNT(*) FROM sale_void v JOIN sale s ON s.id = v.sale_id WHERE s.user_id = u.id AND s.day BETWEEN ?1 AND ?2) AS vo
      FROM app_user u ORDER BY t DESC, u.name''', [from, to]))
      if ((r['n']! as int) + (r['ret']! as int) + (r['vo']! as int) > 0)
        StaffMonth(r['id']! as String, r['name']! as String, r['role']! as String, r['n']! as int, r['t']! as int, r['d']! as int,
            r['ret']! as int, r['vo']! as int),
  ];
  if (!allTills) return here;
  final by = {for (final m in here) m.name.toLowerCase(): m};
  for (final o in RxposRecords(db).sales(from: from, to: to)) {
    final k = o.cashier.toLowerCase();
    final had = by[k] ?? () {
      final u = db.select('SELECT id, name, COALESCE(custom_role, role) AS role FROM app_user WHERE name = ? COLLATE NOCASE LIMIT 1', [o.cashier]).firstOrNull;
      return StaffMonth(u?['id'] as String? ?? 'till:${o.cashier}', u?['name'] as String? ?? o.cashier, u?['role'] as String? ?? '', 0, 0, 0, 0, 0);
    }();
    by[k] = StaffMonth(had.userId, had.name, had.role,
        had.sales + (o.refunded || o.isReturn ? 0 : 1),
        had.total + (o.refunded || o.isReturn ? 0 : o.total),
        had.discount + (o.refunded || o.isReturn ? 0 : o.discount),
        had.returns + (o.isReturn && !o.refunded ? -o.total : 0),
        had.voids + (o.refunded && !o.isReturn ? 1 : 0));
  }
  return by.values.where((m) => m.sales + m.returns + m.voids > 0).toList()
    ..sort((a, b) => b.total != a.total ? b.total.compareTo(a.total) : a.name.compareTo(b.name));
}
