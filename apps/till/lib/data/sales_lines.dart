import 'database.dart';
import 'money.dart' show csvCell;
import 'stock.dart' show methodWords;

/// One medicine on one receipt, after its share of the receipt's discount. Returns show as lines of their own, below zero.
class SaleLineRow {
  const SaleLineRow({
    required this.at,
    required this.receipt,
    required this.saleId,
    required this.customer,
    required this.cashier,
    required this.productId,
    required this.name,
    required this.generic,
    required this.qty,
    required this.unit,
    required this.payment,
    required this.priceList,
    required this.amount,
    required this.cost,
    required this.isReturn,
  });
  final DateTime at;
  final String receipt;
  final String saleId;
  final String customer; // '' for a walk-in
  final String cashier;
  final String productId;
  final String name;
  final String generic;
  final int qty; // in units sold, below zero for a return
  final String unit;
  final String payment;
  final String priceList;
  final int amount;
  final int cost; // what the batches it came from cost
  final bool isReturn;
  int get profit => amount - cost;

  /// Profit as a share of the amount, in hundredths of a percent; null when nothing was charged.
  int? get marginBp => amount == 0 ? null : (profit * 10000 / amount).round();
  bool get belowCost => cost > 0 && profit < 0 && !isReturn;
}

class SalesLinesFilter {
  const SalesLinesFilter({this.cashierId, this.priceList, this.method, this.customerId, this.medicine = ''});
  final String? cashierId;
  final String? priceList; // retail or wholesale
  final String? method; // a payment method the receipt used
  final String? customerId;
  final String medicine; // part of the trade or generic name
  bool get any => cashierId != null || priceList != null || method != null || customerId != null || medicine.trim().isNotEmpty;
}

class SalesLines {
  SalesLines(this.db);
  final AppDatabase db;

  static const _methods = "(SELECT group_concat(method, ',') FROM (SELECT DISTINCT method FROM payment WHERE sale_id = s.id ORDER BY method))";

  /// Every line sold and returned between two days (inclusive), newest first.
  List<SaleLineRow> lines({required String from, required String to, SalesLinesFilter filter = const SalesLinesFilter()}) {
    final where = <String>[];
    final args = <Object?>[from, to];
    if (filter.cashierId != null) {
      where.add('who.id = ?');
      args.add(filter.cashierId);
    }
    if (filter.priceList != null) {
      where.add('s.price_list = ?');
      args.add(filter.priceList);
    }
    if (filter.method != null) {
      where.add('EXISTS (SELECT 1 FROM payment pm WHERE pm.sale_id = s.id AND pm.method = ?)');
      args.add(filter.method);
    }
    if (filter.customerId != null) {
      where.add('s.customer_id = ?');
      args.add(filter.customerId);
    }
    final med = filter.medicine.trim().toLowerCase();
    if (med.isNotEmpty) {
      where.add("(lower(l.name) LIKE ? ESCAPE '\\' OR lower(p.generic) LIKE ? ESCAPE '\\')");
      final like = '%${med.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
      args
        ..add(like)
        ..add(like);
    }
    final extra = where.isEmpty ? '' : 'AND ${where.join(' AND ')}';
    final rows = db.select('''
      SELECT * FROM (
        SELECT s.at, s.number AS receipt, s.id AS sale_id, COALESCE(c.name, '') AS customer, who.name AS cashier, l.product_id,
          l.name, p.generic, l.qty * l.pack_size AS qty, l.unit, $_methods AS methods, (SELECT i.insurer_name FROM sale_insurance i WHERE i.sale_id = s.id) AS insurer, s.price_list,
          l.total AS amount, -- each line already carries its share of the receipt discount
          (SELECT COALESCE(SUM(-m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
             WHERE m.kind = 'sale' AND m.line_id = l.id) AS cost,
          0 AS is_return
        FROM sale s JOIN sale_line l ON l.sale_id = s.id JOIN product p ON p.id = l.product_id JOIN app_user who ON who.id = s.user_id
        LEFT JOIN customer c ON c.id = s.customer_id
        WHERE s.day BETWEEN ?1 AND ?2 $extra
        UNION ALL
        SELECT r.at, r.number, s.id, COALESCE(c.name, ''), who.name, l.product_id, l.name, p.generic, -(rl.qty * l.pack_size), l.unit,
          $_methods, (SELECT i.insurer_name FROM sale_insurance i WHERE i.sale_id = s.id), s.price_list, -rl.amount,
          -(SELECT COALESCE(SUM(m.qty * b.cost), 0) FROM stock_movement m JOIN batch b ON b.id = m.batch_id
             WHERE m.kind = 'sale_return' AND m.doc_id = r.id AND m.line_id = l.id),
          1
        FROM sale_return r JOIN return_line rl ON rl.return_id = r.id JOIN sale_line l ON l.id = rl.sale_line_id JOIN sale s ON s.id = r.sale_id
        JOIN product p ON p.id = l.product_id JOIN app_user who ON who.id = r.user_id LEFT JOIN customer c ON c.id = s.customer_id
        WHERE r.day BETWEEN ?1 AND ?2 $extra
      ) ORDER BY at DESC, receipt, name''', [...args, ...args.skip(2)]);
    return [
      for (final r in rows)
        SaleLineRow(
          at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
          receipt: r['receipt']! as String,
          saleId: r['sale_id']! as String,
          customer: r['customer']! as String,
          cashier: r['cashier']! as String,
          productId: r['product_id']! as String,
          name: r['name']! as String,
          generic: r['generic']! as String,
          qty: r['qty']! as int,
          unit: r['unit']! as String,
          payment: [
            if (r['insurer'] != null) r['insurer']! as String,
            for (final m in ((r['methods'] as String?) ?? '').split(',')) if (m.isNotEmpty) methodWords(m),
          ].join(' + '),
          priceList: r['price_list']! as String,
          amount: r['amount']! as int,
          cost: r['cost']! as int,
          isReturn: r['is_return'] == 1,
        ),
    ];
  }

  String csv(List<SaleLineRow> rows, {bool withProfit = true}) {
    final out = StringBuffer([
      'Date', 'Customer', 'Dispenser', 'Receipt', 'Trade name', 'Generic name', 'Qty', 'Payment', 'Amount',
      if (withProfit) ...['Profit', 'Margin %'],
    ].join(','));
    out.writeln();
    for (final r in rows) {
      final d = r.at;
      final stamp = '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
      out.writeln([
        stamp, r.customer, r.cashier, r.receipt, r.name, r.generic, r.qty, r.payment, r.amount,
        if (withProfit) ...[r.profit, r.marginBp == null ? '' : (r.marginBp! / 100).toStringAsFixed(1)],
      ].map(csvCell).join(','));
    }
    return out.toString();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
