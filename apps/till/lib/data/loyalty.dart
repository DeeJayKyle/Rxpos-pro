import 'dart:math';


import '../core/clock.dart';
import '../core/money.dart';
import '../state/cart.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show Session, newId;

class LoyaltyRefused implements Exception {
  LoyaltyRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Letters that cannot be mistaken for each other when read out or typed: no 0/O, 1/I/L.
const voucherAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/// "v 7k2 m9p", "V-7K2M9P" and "7k2m9p" all become "V-7K2M9P".
String normaliseVoucherCode(String typed) {
  var s = typed.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  if (s.startsWith('V') && s.length == 7) s = s.substring(1);
  return 'V-$s';
}

String _dayWords(String day) => dayShown(day);

enum VoucherState {
  active('Active'),
  used('Used'),
  expired('Expired'),
  cancelled('Cancelled');

  const VoucherState(this.label);
  final String label;
}

class VoucherRow {
  const VoucherRow({
    required this.id,
    required this.code,
    required this.worth,
    required this.expires,
    required this.customerId,
    required this.customerName,
    required this.note,
    required this.createdAt,
    required this.state,
    this.saleNumber,
  });
  final String id;
  final String code;
  final int worth;
  final String? expires;
  final String? customerId;
  final String? customerName;
  final String note;
  final int createdAt;
  final VoucherState state;
  final String? saleNumber; // the sale it was used on
}

class PointsLeader {
  const PointsLeader(this.customerId, this.name, this.points);
  final String customerId;
  final String name;
  final int points;
}

class Loyalty {
  Loyalty(this.db);
  final AppDatabase db;

  /// A client's points: the sum of every entry their sales and returns made, here and at RxPOS tills.
  int balance(String customerId) => db.select('''
        SELECT (SELECT COALESCE(SUM(points), 0) FROM loyalty_entry WHERE customer_id = ?1)
             + (SELECT COALESCE(SUM(points), 0) FROM outside_points WHERE customer_id = ?1) AS p''', [customerId]).first['p']! as int;

  /// Sales of theirs that did not all come back.
  int visits(String customerId) => db.select('''
        SELECT COUNT(*) AS n FROM sale s WHERE s.customer_id = ?
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)''', [customerId]).first['n']! as int;

  /// The most points a client can spend on a sale of [saleAmount]: no more than they have, nor than the sale is worth,
  /// and none at all below the fewest the pharmacy allows.
  static int maxRedeem(int balance, int saleAmount, Settings s) {
    if (!s.loyaltyOn || balance <= 0 || saleAmount <= 0) return 0;
    final most = min(balance, saleAmount ~/ s.loyaltyWorth);
    return most < s.loyaltyMin ? 0 : most;
  }

  /// Points a payment of [paid] earns.
  static int earned(int paid, Settings s) => !s.loyaltyOn || paid <= 0 ? 0 : paid ~/ s.loyaltySpend;

  bool anyActiveVoucher(String today) => db.select('''
        SELECT 1 FROM voucher v WHERE v.cancelled_at IS NULL AND (v.expires IS NULL OR v.expires >= ?)
          AND NOT EXISTS (SELECT 1 FROM voucher_use u WHERE u.voucher_id = v.id)
          AND NOT EXISTS (SELECT 1 FROM voucher_outside_use o WHERE o.voucher_id = v.id) LIMIT 1''', [today]).isNotEmpty;

  /// The voucher with [typed] as its code, if it can be used today by [customer]. Otherwise says why not.
  CartVoucher check(String typed, {Customer? customer, required String today}) {
    if (typed.replaceAll(RegExp('[^A-Za-z0-9]'), '').length < 3) throw LoyaltyRefused('Enter the voucher code');
    final code = normaliseVoucherCode(typed);
    final r = db.select('''
      SELECT v.id, v.code, v.worth, v.expires, v.customer_id, v.cancelled_at, c.name AS client,
        COALESCE(s.number, CASE WHEN o.voucher_id IS NOT NULL THEN 'at another till ' || o.ref END) AS used_on
      FROM voucher v LEFT JOIN customer c ON c.id = v.customer_id
        LEFT JOIN voucher_use u ON u.voucher_id = v.id LEFT JOIN sale s ON s.id = u.sale_id
        LEFT JOIN voucher_outside_use o ON o.voucher_id = v.id
      WHERE v.code = ?''', [code]);
    if (r.isEmpty) throw LoyaltyRefused('No voucher $code');
    final v = r.first;
    if (v['used_on'] != null) throw LoyaltyRefused('$code was already used (${v['used_on']})');
    if (v['cancelled_at'] != null) throw LoyaltyRefused('$code was cancelled');
    final exp = v['expires'] as String?;
    if (exp != null && exp.compareTo(today) < 0) throw LoyaltyRefused('$code expired on ${_dayWords(exp)}');
    if ((v['worth']! as int) <= 0) throw LoyaltyRefused('$code has no value');
    final cid = v['customer_id'] as String?;
    if (cid != null && cid != customer?.id) throw LoyaltyRefused('$code is for ${v['client']}: choose that client first');
    return CartVoucher(id: v['id']! as String, code: code, worth: v['worth']! as int, customerId: cid);
  }

  List<VoucherRow> vouchers({VoucherState? only, required String today}) {
    final rows = db.select('''
      SELECT v.*, c.name AS client, COALESCE(s.number, CASE WHEN o.voucher_id IS NOT NULL THEN 'at another till ' || o.ref END) AS used_on
      FROM voucher v
        LEFT JOIN customer c ON c.id = v.customer_id
        LEFT JOIN voucher_use u ON u.voucher_id = v.id LEFT JOIN sale s ON s.id = u.sale_id
        LEFT JOIN voucher_outside_use o ON o.voucher_id = v.id
      ORDER BY v.created_at DESC, v.code''');
    final out = <VoucherRow>[];
    for (final r in rows) {
      final exp = r['expires'] as String?;
      final state = r['used_on'] != null
          ? VoucherState.used
          : r['cancelled_at'] != null
              ? VoucherState.cancelled
              : exp != null && exp.compareTo(today) < 0
                  ? VoucherState.expired
                  : VoucherState.active;
      if (only != null && state != only) continue;
      out.add(VoucherRow(
        id: r['id']! as String,
        code: r['code']! as String,
        worth: r['worth']! as int,
        expires: exp,
        customerId: r['customer_id'] as String?,
        customerName: r['client'] as String?,
        note: r['note']! as String,
        createdAt: r['created_at']! as int,
        state: state,
        saleNumber: r['used_on'] as String?,
      ));
    }
    return out;
  }

  /// Makes [count] vouchers of [worth] each, every one with its own new code, in one go.
  List<String> issue({
    required Session session,
    required int worth,
    required int count,
    String? expires,
    String? customerId,
    String note = '',
    required DateTime now,
    Random? random,
  }) {
    if (!session.can('vouchers')) throw LoyaltyRefused('Your role may not issue vouchers');
    if (worth <= 0) throw LoyaltyRefused('Give the voucher a worth');
    if (count < 1 || count > 50) throw LoyaltyRefused('Issue between 1 and 50 at a time');
    final today = dayOf(now);
    if (expires != null && expires.compareTo(today) < 0) throw LoyaltyRefused('The last day cannot be in the past');
    final n = note.trim();
    if (n.length > 200) throw LoyaltyRefused('Keep the note under 200 characters');
    final rnd = random ?? Random.secure();
    final at = now.millisecondsSinceEpoch;
    return db.transaction(() {
      final codes = <String>[];
      for (var i = 0; i < count; i++) {
        String code;
        do {
          code = 'V-${List.generate(6, (_) => voucherAlphabet[rnd.nextInt(voucherAlphabet.length)]).join()}';
        } while (codes.contains(code) || db.select('SELECT 1 FROM voucher WHERE code = ?', [code]).isNotEmpty);
        final id = newId();
        db.execute(
          'INSERT INTO voucher (id, code, worth, expires, customer_id, note, created_at, created_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, code, worth, expires, customerId, n, at, session.userId],
        );
        recordChange(db, now, session.tillCode, 'voucher', id, rowOf(db, 'voucher', id));
        codes.add(code);
      }
      audit(db,
          userId: session.userId,
          action: 'vouchers_issued',
          summary: '$count × UGX ${shillings(worth)}, ${expires == null ? 'no end' : 'until ${_dayWords(expires)}'}: ${codes.join(', ')}',
          entity: 'voucher',
          entityId: '',
          now: now);
      return codes;
    });
  }

  void cancel(String voucherId, {required Session session, required DateTime now}) {
    if (!session.can('vouchers')) throw LoyaltyRefused('Your role may not cancel vouchers');
    db.transaction(() {
      final r = db.select('''
        SELECT v.code, v.cancelled_at, EXISTS (SELECT 1 FROM voucher_use u WHERE u.voucher_id = v.id)
          OR EXISTS (SELECT 1 FROM voucher_outside_use o WHERE o.voucher_id = v.id) AS used
        FROM voucher v WHERE v.id = ?''', [voucherId]);
      if (r.isEmpty) throw LoyaltyRefused('That voucher was not found');
      if (r.first['used'] == 1) throw LoyaltyRefused('${r.first['code']} was already used');
      if (r.first['cancelled_at'] != null) throw LoyaltyRefused('${r.first['code']} was already cancelled');
      db.execute('UPDATE voucher SET cancelled_at = ?, cancelled_by = ? WHERE id = ?', [now.millisecondsSinceEpoch, session.userId, voucherId]);
      recordChange(db, now, session.tillCode, 'voucher', voucherId, rowOf(db, 'voucher', voucherId));
      audit(db, userId: session.userId, action: 'voucher_cancelled', summary: '${r.first['code']}', entity: 'voucher', entityId: voucherId, now: now);
    });
  }

  /// The clients with the most points, most first.
  List<PointsLeader> leaders({int limit = 10}) => [
        for (final r in db.select('''
          SELECT c.id, c.name, SUM(e.points) AS p FROM (SELECT customer_id, points FROM loyalty_entry
            UNION ALL SELECT customer_id, points FROM outside_points) e JOIN customer c ON c.id = e.customer_id
          GROUP BY c.id HAVING p > 0 ORDER BY p DESC, c.name LIMIT ?''', [limit]))
          PointsLeader(r['id']! as String, r['name']! as String, r['p']! as int),
      ];

  void saveRules({required Session session, required bool on, required int spend, required int worth, required int min, required DateTime now}) {
    if (!session.can('settings')) throw LoyaltyRefused('Your role may not change the loyalty rules');
    if (spend <= 0 || worth <= 0 || min <= 0) throw LoyaltyRefused('Each amount must be more than 0');
    db.transaction(() {
      db.setSetting('loyalty.on', on);
      db.setSetting('loyalty.spend', spend);
      db.setSetting('loyalty.worth', worth);
      db.setSetting('loyalty.min', min);
      audit(db,
          userId: session.userId,
          action: 'settings',
          summary: on
              ? 'Loyalty: on, 1 point per UGX ${shillings(spend)}, worth UGX ${shillings(worth)}, from $min points'
              : 'Loyalty: off',
          now: now);
    });
  }
}

/// After a return on a sale: the client keeps the points the money they kept earned, and when everything has come back
/// they get back the points they spent and the voucher they used. Called inside the return's transaction.
void loyaltyAfterReturn(AppDatabase db, {required String saleId, required String returnId, required int at, required String userId,
    required DateTime now}) {
  final s = db.select('''
    SELECT s.customer_id, s.total - COALESCE((SELECT share FROM sale_insurance WHERE sale_id = s.id), 0) AS client_paid,
      (SELECT COALESCE(SUM(r.amount - COALESCE((SELECT amount FROM return_insurance WHERE return_id = r.id), 0)), 0)
        FROM sale_return r WHERE r.sale_id = s.id) AS client_back,
      NOT EXISTS (SELECT 1 FROM sale_line sl WHERE sl.sale_id = s.id
        AND sl.qty > (SELECT COALESCE(SUM(rl.qty), 0) FROM return_line rl WHERE rl.sale_line_id = sl.id)) AS all_back
    FROM sale s WHERE s.id = ?''', [saleId]);
  if (s.isEmpty) return;
  final r = s.first;
  final allBack = r['all_back'] == 1;
  final cid = r['customer_id'] as String?;
  if (cid != null) {
    final e = db.select('''
      SELECT COALESCE(SUM(CASE WHEN kind IN ('earn', 'earn_back') THEN points END), 0) AS earned,
        COALESCE(SUM(CASE WHEN kind IN ('spend', 'spend_back') THEN points END), 0) AS spent
      FROM loyalty_entry WHERE sale_id = ?''', [saleId]).first;
    final earnedNow = e['earned']! as int;
    final spentNow = -(e['spent']! as int);
    final original = db.select("SELECT COALESCE(SUM(points), 0) AS p FROM loyalty_entry WHERE sale_id = ? AND kind = 'earn'", [saleId]).first['p']! as int;
    if (original > 0) {
      final paid = r['client_paid']! as int;
      final kept = allBack ? 0 : max(0, paid - (r['client_back']! as int));
      // Earned in proportion to what was kept, never more than the sale first earned.
      final keep = paid <= 0 ? 0 : min(original, original * kept ~/ paid);
      if (earnedNow > keep) {
        db.execute("INSERT INTO loyalty_entry (id, customer_id, sale_id, return_id, at, kind, points) VALUES (?, ?, ?, ?, ?, 'earn_back', ?)",
            [newId(), cid, saleId, returnId, at, keep - earnedNow]);
      }
    }
    if (allBack && spentNow > 0) {
      db.execute("INSERT INTO loyalty_entry (id, customer_id, sale_id, return_id, at, kind, points) VALUES (?, ?, ?, ?, ?, 'spend_back', ?)",
          [newId(), cid, saleId, returnId, at, spentNow]);
      audit(db, userId: userId, action: 'loyalty_back', summary: '$spentNow points given back', entity: 'sale', entityId: saleId, now: now);
    }
  }
  if (allBack) {
    final u = db.select('SELECT v.code FROM voucher_use u JOIN voucher v ON v.id = u.voucher_id WHERE u.sale_id = ?', [saleId]);
    if (u.isNotEmpty) {
      db.execute('DELETE FROM voucher_use WHERE sale_id = ?', [saleId]);
      audit(db, userId: userId, action: 'voucher_back', summary: '${u.first['code']} can be used again', entity: 'sale', entityId: saleId, now: now);
    }
  }
}
