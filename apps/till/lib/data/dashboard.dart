import '../core/clock.dart';
import 'database.dart';
import 'losses.dart';
import 'reports.dart' show Reports;
import 'sales.dart' show Sales;

/// The RxPOS apps' dashboard, worked out from RxPos Pro's records: the period's figures against the period before,
/// stock health, the batches to sell first, the latest sales and the stock controls card.

/// The dashboard's periods, as RxPOS has them: Today, 1M (30 days), 6M, 12M and YTD.
enum DashPeriod {
  today('Today', 'today', 'vs yesterday'),
  m1('1M', 'last 30 days', 'vs the 30 days before'),
  m6('6M', 'last 6 months', 'vs the 6 months before'),
  m12('12M', 'last 12 months', 'vs the 12 months before'),
  ytd('YTD', 'this year', 'vs the same days last year');

  const DashPeriod(this.label, this.words, this.vsWords);
  final String label;
  final String words;
  final String vsWords;

  static DashPeriod of(Object? name) => values.firstWhere((p) => p.name == name, orElse: () => DashPeriod.today);

  /// (from, to, previous from, previous to), whole local days.
  (String, String, String, String) range(DateTime now) {
    final end = DateTime(now.year, now.month, now.day);
    DateTime addMonths(DateTime d, int n) {
      final m = DateTime(d.year, d.month + n, 1);
      final last = DateTime(m.year, m.month + 1, 0).day;
      return DateTime(m.year, m.month, d.day > last ? last : d.day);
    }

    final DateTime start, prevStart, prevEnd;
    switch (this) {
      case DashPeriod.ytd:
        start = DateTime(end.year, 1, 1);
        prevStart = DateTime(end.year - 1, 1, 1);
        prevEnd = addMonths(end, -12);
      case DashPeriod.m6 || DashPeriod.m12:
        final n = this == DashPeriod.m6 ? 6 : 12;
        start = addMonths(end, -n).add(const Duration(days: 1));
        prevEnd = start.subtract(const Duration(days: 1));
        prevStart = addMonths(prevEnd, -n).add(const Duration(days: 1));
      case DashPeriod.today || DashPeriod.m1:
        final n = this == DashPeriod.m1 ? 30 : 1;
        start = end.subtract(Duration(days: n - 1));
        prevEnd = start.subtract(const Duration(days: 1));
        prevStart = prevEnd.subtract(Duration(days: n - 1));
    }
    return (dayOf(start), dayOf(end), dayOf(prevStart), dayOf(prevEnd));
  }
}

/// A period's sales (with VAT, less returns), receipts, expenses and gross profit (sales without VAT less cost).
class PeriodSums {
  const PeriodSums(this.receipts, this.sales, this.expenses, this.grossProfit);
  final int receipts, sales, expenses, grossProfit;
}

/// % change against the period before, or null when there is nothing to compare with.
double? changePct(int now, int before) => before > 0 ? (now - before) * 100 / before : null;

/// With [allTills], the sales at the pharmacy's other tills count too, as in the reports.
PeriodSums periodSums(AppDatabase db, {required String from, required String to, bool allTills = false}) {
  int one(String sql) => (db.select(sql, [from, to]).first.values.first as int?) ?? 0;
  final receipts = one('SELECT COUNT(*) FROM sale WHERE day >= ? AND day <= ?');
  final sold = one('SELECT COALESCE(SUM(total), 0) FROM sale WHERE day >= ? AND day <= ?');
  final soldVat = one('SELECT COALESCE(SUM(vat), 0) FROM sale WHERE day >= ? AND day <= ?');
  final back = one('SELECT COALESCE(SUM(amount), 0) FROM sale_return WHERE day >= ? AND day <= ?');
  final backVat = one('SELECT COALESCE(SUM(vat), 0) FROM sale_return WHERE day >= ? AND day <= ?');
  final cost = one('''SELECT COALESCE(SUM(-m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
      WHERE m.kind IN ('sale', 'sale_return') AND m.day >= ? AND m.day <= ?''');
  final spent = one('SELECT COALESCE(SUM(amount), 0) FROM expense WHERE day >= ? AND day <= ?');
  var (n, net, profit) = (receipts, sold - back, (sold - soldVat) - (back - backVat) - cost);
  for (final o in Reports(db, allTills: allTills).otherSales(from: from, to: to)) {
    if (!o.isReturn) n++;
    net += o.total;
    profit += o.profit;
  }
  return PeriodSums(n, net, spent, profit);
}

/// Stock health, 0 to 100, as RxPOS scores it: the share of the stock's value not expired or expiring within [warnDays],
/// lowered by the share of medicines with a reorder level that are low or out. With what drives it and one plain
/// sentence on the biggest problem.
class StockHealth {
  const StockHealth({required this.score, required this.good, required this.soon, required this.expired, required this.low,
      required this.out, required this.tracked, required this.title, required this.text, required this.soonest});
  final int score;
  final int good, soon, expired; // value at cost
  final int low, out, tracked; // medicines
  final String title, text;
  final List<String> soonest; // the medicines holding most of what expires soon
  int pct(int v) => good + soon + expired > 0 ? (v * 100 / (good + soon + expired)).round() : 0;
  List<String> get drivers => [
        if (expired > 0) 'Expired ${pct(expired)}%',
        if (soon > 0) 'Expiring ${pct(soon)}%',
        if (out > 0) '$out out of stock',
        if (low > 0) '$low low',
      ];
}

StockHealth stockHealth(AppDatabase db, {required String today, int warnDays = 90}) {
  final warnTo = dayOf(DateTime.parse(today).add(Duration(days: warnDays)));
  final v = db.select('''
    SELECT p.name, CASE WHEN b.expiry IS NOT NULL AND b.expiry < ?1 THEN 'expired'
        WHEN b.expiry IS NOT NULL AND b.expiry <= ?2 THEN 'soon' ELSE 'good' END AS state,
      SUM(b.qty * COALESCE(NULLIF(p.cost, 0), b.cost)) AS v
    FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1 GROUP BY p.id, state''', [today, warnTo]);
  var good = 0, soon = 0, expired = 0;
  final soonBy = <String, int>{};
  for (final r in v) {
    final x = r['v']! as int;
    switch (r['state']) {
      case 'expired':
        expired += x;
      case 'soon':
        soon += x;
        soonBy[r['name']! as String] = (soonBy[r['name']] ?? 0) + x;
      default:
        good += x;
    }
  }
  final s = db.select('''
    SELECT COUNT(*) AS tracked, COALESCE(SUM(CASE WHEN q <= 0 THEN 1 ELSE 0 END), 0) AS out,
      COALESCE(SUM(CASE WHEN q > 0 AND q <= reorder_level THEN 1 ELSE 0 END), 0) AS low
    FROM (SELECT p.reorder_level, COALESCE((SELECT SUM(qty) FROM batch WHERE product_id = p.id), 0) AS q
      FROM product p WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL AND p.reorder_level > 0)''').first;
  final tracked = s['tracked']! as int, out = s['out']! as int, low = s['low']! as int;
  final all = good + soon + expired;
  final valueShare = all > 0 ? good / all : 1.0;
  final shortShare = tracked > 0 ? (low + out) / tracked : 0.0;
  final score = (valueShare * (1 - 0.5 * shortShare) * 100).round().clamp(0, 100);
  int pct(int x) => all > 0 ? (x * 100 / all).round() : 0;
  final top = soonBy.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final three = top.take(3).toList();
  final String title, text;
  if (expired > 0 && expired >= soon) {
    title = 'Expired stock is the biggest loss';
    text = '${pct(expired)}% of the stock\'s value has expired. Return it to the supplier or write it off.';
  } else if (soon > 0 && pct(soon) >= 5) {
    final share = (three.fold(0, (a, e) => a + e.value) * 100 / soon).round();
    title = 'Expiring stock is the biggest risk';
    text = '${pct(soon)}% of the stock\'s value expires within $warnDays days; '
        '${three.length == 1 ? '${three.first.key} holds' : '${three.length} medicines hold'} $share% of it'
        '${three.length > 1 ? ' (${three.map((e) => e.key).join(', ')})' : ''}. Sell them first or return them.';
  } else if (low + out > 0) {
    title = 'Running short';
    text = '${low + out} of the $tracked medicines with a reorder level are low or out of stock. Order them before customers are turned away.';
  } else {
    title = 'Stock is in good shape';
    text = 'Nothing expired, little expiring and nothing short.';
  }
  return StockHealth(score: score, good: good, soon: soon, expired: expired, low: low, out: out, tracked: tracked, title: title, text: text,
      soonest: [for (final e in three) e.key]);
}

/// A batch to sell first: it expires within the warning days.
class SellFirst {
  const SellFirst(this.productId, this.name, this.batchNo, this.shelf, this.qty, this.value, this.days);
  final String productId, name, batchNo, shelf;
  final int qty, value, days;
}

List<SellFirst> sellFirst(AppDatabase db, {required String today, int warnDays = 90, int limit = 8}) {
  final warnTo = dayOf(DateTime.parse(today).add(Duration(days: warnDays)));
  return [
    for (final r in db.select('''
      SELECT p.id, p.name, b.batch_no, COALESCE(p.shelf, '') AS shelf, b.qty, b.qty * COALESCE(NULLIF(b.cost, 0), p.cost, 0) AS v, b.expiry
      FROM batch b JOIN product p ON p.id = b.product_id
      WHERE b.qty > 0 AND p.active = 1 AND b.expiry IS NOT NULL AND b.expiry >= ? AND b.expiry <= ?
      ORDER BY b.expiry, p.name LIMIT ?''', [today, warnTo, limit]))
      SellFirst(r['id']! as String, r['name']! as String, r['batch_no']! as String, r['shelf']! as String, r['qty']! as int, r['v']! as int,
          DateTime.parse(r['expiry']! as String).difference(DateTime.parse(today)).inDays),
  ];
}

/// One of the latest sales, with RxPOS's Paid / Owing / Refunded.
class RecentSale {
  const RecentSale(this.id, this.number, this.client, this.at, this.total, this.status, {this.elsewhere = false});
  final bool elsewhere; // made at another of the pharmacy's tills
  final String id, number, client;
  final DateTime at;
  final int total;
  final String status; // Paid, Owing, Refunded
}

/// With [allTills], the latest at the pharmacy's other tills too (marked [RecentSale.elsewhere]).
List<RecentSale> latestSales(AppDatabase db, {int limit = 5, bool allTills = false}) {
  final here = _latestHere(db, limit);
  if (!allTills) return here;
  final others = [
    for (final o in Sales(db).otherTills().take(limit))
      RecentSale(o.id, o.number, o.customer ?? 'Walk-in', o.at, o.total,
          o.voided ? 'Refunded' : (_owedOn(db, o.id) > 0 ? 'Owing' : 'Paid'), elsewhere: true),
  ];
  return ([...here, ...others]..sort((a, b) => b.at.compareTo(a.at))).take(limit).toList();
}

int _owedOn(AppDatabase db, String id) => db.select('SELECT client FROM rxpos_owed WHERE id = ?', [id]).firstOrNull?['client'] as int? ?? 0;

List<RecentSale> _latestHere(AppDatabase db, int limit) => [
      for (final r in db.select('''
        SELECT s.id, s.number, s.at, s.total, COALESCE(c.name, 'Walk-in') AS client,
          EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id) AS voided,
          EXISTS (SELECT 1 FROM payment p WHERE p.sale_id = s.id AND p.method = 'credit') AS owing
        FROM sale s LEFT JOIN customer c ON c.id = s.customer_id ORDER BY s.at DESC, s.rowid DESC LIMIT ?''', [limit]))
        RecentSale(r['id']! as String, r['number']! as String, r['client']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            r['total']! as int, r['voided'] == 1 ? 'Refunded' : (r['owing'] == 1 ? 'Owing' : 'Paid')),
    ];

/// One week of deliveries against the cost of sales.
class WeekFlow {
  const WeekFlow(this.monday, this.bought, this.sold);
  final String monday;
  final int bought, sold; // at cost
}

/// The stock controls card: shrinkage this month, deliveries against the cost of sales over 8 weeks, and reminders.
class StockControls {
  const StockControls({required this.losses, required this.weeks, required this.deliveryGap, required this.orderDue,
      required this.expiryCheckDue, required this.oversold});
  final LossReport losses; // this month
  final List<WeekFlow> weeks;
  final (int days, String since, int sales, bool never)? deliveryGap;
  final String? orderDue; // the order day's date, when this week's order is due
  final bool expiryCheckDue;
  final List<(String name, String batch, int qty)> oversold; // batches sold below nothing

  int get bought => weeks.fold(0, (a, w) => a + w.bought);
  int get sold => weeks.fold(0, (a, w) => a + w.sold);
  bool get lessComingIn => sold > 0 && bought < sold * 0.6;
}

/// Days without a recorded delivery before the dashboard asks (RxPOS's default; Settings can change it, 0 is off).
const deliveryGapDefault = 7;

/// The expiry check: expired stock on the shelf and nothing written off or returned in this many days.
const expiryCheckDays = 30;

String _monday(DateTime d) => dayOf(DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1)));

StockControls stockControls(AppDatabase db, {required DateTime now, required int orderDay, int weeks = 8}) {
  final today = dayOf(now);
  final month = '${today.substring(0, 7)}-01';
  final losses = stockLosses(db, from: month, to: today);
  // 8 weeks, Monday to Sunday, oldest first
  final last = DateTime.parse(_monday(now));
  final list = [for (var i = weeks - 1; i >= 0; i--) dayOf(last.subtract(Duration(days: 7 * i)))];
  final first = list.first;
  final sums = {for (final w in list) w: (0, 0)};
  for (final r in db.select('''
    SELECT m.day, m.kind, SUM(m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
    WHERE m.kind IN ('receive', 'sale', 'sale_return') AND m.day >= ? AND m.doc_type <> 'opening_stock' GROUP BY m.day, m.kind''', [first])) {
    final w = _monday(DateTime.parse(r['day']! as String));
    final s = sums[w];
    if (s == null) continue;
    final v = r['v']! as int;
    sums[w] = r['kind'] == 'receive' ? (s.$1 + v, s.$2) : (s.$1, s.$2 - v);
  }
  // no delivery recorded for a while, with sales since
  final gapDays = switch (db.setting('stock.delivery_gap_days')) { final int v when v >= 0 => v, _ => deliveryGapDefault };
  (int, String, int, bool)? gap;
  if (gapDays > 0) {
    final lastIn = db.select("SELECT MAX(day) AS d FROM stock_movement WHERE kind = 'receive' AND qty > 0 AND doc_type <> 'opening_stock'")
        .first['d'] as String?;
    final firstAny = db.select('SELECT MIN(day) AS d FROM stock_movement').first['d'] as String?;
    final since = lastIn ?? firstAny;
    if (since != null) {
      final days = DateTime.parse(today).difference(DateTime.parse(since)).inDays;
      final sales = db.select("SELECT COUNT(*) AS n FROM stock_movement WHERE kind = 'sale' AND day > ?", [since]).first['n']! as int;
      if (days >= gapDays && sales > 0) gap = (days, since, sales, lastIn == null);
    }
  }
  // this week's order, from the order day until an order is made, while medicines are low
  String? due;
  if (orderDay >= 1 && orderDay <= 7) {
    final back = (now.weekday - orderDay + 7) % 7;
    final since = dayOf(DateTime(now.year, now.month, now.day).subtract(Duration(days: back)));
    final low = db.select('''
      SELECT COUNT(*) AS n FROM product p WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL AND p.reorder_level > 0
        AND COALESCE((SELECT SUM(qty) FROM batch WHERE product_id = p.id), 0) <= p.reorder_level''').first['n']! as int;
    final sinceMs = DateTime.parse(since).millisecondsSinceEpoch;
    final ordered = db.select('SELECT 1 FROM purchase_order WHERE created_at >= ? LIMIT 1', [sinceMs]).isNotEmpty;
    if (low > 0 && !ordered) due = since;
  }
  // expired on the shelf, nothing written off or returned for a month
  final expiredOnShelf = db.select('SELECT 1 FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1 '
      'AND b.expiry IS NOT NULL AND b.expiry < ? LIMIT 1', [today]).isNotEmpty;
  final cleared = db.select("SELECT 1 FROM stock_movement WHERE (kind = 'expire' OR doc_type = 'supplier_return') AND day >= ? LIMIT 1",
      [dayOf(now.subtract(const Duration(days: expiryCheckDays)))]).isNotEmpty;
  final oversold = [
    for (final r in db.select('SELECT p.name, b.batch_no, b.qty FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty < 0 ORDER BY b.qty'))
      (r['name']! as String, r['batch_no']! as String, r['qty']! as int),
  ];
  return StockControls(
    losses: losses,
    weeks: [for (final w in list) WeekFlow(w, sums[w]!.$1, sums[w]!.$2)],
    deliveryGap: gap,
    orderDue: due,
    expiryCheckDue: expiredOnShelf && !cleared,
    oversold: oversold,
  );
}
