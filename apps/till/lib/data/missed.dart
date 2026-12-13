import '../core/clock.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show SaleRefused, Session, newId;

/// What clients asked for that the pharmacy did not have or does not stock.
class AskedFor {
  const AskedFor(this.productId, this.name, this.times, this.last, this.stockedNow);
  final String? productId; // null: not on the medicine list
  final String name;
  final int times;
  final String last; // YYYY-MM-DD
  final bool stockedNow; // on the medicine list now (whatever the note said)
}

class MissedSales {
  MissedSales(this.db);
  final AppDatabase db;

  /// Notes that a client asked for a medicine: [productId] when it is on the list and out of stock, else the name as
  /// typed. Returns the words for the screen.
  String note(Session session, {String? productId, String name = '', DateTime? now}) {
    if (!session.can('sell')) throw SaleRefused('Your role may not sell');
    final t = now ?? DateTime.now();
    var n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (productId != null) {
      final p = db.select('SELECT name FROM product WHERE id = ?', [productId]);
      if (p.isEmpty) throw SaleRefused('That medicine is no longer on the list');
      n = p.first['name']! as String;
    }
    if (n.isEmpty) throw SaleRefused('Type what the customer asked for');
    if (n.length > 120) n = n.substring(0, 120);
    final id = newId();
    final reason = productId == null ? 'not_stocked' : 'out';
    db.transaction(() {
      db.execute('INSERT INTO missed_sale (id, at, day, user_id, product_id, name, qty, reason) VALUES (?, ?, ?, ?, ?, ?, 1, ?)',
          [id, t.millisecondsSinceEpoch, dayOf(t), session.userId, productId, n, reason]);
      recordChange(db, t, session.tillCode, 'missed_sale', id, {
        'id': id, 'at': t.millisecondsSinceEpoch, 'day': dayOf(t), 'userId': session.userId, 'productId': productId, 'name': n, 'qty': 1,
        'reason': reason,
      });
      audit(db, userId: session.userId, action: 'missed_sale', summary: 'A customer asked for $n', entity: 'missed_sale', entityId: id, now: t);
    });
    return 'Noted: a customer asked for $n. The reorder list shows it.';
  }

  /// In-stock medicines with the same active ingredient (generic name), most in stock first, at most [limit].
  List<ProductHit> alternatives(String productId, String today, {int limit = 8}) {
    final g = db.select('SELECT generic FROM product WHERE id = ?', [productId]);
    if (g.isEmpty) return const [];
    final generic = (g.first['generic']! as String).trim();
    if (generic.isEmpty) return const [];
    final catalog = Catalog(db);
    final out = <ProductHit>[];
    for (final r in db.select('''
      SELECT p.id FROM product p WHERE p.active = 1 AND p.is_kit = 0 AND p.id <> ? AND p.generic = ? COLLATE NOCASE''', [productId, generic])) {
      final hit = catalog.byId(r['id']! as String, today);
      if (hit != null && hit.stock > 0) out.add(hit);
    }
    out.sort((a, b) => b.stock.compareTo(a.stock));
    return out.take(limit).toList();
  }

  /// What clients asked for between two days, most asked first: names not stocked are grouped as typed (ignoring capitals).
  List<AskedFor> asked({required String from, required String to, bool notStockedOnly = false}) => [
        for (final r in db.select('''
          SELECT g.*, (g.product_id IS NOT NULL OR EXISTS (SELECT 1 FROM product q WHERE q.name = g.name COLLATE NOCASE AND q.active = 1)) AS stocked
          FROM (
            SELECT m.product_id, COALESCE(p.name, MIN(m.name)) AS name, SUM(m.qty) AS n, MAX(m.day) AS last
            FROM missed_sale m LEFT JOIN product p ON p.id = m.product_id
            WHERE m.day >= ? AND m.day <= ? AND (? = 0 OR m.product_id IS NULL)
            GROUP BY COALESCE(m.product_id, lower(m.name))
          ) g ORDER BY g.n DESC, g.last DESC''', [from, to, notStockedOnly ? 1 : 0]))
          AskedFor(r['product_id'] as String?, r['name']! as String, r['n']! as int, r['last']! as String, r['stocked'] == 1),
      ];
}
