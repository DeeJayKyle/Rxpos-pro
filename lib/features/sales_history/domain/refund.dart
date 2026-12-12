// Refunding a sale (src/pages/Sales.jsx refund): the sale is marked refunded, every unit goes back to stock in the same
// batches it came from, and the audit log says so: one transaction.
import '../../../core/data/record_store.dart';
import '../../../core/entities/product.dart';
import '../../../core/entities/sale.dart';
import '../../../core/entities/settings.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/rules/insurance.dart';
import '../../../core/rules/kits.dart';
import '../../../core/rules/packs.dart' show unitScaleAt;
import '../../../core/rules/ids.dart';
import '../../../core/rules/returns.dart';
import '../../../core/rules/stock.dart';

class RefundProblem implements Exception {
  RefundProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The reasons the refund sheet offers (the same as src/components/RefundSheet.jsx).
/// Refunds above this need a manager's approval unless a manager refunds (Settings: refundApproveAbove; 0 = never).
const refundApproveAbove = 100000.0;

const refundReasons = ['Customer returned it', 'Wrong medicine or strength', 'Wrong price or quantity', 'Side effect or reaction', 'Sold twice by mistake', 'Other'];

/// What a refund gives back: money to the customer, a debt cancelled, a share no longer billed to the insurer.
({double back, double unpaid, double insurer}) refundMoney(Sale sale) {
  final insurer = insurerShare(sale.raw);
  final back = sale.paid;
  final unpaid = sale.total - back - insurer;
  return (back: back, unpaid: unpaid > 0 ? unpaid : 0.0, insurer: insurer);
}

/// How the money goes back, in the cashier's words.
String refundHow(Sale sale, double back, String Function(num) money) {
  if (back <= 0) return 'Nothing was paid, so no money goes back.';
  final p = sale.payment.isEmpty ? 'Cash' : sale.payment;
  if (RegExp('mobile|momo|airtel|mtn', caseSensitive: false).hasMatch(p)) {
    return 'Send ${money(back)} back to the customer by Mobile Money. RxPOS records the refund; it does not send the money.';
  }
  if (RegExp('cash', caseSensitive: false).hasMatch(p)) return 'Give ${money(back)} back from the cash drawer.';
  return 'Pay ${money(back)} back the way it was paid ($p).';
}

/// How money goes back to several tenders (a split sale, or a return paid back more than one way).
String howBack(List<({String method, String type, double amount})> tenders, String Function(num) money) {
  final parts = [
    for (final t in tenders)
      if (t.amount > 0) '${money(t.amount)} ${RegExp('cash', caseSensitive: false).hasMatch(t.type) ? 'in cash from the drawer' : 'by ${t.method}'}',
  ];
  return parts.isNotEmpty ? 'Give back ${parts.join(' and ')}. RxPOS records it; money other than cash is paid back by hand.' : 'Nothing was paid, so no money goes back.';
}

/// [reason] (from the refund sheet) is kept on the sale and in the audit log.
Future<void> refundSale(RecordStore store, Sale sale, {required String user, required PharmacySettings settings, String reason = '', String approvedBy = ''}) async {
  // the sale as it is now: another device may have refunded it, or returned part of it, since the list was drawn
  final cur = await store.get('sales', sale.id);
  if (sale.status == 'refunded' || cur?['status'] == 'refunded') throw RefundProblem('${sale.number} was already refunded; nothing was changed');
  if (returnsOf(sale.raw, await store.rows('sales')).isNotEmpty) {
    // refunding the whole sale now would put the returned stock back a second time: return what is left instead
    throw RefundProblem('Part of ${sale.number} was returned in the meantime; nothing was changed. Open it again to return what is left.');
  }
  final branch = sale.branchId.isEmpty ? mainBranch : sale.branchId;
  // a medicine counted in another unit since the sale (Change unit of issue, RxPOS 1.22) goes back in today's unit
  final scale = <String, double>{};
  Future<double> scaleOf(String id) async {
    if (scale[id] case final f?) return f;
    final r = await store.get('products', id);
    return scale[id] = unitScaleAt(r == null ? null : Product.fromRecord(r), sale.date);
  }
  await store.update((d) async {
    final why = reason.trim().length > 240 ? reason.trim().substring(0, 240) : reason.trim();
    d.put('sales', {...sale.toRecord(), 'status': 'refunded', 'refundedBy': user, 'refundedAt': d.now, if (why.isNotEmpty) 'refundReason': why, if (approvedBy.isNotEmpty) 'refundApprovedBy': approvedBy});
    final raw = rawSaleItems(sale.raw);
    for (var n = 0; n < sale.items.length; n++) {
      final i = sale.items[n];
      // a kit line (sold in the React app): each of its medicines goes back to the batches it came from
      final kit = n < raw.length ? kitStockParts(raw[n]) : null;
      if (kit != null) {
        for (final (productId, batchId, qty) in kit) {
          d.move(productId: productId, qty: qty * await scaleOf(productId), type: 'Refund', ref: sale.number, user: user, batchId: batchId, branchId: branch);
        }
        continue;
      }
      final parts = i.alloc.isNotEmpty ? [for (final a in i.alloc) (a.batchId, a.qty)] : [(null, i.qty)];
      for (final (batchId, qty) in parts) {
        d.move(productId: i.id, qty: qty * await scaleOf(i.id), type: 'Refund', ref: sale.number, user: user, batchId: batchId, branchId: branch);
      }
    }
    d.audit(user, 'Refund', '${sale.number} · ${settings.money(sale.total)}${why.isEmpty ? '' : ' · $why'}${approvedBy.isEmpty ? '' : ' · approved by $approvedBy'}', branch);
  });
}

/// Return part of a sale (RxPOS 1.25, src/returns.ts): a credit note of its own in `sales` with the lines and money
/// given back (negative); stock back into the batches it came from; the sale itself is not changed. Returns the note.
Future<Map<String, Object?>> returnPart(RecordStore store, Sale sale, List<({int line, num qty})> picks,
    {required String user, required PharmacySettings settings, String reason = '', String approvedBy = ''}) async {
  final cur = await store.get('sales', sale.id);
  if (cur == null || cur['status'] == 'refunded') throw RefundProblem('${sale.number} was already refunded; nothing was changed');
  final plan = planReturn(cur, returnsOf(cur, await store.rows('sales')), picks, settings.decimalPlaces);
  if (!plan.ok) throw RefundProblem(plan.error!);
  final branch = '${cur['branchId'] ?? ''}'.isEmpty ? mainBranch : '${cur['branchId']}';
  final scale = <String, double>{};
  Future<double> scaleOf(String id) async {
    if (scale[id] case final f?) return f;
    final r = await store.get('products', id);
    return scale[id] = unitScaleAt(r == null ? null : Product.fromRecord(r), '${cur['date'] ?? ''}');
  }

  final why = reason.trim().length > 240 ? reason.trim().substring(0, 240) : reason.trim();
  late Map<String, Object?> ret;
  await store.update((d) async {
    ret = d.put('sales', {
      'id': uid(),
      'number': await d.number('CN', branchId: branch),
      'date': d.now,
      'branchId': branch,
      'cashier': user,
      ...returnRecord(cur, plan, reason: why, approvedBy: approvedBy),
    });
    for (final i in plan.items) {
      // a kit's medicines and a plain line's batches; a medicine counted in another unit since goes back in today's unit
      final parts = kitStockParts(i) ??
          [for (final a in (i['alloc'] as List?) ?? const []) if (a is Map) ('${i['id']}', a['batchId'] == null ? null : '${a['batchId']}', (a['qty'] as num?)?.toDouble() ?? 0)];
      for (final (productId, batchId, qty) in parts) {
        d.move(productId: productId, qty: -qty * await scaleOf(productId), type: 'Refund', ref: '${ret['number']}', user: user, batchId: batchId, branchId: branch);
      }
    }
    final lines = [for (final i in plan.items) '${_q(-((i['qty'] as num?) ?? 0))} × ${i['name']}'].join(', ');
    d.audit(user, 'Return', '${ret['number']} of ${sale.number}: $lines · ${settings.money(-((ret['total'] as num?) ?? 0))} back${why.isEmpty ? '' : ' · $why'}${approvedBy.isEmpty ? '' : ' · approved by $approvedBy'}', branch);
  });
  return ret;
}

String _q(num n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';
