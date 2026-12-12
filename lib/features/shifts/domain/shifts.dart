// Shifts and cash-up (src/pages/Shifts.jsx): a cashier opens a shift with a float and closes it by counting the drawer;
// the expected cash is the float + their cash sales − their cash refunds during the shift.
import '../../../core/data/record_store.dart';
import '../../../core/entities/sale.dart';
import '../../../core/entities/shift.dart';
import '../../../core/rules/cash_moves.dart';
import '../../../core/rules/dates.dart' show dayOf;
import '../../../core/rules/ids.dart';
import '../../../core/rules/insurance.dart' show clientOwes, insurerShare;
import '../../../core/rules/tenders.dart' show byMethod, isReturn;
import '../../../core/rules/stock.dart';

/// Ugandan notes and coins counted at close (src/pages/Shifts.jsx NOTES); the rest is typed as "coins".
const notes = [50000, 20000, 10000, 5000, 2000, 1000, 500, 200, 100, 50];

class ShiftSummary {
  const ShiftSummary({required this.count, required this.total, required this.byMethod, required this.discounts, required this.refunds,
      required this.refundTotal, required this.expectedCash, required this.credit, this.insured = 0, this.cash = const {}});
  final int count, refunds;
  /// step 22: billed to insurers (owed by them, not the clients)
  final double total, discounts, refundTotal, expectedCash, credit, insured;
  final Map<String, double> byMethod;
  /// RxPOS 1.25: the drawer's cash flows (core/rules/cash_moves.dart shiftCash)
  final Map<String, double> cash;
  Map<String, Object?> toJson() => {'count': count, 'total': total, 'byMethod': byMethod, 'discounts': discounts, 'refunds': refunds,
    'refundTotal': refundTotal, 'expectedCash': expectedCash, if (cash.isNotEmpty) 'cash': cash, 'credit': credit, if (insured > 0) 'insured': insured};
}

/// What a shift took (RxPOS 1.43 src/pages/Shifts.tsx shiftSummary): a split sale counts under each of its methods,
/// returns of part of a sale count against it, and the expected cash follows every cash flow of the drawer
/// ([payments], [expenses] and [cashMoves] as stored; shiftCash).
ShiftSummary shiftSummary(Shift shift, Iterable<Sale> sales, {String? now, Iterable<Map<String, Object?>> payments = const [],
    Iterable<Map<String, Object?>> expenses = const [], Iterable<Map<String, Object?>> cashMoves = const []}) {
  final end = shift.closedAt ?? now ?? DateTime.now().toUtc().toIso8601String();
  final branch = shift.branchId.isEmpty ? mainBranch : shift.branchId;
  bool inShift(Sale s) => s.date.compareTo(shift.openedAt) >= 0 && s.date.compareTo(end) <= 0 && (s.branchId.isEmpty ? mainBranch : s.branchId) == branch;
  final all = sales.where((s) => s.cashier == shift.user && inShift(s)).toList();
  final returns = all.where((s) => isReturn(s.raw)).toList();
  final valid = all.where((s) => !isReturn(s.raw) && s.status != 'refunded').toList();
  final refunds = sales.where((s) => s.status == 'refunded' && s.raw['refundedBy'] == shift.user &&
      '${s.raw['refundedAt']}'.compareTo(shift.openedAt) >= 0 && '${s.raw['refundedAt']}'.compareTo(end) <= 0).toList();
  final cash = shiftCash((sales: sales.map((s) => s.toRecord()), payments: payments, expenses: expenses, cashMoves: cashMoves),
      shift.toRecord(), end, dayOf);
  Map<String, Object?> rec(Sale s) => s.toRecord();
  final insured = [...valid, ...returns].fold<double>(0, (a, s) => a + insurerShare(rec(s)));
  return ShiftSummary(
    count: valid.length, total: valid.fold(0.0, (a, s) => a + s.total), byMethod: byMethod([...valid, ...returns].map(rec)),
    discounts: valid.fold(0.0, (a, s) => a + s.discount),
    refunds: refunds.length + returns.length, refundTotal: refunds.fold(0.0, (a, s) => a + s.total) - returns.fold(0.0, (a, s) => a + s.total),
    expectedCash: cash['expected']!, cash: cash, credit: [...valid, ...returns].fold(0.0, (a, s) => a + clientOwes(rec(s))),
    insured: insured,
  );
}

/// [shiftSummary] with the drawer's other cash flows read from [store] (payments, expenses, cash in and out).
Future<ShiftSummary> shiftSummaryFrom(RecordStore store, Shift shift, Iterable<Sale> sales, {String? now}) async =>
    shiftSummary(shift, sales, now: now, payments: await store.rows('payments'), expenses: await store.rows('expenses'), cashMoves: await store.rows('cashMoves'));

Future<Map<String, Object?>> openShift(RecordStore store, {required String userId, required String user, required double float, String branchId = mainBranch}) =>
    store.update((d) {
      final s = d.put('shifts', {'id': uid(), 'userId': userId, 'user': user, 'branchId': branchId, 'openedAt': d.now, 'float': float, 'date': d.now});
      d.audit(user, 'Shift opened', 'Float $float', branchId);
      return s;
    });

/// Close a shift with the cash counted ([counts]: note value → how many, plus 'coins' as an amount).
Future<Map<String, Object?>> closeShift(RecordStore store, Shift open, Iterable<Sale> sales, {required Map<String, num> counts, String note = '', bool blind = false}) async {
  final counted = notes.fold<double>(0, (a, n) => a + n * (counts['$n'] ?? 0)) + (counts['coins'] ?? 0);
  final sum = await shiftSummaryFrom(store, open, sales);
  return store.update((d) {
    final rec = d.put('shifts', {...open.toRecord(), 'closedAt': d.now, 'counts': counts, 'counted': counted, 'expected': sum.expectedCash,
      'variance': counted - sum.expectedCash, 'note': note, 'summary': sum.toJson(), if (blind) 'blind': true}); // step 20: counted before the expected cash was shown
    d.audit(open.user, blind ? 'Shift closed (blind count)' : 'Shift closed', 'Counted $counted, expected ${sum.expectedCash} (${counted - sum.expectedCash >= 0 ? '+' : ''}${counted - sum.expectedCash})', open.branchId);
    return rec;
  });
}

class CashMoveProblem implements Exception {
  CashMoveProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cash paid into or out of the drawer during an open shift (RxPOS 1.25, src/pages/Shifts.tsx saveCashMove): a
/// `cashMoves` record and an audit line. [kind] 'in' or 'out'; a reason from [payInReasons] / [payOutReasons].
Future<Map<String, Object?>> recordCashMove(RecordStore store, Shift open, {required String kind, required double amount, required String reason,
    String note = '', required String user, required String Function(num) money}) {
  if (!(amount > 0)) throw CashMoveProblem('Enter an amount more than 0');
  if (reason.isEmpty) throw CashMoveProblem('Choose a reason');
  final why = note.trim().length > 200 ? note.trim().substring(0, 200) : note.trim();
  if (reason == 'Other' && why.isEmpty) throw CashMoveProblem('Say what the cash was for');
  final branch = open.branchId.isEmpty ? mainBranch : open.branchId;
  return store.update((d) {
    final rec = d.put('cashMoves', {'id': uid(), 'date': d.now, 'branchId': branch, 'shiftId': open.id, 'user': user, 'kind': kind,
      'amount': amount == amount.roundToDouble() ? amount.toInt() : amount, 'reason': reason, 'note': why});
    d.audit(user, kind == 'out' ? 'Cash paid out' : 'Cash paid in', '${money(amount)} · $reason${why.isEmpty ? '' : ' · $why'}', branch);
    return rec;
  });
}

/// A day of a person's work with sales outside any shift: one shift to create (src/shiftsfromsales.js).
class PlannedShift {
  PlannedShift({required this.user, required this.userId, required this.branchId, required this.day, required this.openedAt, required this.closedAt});
  final String user, userId, branchId, day;
  String openedAt, closedAt;
  int sales = 0;
  double total = 0;
}

String _localDay(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? (iso.length >= 10 ? iso.substring(0, 10) : iso) : '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
}

/// Past sales made outside any shift → one shift per person, branch and day, first sale to last (the owner's request,
/// 2026-11-20). Writes nothing: the owner reviews the list and approves it (the owner's law: no change without approval).
List<PlannedShift> shiftsFromSales(Iterable<Sale> sales, Iterable<Shift> shifts, Map<String, String> userIdByName, {String? now}) {
  final end = now ?? DateTime.now().toUtc().toIso8601String();
  String br(String b) => b.isEmpty ? mainBranch : b;
  final list = shifts.toList();
  bool covered(Sale s) => list.any((sh) => sh.user == s.cashier && br(sh.branchId) == br(s.branchId) && s.date.compareTo(sh.openedAt) >= 0 && s.date.compareTo(sh.closedAt ?? end) <= 0);
  final groups = <String, PlannedShift>{};
  for (final s in sales) {
    if (s.date.isEmpty || s.cashier.isEmpty || s.raw['training'] == true || covered(s)) continue;
    final day = _localDay(s.date), key = '${s.cashier}|${br(s.branchId)}|$day';
    final g = groups.putIfAbsent(key, () => PlannedShift(user: s.cashier, userId: '${s.raw['cashierId'] ?? userIdByName[s.cashier.trim().toLowerCase()] ?? ''}', branchId: br(s.branchId), day: day, openedAt: s.date, closedAt: s.date));
    if (s.date.compareTo(g.openedAt) < 0) g.openedAt = s.date;
    if (s.date.compareTo(g.closedAt) > 0) g.closedAt = s.date;
    g.sales++;
    if (s.status != 'refunded') g.total += s.total;
  }
  return groups.values.toList()..sort((a, b) => a.openedAt.compareTo(b.openedAt) != 0 ? a.openedAt.compareTo(b.openedAt) : a.user.compareTo(b.user));
}

/// Save the approved shifts: no float, no cash count ("rebuilt"), each with what its sales add up to; one audit line.
Future<void> createRebuiltShifts(RecordStore store, List<PlannedShift> plan, Iterable<Sale> sales, {required String approvedBy}) => store.update((d) {
      for (final g in plan) {
        final rec = {'id': uid(), 'userId': g.userId, 'user': g.user, 'branchId': g.branchId, 'openedAt': g.openedAt, 'closedAt': g.closedAt, 'date': g.openedAt, 'float': 0,
          'rebuilt': true, 'counts': const <String, Object?>{}, 'counted': null, 'variance': null, 'note': 'Rebuilt from past sales (no cash count)'};
        final sum = shiftSummary(Shift.fromRecord(rec), sales, now: g.closedAt);
        d.put('shifts', {...rec, 'summary': sum.toJson(), 'expected': sum.expectedCash});
      }
      d.audit(approvedBy, 'Shifts rebuilt from past sales (approved by the owner)',
          '${plan.length} shift(s): ${plan.take(20).map((g) => '${g.user} ${g.day}').join('; ')}${plan.length > 20 ? '…' : ''}', mainBranch);
    });
