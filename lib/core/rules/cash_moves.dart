// Cash in the till drawer (RxPOS 1.25, src/cashmoves.ts). What the drawer should hold at cash-up:
//
//   expected = float + cash taken on sales (each sale's cash part, tenders.dart) − cash given back (refunds and
//              returns) + debts paid in cash + cash paid in − cash paid out (expenses, suppliers, loans paid from
//              "Cash at hand", and the till's own pay-outs)
//
// A pay-in or pay-out at the till is a `cashMoves` record: {id, date (ISO time), branchId, shiftId, user, kind: 'in' |
// 'out', amount (> 0), reason, note}. It moves the "Cash at hand" account, like the rest.
import 'tenders.dart';

const cashAccount = 'cash-drawer';
const payInReasons = ['Float top-up', 'Change brought in', 'Owner put cash in', 'Other'];
const payOutReasons = ['Petty expense', 'Supplier paid in cash', 'Cash taken to the bank or safe', 'Staff advance', 'Other'];

const _main = 'main';
double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
bool _isDay(Object? d) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch('${d ?? ''}');
String _branch(Map<String, Object?> r) => '${r['branchId'] ?? ''}'.isEmpty ? _main : '${r['branchId']}';
bool _cashAcct(Map<String, Object?> r) => ('${r['bankId'] ?? ''}'.isEmpty ? cashAccount : '${r['bankId']}') == cashAccount;

/// The records the cash rules read, as stored (sales, payments, expenses, cashMoves).
typedef CashBook = ({
  Iterable<Map<String, Object?>> sales,
  Iterable<Map<String, Object?>> payments,
  Iterable<Map<String, Object?>> expenses,
  Iterable<Map<String, Object?>> cashMoves,
});

/// The cash flows of one person's shift. [shift]: {id, user, branchId, openedAt, closedAt?, float}; [end] the close
/// (or now); [dayOf]: ISO time → local day (records dated by day only count on the shift's days).
Map<String, double> shiftCash(CashBook db, Map<String, Object?> shift, String end, String Function(String) dayOf) {
  final branch = '${shift['branchId'] ?? ''}'.isEmpty ? _main : '${shift['branchId']}';
  bool at(Map<String, Object?> r) => _branch(r) == branch;
  final opened = '${shift['openedAt'] ?? ''}';
  bool inTime(String d) => d.compareTo(opened) >= 0 && d.compareTo(end) <= 0;
  final from = dayOf(opened), to = dayOf(end);
  bool when(Object? d) => _isDay(d) ? '$d'.compareTo(from) >= 0 && '$d'.compareTo(to) <= 0 : inTime('${d ?? ''}');
  final user = shift['user'];
  final sales = db.sales.where((s) => at(s) && s['cashier'] == user && inTime('${s['date'] ?? ''}')).toList();
  // every sale's cash came in, even one refunded since: the refund gives it back
  final taken = sales.where((s) => !isReturn(s)).fold<double>(0, (a, s) => a + cashOf(s));
  final returns = -sales.where(isReturn).fold<double>(0, (a, s) => a + cashOf(s));
  final refunds = db.sales
      .where((s) => at(s) && s['status'] == 'refunded' && s['refundedBy'] == user && inTime('${s['refundedAt'] ?? ''}'))
      .fold<double>(0, (a, s) => a + cashOf(s));
  var debts = 0.0, spent = 0.0;
  for (final p in db.payments) {
    if (!_cashAcct(p) || p['by'] != user || !when(p['date']) || ('${p['branchId'] ?? ''}'.isNotEmpty && !at(p))) continue;
    if (p['kind'] == 'customer' || p['kind'] == 'insurer') {
      debts += _n(p['amount']);
    } else {
      spent += _n(p['amount']);
    }
  }
  for (final e in db.expenses) {
    if (_cashAcct(e) && e['recordedBy'] == user && when(e['date']) && ('${e['branchId'] ?? ''}'.isEmpty || at(e))) spent += _n(e['amount']);
  }
  var paidIn = 0.0, paidOut = 0.0;
  for (final m in db.cashMoves) {
    final mine = '${m['shiftId'] ?? ''}'.isNotEmpty ? m['shiftId'] == shift['id'] : m['user'] == user && at(m) && inTime('${m['date'] ?? ''}');
    if (!mine) continue;
    if (m['kind'] == 'out') {
      paidOut += _n(m['amount']);
    } else {
      paidIn += _n(m['amount']);
    }
  }
  final float = _n(shift['float']);
  return {
    'float': float, 'sales': taken, 'refunds': refunds, 'returns': returns, 'debts': debts, 'paidIn': paidIn, 'paidOut': paidOut, 'spent': spent,
    'expected': float + taken - refunds - returns + debts + paidIn - paidOut - spent,
  };
}

/// A day's cash flows at a branch (Close the day): the same parts, for everyone, without the floats.
Map<String, double> dayCash(CashBook db, String? branchId, String day, String Function(String) dayOf) {
  final branch = (branchId ?? '').isEmpty ? _main : branchId!;
  bool at(Map<String, Object?> r) => _branch(r) == branch;
  bool on(Object? d) => _isDay(d) ? d == day : '${d ?? ''}'.isNotEmpty && dayOf('$d') == day;
  final sales = db.sales.where((s) => at(s) && on(s['date'])).toList();
  final taken = sales.where((s) => !isReturn(s)).fold<double>(0, (a, s) => a + cashOf(s));
  final returns = -sales.where(isReturn).fold<double>(0, (a, s) => a + cashOf(s));
  final refunds = db.sales
      .where((s) => at(s) && s['status'] == 'refunded' && on('${s['refundedAt'] ?? ''}'.isNotEmpty ? s['refundedAt'] : s['date']))
      .fold<double>(0, (a, s) => a + cashOf(s));
  var debts = 0.0, spent = 0.0;
  for (final p in db.payments) {
    if (!_cashAcct(p) || !on(p['date']) || ('${p['branchId'] ?? ''}'.isNotEmpty && !at(p))) continue;
    if (p['kind'] == 'customer' || p['kind'] == 'insurer') {
      debts += _n(p['amount']);
    } else {
      spent += _n(p['amount']);
    }
  }
  for (final e in db.expenses) {
    if (_cashAcct(e) && on(e['date']) && ('${e['branchId'] ?? ''}'.isEmpty || at(e))) spent += _n(e['amount']);
  }
  var paidIn = 0.0, paidOut = 0.0;
  for (final m in db.cashMoves) {
    if (!(at(m) && on(m['date']))) continue;
    if (m['kind'] == 'out') {
      paidOut += _n(m['amount']);
    } else {
      paidIn += _n(m['amount']);
    }
  }
  return {
    'sales': taken, 'refunds': refunds, 'returns': returns, 'debts': debts, 'paidIn': paidIn, 'paidOut': paidOut, 'spent': spent,
    'net': taken - refunds - returns + debts + paidIn - paidOut - spent,
  };
}
