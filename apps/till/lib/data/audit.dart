import 'dart:convert';

import '../core/clock.dart';
import 'database.dart';
import 'sales.dart' show newId;

/// Writes one line to the audit log. Call it inside the same transaction as the change it describes.
void audit(
  AppDatabase db, {
  required String? userId,
  required String action,
  required String summary,
  String entity = '',
  String entityId = '',
  Map<String, Object?> detail = const {},
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  db.execute(
    'INSERT INTO audit_log (id, at, day, user_id, action, entity, entity_id, summary, detail) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [newId(), t.millisecondsSinceEpoch, dayOf(t), userId, action, entity, entityId, summary, jsonEncode(detail)],
  );
}

/// What an audit line is about, to filter the log by.
enum AuditKind {
  sales('Sales, refunds and voids'),
  money('Money and shifts'),
  stock('Stock and medicines'),
  orders('Orders and suppliers'),
  people('People and signing in'),
  settings('Settings and setup'),
  other('Everything else');

  const AuditKind(this.label);
  final String label;

  static AuditKind of(String action) {
    for (final k in AuditKind.values) {
      if (k.actions.contains(action)) return k;
    }
    return AuditKind.other;
  }

  /// The actions of this kind, for a query. Empty for [other], which is every action not in a kind.
  Set<String> get actions => _kinds[this] ?? const {};
}

const _kinds = <AuditKind, Set<String>>{
  AuditKind.sales: {'void', 'return', 'sale_edit', 'rx_pending', 'rx_cancelled', 'rx_completed', 'sell_expired', 'held_discard', 'till_price', 'credit_over_limit', 'quote', 'safety_override', 'missed_sale', 'vouchers_issued', 'voucher_used', 'voucher_cancelled',
    'voucher_back', 'loyalty_spent', 'loyalty_back', 'credit_payment', 'credit_limit', 'customer_add', 'insurer_payment'},
  AuditKind.money: {'shift_open', 'shift_close', 'shift_recount', 'day_close', 'day_reopen', 'day_checks', 'expense', 'expense_category', 'money_account',
    'bank_move', 'loan', 'loan_payment', 'salary_advance', 'payroll_paid', 'handover', 'handover_read'},
  AuditKind.stock: {'stock_adjust', 'stock_import', 'count_start', 'count_post', 'count_cancel', 'price_change', 'bulk_change', 'product_add', 'product_rename',
    'packs_change', 'medicines_merged', 'medicines_import', 'names_tidied', 'barcode_made', 'kit_add', 'kit_change', 'kit_swap', 'kit_warning',
    'shelves_changed', 'transfer_sent', 'transfer_received', 'unit_change', 'cost_change', 'opening_stock'},
  AuditKind.orders: {'receive', 'purchase_correction', 'supplier_add', 'supplier_pay', 'supplier_return', 'po_create', 'po_edit', 'po_approve',
    'po_sent', 'po_delete'},
  AuditKind.people: {'sign_in', 'pin_wrong', 'pin_locked', 'pin_unlocked', 'pin_set', 'user', 'roles'},
  AuditKind.settings: {'settings', 'setup'},
};

/// Actions an owner should look at twice: money or stock that goes away, a sale undone, a lock, or a rule bent.
const riskyActions = {
  'void', 'return', 'safety_override', 'pin_wrong', 'pin_locked', 'pin_unlocked', 'price_change', 'bulk_change', 'stock_adjust', 'count_cancel',
  'day_reopen', 'purchase_correction', 'credit_limit', 'voucher_cancelled', 'salary_advance', 'loan', 'po_delete', 'roles', 'user',
  'medicines_merged', 'sell_expired', 'till_price', 'credit_over_limit', 'sale_edit', 'unit_change', 'shift_recount', 'rx_cancelled',
};

class AuditEntry {
  const AuditEntry(this.at, this.userName, this.action, this.summary);
  final DateTime at;
  final String userName;
  final String action;
  final String summary;
  bool get risky => riskyActions.contains(action);
  AuditKind get kind => AuditKind.of(action);
}

/// The log, newest first. [day] null: every day. [userId], [kind] and [riskyOnly] narrow it further.
List<AuditEntry> auditEntries(AppDatabase db,
    {String? day, String? from, String? to, String query = '', String? userId, AuditKind? kind, bool riskyOnly = false, int limit = 500}) {
  final where = StringBuffer('(? IS NULL OR a.day = ?) AND (? IS NULL OR a.day >= ?) AND (? IS NULL OR a.day <= ?) '
      "AND (? = '' OR a.summary LIKE ? OR u.name LIKE ? OR a.action LIKE ?) AND (? IS NULL OR a.user_id = ?)");
  final args = <Object?>[day, day, from, from, to, to, query, '%$query%', '%$query%', '%$query%', userId, userId];
  void within(Set<String> s, {bool not = false}) {
    where.write(' AND a.action ${not ? 'NOT ' : ''}IN (${s.map((_) => '?').join(', ')})');
    args.addAll(s);
  }

  if (kind == AuditKind.other) {
    within({for (final k in AuditKind.values) ...k.actions}, not: true);
  } else if (kind != null) {
    within(kind.actions);
  }
  if (riskyOnly) within(riskyActions);
  final rows = db.select('''
    SELECT a.at, COALESCE(u.name, '') AS name, a.action, a.summary FROM audit_log a LEFT JOIN app_user u ON u.id = a.user_id
    WHERE $where ORDER BY a.at DESC, a.rowid DESC LIMIT ?''', [...args, limit]);
  return [
    for (final r in rows)
      AuditEntry(DateTime.fromMillisecondsSinceEpoch(r['at'] as int), r['name'] as String, r['action'] as String, r['summary'] as String),
  ];
}

/// The log as a spreadsheet, oldest first.
String auditCsv(List<AuditEntry> newestFirst) {
  String cell(Object? v) {
    final t = '$v';
    return t.contains(RegExp('[",\n]')) ? '"${t.replaceAll('"', '""')}"' : t;
  }

  final out = StringBuffer()..writeln('When,Who,Kind,Action,Risky,What happened');
  for (final e in newestFirst.reversed) {
    out.writeln([e.at.toIso8601String().substring(0, 19).replaceFirst('T', ' '), e.userName, e.kind.label, e.action, e.risky ? 'yes' : '',
      e.summary].map(cell).join(','));
  }
  return out.toString();
}

/// Everyone who has a line in the log, by name, to filter by.
List<(String, String)> auditPeople(AppDatabase db) => [
      for (final r in db.select('SELECT DISTINCT u.id, u.name FROM audit_log a JOIN app_user u ON u.id = a.user_id ORDER BY u.name'))
        (r['id']! as String, r['name']! as String),
    ];
