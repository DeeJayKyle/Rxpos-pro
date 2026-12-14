import '../core/money.dart';
import 'shifts.dart' show countedSql;
import 'database.dart';

/// One thing on the owner's daily safety check: a void, a big discount, a refund, or a drawer that did not count right.
class SafetyItem {
  const SafetyItem({required this.kind, required this.at, required this.who, required this.document, required this.amount,
      this.detail = '', this.saleId});
  final String kind; // void, discount, refund, cash
  final DateTime at;
  final String who;
  final String document; // the receipt, credit note or till
  final int amount; // UGX; for cash, counted less expected (below zero: short)
  final String detail;
  final String? saleId;
}

/// A day's safety check. [overPct] is the discount, in percent of the sale before discounts, above which a sale is shown.
class SafetyCheck {
  const SafetyCheck(this.day, this.overPct, this.voids, this.discounts, this.refunds, this.cash, [this.expired = const []]);
  final String day;
  final int overPct;
  final List<SafetyItem> voids;
  final List<SafetyItem> discounts;
  final List<SafetyItem> refunds;
  final List<SafetyItem> cash; // only shifts whose count differed
  final List<SafetyItem> expired; // sales that sold expired stock, with the reason given
  int get count => voids.length + discounts.length + refunds.length + cash.length + expired.length;
  bool get clear => count == 0;
  static int sum(List<SafetyItem> l) => l.fold(0, (a, i) => a + i.amount);

  /// "2 voids, 1 refund": what there is, in a few words, for the bell.
  String get words => [
        if (voids.isNotEmpty) '${voids.length} void${voids.length == 1 ? '' : 's'}',
        if (discounts.isNotEmpty) '${discounts.length} discount${discounts.length == 1 ? '' : 's'} over $overPct%',
        if (refunds.isNotEmpty) '${refunds.length} refund${refunds.length == 1 ? '' : 's'}',
        if (cash.isNotEmpty) '${cash.length} drawer${cash.length == 1 ? '' : 's'} off',
        if (expired.isNotEmpty) '${expired.length} sale${expired.length == 1 ? '' : 's'} of expired stock',
      ].join(', ');
}

DateTime _t(Object? ms) => DateTime.fromMillisecondsSinceEpoch(ms! as int);

SafetyCheck safetyCheck(AppDatabase db, String day, {int overPct = 10}) {
  final voids = [
    for (final r in db.select('''
      SELECT s.id, s.number, s.total, v.at, v.reason, u.name, su.name AS seller FROM sale_void v JOIN sale s ON s.id = v.sale_id
      JOIN app_user u ON u.id = v.user_id JOIN app_user su ON su.id = s.user_id WHERE v.day = ? ORDER BY v.at''', [day]))
      SafetyItem(kind: 'void', at: _t(r['at']), who: r['name']! as String, document: r['number']! as String, amount: r['total']! as int,
          saleId: r['id']! as String,
          detail: [if ((r['reason']! as String).isNotEmpty) r['reason']! as String, if (r['seller'] != r['name']) 'sold by ${r['seller']}'].join(' · ')),
  ];
  final discounts = [
    for (final r in db.select('''
      SELECT s.id, s.number, s.at, s.subtotal, s.discount, u.name FROM sale s JOIN app_user u ON u.id = s.user_id
      WHERE s.day = ? AND s.discount * 100 > s.subtotal * ? AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)
      ORDER BY s.at''', [day, overPct]))
      SafetyItem(kind: 'discount', at: _t(r['at']), who: r['name']! as String, document: r['number']! as String, amount: r['discount']! as int,
          saleId: r['id']! as String,
          detail: '${_pct(r['discount']! as int, r['subtotal']! as int)} off ${shillings(r['subtotal']! as int)}'),
  ];
  final refunds = [
    for (final r in db.select('''
      SELECT x.number, x.at, x.amount, x.reason, x.sale_id, u.name, a.name AS approver, s.number AS receipt FROM sale_return x
      JOIN app_user u ON u.id = x.user_id LEFT JOIN app_user a ON a.id = x.approver_id JOIN sale s ON s.id = x.sale_id
      WHERE x.day = ? AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.return_id = x.id) ORDER BY x.at''', [day]))
      SafetyItem(kind: 'refund', at: _t(r['at']), who: r['name']! as String, document: r['number']! as String, amount: r['amount']! as int,
          saleId: r['sale_id']! as String,
          detail: ['on ${r['receipt']}', if ((r['reason']! as String).isNotEmpty) r['reason']! as String,
            if (r['approver'] != null) 'approved by ${r['approver']}'].join(' · ')),
  ];
  final cash = [
    for (final r in db.select('''
      SELECT s.till_code, s.closed_at, s.expected_cash, $countedSql AS counted_cash, s.note, u.name FROM shift s JOIN app_user u ON u.id = s.user_id
      WHERE s.day = ? AND s.closed_at IS NOT NULL AND s.counted_cash IS NOT NULL AND s.expected_cash IS NOT NULL
        AND $countedSql <> s.expected_cash ORDER BY s.closed_at''', [day]))
      SafetyItem(kind: 'cash', at: _t(r['closed_at']), who: r['name']! as String, document: 'Till ${r['till_code']}',
          amount: (r['counted_cash']! as int) - (r['expected_cash']! as int),
          detail: ['counted ${shillings(r['counted_cash']! as int)}, expected ${shillings(r['expected_cash']! as int)}',
            if ((r['note']! as String).isNotEmpty) r['note']! as String].join(' · ')),
  ];
  final expired = [
    for (final r in db.select('''
      SELECT a.at, a.summary, a.entity_id, s.number, s.total, u.name FROM audit_log a JOIN sale s ON s.id = a.entity_id
      JOIN app_user u ON u.id = a.user_id WHERE a.day = ? AND a.action = 'sell_expired' ORDER BY a.at''', [day]))
      SafetyItem(kind: 'expired', at: _t(r['at']), who: r['name']! as String, document: r['number']! as String, amount: r['total']! as int,
          saleId: r['entity_id']! as String,
          detail: (r['summary']! as String).replaceFirst(RegExp(r'^Expired stock sold on [^:]*: '), '')),
  ];
  return SafetyCheck(day, overPct, voids, discounts, refunds, cash, expired);
}

/// "15%", "12.5%": one place after the point only when it is needed.
String _pct(int part, int whole) {
  final tenths = (part * 1000 / whole).round();
  return tenths % 10 == 0 ? '${tenths ~/ 10}%' : '${tenths / 10}%';
}
