import '../core/clock.dart';
import 'database.dart';

/// One day of the daily stock sheet.
class SheetDay {
  const SheetDay({
    required this.day,
    required this.sales,
    required this.opening,
    required this.purchases,
    required this.closing,
    required this.soldCost,
    required this.vat,
    required this.expenses,
    required this.count,
    required this.cash,
    required this.mobileMoney,
    required this.cardBank,
    required this.insurance,
    required this.credit,
  });
  final String day; // YYYY-MM-DD
  final int sales; // money from sales less returns, that day
  final int opening; // stock at cost at the start of the day (the day before's closing)
  final int purchases; // stock added at cost: deliveries and their corrections, less returns to suppliers
  final int closing; // stock at cost at the end of the day, expired batches left out
  final int soldCost; // cost of what was sold, less what came back
  final int vat;
  final int expenses;
  final int count; // sales that day (returns not counted)
  final int cash;
  final int mobileMoney;
  final int cardBank;
  final int insurance;
  final int credit;

  /// Profit on the day's sales: sales less VAT less their cost.
  int get profit => sales - vat - soldCost;

  /// The balancing figure: write-offs, counts, adjustments, transfers, merges and batches that expired that day.
  int get other => closing - opening - purchases + soldCost;
}

const sheetHeadings = [
  'Date', 'Day', 'Sales', 'Opening stock value', 'Purchases (stock added at cost)', 'Closing stock value', 'Cost of stock sold',
  'Profit', 'Expenses', 'Other stock changes', 'Number of sales', 'Cash', 'Mobile Money', 'Card & bank', 'Insurance', 'On credit',
];

/// "Thur 22nd Oct", the way the sheet names a day.
String sheetDayName(String day) {
  final d = DateTime.parse(day);
  const names = ['Mon', 'Tue', 'Wed', 'Thur', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final n = d.day;
  final suffix = (n >= 11 && n <= 13) ? 'th' : switch (n % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return '${names[d.weekday - 1]} $n$suffix ${months[d.month - 1]}';
}

/// The daily stock sheet: per day, sales, stock at the start and end, what was added, what was sold at cost, profit,
/// expenses and how the money came in. Every figure comes from the ledger, so it agrees with the other reports.
class StockSheet {
  StockSheet(this.db);
  final AppDatabase db;

  int _one(String sql, List<Object?> args) => (db.select(sql, args).first.values.first as int?) ?? 0;

  /// Stock at cost at the end of [day]: each batch's movements up to that day at its cost, batches that had expired
  /// by that day and batches at or below nothing left out.
  int closingOn(String day) => _one('''
      SELECT COALESCE(SUM(v), 0) FROM (
        SELECT SUM(m.qty) * b.cost AS v, SUM(m.qty) AS q FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.day <= ?1 AND (b.expiry IS NULL OR b.expiry >= ?1) GROUP BY b.id) WHERE q > 0''', [day]);

  Map<String, int> _byDay(String sql, String from, String to) =>
      {for (final r in db.select(sql, [from, to])) r['day']! as String: (r['v'] as int?) ?? 0};

  /// One row per day from [from] to [to], oldest first.
  List<SheetDay> days({required String from, required String to}) {
    final sold = _byDay('SELECT day, SUM(total) AS v FROM sale WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final back = _byDay('SELECT day, SUM(amount) AS v FROM sale_return WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final vat = _byDay('SELECT day, SUM(vat) AS v FROM sale WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final vatBack = _byDay('SELECT day, SUM(vat) AS v FROM sale_return WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final count = _byDay('SELECT day, COUNT(*) AS v FROM sale WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final cost = _byDay('''
        SELECT m.day, SUM(-m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.kind IN ('sale', 'sale_return') AND m.day BETWEEN ?1 AND ?2 GROUP BY m.day''', from, to);
    final added = _byDay('''
        SELECT m.day, SUM(m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE (m.kind = 'receive' OR m.doc_type = 'supplier_return') AND m.day BETWEEN ?1 AND ?2 GROUP BY m.day''', from, to);
    final spent = _byDay('SELECT day, SUM(amount) AS v FROM expense WHERE day BETWEEN ?1 AND ?2 GROUP BY day', from, to);
    final paid = <String, Map<String, int>>{};
    for (final r in db.select('''
        SELECT s.day, p.method, SUM(p.amount) AS v FROM payment p JOIN sale s ON s.id = p.sale_id
        WHERE s.day BETWEEN ?1 AND ?2 GROUP BY s.day, p.method''', [from, to])) {
      (paid[r['day']! as String] ??= {})[r['method']! as String] = r['v']! as int;
    }
    for (final r in db.select('''
        SELECT x.day, p.method, SUM(p.amount) AS v FROM refund_payment p JOIN sale_return x ON x.id = p.return_id
        WHERE x.day BETWEEN ?1 AND ?2 GROUP BY x.day, p.method''', [from, to])) {
      final m = paid[r['day']! as String] ??= {};
      m[r['method']! as String] = (m[r['method']! as String] ?? 0) - (r['v']! as int);
    }
    final billed = _byDay('SELECT s.day, SUM(i.share) AS v FROM sale_insurance i JOIN sale s ON s.id = i.sale_id '
        'WHERE s.day BETWEEN ?1 AND ?2 GROUP BY s.day', from, to);
    final unbilled = _byDay('SELECT x.day, SUM(i.amount) AS v FROM return_insurance i JOIN sale_return x ON x.id = i.return_id '
        'WHERE x.day BETWEEN ?1 AND ?2 GROUP BY x.day', from, to);

    final out = <SheetDay>[];
    var day = DateTime.parse(from);
    final end = DateTime.parse(to);
    final stock = _StockRoll(db, from, to);
    var opening = stock.valueOn(dayOf(day.subtract(const Duration(days: 1))));
    while (!day.isAfter(end)) {
      final d = dayOf(day);
      stock.apply(d);
      final closing = stock.valueOn(d);
      final m = paid[d] ?? const {};
      out.add(SheetDay(
        day: d,
        sales: (sold[d] ?? 0) - (back[d] ?? 0),
        opening: opening,
        purchases: added[d] ?? 0,
        closing: closing,
        soldCost: cost[d] ?? 0,
        vat: (vat[d] ?? 0) - (vatBack[d] ?? 0),
        expenses: spent[d] ?? 0,
        count: count[d] ?? 0,
        cash: m['cash'] ?? 0,
        mobileMoney: m['mobile_money'] ?? 0,
        cardBank: m['card'] ?? 0,
        insurance: (billed[d] ?? 0) - (unbilled[d] ?? 0),
        credit: m['credit'] ?? 0,
      ));
      opening = closing;
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return out;
  }

  /// The sheet as CSV, headings first and the payment columns last, so a spreadsheet that reads by position keeps working.
  String csv({required String from, required String to}) {
    final lines = [sheetHeadings.join(',')];
    for (final d in days(from: from, to: to)) {
      lines.add([
        d.day, sheetDayName(d.day), d.sales, d.opening, d.purchases, d.closing, d.soldCost, d.profit, d.expenses, d.other, d.count,
        d.cash, d.mobileMoney, d.cardBank, d.insurance, d.credit,
      ].join(','));
    }
    return '${lines.join('\r\n')}\r\n';
  }
}

/// Stock at cost day by day, the same figure as [StockSheet.closingOn] gives, without reading every movement again for
/// each day: the quantity of each batch before the first day is read once, then each day's movements are added on.
class _StockRoll {
  _StockRoll(AppDatabase db, String from, String to) {
    for (final r in db.select('SELECT id, cost, expiry FROM batch')) {
      _cost[r['id']! as String] = r['cost']! as int;
      _expiry[r['id']! as String] = r['expiry'] as String?;
    }
    for (final r in db.select('SELECT batch_id, SUM(qty) AS q FROM stock_movement WHERE day < ? GROUP BY batch_id', [from])) {
      _qty[r['batch_id']! as String] = r['q']! as int;
    }
    for (final r in db.select(
        'SELECT day, batch_id, SUM(qty) AS q FROM stock_movement WHERE day BETWEEN ? AND ? GROUP BY day, batch_id', [from, to])) {
      (_moves[r['day']! as String] ??= {})[r['batch_id']! as String] = r['q']! as int;
    }
  }

  final _cost = <String, int>{};
  final _expiry = <String, String?>{};
  final _qty = <String, int>{};
  final _moves = <String, Map<String, int>>{};

  /// Adds the movements of [day].
  void apply(String day) {
    for (final e in (_moves[day] ?? const <String, int>{}).entries) {
      _qty[e.key] = (_qty[e.key] ?? 0) + e.value;
    }
  }

  /// What the stock held now is worth at cost, counting batches not yet expired on [day] that hold something.
  int valueOn(String day) {
    var v = 0;
    for (final e in _qty.entries) {
      if (e.value <= 0) continue;
      final x = _expiry[e.key];
      if (x != null && x.compareTo(day) < 0) continue;
      v += e.value * (_cost[e.key] ?? 0);
    }
    return v;
  }
}
