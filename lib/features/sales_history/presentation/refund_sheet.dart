// The refund sheet (src/components/RefundSheet.jsx): before a refund, one sheet shows each line and the batch its
// stock goes back to (a kit: each of its medicines), the money going back and how, whether the sale is in a closed
// day, and asks why. Returns the reason, or null when the sale is kept.
import 'package:flutter/material.dart';

import '../../../core/entities/sale.dart';
import '../../../core/entities/settings.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/rules/kits.dart';
import '../../../core/rules/money.dart';
import '../../../core/rules/returns.dart';
import '../../../core/rules/tenders.dart' show Tender, isSplit, tendersOf;
import '../domain/refund.dart';

/// A manager's approval for a big refund (2026-11-18): who may approve, and a check of their PIN or password.
class RefundApproval {
  const RefundApproval({required this.limit, required this.approvers, required this.verify});
  final double limit;
  final List<(String id, String name)> approvers;
  final Future<bool> Function(String userId, String secret) verify;
}

/// The reason, the manager who approved it (empty when none was needed) and, for a return of part of the sale (RxPOS
/// 1.25), what goes back: [picks] null means the whole sale is refunded. Null when the sale is kept.
typedef RefundChoice = ({String why, String approvedBy, List<({int line, num qty})>? picks});

/// [returns]: the sale's earlier returns. [approval]: asked only when this refund's money back is over its limit.
Future<RefundChoice?> showRefundSheet(BuildContext context, Sale sale, PharmacySettings st,
        {List<Map<String, Object?>> batches = const [], List<Map<String, Object?>> returns = const [], bool closedDay = false, RefundApproval? approval}) =>
    showAppDialog<RefundChoice>(context: context, builder: (_) => RefundSheet(sale: sale, settings: st, batches: batches, returns: returns, closedDay: closedDay, approval: approval));

class RefundSheet extends StatefulWidget {
  const RefundSheet({super.key, required this.sale, required this.settings, this.batches = const [], this.returns = const [], this.closedDay = false, this.approval});
  final List<Map<String, Object?>> returns;
  final Sale sale;
  final PharmacySettings settings;
  final List<Map<String, Object?>> batches;
  final bool closedDay;
  final RefundApproval? approval;
  @override
  State<RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends State<RefundSheet> {
  String? _reason, _approver, _approveErr;
  bool _busy = false;
  // how much of each line goes back, in whole packs / kits; all of it at first
  late final Map<int, int> _take = {for (final x in returnable(widget.sale.raw, widget.returns)) x.line: (x.left / x.step).round()};
  final _note = TextEditingController(), _secret = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    _secret.dispose();
    super.dispose();
  }

  List<({int line, num qty})> get _picks => [
        for (final x in returnable(widget.sale.raw, widget.returns))
          if ((_take[x.line] ?? 0) > 0) (line: x.line, qty: (_take[x.line] ?? 0) * x.step),
      ];

  ReturnPlan? get _plan {
    final open = returnable(widget.sale.raw, widget.returns);
    if (widget.returns.isEmpty && open.isEmpty) return null; // an old record without lines: refunded whole, as before
    return planReturn(widget.sale.raw, widget.returns, _picks, widget.settings.decimalPlaces);
  }

  /// everything, and nothing returned before: the whole sale is refunded as before
  bool get _whole => widget.returns.isEmpty && (_plan == null || (_plan!.ok && _plan!.full));
  double get _back => _whole ? refundMoney(widget.sale).back : (_plan?.ok ?? false) ? _plan!.back : 0;
  bool get _needApproval => widget.approval != null && _back > widget.approval!.limit;

  Future<void> _go() async {
    final a = _needApproval ? widget.approval : null;
    final picks = _whole ? null : _picks;
    if (a == null) return Navigator.pop(context, (why: _why, approvedBy: '', picks: picks));
    final who = a.approvers.where((x) => x.$1 == _approver).firstOrNull;
    if (who == null || _secret.text.isEmpty) return setState(() => _approveErr = 'Choose the manager and enter their PIN or password.');
    setState(() => _busy = true);
    final ok = await a.verify(who.$1, _secret.text).catchError((_) => false);
    if (!mounted) return;
    if (!ok) {
      _secret.clear();
      return setState(() {
        _busy = false;
        _approveErr = 'That PIN or password is not right for ${who.$2}.';
      });
    }
    Navigator.pop(context, (why: _why, approvedBy: who.$2, picks: picks));
  }

  String _unitWord(Returnable x) => x.item['kit'] is Map ? 'kit' : x.item['pack'] is Map ? '${(x.item['pack'] as Map)['name']}'.toLowerCase() : '';

  /// Where this line's stock goes back to with the quantity chosen now (a kit: each of its medicines).
  String _stockLine(Returnable x) {
    final p = _plan;
    final item = p != null && p.ok ? p.items.where((i) => i['line'] == x.line).firstOrNull : null;
    if (item == null) return '—';
    final kit = kitStockParts(item);
    if (kit != null) {
      final names = {for (final c in ((item['kit'] as Map)['components'] as List?) ?? const []) if (c is Map) '${c['id']}': '${c['name'] ?? 'item'}'};
      return [for (final (pid, batchId, qty) in kit) '${formatQty(-qty)} × ${names[pid] ?? 'item'} · ${_batch(batchId)}'].join(', ');
    }
    return [
      for (final a in (item['alloc'] as List?) ?? const [])
        if (a is Map) '${formatQty(-((a['qty'] as num?) ?? 0))} · ${'${a['batch'] ?? ''}'.isNotEmpty ? a['batch'] : _batch(a['batchId'] == null ? null : '${a['batchId']}')}',
    ].join(', ');
  }

  String _batch(String? id) => id == null ? 'no batch' : '${widget.batches.where((b) => b['id'] == id).firstOrNull?['batch'] ?? 'batch'}';

  String get _why => _reason == 'Other' ? _note.text.trim() : [?_reason, if (_note.text.trim().isNotEmpty) _note.text.trim()].join(': ');
  bool get _ready => (_plan?.ok ?? true) && _reason != null && (_reason != 'Other' || _note.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final s = widget.sale, st = widget.settings, t = Theme.of(context);
    String money(num n) => st.money(n);
    final plan = _plan, whole = _whole;
    final m = refundMoney(s);
    final back = whole ? m.back : (plan?.ok ?? false) ? plan!.back : 0.0;
    final unpaid = whole ? m.unpaid : (plan?.ok ?? false) ? plan!.unpaid : 0.0;
    final insurer = whole ? m.insurer : (plan?.ok ?? false) ? plan!.insurer : 0.0;
    return AlertDialog(
      title: Text('Refund ${s.number}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${s.customerName.isEmpty ? 'Walk-in' : s.customerName} · sold by ${s.cashier}', style: t.textTheme.bodySmall),
          if (widget.closedDay)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, color: t.colorScheme.error, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text('This sale is in a closed day. The refund counts today, and the owner sees it among the sales to check.', style: TextStyle(color: t.colorScheme.error))),
              ]),
            ),
          if (widget.returns.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Returned before: ${[for (final r in widget.returns) '${r['number']} (${money(-((r['total'] as num?) ?? 0))})'].join(', ')}. What is left can be returned now.',
                  key: const Key('returned-before'), style: t.textTheme.bodySmall),
            ),
          const Divider(),
          for (final x in returnable(s.raw, widget.returns)) ...[
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${x.item['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    [
                      'Sold ${x.step > 1 ? '${formatQty(x.sold / x.step)} ${_unitWord(x)}' : formatQty(x.sold)}',
                      if (x.returned > 0) '${formatQty(x.returned / x.step)} back already',
                    ].join(' · '),
                    style: t.textTheme.bodySmall,
                  ),
                ]),
              ),
              // RxPOS 1.25: return part of a line, in whole packs or kits
              IconButton(
                key: Key('return-less-${x.line}'),
                tooltip: 'Return one less',
                icon: const Icon(Icons.remove_circle_outline, size: 20),
                onPressed: (_take[x.line] ?? 0) > 0 ? () => setState(() => _take[x.line] = (_take[x.line] ?? 0) - 1) : null,
              ),
              Text('${_take[x.line] ?? 0}${_unitWord(x).isEmpty ? '' : ' ${_unitWord(x)}${(x.left / x.step).round() == 1 ? '' : 's'}'} of ${formatQty(x.left / x.step)}',
                  key: Key('return-count-${x.line}')),
              IconButton(
                key: Key('return-more-${x.line}'),
                tooltip: 'Return one more',
                icon: const Icon(Icons.add_circle_outline, size: 20),
                onPressed: (_take[x.line] ?? 0) < (x.left / x.step).round() ? () => setState(() => _take[x.line] = (_take[x.line] ?? 0) + 1) : null,
              ),
            ]),
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 6),
              child: Text('Back to stock: ${_stockLine(x)}', style: t.textTheme.bodySmall),
            ),
          ],
          if (plan != null && !plan.ok) Text(plan.error!, key: const Key('return-problem'), style: TextStyle(color: t.colorScheme.error)),
          const Divider(),
          Row(children: [const Expanded(child: Text('Sale total')), Text(money(s.total))]),
          if (!whole && plan != null && plan.ok)
            Row(children: [Expanded(child: Text('${plan.full ? 'The rest of the sale' : 'Part of the sale'} returned')), Text(money(plan.total))]),
          Row(children: [
            const Expanded(child: Text('Money back to the customer', style: TextStyle(fontWeight: FontWeight.w800))),
            Text(money(back), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22)),
          ]),
          if (unpaid > 0.005) Row(children: [const Expanded(child: Text('Unpaid balance cancelled')), Text(money(unpaid))]),
          if (insurer > 0.005) Row(children: [const Expanded(child: Text('No longer billed to the insurer')), Text(money(insurer))]),
          const SizedBox(height: 6),
          Text(
            whole && !isSplit(s.raw)
                ? refundHow(s, back, money)
                : howBack([for (final x in whole ? tendersOf(s.raw) : plan?.tenders ?? const <Tender>[]) (method: x.method, type: x.type, amount: x.amount)], money),
            style: t.textTheme.bodySmall,
          ),
          Text(whole ? 'Every item goes back into stock, in the batch it came from.' : 'What is returned goes back into stock, in the batch it came from.', style: t.textTheme.bodySmall),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('refund-reason'),
            initialValue: _reason,
            decoration: const InputDecoration(labelText: 'Why is it refunded?'),
            items: [for (final r in refundReasons) DropdownMenuItem(value: r, child: Text(r))],
            onChanged: (v) => setState(() => _reason = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            maxLength: 200,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: _reason == 'Other' ? 'Say why' : 'Note (optional)'),
          ),
          if (_needApproval) ...[
            for (final a in [widget.approval!]) ...[
            const SizedBox(height: 8),
            Text('A manager must approve a refund over ${money(a.limit)}', key: const Key('refund-approve'), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (a.approvers.isEmpty)
              Text('This pharmacy has no other manager to approve it. Ask a manager to do the refund.', style: t.textTheme.bodySmall)
            else ...[
              DropdownButtonFormField<String>(
                key: const Key('refund-approver'),
                initialValue: _approver,
                decoration: const InputDecoration(labelText: 'Manager'),
                items: [for (final (id, name) in a.approvers) DropdownMenuItem(value: id, child: Text(name))],
                onChanged: (v) => setState(() {
                  _approver = v;
                  _approveErr = null;
                }),
              ),
              TextField(
                key: const Key('refund-secret'),
                controller: _secret,
                obscureText: true,
                onChanged: (_) => setState(() => _approveErr = null),
                decoration: const InputDecoration(labelText: 'Their PIN or password'),
              ),
            ],
            if (_approveErr != null) Text(_approveErr!, style: TextStyle(color: t.colorScheme.error)),
            ],
          ],
        ])),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep the sale')),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
          onPressed: _ready && !_busy && (!_needApproval || widget.approval!.approvers.isNotEmpty) ? _go : null,
          icon: const Icon(Icons.undo),
          label: Text(whole ? 'Refund ${money(back)}' : 'Return ${money(back)}'),
        ),
      ],
    );
  }
}
