import 'dart:convert';

import '../core/clock.dart' show dayOf;
import 'database.dart';

/// RxPOS's synced tables (RxPOS src/store.tsx TABLES), in plain words, in the order the page lists them.
const rxposKinds = <String, String>{
  'sales': 'Sales and credit notes',
  'products': 'Medicines',
  'batches': 'Batches',
  'movements': 'Stock movements',
  'purchases': 'Purchases (deliveries)',
  'supplierReturns': 'Returns to suppliers',
  'purchaseOrders': 'Purchase orders',
  'transfers': 'Stock transfers',
  'stockCounts': 'Stock counts',
  'countItems': 'Stock count lines',
  'missedSales': 'Customers turned away',
  'formulations': 'Formulations',
  'catalogHidden': 'Hidden catalogue medicines',
  'customers': 'Clients',
  'suppliers': 'Suppliers',
  'insurers': 'Insurers',
  'prescriptions': 'Prescriptions',
  'proformas': 'Proformas',
  'drafts': 'Held sales',
  'vouchers': 'Vouchers',
  'payments': 'Payments (clients and suppliers)',
  'expenses': 'Expenses',
  'expenseCategories': 'Expense categories',
  'banks': 'Banks and accounts',
  'bankTx': 'Bank entries',
  'loans': 'Loans',
  'cashMoves': 'Cash in and out of the till',
  'shifts': 'Shifts',
  'dayCloses': 'Closed days',
  'fiscal': 'EFRIS receipts',
  'anomalies': 'Sale checks',
  'employees': 'Employees',
  'attendance': 'Attendance',
  'salaryAdvances': 'Salary advances',
  'payrolls': 'Payroll runs',
  'users': 'Staff accounts',
  'roles': 'Roles',
  'branches': 'Branches',
  'audit': 'Audit log',
  'events': 'Calendar events',
  'tempLogs': 'Temperature log',
  'notes': 'Notes and SOPs',
  'messages': 'Chat messages',
  'chatPins': 'Pinned chat messages',
  'chatMarks': 'Chat marks',
  'chatReads': 'Chat read marks',
  'reportSchedules': 'Report emails',
  'quizResults': 'Drug quiz results',
  'counters': 'Document numbers',
  'prefs': 'Layout preferences',
  'license': 'Licence',
  'settings': 'Settings',
};

/// The kinds RxPos Pro also puts into its own pages as they come (the rest are kept and shown here).
const rxposKindsUsed = {
  'products', 'batches', 'movements', 'customers', 'suppliers', 'users', 'vouchers', 'drafts', 'payments', 'expenses',
  'messages', 'settings',
  // team chat (claude/rxpos-parity-b) and the rest of the other tills' records (lib/sync/rxpos_more.dart)
  'chatMarks', 'chatPins', 'chatReads', 'tempLogs', 'events', 'missedSales', 'notes', 'audit', 'insurers', 'formulations', 'branches',
  'purchaseOrders', 'employees', 'attendance', 'banks', 'bankTx', 'loans', 'purchases', 'supplierReturns',
};

/// One kind of record from RxPOS: how many are kept, how many were deleted there, and the newest.
class RxposKind {
  const RxposKind(this.t, this.label, this.count, this.deleted, this.newest);
  final String t;
  final String label;
  final int count;
  final int deleted;
  final DateTime? newest;
  bool get usedHere => rxposKindsUsed.contains(t);
}

/// One kept record, with what the list shows of it.
class RxposItem {
  RxposItem(this.t, this.id, this.rec, this.at, this.deleted);
  final String t;
  final String id;
  final Map<String, Object?> rec;
  final DateTime at;
  final bool deleted;

  /// Its name, number or text, whichever it has.
  String get title {
    for (final k in const ['name', 'number', 'title', 'productName', 'description', 'text', 'label', 'reason', 'action', 'summary', 'user', 'cashier', 'productId']) {
      final v = rec[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      if (v is num) return '$v';
    }
    return id;
  }

  /// When it happened (its date), or when it last changed.
  DateTime get when {
    for (final k in const ['date', 'at', 'openedAt', 'createdAt', 'start', 'day']) {
      if (DateTime.tryParse('${rec[k] ?? ''}') case final d?) return d.toLocal();
    }
    return at;
  }

  /// Its amount, when it has one.
  int? get amount {
    for (final k in const ['total', 'amount', 'net', 'value', 'balance']) {
      if (rec[k] case final num n) return n.round();
    }
    return null;
  }

  /// A few more of its fields, for the list.
  String get detail {
    final out = <String>[];
    for (final k in const ['customerName', 'supplierName', 'cashier', 'user', 'by', 'payment', 'status', 'type', 'kind', 'branchId', 'category']) {
      final v = rec[k];
      if (v is String && v.isNotEmpty && v != title) out.add(v);
      if (out.length == 3) break;
    }
    return out.join(' · ');
  }
}

/// Everything kept from the RxPOS cloud (table rxpos_record), and RxPOS app sales analysed.
class RxposRecords {
  RxposRecords(this.db);
  final AppDatabase db;

  int get total => db.select('SELECT COUNT(*) AS n FROM rxpos_record WHERE deleted = 0').first['n']! as int;

  /// Each kind kept, RxPOS's in its order, then any kind RxPOS adds later.
  List<RxposKind> kinds() {
    final rows = db.select('SELECT t, SUM(deleted = 0) AS n, SUM(deleted) AS d, MAX(at) AS at FROM rxpos_record GROUP BY t');
    final byT = {for (final r in rows) r['t']! as String: r};
    final order = [...rxposKinds.keys.where(byT.containsKey), ...byT.keys.where((t) => !rxposKinds.containsKey(t)).toList()..sort()];
    return [
      for (final t in order)
        RxposKind(t, rxposKinds[t] ?? t, byT[t]!['n'] as int? ?? 0, byT[t]!['d'] as int? ?? 0,
            byT[t]!['at'] is int ? DateTime.fromMillisecondsSinceEpoch(byT[t]!['at']! as int) : null),
    ];
  }

  /// The records of one kind, newest first; [query] matches any of their text.
  List<RxposItem> items(String t, {String query = '', bool withDeleted = false, int limit = 500}) {
    final q = query.trim().toLowerCase();
    final rows = db.select(
        'SELECT * FROM rxpos_record WHERE t = ?${withDeleted ? '' : ' AND deleted = 0'}${q.isEmpty ? '' : ' AND (lower(rec) LIKE ? OR lower(id) LIKE ?)'} '
        'ORDER BY at DESC LIMIT ?',
        [t, if (q.isNotEmpty) ...['%$q%', '%$q%'], limit]);
    return [for (final r in rows) _item(r)];
  }

  RxposItem? item(String t, String id) {
    final r = db.select('SELECT * FROM rxpos_record WHERE t = ? AND id = ?', [t, id]).firstOrNull;
    return r == null ? null : _item(r);
  }

  RxposItem _item(Map<String, Object?> r) {
    Map<String, Object?> rec;
    try {
      rec = (jsonDecode(r['rec']! as String) as Map).cast<String, Object?>();
    } on FormatException {
      rec = const {};
    }
    return RxposItem(r['t']! as String, r['id']! as String, rec, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['deleted'] == 1);
  }

  /// Whether any sale of the pharmacy's other tills is kept here (one not made at this till).
  bool get hasOtherSales => db.select(
          "SELECT 1 FROM rxpos_record WHERE t = 'sales' AND deleted = 0 AND id NOT IN (SELECT id FROM sale UNION ALL SELECT id FROM sale_return) LIMIT 1")
      .isNotEmpty;

  /// RxPOS's branch names by id (its own "main" is the main branch).
  Map<String, String> branchNames() => {
        'main': 'Main branch',
        for (final b in items('branches')) b.id: b.title,
      };

  /// Sales made in the RxPOS apps (and at other RxPos Pro tills linked to the pharmacy) that are not in this till's own
  /// records, from [from] to [to] (days, inclusive). Credit notes (returns) are included, with negative amounts.
  List<RxposSale> sales({required String from, required String to}) {
    final own = {
      for (final r in db.select('SELECT id FROM sale UNION ALL SELECT id FROM sale_return')) r['id']! as String,
    };
    final out = <RxposSale>[];
    for (final r in db.select("SELECT * FROM rxpos_record WHERE t = 'sales' AND deleted = 0")) {
      if (own.contains(r['id'])) continue;
      final s = RxposSale.of(_item(r));
      if (s == null || s.day.compareTo(from) < 0 || s.day.compareTo(to) > 0) continue;
      out.add(s);
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  /// The RxPOS app sales of the days, analysed: takings, profit and the breakdowns.
  RxposSalesSummary summary({required String from, required String to}) => RxposSalesSummary(sales(from: from, to: to), branchNames());
}

/// A line of an RxPOS sale.
class RxposSaleLine {
  const RxposSaleLine(this.productId, this.name, this.qty, this.price, this.cost);
  final String productId;
  final String name;
  final int qty;
  final int price;
  /// The unit cost RxPOS kept (0 when it has none).
  final int cost;
}

/// A sale (or credit note) made in the RxPOS apps, as RxPOS keeps it.
class RxposSale {
  const RxposSale({
    required this.id,
    required this.number,
    required this.at,
    required this.branch,
    required this.cashier,
    required this.client,
    required this.total,
    required this.tax,
    required this.discount,
    required this.paid,
    required this.payments,
    required this.lines,
    required this.refunded,
    required this.returnOf,
    required this.source,
    required this.wholesale,
    this.vat = const [],
    this.customerId = '',
  });

  final String id;
  final String number;
  final DateTime at;
  final String branch;
  final String cashier;
  final String client;
  final int total;
  final int tax;
  final int discount;
  final int paid;
  /// How it was paid, by name (Cash, MTN MoMo, Credit…), adding up to the total.
  final Map<String, int> payments;
  final List<RxposSaleLine> lines;
  /// Refunded whole at an RxPOS till (it counts for nothing).
  final bool refunded;
  /// For a credit note: the sale it returns part of.
  final String? returnOf;
  /// "RxPOS" or "RxPos Pro" (another RxPos Pro till of the pharmacy).
  final String source;
  final bool wholesale;
  /// VAT by category as the till kept it (category code or null when it has none, the rate in basis points, the value
  /// before VAT, the VAT). A sale without a breakdown has one row with no category.
  final List<(String?, int, int, int)> vat;
  /// The client's id ('' for a walk-in).
  final String customerId;

  String get day => dayOf(at);
  bool get isReturn => returnOf != null;
  /// What it brought in before VAT (0 when refunded).
  int get net => refunded ? 0 : total - tax;
  int get cost => refunded ? 0 : lines.fold(0, (a, l) => a + l.qty * l.cost);
  int get profit => net - cost;

  static RxposSale? of(RxposItem item) {
    final r = item.rec;
    final at = DateTime.tryParse('${r['date'] ?? ''}')?.toLocal();
    if (at == null) return null;
    int n(Object? v) => v is num ? v.round() : (int.tryParse('${v ?? ''}') ?? 0);
    String s(Object? v) => v == null ? '' : '$v';
    final total = n(r['total']);
    final lines = [
      for (final l in (r['items'] is List ? r['items']! as List : const []).whereType<Map<Object?, Object?>>())
        RxposSaleLine(s(l['id']), s(l['name']).isEmpty ? 'Medicine' : s(l['name']), n(l['qty']), n(l['price']), n(l['cost'])),
    ];
    // How it was paid: the split, or one method; what is left unpaid of a sale is on credit.
    final pays = <String, int>{};
    if (r['payments'] is List) {
      for (final p in (r['payments']! as List).whereType<Map<Object?, Object?>>()) {
        final name = s(p['method']).isEmpty ? 'Other' : s(p['method']);
        pays[name] = (pays[name] ?? 0) + n(p['amount']);
      }
    } else {
      final name = s(r['payment']).isEmpty ? 'Cash' : s(r['payment']);
      if (name.toLowerCase() == 'credit') {
        pays['Credit'] = total;
      } else {
        final paid = total < 0 ? total : n(r['paid']).clamp(0, total);
        pays[name] = paid;
        // An insurer's share is billed to it, not owed by the client (src/insurance.ts insurerShare).
        final ins = r['insurance'] is Map ? r['insurance']! as Map : null;
        final share = ins == null || r['status'] == 'refunded' ? 0 : n(ins['share']);
        if (share != 0) pays[s(ins!['insurer']).isEmpty ? 'Insurance' : s(ins['insurer'])] = share;
        if (total - paid - share != 0) pays['Credit'] = total - paid - share;
      }
    }
    pays.removeWhere((_, v) => v == 0);
    final vat = <(String?, int, int, int)>[
      for (final b in (r['taxBreakdown'] is List ? r['taxBreakdown']! as List : const []).whereType<Map<Object?, Object?>>())
        (s(b['category']).isEmpty ? null : s(b['category']), b['rate'] is num ? ((b['rate']! as num) * 100).round() : 0, n(b['net']), n(b['tax'])),
    ];
    if (vat.isEmpty && total != 0) vat.add((null, 0, total - n(r['tax']), n(r['tax'])));
    final client = s(r['customerId']);
    return RxposSale(
      id: item.id,
      number: s(r['number']),
      at: at,
      branch: s(r['branchId']).isEmpty ? 'main' : s(r['branchId']),
      cashier: s(r['cashier']).isEmpty ? 'Unknown' : s(r['cashier']),
      client: s(r['customerName']).isEmpty ? 'Walk-in Customer' : s(r['customerName']),
      total: total,
      tax: n(r['tax']),
      discount: n(r['discount']),
      paid: n(r['paid']),
      payments: pays,
      lines: lines,
      refunded: r['status'] == 'refunded',
      returnOf: r['returnOf'] == null ? null : s(r['returnOf']),
      source: s(r['source']) == 'RxPos Pro' ? 'RxPos Pro' : 'cloud',
      wholesale: s(r['type']) == 'wholesale',
      vat: vat,
      customerId: client == 'walk-in' ? '' : client,
    );
  }
}

/// One row of a breakdown: its name, how many sales, takings (with VAT) and profit.
class RxposRow {
  RxposRow(this.name);
  final String name;
  int sales = 0;
  int qty = 0;
  int takings = 0;
  int profit = 0;
}

/// RxPOS app sales over some days, added up.
class RxposSalesSummary {
  RxposSalesSummary(this.all, this.branchNames) {
    for (final s in all) {
      if (s.refunded) {
        refunds++;
        refundedValue += s.total;
        continue;
      }
      final count = s.isReturn ? 0 : 1;
      if (s.isReturn) {
        returns++;
        returnedValue -= s.total;
      } else {
        sales++;
      }
      takings += s.total;
      vat += s.tax;
      discount += s.discount;
      cost += s.cost;
      profit += s.profit;
      void add(Map<String, RxposRow> to, String key, int takingsPart, int profitPart, {int qty = 0}) {
        final row = to[key] ??= RxposRow(key);
        row.sales += count;
        row.takings += takingsPart;
        row.profit += profitPart;
        row.qty += qty;
      }

      add(_days, s.day, s.total, s.profit);
      add(_cashiers, s.cashier, s.total, s.profit);
      add(_branches, branchNames[s.branch] ?? s.branch, s.total, s.profit);
      for (final e in s.payments.entries) {
        add(_payments, e.key, e.value, 0);
      }
      // Each line's share of the sale's VAT and discount, so the medicines add up to the takings.
      final gross = s.lines.fold(0, (a, l) => a + l.qty * l.price);
      for (final l in s.lines) {
        final share = gross == 0 ? 0 : (s.total * (l.qty * l.price) / gross).round();
        final shareNet = gross == 0 ? 0 : (s.net * (l.qty * l.price) / gross).round();
        add(_medicines, l.name, share, shareNet - l.qty * l.cost, qty: l.qty);
      }
    }
  }

  final List<RxposSale> all;
  final Map<String, String> branchNames;
  int sales = 0, returns = 0, refunds = 0;
  int takings = 0, vat = 0, discount = 0, cost = 0, profit = 0;
  int returnedValue = 0, refundedValue = 0;
  final _days = <String, RxposRow>{};
  final _cashiers = <String, RxposRow>{};
  final _branches = <String, RxposRow>{};
  final _payments = <String, RxposRow>{};
  final _medicines = <String, RxposRow>{};

  int get average => sales == 0 ? 0 : ((takings + returnedValue) / sales).round();
  /// Profit as a share of takings before VAT, in percent.
  double get margin => takings - vat == 0 ? 0 : profit * 100 / (takings - vat);

  List<RxposRow> _byTakings(Map<String, RxposRow> m) => m.values.toList()..sort((a, b) => b.takings.compareTo(a.takings));
  List<RxposRow> get days => _days.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  List<RxposRow> get cashiers => _byTakings(_cashiers);
  List<RxposRow> get branches => _byTakings(_branches);
  List<RxposRow> get payments => _byTakings(_payments);
  List<RxposRow> get medicines => _byTakings(_medicines);
}
