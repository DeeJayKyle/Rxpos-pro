import '../core/clock.dart';
import '../core/money.dart';
import 'database.dart';

/// Stock that left or came back other than by selling, buying, returns to suppliers and transfers: hand adjustments,
/// stock counts and expired stock written off. Values are at the cost of the batch.
class LossLine {
  const LossLine(this.day, this.name, this.reason, this.user, this.qty, this.value, this.document, {this.approvedBy = ''});
  final String day;
  final String name;
  final String reason;
  final String user;
  final int qty; // negative: taken off; positive: found
  final int value; // qty at batch cost, with the same sign
  final String document;

  /// Who approved it with their PIN when it was over the loss limit; empty when no approval was needed.
  final String approvedBy;
}

class LossReport {
  const LossReport({required this.lines, required this.costOfSales});
  final List<LossLine> lines;

  /// What the stock sold in the same days cost: the base the shrinkage is measured against.
  final int costOfSales;

  int get takenOff => lines.fold(0, (a, l) => a + (l.value < 0 ? -l.value : 0));
  int get found => lines.fold(0, (a, l) => a + (l.value > 0 ? l.value : 0));
  int get net => takenOff - found;

  /// Net loss as a percent of the cost of what was sold; null when nothing was sold.
  double? get shrinkagePct => costOfSales <= 0 ? null : net * 100 / costOfSales;

  /// The share most pharmacies stay under.
  static const benchmarkPct = 2.0;

  List<(String, int, int)> _by(String Function(LossLine) key) {
    final m = <String, (int, int)>{};
    for (final l in lines) {
      final (off, found) = m[key(l)] ?? (0, 0);
      m[key(l)] = l.value < 0 ? (off - l.value, found) : (off, found + l.value);
    }
    final out = [for (final e in m.entries) (e.key, e.value.$1, e.value.$2)];
    out.sort((a, b) => (b.$2 - b.$3).compareTo(a.$2 - a.$3));
    return out;
  }

  /// (reason, taken off, found), the biggest net loss first.
  List<(String, int, int)> get byReason => _by((l) => l.reason);

  /// (person, taken off, found), the biggest net loss first.
  List<(String, int, int)> get byPerson => _by((l) => l.user);

  String csv() {
    String q(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    final b = StringBuffer('Day,Medicine,Reason,By,Approved by,Quantity,Value at cost UGX,Document\n');
    for (final l in lines) {
      b.writeln([l.day, q(l.name), q(l.reason), q(l.user), q(l.approvedBy), l.qty, l.value, l.document].join(','));
    }
    return b.toString();
  }
}

/// Movements that count as stock lost or found.
const _lossWhere = '''
  m.kind IN ('adjust', 'count', 'expire')
  AND m.doc_type NOT IN ('supplier_return', 'unit_change', 'opening_stock')
  AND m.note NOT LIKE 'Opening stock%' ''';

LossReport stockLosses(AppDatabase db, {required String from, required String to}) {
  final rows = db.select('''
    SELECT m.day, p.name, m.qty, m.qty * b.cost AS value, m.kind, u.name AS user_name,
      COALESCE(a.reason, CASE m.kind WHEN 'count' THEN 'Stock count' WHEN 'expire' THEN 'Expired' ELSE 'Adjusted' END) AS reason,
      COALESCE(a.number, c.number, '') AS doc, COALESCE(ap.name, cp.name, '') AS approver
    FROM stock_movement m JOIN batch b ON b.id = m.batch_id JOIN product p ON p.id = m.product_id
    JOIN app_user u ON u.id = m.user_id
    LEFT JOIN stock_adjust a ON m.doc_type = 'adjust' AND a.id = m.doc_id
    LEFT JOIN stock_count c ON m.doc_type = 'count' AND c.id = m.doc_id
    LEFT JOIN app_user ap ON ap.id = a.approver_id LEFT JOIN app_user cp ON cp.id = c.approver_id
    WHERE $_lossWhere AND m.day >= ? AND m.day <= ?
    ORDER BY m.at DESC, m.rowid DESC''', [from, to]);
  final cost = db.select('''
    SELECT COALESCE(SUM(-m.qty * b.cost), 0) AS c FROM stock_movement m JOIN batch b ON b.id = m.batch_id
    WHERE m.kind IN ('sale', 'sale_return') AND m.day >= ? AND m.day <= ?''', [from, to]).first['c']! as int;
  return LossReport(
    costOfSales: cost,
    lines: [
      for (final r in rows)
        LossLine(r['day']! as String, r['name']! as String, r['reason']! as String, r['user_name']! as String, r['qty']! as int,
            r['value']! as int, r['doc']! as String, approvedBy: r['approver']! as String),
    ],
  );
}

/// What the loss watch saw today: a day's loss over the limit, or someone making many adjustments in one hour.
class LossWatch {
  const LossWatch({required this.lossToday, required this.dailyLimit, required this.busiest});
  final int lossToday; // net, at cost
  final int dailyLimit; // 0: off
  final (String user, int adjustments)? busiest; // most adjustments by one person within an hour, when 10 or more

  bool get overLimit => dailyLimit > 0 && lossToday > dailyLimit;
  bool get clear => !overLimit && busiest == null;

  String get words => [
        if (overLimit) 'UGX ${shillings(lossToday)} of stock lost today, over the UGX ${shillings(dailyLimit)} a day watched for',
        if (busiest case (final u, final n)?) '$u made $n stock adjustments within one hour',
      ].join('. ');
}

LossWatch lossWatch(AppDatabase db, {required DateTime now, required int dailyLimit}) {
  final today = dayOf(now);
  final report = stockLosses(db, from: today, to: today);
  // Adjustments are documents: one person's within any sixty minutes today.
  final docs = db.select('''
    SELECT a.at, u.name FROM stock_adjust a JOIN app_user u ON u.id = a.user_id WHERE a.day = ?
    UNION ALL
    SELECT MIN(m.at), u.name FROM stock_movement m JOIN app_user u ON u.id = m.user_id
      WHERE m.day = ? AND m.kind = 'count' GROUP BY m.doc_id, u.name
    ORDER BY 1''', [today, today]);
  final byUser = <String, List<int>>{};
  for (final d in docs) {
    (byUser[d['name']! as String] ??= []).add(d['at']! as int);
  }
  (String, int)? busiest;
  for (final e in byUser.entries) {
    final t = e.value..sort();
    var start = 0;
    for (var i = 0; i < t.length; i++) {
      while (t[i] - t[start] > const Duration(hours: 1).inMilliseconds) {
        start++;
      }
      final n = i - start + 1;
      if (n >= 10 && (busiest == null || n > busiest.$2)) busiest = (e.key, n);
    }
  }
  return LossWatch(lossToday: report.net, dailyLimit: dailyLimit, busiest: busiest);
}
