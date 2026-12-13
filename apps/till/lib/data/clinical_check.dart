import '../core/clinical.dart';
import '../state/cart.dart';
import 'audit.dart';
import 'database.dart';
import 'sales.dart' show Session;

/// The safety check of the sale on the till, from the medicines' generic names and the client's recorded allergies.
SafetyResult checkSale(AppDatabase db, Cart cart) {
  final ids = <String>[
    for (final l in cart.lines)
      if (l.kit != null) ...[for (final p in l.kit!.medicines) p.productId!] else l.productId,
  ];
  if (ids.isEmpty) return const SafetyResult([]);
  final rows = db.select('SELECT id, name, generic FROM product WHERE id IN (${List.filled(ids.toSet().length, '?').join(', ')})',
      ids.toSet().toList());
  final byId = {for (final r in rows) r['id']! as String: SafetyItem(r['id']! as String, r['name']! as String, r['generic']! as String)};
  final items = [for (final id in ids) ?byId[id]];
  final c = cart.customer;
  if (c == null) return safetyCheck(items);
  final row = db.select('SELECT name, allergies FROM customer WHERE id = ?', [c.id]);
  if (row.isEmpty) return safetyCheck(items);
  final a = (row.first['allergies']! as String).trim();
  return safetyCheck(items, customerName: row.first['name']! as String, allergies: a.isEmpty ? null : a);
}

/// Keeps the pharmacist's reason for going ahead with a sale that had a major safety finding.
void recordSafetyReason(AppDatabase db, Session session, String saleId, String saleNumber, SafetyResult r, String reason, DateTime now) {
  final major = r.findings.where((f) => f.level == SafetyLevel.major).map((f) => f.text).join('; ');
  audit(db,
      userId: session.userId,
      action: 'safety_override',
      summary: 'Sale $saleNumber went ahead after a safety warning: $major. Reason: ${reason.trim()}',
      entity: 'sale',
      entityId: saleId,
      now: now);
}
