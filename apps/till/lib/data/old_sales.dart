import 'dart:convert';

import 'database.dart';

/// One line of a sale made in the old RxPOS.
class OldSaleLine {
  const OldSaleLine(this.name, this.qty, this.unit, this.price, this.total);
  final String name;
  final num qty;
  final String unit; // the pack it was sold by, or empty for single units
  final int price;
  final int total;
}

/// A sale made in the old RxPOS, kept to look up. It never changes stock or money in RxPos Pro.
class OldSale {
  const OldSale({
    required this.id,
    required this.number,
    required this.at,
    required this.customer,
    required this.cashier,
    required this.total,
    required this.paid,
    required this.methods,
    required this.status,
    required this.lines,
  });
  final String id;
  final String number;
  final DateTime at;
  final String customer;
  final String cashier;
  final int total;
  final int paid;
  final String methods;
  final String status;
  final List<OldSaleLine> lines;
  bool get refunded => status == 'refunded';
  bool get isReturn => status == 'return';
  int get owed => total - paid > 0 && !refunded && !isReturn ? total - paid : 0;
}

/// The sales brought over from RxPOS, newest first.
class OldSales {
  OldSales(this.db);
  final AppDatabase db;

  bool get any => db.select('SELECT 1 FROM old_sale LIMIT 1').isNotEmpty;

  /// Sales between [from] and [to] (days, inclusive) whose number, customer, cashier or medicine matches [query].
  List<OldSale> search({String query = '', String? from, String? to, int limit = 500}) {
    final where = <String>[];
    final args = <Object?>[];
    if (from != null) {
      where.add('day >= ?');
      args.add(from);
    }
    if (to != null) {
      where.add('day <= ?');
      args.add(to);
    }
    final q = query.trim().toLowerCase();
    if (q.isNotEmpty) {
      where.add('(lower(number) LIKE ? OR lower(customer) LIKE ? OR lower(cashier) LIKE ? OR lower(lines) LIKE ?)');
      args.addAll(List.filled(4, '%$q%'));
    }
    final rows = db.select(
        'SELECT * FROM old_sale ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY at DESC LIMIT $limit', args);
    return [for (final r in rows) _of(r)];
  }

  static OldSale _of(Map<String, Object?> r) {
    final lines = <OldSaleLine>[];
    try {
      for (final l in jsonDecode(r['lines'] as String? ?? '[]') as List<Object?>) {
        final m = l as Map<String, dynamic>;
        lines.add(OldSaleLine('${m['name'] ?? ''}', (m['qty'] as num?) ?? 0, '${m['unit'] ?? ''}', (m['price'] as num?)?.round() ?? 0,
            (m['total'] as num?)?.round() ?? 0));
      }
    } on FormatException {
      // A damaged line list shows the sale without its lines.
    }
    return OldSale(
      id: r['id']! as String,
      number: r['number'] as String? ?? '',
      at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
      customer: r['customer'] as String? ?? '',
      cashier: r['cashier'] as String? ?? '',
      total: r['total'] as int? ?? 0,
      paid: r['paid'] as int? ?? 0,
      methods: r['methods'] as String? ?? '',
      status: r['status'] as String? ?? '',
      lines: lines,
    );
  }
}
