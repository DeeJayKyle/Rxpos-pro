// Insurers and their schemes: who they are, what each scheme covers, the sales billed to them and what they owe.
import '../core/clock.dart';
import '../core/money.dart';
import '../state/cart.dart' show CartInsurance;
import 'audit.dart';
import 'backoffice.dart' show BackOfficeRefused;
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart' show methodWords;

/// What an insurer owes: its shares of sales, less what returns took off, less what it has paid, plus its shares of the
/// sales made at the pharmacy's other tills (rxpos_owed).
const insurerOwedSql = '''
  ((SELECT COALESCE(SUM(share), 0) FROM sale_insurance WHERE insurer_id = i.id)
   - (SELECT COALESCE(SUM(ri.amount), 0) FROM return_insurance ri JOIN sale_return r ON r.id = ri.return_id
        JOIN sale_insurance si ON si.sale_id = r.sale_id WHERE si.insurer_id = i.id)
   - (SELECT COALESCE(SUM(amount), 0) FROM insurer_payment WHERE insurer_id = i.id)
   + (SELECT COALESCE(SUM(o.insurer), 0) FROM rxpos_owed o WHERE o.insurer_id = i.id
        AND NOT EXISTS (SELECT 1 FROM sale WHERE id = o.id) AND NOT EXISTS (SELECT 1 FROM sale_return WHERE id = o.id)))''';

/// "10% co-pay", "UGX 5,000 or 10% co-pay", "no co-pay", with the cover limit when there is one.
String schemeTerms(int copayBp, int copayFixed, int limit) {
  final pct = copayBp % 100 == 0 ? '${copayBp ~/ 100}%' : '${(copayBp / 100).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}%';
  final copay = copayBp == 0 && copayFixed == 0
      ? 'no co-pay'
      : copayFixed == 0
          ? '$pct co-pay'
          : copayBp == 0
              ? 'UGX ${shillings(copayFixed)} co-pay'
              : '$pct co-pay, at least UGX ${shillings(copayFixed)}';
  return limit > 0 ? '$copay, cover up to UGX ${shillings(limit)} a sale' : copay;
}

class SchemeRow {
  const SchemeRow(this.id, this.insurerId, this.name, this.copayBp, this.copayFixed, this.limit, this.archived);
  final String id;
  final String insurerId;
  final String name;
  final int copayBp;
  final int copayFixed;
  final int limit;
  final bool archived;
  String get terms => schemeTerms(copayBp, copayFixed, limit);
}

/// A scheme as typed in the insurer form. [id] is null for a new one.
class SchemeInput {
  const SchemeInput({this.id, required this.name, required this.copayBp, this.copayFixed = 0, this.limit = 0});
  final String? id;
  final String name;
  final int copayBp;
  final int copayFixed;
  final int limit;
}

class InsurerRow {
  const InsurerRow(this.id, this.name, this.phone, this.email, this.archived, this.schemes, this.owed, this.billedSales);
  final String id;
  final String name;
  final String phone;
  final String email;
  final bool archived;
  final List<SchemeRow> schemes; // active ones first
  final int owed;
  final int billedSales;
  List<SchemeRow> get activeSchemes => [for (final s in schemes) if (!s.archived) s];
}

/// One sale billed to an insurer, as it stands after any returns.
class BilledSale {
  const BilledSale(this.saleId, this.number, this.at, this.customer, this.scheme, this.memberNo, this.clientPaid, this.share,
      this.takenOff);
  final String saleId;
  final String number;
  final DateTime at;
  final String customer;
  final String scheme;
  final String memberNo;
  final int clientPaid;
  final int share;
  final int takenOff; // taken off the bill by returns
  int get stillBilled => share - takenOff;
}

class InsurerPaymentRow {
  const InsurerPaymentRow(this.number, this.at, this.amount, this.method, this.reference, this.user);
  final String number;
  final DateTime at;
  final int amount;
  final String method;
  final String reference;
  final String user;
}

class Insurers {
  Insurers(this.db);
  final AppDatabase db;

  bool _mayChange(Session s) => s.can('customers') || s.can('money');

  /// Insurers: active first, then the most owed, then by name.
  List<InsurerRow> list({String query = '', bool withArchived = true}) {
    final q = query.trim();
    final rows = db.select('''
      SELECT i.*, $insurerOwedSql AS owed, (SELECT COUNT(*) FROM sale_insurance WHERE insurer_id = i.id) AS billed
      FROM insurer i WHERE (? = '' OR i.name LIKE ?) AND (? OR i.archived = 0)
      ORDER BY i.archived, owed DESC, i.name COLLATE NOCASE''', [q, '%$q%', withArchived ? 1 : 0]);
    final schemes = <String, List<SchemeRow>>{};
    for (final s in db.select('SELECT * FROM insurer_scheme ORDER BY archived, name COLLATE NOCASE')) {
      schemes.putIfAbsent(s['insurer_id']! as String, () => []).add(_scheme(s));
    }
    return [
      for (final r in rows)
        InsurerRow(r['id']! as String, r['name']! as String, r['phone']! as String, r['email']! as String, r['archived'] == 1,
            schemes[r['id']] ?? const [], r['owed']! as int, r['billed']! as int),
    ];
  }

  InsurerRow? byId(String id) {
    for (final r in list()) {
      if (r.id == id) return r;
    }
    return null;
  }

  SchemeRow _scheme(Map<String, Object?> s) => SchemeRow(s['id']! as String, s['insurer_id']! as String, s['name']! as String,
      s['copay_bp']! as int, s['copay_fixed']! as int, s['cover_limit']! as int, s['archived'] == 1);

  int owed(String insurerId) =>
      db.select('SELECT $insurerOwedSql AS owed FROM insurer i WHERE i.id = ?', [insurerId]).firstOrNull?['owed'] as int? ?? 0;

  int totalOwed() => db.select('SELECT COALESCE(SUM($insurerOwedSql), 0) AS t FROM insurer i').first['t']! as int;

  /// Whether the till should offer insurance at all: some scheme of an insurer still in use.
  bool anyOffered() => db.select('''
      SELECT 1 FROM insurer_scheme s JOIN insurer i ON i.id = s.insurer_id WHERE s.archived = 0 AND i.archived = 0 LIMIT 1''').isNotEmpty;

  /// Every scheme the till can bill to, as "Insurer · Scheme", by insurer then scheme.
  List<CartInsurance> forTill() => [
        for (final r in db.select('''
          SELECT s.*, i.name AS insurer FROM insurer_scheme s JOIN insurer i ON i.id = s.insurer_id
          WHERE s.archived = 0 AND i.archived = 0 ORDER BY i.name COLLATE NOCASE, s.name COLLATE NOCASE'''))
          CartInsurance(
            insurerId: r['insurer_id']! as String,
            insurerName: r['insurer']! as String,
            schemeId: r['id']! as String,
            schemeName: r['name']! as String,
            copayBp: r['copay_bp']! as int,
            copayFixed: r['copay_fixed']! as int,
            limit: r['cover_limit']! as int,
          ),
      ];

  /// Adds or changes an insurer and its schemes. A scheme left out of [schemes] is archived, never deleted, so the
  /// sales billed to it keep their record. Returns the insurer's id.
  String save(Session session, {String? id, required String name, String phone = '', String email = '', bool archived = false,
      required List<SchemeInput> schemes, DateTime? now}) {
    if (!_mayChange(session)) throw BackOfficeRefused('Your role may not change insurers');
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.length < 2) throw BackOfficeRefused('Give the insurer a name');
    final ph = phone.replaceAll(RegExp(r'[\s-]'), '');
    if (ph.isNotEmpty && !RegExp(r'^\+?[0-9]{9,15}$').hasMatch(ph)) throw BackOfficeRefused('That phone number does not look right');
    final em = email.trim();
    if (em.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(em)) throw BackOfficeRefused('That email address does not look right');
    final named = [for (final s in schemes) if (s.name.trim().isNotEmpty) s];
    if (named.isEmpty) throw BackOfficeRefused('Add at least one scheme, with a name');
    final seen = <String>{};
    for (final s in named) {
      final key = s.name.trim().toLowerCase();
      if (!seen.add(key)) throw BackOfficeRefused('Two schemes are called ${s.name.trim()}');
      if (s.copayBp < 0 || s.copayBp > 10000) throw BackOfficeRefused('The co-pay of ${s.name.trim()} must be between 0% and 100%');
      if (s.copayFixed < 0) throw BackOfficeRefused('The fixed co-pay of ${s.name.trim()} cannot be less than zero');
      if (s.limit < 0) throw BackOfficeRefused('The cover limit of ${s.name.trim()} cannot be less than zero');
    }
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final clash = db.select('SELECT id FROM insurer WHERE lower(trim(name)) = ? AND id <> ?', [n.toLowerCase(), id ?? '']);
      if (clash.isNotEmpty) throw BackOfficeRefused('There is already an insurer called $n');
      final iid = id ?? newId();
      if (id != null && db.select('SELECT 1 FROM insurer WHERE id = ?', [id]).isEmpty) throw BackOfficeRefused('That insurer is no longer on the list');
      db.execute(
          'INSERT INTO insurer (id, name, phone, email, archived, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, email = excluded.email, '
          'archived = excluded.archived, updated_at = excluded.updated_at',
          [iid, n, ph, em, archived ? 1 : 0, at, at]);
      final kept = <String>{};
      for (final s in named) {
        var sid = s.id;
        if (sid != null && db.select('SELECT 1 FROM insurer_scheme WHERE id = ? AND insurer_id = ?', [sid, iid]).isEmpty) sid = null;
        // a scheme typed again with the name of an archived one brings that one back
        sid ??= db.select('SELECT id FROM insurer_scheme WHERE insurer_id = ? AND lower(trim(name)) = ?', [iid, s.name.trim().toLowerCase()])
            .firstOrNull?['id'] as String?;
        sid ??= newId();
        kept.add(sid);
        db.execute(
            'INSERT INTO insurer_scheme (id, insurer_id, name, copay_bp, copay_fixed, cover_limit, archived, updated_at) '
            'VALUES (?, ?, ?, ?, ?, ?, 0, ?) ON CONFLICT (id) DO UPDATE SET name = excluded.name, copay_bp = excluded.copay_bp, '
            'copay_fixed = excluded.copay_fixed, cover_limit = excluded.cover_limit, archived = 0, updated_at = excluded.updated_at',
            [sid, iid, s.name.trim(), s.copayBp, s.copayFixed, s.limit, at]);
      }
      for (final r in db.select('SELECT id FROM insurer_scheme WHERE insurer_id = ? AND archived = 0', [iid])) {
        if (!kept.contains(r['id'])) {
          db.execute('UPDATE insurer_scheme SET archived = 1, updated_at = ? WHERE id = ?', [at, r['id']]);
        }
      }
      final saved = [for (final s in db.select('SELECT * FROM insurer_scheme WHERE insurer_id = ? ORDER BY name', [iid])) s];
      final summary = [for (final s in saved) if (s['archived'] == 0) '${s['name']}: ${schemeTerms(s['copay_bp']! as int, s['copay_fixed']! as int, s['cover_limit']! as int)}']
          .join('; ');
      audit(db,
          userId: session.userId,
          action: id == null ? 'insurer_add' : 'insurer_change',
          summary: '${id == null ? 'Insurer added' : 'Insurer changed'}: $n${archived ? ' (archived)' : ''}. $summary',
          entity: 'insurer',
          entityId: iid,
          now: t);
      recordChange(db, t, session.tillCode, 'insurer', iid, {
        ...rowOf(db, 'insurer', iid),
        'schemes': [for (final s in saved) Map<String, Object?>.from(s)],
      });
      return iid;
    });
  }

  /// The sales billed to [insurerId] (all insurers when null), newest first, optionally within [from]..[to] (days).
  List<BilledSale> billed({String? insurerId, String? from, String? to, int limit = 500}) => [
        for (final r in db.select('''
          SELECT s.id, s.number, s.at, c.name AS customer, si.scheme_name, si.member_no, si.share,
            (SELECT COALESCE(SUM(amount), 0) FROM payment WHERE sale_id = s.id) AS client_paid,
            (SELECT COALESCE(SUM(ri.amount), 0) FROM return_insurance ri JOIN sale_return r ON r.id = ri.return_id WHERE r.sale_id = s.id) AS taken_off
          FROM sale_insurance si JOIN sale s ON s.id = si.sale_id LEFT JOIN customer c ON c.id = s.customer_id
          WHERE (? IS NULL OR si.insurer_id = ?) AND (? IS NULL OR s.day >= ?) AND (? IS NULL OR s.day <= ?)
          ORDER BY s.at DESC LIMIT ?''', [insurerId, insurerId, from, from, to, to, limit]))
          BilledSale(r['id']! as String, r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
              (r['customer'] as String?) ?? '', r['scheme_name']! as String, r['member_no']! as String, r['client_paid']! as int,
              r['share']! as int, r['taken_off']! as int),
      ];

  List<InsurerPaymentRow> payments(String insurerId) => [
        for (final r in db.select('''
          SELECT p.number, p.at, p.amount, p.method, p.reference, u.name FROM insurer_payment p JOIN app_user u ON u.id = p.user_id
          WHERE p.insurer_id = ? ORDER BY p.at DESC''', [insurerId]))
          InsurerPaymentRow(r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['amount']! as int,
              r['method']! as String, r['reference']! as String, r['name']! as String),
      ];

  /// An insurer paying what it owes. Cash goes into the drawer of the open shift. Never more than it owes.
  String receive(Session session, {required String insurerId, required int amount, required String method, String reference = '',
      String note = '', DateTime? now}) {
    if (!_mayChange(session)) throw BackOfficeRefused('Your role may not take insurer payments');
    if (amount <= 0) throw BackOfficeRefused('Enter an amount');
    if (!const ['cash', 'mobile_money', 'card', 'bank'].contains(method)) throw BackOfficeRefused('Say how they paid');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final i = db.select('SELECT name FROM insurer WHERE id = ?', [insurerId]);
      if (i.isEmpty) throw BackOfficeRefused('Pick the insurer');
      final name = i.first['name']! as String;
      final due = owed(insurerId);
      if (amount > due) throw BackOfficeRefused(due <= 0 ? '$name owes nothing' : '$name owes only UGX ${shillings(due)}');
      String? shiftId;
      if (method == 'cash') {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw BackOfficeRefused('Open a shift to take cash');
      }
      final id = newId();
      final number = takeNumber(db, 'insurer_payment', session.tillCode, 'IP');
      db.execute(
          'INSERT INTO insurer_payment (id, number, insurer_id, amount, method, reference, at, day, user_id, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, insurerId, amount, method, reference.trim(), at, dayOf(t), session.userId, shiftId, note.trim()]);
      if (shiftId != null) {
        final mid = newId();
        final why = 'Paid by $name ($number)';
        db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, ?, ?, ?, 'paid_in', ?, ?)",
            [mid, shiftId, at, dayOf(t), session.userId, amount, why]);
        recordChange(db, t, session.tillCode, 'cash_movement', mid, {
          'id': mid, 'shiftId': shiftId, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'kind': 'paid_in', 'amount': amount, 'reason': why,
        });
      }
      recordChange(db, t, session.tillCode, 'insurer_payment', id, {
        'id': id, 'number': number, 'insurerId': insurerId, 'amount': amount, 'method': method, 'reference': reference.trim(),
        'at': at, 'day': dayOf(t), 'userId': session.userId, 'shiftId': shiftId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'insurer_payment',
          summary: '$name paid UGX ${shillings(amount)} by ${methodWords(method)} ($number)', entity: 'insurer', entityId: insurerId, now: t);
      return number;
    });
  }

  /// The billed sales as a spreadsheet file (CSV), for a claim or the insurer's own records.
  String claimCsv({required String insurerId, String? from, String? to}) {
    String cell(Object? v) {
      final s = '$v';
      return RegExp(r'[",\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final rows = billed(insurerId: insurerId, from: from, to: to, limit: 100000).reversed;
    final out = StringBuffer('Date,Receipt,Client,Scheme,Member no.,Client paid,Billed,Taken off by returns,Still billed\n');
    for (final b in rows) {
      out.writeln([
        dayOf(b.at), b.number, b.customer, b.scheme, b.memberNo, b.clientPaid, b.share, b.takenOff, b.stillBilled,
      ].map(cell).join(','));
    }
    return out.toString();
  }
}
