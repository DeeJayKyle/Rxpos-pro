import 'dart:convert';

import 'database.dart';
import 'sales.dart' show newId;

/// Takes the next number for [docType] on this till, like W1-GRN000001. Call inside the document's transaction, so a
/// number is used only when its document is saved.
String takeNumber(AppDatabase db, String docType, String tillCode, String prefix) {
  db.execute('INSERT INTO doc_counter (doc_type, till_code, next) VALUES (?, ?, 1) ON CONFLICT DO NOTHING', [docType, tillCode]);
  final n = db.select('SELECT next FROM doc_counter WHERE doc_type = ? AND till_code = ?', [docType, tillCode]).first['next']! as int;
  db.execute('UPDATE doc_counter SET next = next + 1 WHERE doc_type = ? AND till_code = ?', [docType, tillCode]);
  return '$tillCode-$prefix${n.toString().padLeft(6, '0')}';
}

/// Writes the change record that carries a saved document or edit to the cloud. Call inside the same transaction.
void recordChange(AppDatabase db, DateTime t, String till, String entity, String entityId, Map<String, Object?> data) {
  final id = newId();
  final at = t.millisecondsSinceEpoch;
  db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
    id, at, entity, entityId,
    jsonEncode({'id': id, 'at': at, 'till': till, 'entity': entity, 'entityId': entityId, 'schemaVersion': 1, 'data': data}),
  ]);
}

/// The whole row of [table] with [id], as stored (snake_case), for change records of shared things like medicines.
Map<String, Object?> rowOf(AppDatabase db, String table, String id) {
  final r = db.select('SELECT * FROM $table WHERE id = ?', [id]).first;
  return {for (final k in r.keys) k: r[k]};
}

bool dayIsClosed(AppDatabase db, String day) => db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty;

/// The open shift on [tillCode], or null.
String? openShiftId(AppDatabase db, String tillCode) {
  final r = db.select('SELECT id FROM shift WHERE till_code = ? AND closed_at IS NULL', [tillCode]);
  return r.isEmpty ? null : r.first['id']! as String;
}

/// SQL for what customer `c` owes: credit sales, less credit cancelled by returns, less payments, plus what they owe on
/// the sales made at the pharmacy's other tills (rxpos_owed), so the balance and the credit limit agree with every till.
const owedSql = '''
  ((SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale s ON s.id = p.sale_id WHERE s.customer_id = c.id AND p.method = 'credit')
   - (SELECT COALESCE(SUM(rp.amount), 0) FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id JOIN sale s ON s.id = r.sale_id
        WHERE s.customer_id = c.id AND rp.method = 'credit')
   - (SELECT COALESCE(SUM(amount), 0) FROM customer_payment WHERE customer_id = c.id)
   + (SELECT COALESCE(SUM(o.client), 0) FROM rxpos_owed o WHERE o.customer_id = c.id
        AND NOT EXISTS (SELECT 1 FROM sale WHERE id = o.id) AND NOT EXISTS (SELECT 1 FROM sale_return WHERE id = o.id)))''';

/// This till's code, from its branch record.
String tillCodeOf(AppDatabase db) {
  final r = db.select('SELECT till_code FROM branch LIMIT 1');
  return r.isEmpty ? 'W1' : r.first['till_code']! as String;
}

/// Sends a person's record to the other tills, PIN included so they can sign in anywhere; wrong tries stay here.
void shareUser(AppDatabase db, String userId, DateTime t) {
  final row = rowOf(db, 'app_user', userId)
    ..remove('pin_failures')
    ..remove('locked_until')
    // the offline password check stays on this computer, as the RxPOS apps keep theirs
    ..remove('pass_hash')
    ..remove('pass_salt')
    ..remove('signed_in_at');
  recordChange(db, t, tillCodeOf(db), 'user', userId, row);
}
