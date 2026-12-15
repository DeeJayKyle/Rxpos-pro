import '../core/clock.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';

/// Reorder levels set from what really sells, as RxPOS does:
///   reorder level = units sold a day over the last [LevelRule.days] × (supplier lead time + safety days), rounded up.
/// Only medicines that sold in those days change. Kits count by the medicines in them, returns come off.
class LevelRule {
  const LevelRule({this.on = true, this.days = 30, this.lead = 3, this.safety = 7});
  final bool on; // set every week by itself
  final int days;
  final int lead;
  final int safety;

  static const usual = LevelRule();

  factory LevelRule.read(AppDatabase db) {
    int pick(String key, int fallback, {int min = 1}) => switch (db.setting(key)) { final int v when v >= min => v, _ => fallback };
    return LevelRule(
      on: db.setting('order.auto_levels') != false,
      days: pick('order.level_days', usual.days),
      lead: pick('order.lead_days', usual.lead),
      safety: pick('order.safety_days', usual.safety, min: 0),
    );
  }
}

class LevelChange {
  const LevelChange({required this.id, required this.name, required this.unit, required this.sold, required this.perDay,
      required this.current, required this.level, required this.stock});
  final String id;
  final String name;
  final String unit;
  final int sold; // units in the days looked at
  final double perDay;
  final int current;
  final int level;
  final int stock;
}

/// The medicines whose level should change, fastest sellers first.
List<LevelChange> levelsFromSales(AppDatabase db, {required DateTime now, LevelRule? rule}) {
  final r = rule ?? LevelRule.read(db);
  final from = dayOf(now.subtract(Duration(days: r.days - 1)));
  final rows = db.select('''
    WITH used AS (
      SELECT product_id, SUM(-qty) AS q FROM stock_movement WHERE kind IN ('sale', 'sale_return') AND day >= ?1 AND day <= ?2
      GROUP BY product_id)
    SELECT p.id, p.name, p.unit, p.reorder_level, used.q AS sold,
      COALESCE((SELECT SUM(qty) FROM batch WHERE product_id = p.id), 0) AS stock
    FROM used JOIN product p ON p.id = used.product_id
    WHERE used.q > 0 AND p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL''', [from, dayOf(now)]);
  final out = <LevelChange>[];
  for (final x in rows) {
    final sold = x['sold']! as int;
    final perDay = sold / r.days;
    final level = (perDay * (r.lead + r.safety)).ceil().clamp(1, 1 << 30);
    if (level == x['reorder_level']) continue;
    out.add(LevelChange(
      id: x['id']! as String, name: x['name']! as String, unit: x['unit']! as String, sold: sold, perDay: perDay,
      current: x['reorder_level']! as int, level: level, stock: x['stock']! as int,
    ));
  }
  out.sort((a, b) => b.perDay.compareTo(a.perDay));
  return out;
}

/// Sets the levels (shared with the other tills and RxPOS like any medicine change) and notes when it was done.
int applyLevels(AppDatabase db, Session session, List<LevelChange> changes, {required DateTime now, bool auto = false}) {
  if (!auto && !session.can('stock_edit')) throw StateError('Your role may not change medicines');
  var n = 0;
  db.transaction(() {
    for (final c in changes) {
      final hit = db.select('SELECT 1 FROM product WHERE id = ? AND merged_into IS NULL', [c.id]);
      if (hit.isEmpty) continue;
      db.execute('UPDATE product SET reorder_level = ?, updated_at = ? WHERE id = ?', [c.level, now.millisecondsSinceEpoch, c.id]);
      recordChange(db, now, session.tillCode, 'product', c.id, productRecord(db, c.id));
      n++;
    }
    db.setSetting('order.levels_at', now.millisecondsSinceEpoch);
    if (n > 0) {
      audit(db, userId: session.userId, action: 'bulk_change',
          summary: '${auto ? 'Reorder levels updated automatically' : 'Reorder levels updated from sales'}: $n medicine${n == 1 ? '' : 's'}',
          now: now);
    }
  });
  return n;
}

/// Once a week, when it is on: due when it has never run or ran 7 days ago or more.
bool levelsDue(AppDatabase db, DateTime now) {
  if (!LevelRule.read(db).on) return false;
  final at = db.setting('order.levels_at');
  return at is! int || now.millisecondsSinceEpoch - at >= const Duration(days: 7).inMilliseconds;
}

/// The weekly run: by someone allowed to change medicines. Returns how many levels changed.
int autoLevels(AppDatabase db, Session session, DateTime now) {
  if (!session.can('stock_edit') || !levelsDue(db, now)) return 0;
  return applyLevels(db, session, levelsFromSales(db, now: now), now: now, auto: true);
}
