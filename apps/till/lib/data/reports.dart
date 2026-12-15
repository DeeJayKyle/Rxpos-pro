import 'database.dart';
import 'rxpos_records.dart';
import 'vat.dart';

/// Sales, returns, cost and profit for a stretch of days. Prices include VAT, so profit is worked out on the figures
/// without VAT; cost comes from the batches the stock actually left, not from today's cost.
class Totals {
  const Totals({
    required this.sales,
    required this.salesValue,
    required this.salesVat,
    required this.discounts,
    required this.returns,
    required this.returnsValue,
    required this.returnsVat,
    required this.cost,
  });
  final int sales;
  final int salesValue;
  final int salesVat;
  final int discounts;
  final int returns;
  final int returnsValue;
  final int returnsVat;
  final int cost; // of goods sold, less the cost of goods returned
  int get net => salesValue - returnsValue;
  int get netWithoutVat => salesValue - salesVat - (returnsValue - returnsVat);
  int get profit => netWithoutVat - cost;
  double get marginPct => netWithoutVat == 0 ? 0 : profit * 100 / netWithoutVat;
  int get average => sales == 0 ? 0 : (salesValue / sales).round();
}

class DayLine {
  const DayLine(this.day, this.sales, this.net, this.profit);
  final String day;
  final int sales;
  final int net;
  final int profit;
}

class ItemLine {
  const ItemLine(this.productId, this.name, this.unit, this.qty, this.net, this.cost);
  final String productId;
  final String name;
  final String unit;
  final int qty;
  final int net; // without VAT, after returns
  final int cost;
  int get profit => net - cost;
  double get marginPct => net == 0 ? 0 : profit * 100 / net;
}

/// One calendar month: its sales, what they made, and what went out on expenses and deliveries.
class MonthLine {
  const MonthLine(this.month, this.sales, this.net, this.profit, this.expenses, this.purchases);
  final String month; // YYYY-MM
  final int sales;
  final int net; // without VAT, after returns
  final int profit; // net less the cost of the batches sold
  final int expenses;
  final int purchases;
}

class PersonLine {
  const PersonLine(this.name, this.sales, this.net, this.discounts);
  final String name;
  final int sales;
  final int net;
  final int discounts;
}

class MovementLine {
  const MovementLine(this.kind, this.units, this.value);
  final String kind;
  final int units;
  final int value; // at batch cost
}

class Reports {
  /// With [allTills], the sales made at the pharmacy's other tills and devices (kept from the cloud) count too, as the
  /// pharmacy's own; without it, only this till's. A till's cash-up and day close always use this till's alone.
  Reports(this.db, {this.allTills = false});
  final AppDatabase db;
  final bool allTills;

  late final List<RxposSale> _otherAll = allTills ? RxposRecords(db).sales(from: '0000-00-00', to: '9999-99-99') : const [];

  /// The other tills' sales and credit notes on the days (none without [allTills]). Refunded sales count for nothing.
  List<RxposSale> otherSales({required String from, required String to}) => [
        for (final o in _otherAll)
          if (!o.refunded && o.day.compareTo(from) >= 0 && o.day.compareTo(to) <= 0) o,
      ];

  /// Rewards (loyalty points and vouchers) sit inside a sale's discount but are not staff discount.
  static const _reward = '(SELECT COALESCE(SUM(w.amount), 0) FROM sale_reward w WHERE w.sale_id = sale.id)';

  int _one(String sql, List<Object?> args) => (db.select(sql, args).first.values.first as int?) ?? 0;

  Totals totals({required String from, required String to}) {
    final s = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(total), 0) AS v, COALESCE(SUM(vat), 0) AS t, COALESCE(SUM(discount - $_reward), 0) AS d '
        'FROM sale WHERE day >= ? AND day <= ?', [from, to]).first;
    final r = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(amount), 0) AS v, COALESCE(SUM(vat), 0) AS t FROM sale_return '
        'WHERE day >= ? AND day <= ?', [from, to]).first;
    final cost = _one('''
      SELECT COALESCE(SUM(-m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
      WHERE m.kind IN ('sale', 'sale_return') AND m.day >= ? AND m.day <= ?''', [from, to]);
    var (sales, salesValue, salesVat, discounts) = (s['n']! as int, s['v']! as int, s['t']! as int, s['d']! as int);
    var (returns, returnsValue, returnsVat, allCost) = (r['n']! as int, r['v']! as int, r['t']! as int, cost);
    for (final o in otherSales(from: from, to: to)) {
      if (o.isReturn) {
        returns++;
        returnsValue -= o.total;
        returnsVat -= o.tax;
      } else {
        sales++;
        salesValue += o.total;
        salesVat += o.tax;
        discounts += o.discount;
      }
      allCost += o.cost;
    }
    return Totals(
      sales: sales, salesValue: salesValue, salesVat: salesVat, discounts: discounts,
      returns: returns, returnsValue: returnsValue, returnsVat: returnsVat, cost: allCost,
    );
  }

  /// One line per day that had sales or returns, oldest first.
  List<DayLine> byDay({required String from, required String to}) {
    final rows = db.select('''
      WITH d AS (
        SELECT day, COUNT(*) AS n, SUM(total - vat) AS v FROM sale WHERE day >= ?1 AND day <= ?2 GROUP BY day),
      r AS (
        SELECT day, SUM(amount - vat) AS v FROM sale_return WHERE day >= ?1 AND day <= ?2 GROUP BY day),
      c AS (
        SELECT m.day, SUM(-m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.kind IN ('sale', 'sale_return') AND m.day >= ?1 AND m.day <= ?2 GROUP BY m.day),
      days AS (SELECT day FROM d UNION SELECT day FROM r)
      SELECT days.day, COALESCE(d.n, 0) AS n, COALESCE(d.v, 0) - COALESCE(r.v, 0) AS net, COALESCE(c.v, 0) AS cost
      FROM days LEFT JOIN d ON d.day = days.day LEFT JOIN r ON r.day = days.day LEFT JOIN c ON c.day = days.day
      ORDER BY days.day''', [from, to]);
    final by = {
      for (final r in rows) r['day']! as String: (r['n']! as int, r['net']! as int, (r['net']! as int) - (r['cost']! as int)),
    };
    for (final o in otherSales(from: from, to: to)) {
      final (n, net, profit) = by[o.day] ?? (0, 0, 0);
      by[o.day] = (n + (o.isReturn ? 0 : 1), net + o.net, profit + o.profit);
    }
    return [for (final d in by.keys.toList()..sort()) DayLine(d, by[d]!.$1, by[d]!.$2, by[d]!.$3)];
  }

  /// Every month from [from] to [to] (both YYYY-MM), oldest first, with nothing left out: a quiet month shows zeros.
  List<MonthLine> byMonth({required String from, required String to}) {
    final first = '$from-01', last = '$to-31';
    final days = byDay(from: first, to: last);
    Map<String, int> sumBy(String table) => {
          for (final r in db.select('SELECT substr(day, 1, 7) AS m, SUM(total) AS v FROM (SELECT day, ${table == 'expense' ? 'amount' : 'total'} AS total '
              'FROM $table WHERE day >= ? AND day <= ?) GROUP BY m', [first, last]))
            r['m']! as String: r['v']! as int,
        };
    final spent = sumBy('expense');
    final bought = sumBy('purchase');
    final out = <MonthLine>[];
    var y = int.parse(from.substring(0, 4)), m = int.parse(from.substring(5, 7));
    while (true) {
      final key = '$y-${m.toString().padLeft(2, '0')}';
      if (key.compareTo(to) > 0) break;
      final inMonth = days.where((d) => d.day.startsWith(key));
      out.add(MonthLine(
        key,
        inMonth.fold(0, (a, d) => a + d.sales),
        inMonth.fold(0, (a, d) => a + d.net),
        inMonth.fold(0, (a, d) => a + d.profit),
        spent[key] ?? 0,
        bought[key] ?? 0,
      ));
      if (++m > 12) (y, m) = (y + 1, 1);
    }
    return out;
  }

  /// Medicines by what they brought in, after returns, with the cost of the batches they left.
  List<ItemLine> byItem({required String from, required String to, int limit = 500}) {
    final rows = db.select('''
      WITH sold AS (
        SELECT l.product_id, SUM(l.qty * l.pack_size) AS qty, SUM(l.total - l.vat) AS v FROM sale_line l JOIN sale s ON s.id = l.sale_id
        WHERE s.day >= ?1 AND s.day <= ?2 GROUP BY l.product_id),
      back AS (
        SELECT l.product_id, SUM(rl.qty * l.pack_size) AS qty, SUM(rl.amount - rl.vat) AS v FROM return_line rl
        JOIN sale_return r ON r.id = rl.return_id JOIN sale_line l ON l.id = rl.sale_line_id
        WHERE r.day >= ?1 AND r.day <= ?2 GROUP BY l.product_id),
      cost AS (
        SELECT COALESCE(l.product_id, m.product_id) AS product_id, SUM(-m.qty * b.cost) AS v
        FROM stock_movement m JOIN batch b ON b.id = m.batch_id LEFT JOIN sale_line l ON l.id = m.line_id
        WHERE m.kind IN ('sale', 'sale_return') AND m.day >= ?1 AND m.day <= ?2 GROUP BY 1),
      ids AS (SELECT product_id FROM sold UNION SELECT product_id FROM back)
      SELECT p.id, p.name, p.unit, COALESCE(sold.qty, 0) - COALESCE(back.qty, 0) AS qty,
        COALESCE(sold.v, 0) - COALESCE(back.v, 0) AS net, COALESCE(cost.v, 0) AS cost
      FROM ids JOIN product p ON p.id = ids.product_id LEFT JOIN sold ON sold.product_id = p.id
      LEFT JOIN back ON back.product_id = p.id LEFT JOIN cost ON cost.product_id = p.id
      ORDER BY net DESC, p.name LIMIT ?3''', [from, to, limit]);
    final here = [
      for (final r in rows)
        ItemLine(r['id']! as String, r['name']! as String, r['unit']! as String, r['qty']! as int, r['net']! as int, r['cost']! as int),
    ];
    final others = otherSales(from: from, to: to);
    if (others.isEmpty) return here;
    final by = {for (final i in here) i.productId: i};
    final known = <String, (String, String)>{};
    for (final o in others) {
      // Each line's share of the sale's value before VAT, after the sale's discount, so the lines add up to the sale.
      final gross = o.lines.fold(0, (a, l) => a + l.qty * l.price);
      for (final l in o.lines) {
        final key = l.productId.isEmpty ? 'name:${l.name}' : l.productId;
        final (name, unit) = known[key] ??= _nameAndUnit(l.productId, l.name);
        final net = gross == 0 ? 0 : (o.net * (l.qty * l.price) / gross).round();
        final had = by[key];
        by[key] = ItemLine(key, had?.name ?? name, had?.unit ?? unit, (had?.qty ?? 0) + l.qty, (had?.net ?? 0) + net,
            (had?.cost ?? 0) + l.qty * l.cost);
      }
    }
    final out = by.values.toList()..sort((a, b) => b.net != a.net ? b.net.compareTo(a.net) : a.name.compareTo(b.name));
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  (String, String) _nameAndUnit(String productId, String name) {
    final p = productId.isEmpty ? null : db.select('SELECT name, unit FROM product WHERE id = ?', [productId]).firstOrNull;
    return p == null ? (name, '') : (p['name']! as String, p['unit']! as String);
  }

  List<PersonLine> byPerson({required String from, required String to}) {
    final here = [
      for (final r in db.select('''
          SELECT u.name, COUNT(*) AS n, SUM(s.total) AS v, SUM(s.discount - (SELECT COALESCE(SUM(w.amount), 0) FROM sale_reward w WHERE w.sale_id = s.id)) AS d FROM sale s JOIN app_user u ON u.id = s.user_id
          WHERE s.day >= ? AND s.day <= ? GROUP BY u.id ORDER BY v DESC''', [from, to]))
        PersonLine(r['name']! as String, r['n']! as int, r['v']! as int, r['d']! as int),
    ];
    final others = otherSales(from: from, to: to).where((o) => !o.isReturn).toList();
    if (others.isEmpty) return here;
    // The same person at another till is the same person: they are added up by name.
    final by = <String, PersonLine>{for (final p in here) p.name.toLowerCase(): p};
    for (final o in others) {
      final k = o.cashier.toLowerCase();
      final had = by[k];
      by[k] = PersonLine(had?.name ?? o.cashier, (had?.sales ?? 0) + 1, (had?.net ?? 0) + o.total, (had?.discounts ?? 0) + o.discount);
    }
    return by.values.toList()..sort((a, b) => b.net.compareTo(a.net));
  }

  /// Money taken by method, less money given back by the same method.
  /// With [named], money is kept under the pharmacy's name for each method ("MTN MoMo", "Airtel Money"); refunds,
  /// which are kept by type, come off the type's own row.
  Map<String, int> byMethod({required String from, required String to, bool named = false}) {
    final out = <String, int>{};
    final key = named ? "CASE WHEN p.label <> '' THEN p.label ELSE p.method END" : 'p.method';
    for (final r in db.select('SELECT $key AS method, SUM(p.amount) AS v FROM payment p JOIN sale s ON s.id = p.sale_id '
        'WHERE s.day >= ? AND s.day <= ? GROUP BY 1', [from, to])) {
      out[r['method']! as String] = r['v']! as int;
    }
    for (final r in db.select('SELECT p.method, SUM(p.amount) AS v FROM refund_payment p JOIN sale_return r ON r.id = p.return_id '
        'WHERE r.day >= ? AND r.day <= ? GROUP BY p.method', [from, to])) {
      var m = r['method']! as String;
      if (named) {
        // the type's one name in these days, when every payment of that type had the same one
        final names = db.select('SELECT DISTINCT p.label FROM payment p JOIN sale s ON s.id = p.sale_id '
            'WHERE s.day >= ? AND s.day <= ? AND p.method = ?', [from, to, m]);
        if (names.length == 1 && (names.first['label']! as String).isNotEmpty) m = names.first['label']! as String;
      }
      out[m] = (out[m] ?? 0) - (r['v']! as int);
    }
    // the insurers' part of sales, less what returns took off their bills
    final billed = (db.select('SELECT COALESCE(SUM(i.share), 0) AS v FROM sale_insurance i JOIN sale s ON s.id = i.sale_id '
            'WHERE s.day >= ? AND s.day <= ?', [from, to]).first['v']! as int) -
        (db.select('SELECT COALESCE(SUM(i.amount), 0) AS v FROM return_insurance i JOIN sale_return r ON r.id = i.return_id '
            'WHERE r.day >= ? AND r.day <= ?', [from, to]).first['v']! as int);
    if (billed != 0) out['insurance'] = billed;
    for (final o in otherSales(from: from, to: to)) {
      for (final e in o.payments.entries) {
        final m = otherMethod(e.key, named: named);
        out[m] = (out[m] ?? 0) + e.value;
      }
    }
    return out;
  }

  /// A payment name kept at another till ("Cash", "MTN MoMo", "Credit") as this till keys it: the plain types by type,
  /// the rest by name when [named], else by the type the name stands for.
  static String otherMethod(String name, {bool named = false}) {
    final n = name.trim().toLowerCase();
    if (n == 'cash') return 'cash';
    if (n == 'credit' || n == 'on credit') return 'credit';
    if (n == 'insurance') return 'insurance';
    if (named) return name.trim();
    if (n.contains('momo') || n.contains('mobile') || n.contains('airtel') || n.contains('mtn')) return 'mobile_money';
    if (n.contains('card') || n.contains('visa')) return 'card';
    if (n.contains('bank') || n.contains('cheque')) return 'bank';
    return name.trim();
  }

  /// Sales per hour of the day, for seeing the busy times.
  List<int> byHour({required String from, required String to}) {
    final out = List<int>.filled(24, 0);
    for (final r in db.select('SELECT at FROM sale WHERE day >= ? AND day <= ?', [from, to])) {
      out[DateTime.fromMillisecondsSinceEpoch(r['at']! as int).hour]++;
    }
    for (final o in otherSales(from: from, to: to)) {
      if (!o.isReturn) out[o.at.hour]++;
    }
    return out;
  }

  /// Every kind of stock movement between two days, in units and at cost.
  List<MovementLine> movements({required String from, required String to}) => [
        for (final r in db.select('''
          SELECT CASE WHEN m.doc_type = 'supplier_return' THEN 'supplier_return' ELSE m.kind END AS kind, SUM(m.qty) AS u,
            SUM(m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
          WHERE m.day >= ? AND m.day <= ? GROUP BY 1 ORDER BY 1''', [from, to]))
          MovementLine(r['kind']! as String, r['u']! as int, r['v']! as int),
      ];

  /// What the stock was worth at cost at the end of [day], worked back from the movements.
  int stockValueOn(String day) =>
      _one('SELECT COALESCE(SUM(m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id WHERE m.day <= ?', [day]);

  /// Stock value by category, at cost and at retail price, for what is on hand now.
  List<(String category, int cost, int retail, int lines)> stockByCategory() => [
        for (final r in db.select('''
          SELECT CASE WHEN p.category = '' THEN 'No category' ELSE p.category END AS c, SUM(b.qty * b.cost) AS cost,
            SUM(b.qty * p.retail_price) AS retail, COUNT(DISTINCT p.id) AS n
          FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 GROUP BY c ORDER BY cost DESC'''))
          (r['c']! as String, r['cost']! as int, r['retail']! as int, r['n']! as int),
      ];

  /// Stock by formulation (tablets, syrup ...), as RxPOS's Stock Valuation shows it.
  List<(String form, int cost, int retail, int lines)> stockByFormulation() => [
        for (final r in db.select('''
          SELECT CASE WHEN p.form = '' THEN 'No formulation' ELSE p.form END AS f, SUM(b.qty * b.cost) AS cost,
            SUM(b.qty * p.retail_price) AS retail, COUNT(DISTINCT p.id) AS n
          FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 GROUP BY f ORDER BY cost DESC'''))
          (r['f']! as String, r['cost']! as int, r['retail']! as int, r['n']! as int),
      ];

  /// Medicines with stock that have not sold in [days] days, most money tied up first.
  List<(String name, int qty, int value, String? lastSold)> slowMovers({required String today, int days = 90, int limit = 50}) {
    final since = DateTime.parse(today).subtract(Duration(days: days));
    final from = '${since.year.toString().padLeft(4, '0')}-${since.month.toString().padLeft(2, '0')}-${since.day.toString().padLeft(2, '0')}';
    return [
      for (final r in db.select('''
        SELECT p.name, SUM(b.qty) AS qty, SUM(b.qty * b.cost) AS v,
          (SELECT MAX(day) FROM stock_movement WHERE product_id = p.id AND kind = 'sale') AS last
        FROM product p JOIN batch b ON b.product_id = p.id WHERE b.qty > 0 GROUP BY p.id
        HAVING last IS NULL OR last < ? ORDER BY v DESC LIMIT ?''', [from, limit]))
        (r['name']! as String, r['qty']! as int, r['v']! as int, r['last'] as String?),
    ];
  }
}

/// Words for a movement kind, shared by the stock card and the reports.
String movementWords(String kind) => switch (kind) {
      'receive' => 'Received',
      'sale' => 'Sold',
      'sale_return' => 'Returned by customers',
      'void' => 'Sale voided',
      'adjust' => 'Adjusted by hand',
      'supplier_return' => 'Returned to suppliers',
      'expire' => 'Expired, taken off',
      'count' => 'Stock count',
      _ => kind,
    };


/// The income statement for a stretch of days: what was earned after the cost of what was sold, the running costs and
/// the stock lost. Sales are without VAT; the VAT collected is shown on its own, as it is owed to the tax office.
class IncomeStatement {
  const IncomeStatement({
    required this.sales,
    required this.costOfSales,
    required this.expenses,
    required this.expired,
    required this.otherLoss,
    required this.vat,
  });
  final int sales; // after returns, without VAT
  final int costOfSales;
  final List<(String category, int amount)> expenses;
  final int expired; // written off at cost
  final int otherLoss; // net of adjustments and counts, at cost; negative when more was found than lost
  final int vat; // collected, after returns
  int get gross => sales - costOfSales;
  int get totalExpenses => expenses.fold(0, (a, e) => a + e.$2);

  /// Expenses and stock written off or lost, as RxPOS's "Total operating expenses".
  int get operatingExpenses => totalExpenses + expired + otherLoss;
  int get net => gross - totalExpenses - expired - otherLoss;
}

/// Deliveries from one supplier in a stretch of days.
class PurchaseLine {
  const PurchaseLine(this.supplier, this.deliveries, this.total, this.paidOnDelivery);
  final String supplier;
  final int deliveries;
  final int total;
  final int paidOnDelivery;
  int get onCredit => total - paidOnDelivery;
}

/// One row of VAT by category: what was sold in it, before VAT (net), and the VAT in it. [category] null is sales from
/// before VAT categories, which RxPOS shows as "Not classified" too.
class VatRow {
  const VatRow(this.category, this.minBp, this.maxBp, this.net, this.tax);
  final TaxCategory? category;
  final int minBp, maxBp;
  final int net, tax;
  int get gross => net + tax;

  /// "VAT 18% (standard)", "Zero-rated", "Exempt", "Not classified (before VAT categories)", as RxPOS words them.
  String get label => switch (category) {
        TaxCategory.standard => minBp == maxBp ? 'VAT ${Vat.pct(maxBp)} (standard)' : 'VAT ${Vat.pct(minBp)} to ${Vat.pct(maxBp)} (standard)',
        TaxCategory.zero => 'Zero-rated',
        TaxCategory.exempt => 'Exempt',
        null => 'Not classified (before VAT categories)',
      };
  String get efris => category?.efris ?? '';
}

extension VatReport on Reports {
  /// Sales by VAT category for days [from] to [to], less what came back on credit notes, in RxPOS's order: standard,
  /// zero-rated, exempt, then sales from before categories. Prices here include VAT, so net is the price less its VAT.
  List<VatRow> vatByCategory({required String from, required String to}) {
    final rows = db.select('''
      WITH x AS (
        SELECT l.tax_category AS c, l.vat_rate_bp AS bp, l.total - l.vat AS net, l.vat AS tax
        FROM sale_line l JOIN sale s ON s.id = l.sale_id WHERE s.day >= ?1 AND s.day <= ?2
        UNION ALL
        SELECT l.tax_category, l.vat_rate_bp, -(rl.amount - rl.vat), -rl.vat
        FROM return_line rl JOIN sale_return r ON r.id = rl.return_id JOIN sale_line l ON l.id = rl.sale_line_id
        WHERE r.day >= ?1 AND r.day <= ?2)
      SELECT c, MIN(CASE WHEN bp > 0 THEN bp END) AS lo, MAX(bp) AS hi, SUM(net) AS net, SUM(tax) AS tax FROM x GROUP BY c''', [from, to]);
    final by = {
      for (final r in rows) r['c'] as String?: ((r['lo'] as int?) ?? 0, (r['hi'] as int?) ?? 0, r['net']! as int, r['tax']! as int),
    };
    for (final o in otherSales(from: from, to: to)) {
      for (final (c, bp, net, tax) in o.vat) {
        final key = TaxCategory.of(c)?.code;
        final (lo, hi, n, t) = by[key] ?? (0, 0, 0, 0);
        by[key] = (bp > 0 && (lo == 0 || bp < lo) ? bp : lo, bp > hi ? bp : hi, n + net, t + tax);
      }
    }
    return [
      for (final c in [...TaxCategory.values.map((c) => c.code), null])
        if (by[c] case final r?) VatRow(TaxCategory.of(c), r.$1, r.$2, r.$3, r.$4),
    ];
  }
}

extension Statements on Reports {
  IncomeStatement incomeStatement({required String from, required String to}) {
    final t = totals(from: from, to: to);
    int one(String sql) => (db.select(sql, [from, to]).first.values.first as int?) ?? 0;
    final expired = one('''SELECT COALESCE(SUM(-m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.kind = 'expire' AND m.day >= ? AND m.day <= ?''');
    final other = one('''SELECT COALESCE(SUM(-m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.kind IN ('adjust', 'count') AND m.doc_type NOT IN ('supplier_return', 'unit_change', 'opening_stock')
          AND m.note NOT LIKE 'Opening stock%' AND m.day >= ? AND m.day <= ?''');
    return IncomeStatement(
      sales: t.netWithoutVat,
      costOfSales: t.cost,
      expenses: [
        for (final r in db.select('SELECT category, SUM(amount) AS a FROM expense WHERE day >= ? AND day <= ? GROUP BY category ORDER BY a DESC',
            [from, to]))
          (r['category']! as String, r['a']! as int),
      ],
      expired: expired,
      otherLoss: other,
      vat: t.salesVat - t.returnsVat,
    );
  }

  /// Deliveries by supplier, the biggest first: what was bought, paid on delivery and left on credit.
  List<PurchaseLine> purchasesBySupplier({required String from, required String to}) => [
        for (final r in db.select('''
          SELECT s.name, COUNT(*) AS n, SUM(pu.total) AS total, SUM(pu.paid) AS paid
          FROM purchase pu JOIN supplier s ON s.id = pu.supplier_id WHERE pu.day >= ? AND pu.day <= ?
          GROUP BY s.id ORDER BY total DESC''', [from, to]))
          PurchaseLine(r['name']! as String, r['n']! as int, r['total']! as int, r['paid']! as int),
      ];
}
