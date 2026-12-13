import 'dart:convert';

import '../core/clock.dart';
import 'database.dart';
import 'sales.dart' show newId;

/// Writes one line to the audit log. Call it inside the same transaction as the change it describes.
void audit(
  AppDatabase db, {
  required String? userId,
  required String action,
  required String summary,
  String entity = '',
  String entityId = '',
  Map<String, Object?> detail = const {},
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  db.execute(
    'INSERT INTO audit_log (id, at, day, user_id, action, entity, entity_id, summary, detail) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [newId(), t.millisecondsSinceEpoch, dayOf(t), userId, action, entity, entityId, summary, jsonEncode(detail)],
  );
}

class AuditEntry {
  const AuditEntry(this.at, this.userName, this.action, this.summary);
  final DateTime at;
  final String userName;
  final String action;
  final String summary;
}

List<AuditEntry> auditEntries(AppDatabase db, {String? day, String query = '', int limit = 500}) {
  final rows = db.select('''
    SELECT a.at, COALESCE(u.name, '') AS name, a.action, a.summary FROM audit_log a LEFT JOIN app_user u ON u.id = a.user_id
    WHERE (? IS NULL OR a.day = ?) AND (? = '' OR a.summary LIKE ? OR u.name LIKE ? OR a.action LIKE ?)
    ORDER BY a.at DESC, a.rowid DESC LIMIT ?''', [day, day, query, '%$query%', '%$query%', '%$query%', limit]);
  return [
    for (final r in rows)
      AuditEntry(DateTime.fromMillisecondsSinceEpoch(r['at'] as int), r['name'] as String, r['action'] as String, r['summary'] as String),
  ];
}
