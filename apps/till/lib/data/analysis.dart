import 'reports.dart';

/// The data analysis the RxPOS apps' reports show, worked out from RxPos Pro's own records: figures for the Sales
/// report, profit by medicine and by category, consumption with ABC classes, stock valued as RxPOS values it.
/// Money is in shillings; sales are without VAT and after returns unless said otherwise.

/// One line of Profit by medicine or by category.
class ProfitLine {
  const ProfitLine(this.key, this.name, this.qty, this.revenue, this.cost);
  final String key;
  final String name;
  final int qty;
  final int revenue; // without VAT, after the sale discount and returns
  final int cost;
  int get profit => revenue - cost;
  double get marginPct => revenue > 0 ? profit * 100 / revenue : 0;
}

/// One medicine in the consumption report: what was used in the days and what it is worth at today's cost.
class UseLine {
  UseLine(this.productId, this.name, this.form, this.qty, this.unitCost, this.stock, this.days);
  final String productId;
  final String name;
  final String form;
  final int qty; // units used: sold, less returned (a kit's medicines count one by one)
  final int unitCost; // today's cost of one unit
  final int? stock; // in stock now
  final int days;
  late String cls; // A, B or C
  late double sharePct;
  int get value => qty * unitCost;
  double get perDay => qty / days;
  double? get daysLeft => perDay > 0 && stock != null ? stock! / perDay : null;
}

/// A medicine in stock that sold nothing in the days.
class IdleLine {
  const IdleLine(this.productId, this.name, this.form, this.stock, this.value);
  final String productId;
  final String name;
  final String form;
  final int stock;
  final int value; // tied up, at cost
}

class Consumption {
  const Consumption(this.rows, this.idle, this.days);
  final List<UseLine> rows; // the biggest value first
  final List<IdleLine> idle;
  final int days;
  int get value => rows.fold(0, (a, r) => a + r.value);
  int get units => rows.fold(0, (a, r) => a + r.qty);
  int count(String cls) => rows.where((r) => r.cls == cls).length;
  int valueOf(String cls) => rows.fold(0, (a, r) => r.cls == cls ? a + r.value : a);

  /// Running out in under 14 days at this rate, the soonest first.
  List<UseLine> get runningOut => rows.where((r) => r.daysLeft != null && r.daysLeft! < 14).toList()
    ..sort((a, b) => a.daysLeft!.compareTo(b.daysLeft!));
  int get idleValue => idle.fold(0, (a, r) => a + r.value);

  String csv() {
    final b = StringBuffer('Class,Medicine,Form,Used in period,Per day,Value at cost UGX,Share of value %,In stock,Days of stock left\n');
    String q(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    for (final r in rows) {
      b.writeln([r.cls, q(r.name), q(r.form), r.qty, r.perDay.toStringAsFixed(2), r.value, r.sharePct.toStringAsFixed(1), r.stock ?? '',
        r.daysLeft == null ? '' : r.daysLeft!.round()].join(','));
    }
    return b.toString();
  }
}

/// Stock valued as the RxPOS apps value it: each batch at its cost, expired batches apart; retail only for the
/// stock that can still be sold.
class StockWorth {
  const StockWorth({required this.cost, required this.retail, required this.expired, required this.medicines});
  final int cost; // unexpired, at batch cost
  final int retail; // unexpired, at today's retail price
  final int expired; // expired batches still in stock, at cost
  final int medicines;
  int get potentialProfit => retail - cost;
}

int daysBetween(String from, String to) => DateTime.parse(to).difference(DateTime.parse(from)).inDays + 1;

extension Analysis on Reports {
  /// Takings by price list (retail, wholesale), less returns, with VAT, the biggest first.
  List<(String, int)> byPriceList({required String from, required String to}) {
    final rows = db.select('''
      SELECT list, SUM(v) AS v FROM (
        SELECT price_list AS list, total AS v FROM sale WHERE day >= ?1 AND day <= ?2
        UNION ALL
        SELECT s.price_list, -r.amount FROM sale_return r JOIN sale s ON s.id = r.sale_id WHERE r.day >= ?1 AND r.day <= ?2)
      GROUP BY list''', [from, to]);
    final by = {for (final r in rows) r['list']! as String: r['v']! as int};
    for (final o in otherSales(from: from, to: to)) {
      final list = o.wholesale ? 'wholesale' : 'retail';
      by[list] = (by[list] ?? 0) + o.total;
    }
    return [for (final e in by.entries) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// The average sale, with VAT, on the days.
  int averageSale({required String from, required String to}) {
    final r = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(total), 0) AS v FROM sale WHERE day >= ? AND day <= ?', [from, to]).first;
    var (n, v) = (r['n']! as int, r['v']! as int);
    for (final o in otherSales(from: from, to: to).where((o) => !o.isReturn)) {
      n++;
      v += o.total;
    }
    return n == 0 ? 0 : (v / n).round();
  }

  /// Sales with VAT on each day from [from] to [to], quiet days as 0 (at most a year of days).
  List<(String, int)> dailySales({required String from, required String to}) {
    final by = {
      for (final r in db.select('SELECT day, SUM(total) AS v FROM sale WHERE day >= ? AND day <= ? GROUP BY day', [from, to]))
        r['day']! as String: r['v']! as int,
    };
    for (final o in otherSales(from: from, to: to).where((o) => !o.isReturn)) {
      by[o.day] = (by[o.day] ?? 0) + o.total;
    }
    final out = <(String, int)>[];
    for (var d = DateTime.parse(from); !d.isAfter(DateTime.parse(to)) && out.length < 366; d = d.add(const Duration(days: 1))) {
      final key = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      out.add((key, by[key] ?? 0));
    }
    return out;
  }

  /// Profit by medicine, or by category with [byCategory]: sales without VAT after the sale discount and returns,
  /// less what the batches sold cost. The biggest profit first.
  List<ProfitLine> profitBy({required String from, required String to, bool byCategory = false}) {
    final items = byItem(from: from, to: to, limit: 100000);
    if (!byCategory) {
      return [for (final i in items) ProfitLine(i.productId, i.name, i.qty, i.net, i.cost)]..sort((a, b) => b.profit.compareTo(a.profit));
    }
    final cats = {
      for (final r in db.select('SELECT id, category FROM product')) r['id']! as String: (r['category'] as String? ?? '').trim(),
    };
    final m = <String, (int, int, int)>{};
    for (final i in items) {
      final c = (cats[i.productId] ?? '').isEmpty ? 'No category' : cats[i.productId]!;
      final (q, v, k) = m[c] ?? (0, 0, 0);
      m[c] = (q + i.qty, v + i.net, k + i.cost);
    }
    return [for (final e in m.entries) ProfitLine(e.key, e.key, e.value.$1, e.value.$2, e.value.$3)]..sort((a, b) => b.profit.compareTo(a.profit));
  }

  /// Consumption and ABC classes as RxPOS works them out: units used in the days (stock that left by sale, less
  /// returns; a kit's medicines one by one) times today's cost. Class A is the medicines whose value starts in the
  /// first 80%, B the next 15%, C the rest. Also the medicines in stock that sold nothing.
  Consumption consumption({required String from, required String to}) {
    final days = daysBetween(from, to).clamp(1, 100000);
    // Today's cost: the medicine's cost, else what its newest batch cost.
    const costNow = '''COALESCE(NULLIF(p.cost, 0),
        (SELECT b.cost FROM batch b WHERE b.product_id = p.id ORDER BY b.created_at DESC, b.rowid DESC LIMIT 1), 0)''';
    final rows = db.select('''
      WITH used AS (
        SELECT product_id, SUM(-qty) AS q FROM stock_movement WHERE kind IN ('sale', 'sale_return') AND day >= ?1 AND day <= ?2
        GROUP BY product_id),
      stock AS (SELECT product_id, SUM(qty) AS q FROM batch GROUP BY product_id)
      SELECT p.id, p.name, p.form, used.q AS used, $costNow AS cost, COALESCE(stock.q, 0) AS stock
      FROM used JOIN product p ON p.id = used.product_id LEFT JOIN stock ON stock.product_id = p.id
      WHERE used.q > 0''', [from, to]);
    final list = [
      for (final r in rows)
        UseLine(r['id']! as String, r['name']! as String, r['form'] as String? ?? '', r['used']! as int, r['cost']! as int,
            r['stock']! as int, days),
    ]..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.name.compareTo(b.name));
    final total = list.fold(0, (a, r) => a + r.value);
    var running = 0;
    for (final r in list) {
      final start = total == 0 ? 0.0 : running * 100 / total;
      running += r.value;
      r.cls = start < 80 ? 'A' : start < 95 ? 'B' : 'C';
      r.sharePct = total == 0 ? 0 : r.value * 100 / total;
    }
    final sold = {for (final r in list) r.productId};
    final idle = [
      for (final r in db.select('''
        SELECT p.id, p.name, p.form, SUM(b.qty) AS q, $costNow AS cost FROM product p JOIN batch b ON b.product_id = p.id
        WHERE p.active = 1 AND p.merged_into IS NULL GROUP BY p.id HAVING SUM(b.qty) > 0'''))
        if (!sold.contains(r['id']))
          IdleLine(r['id']! as String, r['name']! as String, r['form'] as String? ?? '', r['q']! as int, (r['q']! as int) * (r['cost']! as int)),
    ]..sort((a, b) => b.value.compareTo(a.value));
    return Consumption(list, idle, days);
  }

  /// What the stock is worth on [today], as RxPOS values it.
  StockWorth stockWorth({required String today}) {
    final r = db.select('''
      SELECT COALESCE(SUM(CASE WHEN b.expiry IS NULL OR b.expiry >= ?1 THEN b.qty * b.cost END), 0) AS c,
        COALESCE(SUM(CASE WHEN b.expiry IS NULL OR b.expiry >= ?1 THEN b.qty * p.retail_price END), 0) AS r,
        COALESCE(SUM(CASE WHEN b.expiry < ?1 THEN b.qty * b.cost END), 0) AS x,
        COUNT(DISTINCT p.id) AS n
      FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1''', [today]).first;
    return StockWorth(cost: r['c']! as int, retail: r['r']! as int, expired: r['x']! as int, medicines: r['n']! as int);
  }
}
