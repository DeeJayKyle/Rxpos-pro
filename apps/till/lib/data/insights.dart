import '../core/clock.dart';
import 'database.dart';
import 'reports.dart';
import 'stock.dart' show ExpiryRow;

/// Busy hours, dead stock, margin watch, ABC groups and supplier prices: the owner's second set of reports.

/// Sales in one hour of one weekday, over the days looked at.
class HourCell {
  const HourCell(this.sales, this.amount);
  final int sales;
  final int amount;
}

/// Sales by weekday (Monday first) and hour of the day. Voided sales are left out.
class BusyHours {
  BusyHours(this.cells);

  /// [weekday 0..6][hour 0..23]
  final List<List<HourCell>> cells;

  int get most => cells.expand((d) => d).fold(0, (a, c) => c.amount > a ? c.amount : a);

  /// The first and last hour anything was sold, for a grid without empty night columns (7 to 21 when there is none).
  (int, int) get hours {
    var first = 24, last = -1;
    for (final d in cells) {
      for (var h = 0; h < 24; h++) {
        if (d[h].sales > 0) {
          if (h < first) first = h;
          if (h > last) last = h;
        }
      }
    }
    return last < 0 ? (7, 21) : (first, last);
  }

  /// The busiest weekday and hour, for a sentence on top.
  (int day, int hour)? get peak {
    (int, int)? best;
    var top = 0;
    for (var d = 0; d < 7; d++) {
      for (var h = 0; h < 24; h++) {
        if (cells[d][h].amount > top) {
          top = cells[d][h].amount;
          best = (d, h);
        }
      }
    }
    return best;
  }
}

/// With [allTills], the sales at the pharmacy's other tills count too.
BusyHours busyHours(AppDatabase db, {required String from, required String to, bool allTills = false}) {
  final cells = List.generate(7, (_) => List.filled(24, const HourCell(0, 0)));
  final sums = <(int, int), (int, int)>{};
  for (final r in db.select('''
      SELECT s.at, s.total FROM sale s
      WHERE s.day >= ? AND s.day <= ? AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)''', [from, to])) {
    final t = DateTime.fromMillisecondsSinceEpoch(r['at']! as int);
    final k = (t.weekday - 1, t.hour);
    final (n, v) = sums[k] ?? (0, 0);
    sums[k] = (n + 1, v + (r['total']! as int));
  }
  for (final o in Reports(db, allTills: allTills).otherSales(from: from, to: to)) {
    if (o.isReturn) continue;
    final k = (o.at.weekday - 1, o.at.hour);
    final (n, v) = sums[k] ?? (0, 0);
    sums[k] = (n + 1, v + o.total);
  }
  for (final e in sums.entries) {
    cells[e.key.$1][e.key.$2] = HourCell(e.value.$1, e.value.$2);
  }
  return BusyHours(cells);
}

/// A medicine with stock on the shelf that has not sold for a while.
class DeadLine {
  const DeadLine(this.productId, this.name, this.unit, this.stock, this.value, this.lastSold);
  final String productId;
  final String name;
  final String unit;
  final int stock;
  final int value; // at batch cost
  final String? lastSold; // YYYY-MM-DD; null: never sold
}

/// Medicines in stock with no sale since [since] (YYYY-MM-DD), the most money tied up first.
List<DeadLine> deadStock(AppDatabase db, {required String since}) => [
      for (final r in db.select('''
          SELECT p.id, p.name, p.unit, SUM(b.qty) AS stock, SUM(b.qty * b.cost) AS value,
            (SELECT MAX(s.day) FROM sale_line l JOIN sale s ON s.id = l.sale_id WHERE l.product_id = p.id) AS last_sold
          FROM product p JOIN batch b ON b.product_id = p.id AND b.qty > 0
          WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL
          GROUP BY p.id
          HAVING last_sold IS NULL OR last_sold < ?
          ORDER BY value DESC, p.name''', [since]))
        DeadLine(r['id']! as String, r['name']! as String, r['unit']! as String, r['stock']! as int, r['value']! as int,
            r['last_sold'] as String?),
    ];

/// A medicine whose margin at today's price, on the cost of its last delivery, is under the level set.
class MarginLine {
  const MarginLine(this.productId, this.name, this.price, this.cost, this.marginBp, this.beforeBp, this.supplier, this.day, {this.vatBp = 0});
  final int vatBp;

  /// The lowest price, with VAT and rounded up to [roundTo], that keeps [pct] percent on the price without VAT.
  int priceFor(int pct, {int roundTo = 1}) {
    final m = pct.clamp(0, 95);
    final ex = (cost * 100 + (100 - m) - 1) ~/ (100 - m);
    final inc = (ex * (10000 + vatBp) + 9999) ~/ 10000;
    final step = roundTo < 1 ? 1 : roundTo;
    return (inc + step - 1) ~/ step * step;
  }
  final String productId;
  final String name;
  final int price; // retail, with VAT, one unit
  final int cost; // one unit, last delivery
  final int marginBp; // on the price without VAT, in hundredths of a percent
  final int? beforeBp; // the same at the delivery before, when there was one
  final String supplier;
  final String day; // of the last delivery
}

/// Margin in hundredths of a percent of the price without VAT.
int marginBp(int price, int vatBp, int cost) {
  final net = price * 10000 ~/ (10000 + vatBp);
  return net <= 0 ? -10000 : ((net - cost) * 10000 / net).round();
}

/// Medicines under [floorPct] margin since their last delivery, the thinnest first.
List<MarginLine> marginWatch(AppDatabase db, {required int floorPct}) {
  final rows = db.select('''
      SELECT p.id, p.name, p.retail_price, p.vat_rate_bp, pl.unit_cost, pu.day, s.name AS supplier,
        ROW_NUMBER() OVER (PARTITION BY p.id ORDER BY pu.at DESC, pl.line_no DESC) AS n
      FROM purchase_line pl JOIN purchase pu ON pu.id = pl.purchase_id JOIN product p ON p.id = pl.product_id
      JOIN supplier s ON s.id = pu.supplier_id
      WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL''');
  final last = <String, Map<String, Object?>>{};
  final before = <String, int>{};
  for (final r in rows) {
    final id = r['id']! as String;
    if (r['n'] == 1) last[id] = r;
    if (r['n'] == 2) before[id] = r['unit_cost']! as int;
  }
  final out = <MarginLine>[];
  for (final r in last.values) {
    final id = r['id']! as String;
    final price = r['retail_price']! as int;
    final vat = r['vat_rate_bp']! as int;
    final m = marginBp(price, vat, r['unit_cost']! as int);
    if (m >= floorPct * 100) continue;
    out.add(MarginLine(id, r['name']! as String, price, r['unit_cost']! as int, m,
        before[id] == null ? null : marginBp(price, vat, before[id]!), r['supplier']! as String, r['day']! as String, vatBp: vat));
  }
  // Medicines never delivered here but with a cost typed on the medicine (opening stock, imports).
  for (final r in db.select('''
      SELECT p.id, p.name, p.retail_price, p.vat_rate_bp, p.cost FROM product p
      WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL AND p.cost > 0
        AND NOT EXISTS (SELECT 1 FROM purchase_line pl WHERE pl.product_id = p.id)''')) {
    final price = r['retail_price']! as int;
    final vat = r['vat_rate_bp']! as int;
    final m = marginBp(price, vat, r['cost']! as int);
    if (m >= floorPct * 100) continue;
    out.add(MarginLine(r['id']! as String, r['name']! as String, price, r['cost']! as int, m, null, '', '', vatBp: vat));
  }
  out.sort((a, b) => a.marginBp.compareTo(b.marginBp));
  return out;
}

/// A medicine's place in the ABC groups: A brings the first 80% of sales value, B the next 15%, C the rest.
class AbcLine {
  const AbcLine(this.item, this.group, this.sharePct, this.runningPct);
  final ItemLine item;
  final String group;
  final double sharePct;
  final double runningPct;
}

List<AbcLine> abc(AppDatabase db, {required String from, required String to}) {
  final items = Reports(db).byItem(from: from, to: to, limit: 100000).where((i) => i.net > 0).toList()
    ..sort((a, b) => b.net.compareTo(a.net));
  final total = items.fold(0, (a, i) => a + i.net);
  if (total == 0) return const [];
  final out = <AbcLine>[];
  var running = 0;
  for (final i in items) {
    // A medicine is in the group its sales start in, so the one that crosses 80% is still an A.
    final startPct = running * 100 / total;
    running += i.net;
    final group = startPct < 80 ? 'A' : (startPct < 95 ? 'B' : 'C');
    out.add(AbcLine(i, group, i.net * 100 / total, running * 100 / total));
  }
  return out;
}

/// What one delivery of a medicine cost a unit.
class PricePoint {
  const PricePoint(this.day, this.supplier, this.unitCost);
  final String day;
  final String supplier;
  final int unitCost;
}

/// A medicine's delivery costs over time, the last first, and its cheapest supplier.
class PriceTrend {
  const PriceTrend(this.productId, this.name, this.points);
  final String productId;
  final String name;
  final List<PricePoint> points; // oldest first
  PricePoint get last => points.last;
  PricePoint get cheapest => points.reduce((a, b) => b.unitCost < a.unitCost ? b : a);

  /// The last cost against the first in the time looked at, in percent; null with one delivery.
  double? get changePct => points.length < 2 || points.first.unitCost == 0 ? null : (last.unitCost - points.first.unitCost) * 100 / points.first.unitCost;
}

/// Delivery costs since [since], for every medicine delivered in that time; the most deliveries first.
List<PriceTrend> priceTrends(AppDatabase db, {required String since}) {
  final by = <String, (String, List<PricePoint>)>{};
  for (final r in db.select('''
      SELECT p.id, p.name, pu.day, s.name AS supplier, pl.unit_cost FROM purchase_line pl
      JOIN purchase pu ON pu.id = pl.purchase_id JOIN product p ON p.id = pl.product_id JOIN supplier s ON s.id = pu.supplier_id
      WHERE pu.day >= ? ORDER BY pu.at, pl.line_no''', [since])) {
    final id = r['id']! as String;
    by.putIfAbsent(id, () => (r['name']! as String, <PricePoint>[])).$2.add(
        PricePoint(r['day']! as String, r['supplier']! as String, r['unit_cost']! as int));
  }
  return [for (final e in by.entries) PriceTrend(e.key, e.value.$1, e.value.$2)]
    ..sort((a, b) => b.points.length != a.points.length ? b.points.length.compareTo(a.points.length) : a.name.compareTo(b.name));
}

/// The day [days] before [today], for "no sale in 90 days".
String daysAgo(String today, int days) => dayOf(DateTime.parse(today).subtract(Duration(days: days)));

// ---------------------------------------------------------------------------------------------------------------------
// Expiry timeline: the stock, at cost, that runs out of date in each month ahead.

class ExpiryMonth {
  const ExpiryMonth(this.month, this.rows);
  final DateTime? month; // the first of the month; null for stock already expired
  final List<ExpiryRow> rows;
  int get value => rows.fold(0, (a, r) => a + r.value);
}

/// [rows] (batches with an expiry, as `StockControl.expiring` gives them) by month: first what has expired before
/// [today], then this month and each of the next [months] - 1, empty months included.
List<ExpiryMonth> expiryMonths(List<ExpiryRow> rows, String today, {int months = 12}) {
  final t = DateTime.parse(today);
  final firsts = [for (var i = 0; i < months; i++) DateTime(t.year, t.month + i)];
  String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  final by = {for (final f in firsts) key(f): <ExpiryRow>[]};
  final expired = <ExpiryRow>[];
  for (final r in rows) {
    if (r.expiry.compareTo(today) < 0) {
      expired.add(r);
    } else {
      by[r.expiry.substring(0, 7)]?.add(r);
    }
  }
  return [ExpiryMonth(null, expired), for (final f in firsts) ExpiryMonth(f, by[key(f)]!)];
}
