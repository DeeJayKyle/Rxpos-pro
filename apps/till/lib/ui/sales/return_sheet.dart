import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/people.dart';
import '../../data/returns.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Opens the return sheet for a sale. Returns the saved credit note's number, or null when nothing was saved.
Future<String?> showReturnSheet(BuildContext context, String saleId) =>
    showGlass<String>(context: context, builder: (_) => ReturnSheet(saleId: saleId));

class ReturnSheet extends ConsumerStatefulWidget {
  const ReturnSheet({super.key, required this.saleId});
  final String saleId;
  @override
  ConsumerState<ReturnSheet> createState() => _ReturnSheetState();
}

class _ReturnSheetState extends ConsumerState<ReturnSheet> {
  final Map<String, int> _qty = {};
  final _note = TextEditingController();
  final _pin = TextEditingController();
  String? _reason;
  String? _approver;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    _pin.dispose();
    super.dispose();
  }

  void _set(ReturnableLine l, int q) => setState(() {
        _qty[l.saleLineId] = q.clamp(0, l.left);
        _error = null;
      });

  void _all(SaleForReturn sale) => setState(() {
        for (final l in sale.lines) {
          _qty[l.saleLineId] = l.left;
        }
      });

  Future<void> _save(SaleForReturn sale) async {
    if (_busy) return;
    setState(() => _busy = true);
    final db = ref.read(databaseProvider);
    final settings = ref.read(settingsProvider);
    try {
      final saved = Returns(db).save(
        saleId: sale.saleId,
        qty: _qty,
        reason: _reason ?? '',
        note: _note.text,
        session: ref.read(sessionProvider),
        settings: settings,
        approverId: _approver,
        approverPin: _pin.text,
        now: ref.read(clockProvider)(),
      );
      ref.read(dataVersionProvider.notifier).bump();
      final outcome = await ref.read(printJobsProvider).creditNote(saved.id, print: settings.printReceipt, drawer: settings.openDrawer);
      if (!mounted) return;
      final back = saved.figures.moneyBack;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, saved.number);
      messenger.showSnackBar(noticeBar(
          '${saved.number} saved: items back in stock'
          '${back > 0 ? ', UGX ${shillings(back)} to give back' : ''}. ${outcome.noPrinter ? '' : outcome.message}',
          duration: const Duration(seconds: 6)));
    } on ReturnRefused catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
        _pin.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final sale = SaleForReturn.load(db, widget.saleId);
    if (sale == null) return const AlertDialog(content: Text('That sale was not found'));
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(settingsProvider);
    final returns = Returns(db);
    final f = figureReturn(sale, _qty);
    final needsManager = returns.needsApproval(f, session, settings);
    final approvers = needsManager ? returns.approvers(session.userId) : const <Person>[];
    final ready = !f.isEmpty && _reason != null && (_reason != 'Other' || _note.text.trim().isNotEmpty) &&
        (!needsManager || (_approver != null && _pin.text.length >= 4));
    final when = DateFormat('d MMM yyyy, HH:mm');
    final head = TextStyle(fontSize: 14.5, color: Palette.quiet);
    final buttonText = f.isEmpty
        ? 'Choose what comes back'
        : f.moneyBack > 0
            ? (f.rest && sale.earlier.isEmpty ? 'Refund UGX ${shillings(f.moneyBack)}' : 'Return and give back UGX ${shillings(f.moneyBack)}')
            : 'Return, no money back';

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
      contentPadding: const EdgeInsets.fromLTRB(28, 14, 28, 8),
      title: Row(children: [
        Text('Return from ${sale.number}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
        const Spacer(),
        Text('${when.format(sale.at)} · ${sale.customerName ?? 'Walk-in'} · sold by ${sale.userName}',
            style: TextStyle(fontSize: 15, color: Palette.quiet)),
      ]),
      content: SizedBox(
        width: 1080,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (db.select('SELECT 1 FROM day_close WHERE day = ?', [sale.day]).isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(8)),
                  child: Text('The day of this sale is closed. The return goes into today\'s figures and today\'s drawer, '
                      'not that day\'s.',
                      style: TextStyle(fontSize: 15, color: Palette.ink)),
                ),
              if (sale.earlier.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Returned before: ${sale.earlier.map((e) => '${e.number} (UGX ${shillings(e.amount)})').join(', ')}',
                    style: TextStyle(fontSize: 15, color: Palette.quiet),
                  ),
                ),
              Row(children: [
                Expanded(child: Text('Medicine', style: head)),
                SizedBox(width: 70, child: Text('Sold', textAlign: TextAlign.right, style: head)),
                SizedBox(width: 110, child: Text('Back already', textAlign: TextAlign.right, style: head)),
                const SizedBox(width: 24),
                SizedBox(
                  width: 150,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text('Return', style: head),
                    const SizedBox(width: 6),
                    if (sale.anythingLeft)
                      InkWell(onTap: () => _all(sale), child: Text('all', style: TextStyle(fontSize: 14.5, color: Palette.accent))),
                  ]),
                ),
                SizedBox(width: 110, child: Text('UGX', textAlign: TextAlign.right, style: head)),
              ]),
              const Divider(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView(shrinkWrap: true, children: [
                  for (final l in sale.lines) _line(l, f),
                ]),
              ),
              const SizedBox(height: 14),
              const Text('Why is it coming back?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final r in returnReasons)
                  ChoiceChip(
                    label: Text(r),
                    selected: _reason == r,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _reason = r),
                  ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: _note,
                maxLength: 200,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _reason == 'Side effect or reaction'
                      ? 'What happened? Note it on the customer too.'
                      : (_reason == 'Other' ? 'Say why (needed)' : 'Note (optional)'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 24),
          SizedBox(width: 330, child: _money(sale, f, needsManager, approvers)),
        ]),
      ),
      actions: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 15)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep the sale')),
        FilledButton(onPressed: ready && !_busy ? () => _save(sale) : null, child: Text(buttonText)),
      ],
    );
  }

  Widget _line(ReturnableLine l, ReturnFigures f) {
    final q = _qty[l.saleLineId] ?? 0;
    final amount = f.lines.where((x) => x.$1.saleLineId == l.saleLineId).map((x) => x.$3).firstOrNull ?? 0;
    final done = l.left == 0;
    return SizedBox(
      height: 50,
      child: Row(children: [
        Expanded(
          child: Text(l.name,
              overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: done ? Palette.faint : Palette.ink)),
        ),
        SizedBox(width: 96, child: Text(units(l.sold, l.unit), textAlign: TextAlign.right, style: const TextStyle(fontSize: 15))),
        SizedBox(
          width: 110,
          child: Text(l.returned == 0 ? '' : '${l.returned} back', textAlign: TextAlign.right, style: TextStyle(fontSize: 15, color: Palette.quiet)),
        ),
        const SizedBox(width: 24),
        SizedBox(
          width: 150,
          child: done
              ? Center(child: Text('All back', style: TextStyle(fontSize: 15, color: Palette.quiet)))
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(tooltip: 'One less', onPressed: q > 0 ? () => _set(l, q - 1) : null, icon: const Icon(Icons.remove)),
                  SizedBox(
                    width: 44,
                    child: Text('$q', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(tooltip: 'One more', onPressed: q < l.left ? () => _set(l, q + 1) : null, icon: const Icon(Icons.add)),
                ]),
        ),
        SizedBox(
          width: 110,
          child: Text(q == 0 ? '' : shillings(amount), textAlign: TextAlign.right, style: const TextStyle(fontSize: 16)),
        ),
      ]),
    );
  }

  Widget _money(SaleForReturn sale, ReturnFigures f, bool needsManager, List<Person> approvers) {
    Widget row(String label, String value, {bool big = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: big ? 17 : 15.5, fontWeight: big ? FontWeight.w600 : FontWeight.w400))),
            Text(value, style: TextStyle(fontSize: big ? 24 : 15.5, fontWeight: big ? FontWeight.w700 : FontWeight.w500)),
          ]),
        );
    String how() {
      if (f.isEmpty) return '';
      if (f.back.isEmpty) {
        if (f.creditCancelled > 0) return 'It comes off what the customer owes, so no money goes back.';
        if (f.insurerOff > 0) return 'It comes off what ${sale.insurerName} is billed, so no money goes back.';
        return 'Nothing was paid, so no money goes back.';
      }
      if (f.back.length > 1) {
        return 'Give back ${f.back.map((b) => '${shillings(b.$2)} by ${b.$1.label.toLowerCase()}').join(' and ')}.';
      }
      final (m, a) = f.back.single;
      return switch (m) {
        PayMethod.cash => 'Give UGX ${shillings(a)} back from the cash drawer.',
        PayMethod.mobileMoney => 'Send UGX ${shillings(a)} back by mobile money. RxPos Pro records the refund; it does not send the money.',
        PayMethod.card => 'Pay UGX ${shillings(a)} back to the card.',
        PayMethod.credit => '',
      };
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row('Sale total', shillings(sale.total)),
        if (sale.returnedSoFar > 0) row('Returned before', shillings(sale.returnedSoFar)),
        row(f.rest ? 'The rest of the sale' : 'Returning now', shillings(f.amount)),
        if (f.insurerOff > 0) row('Off the ${sale.insurerName} bill', shillings(f.insurerOff)),
        if (f.creditCancelled > 0) row('Credit cancelled', shillings(f.creditCancelled)),
        const Divider(height: 18),
        row('Money back', 'UGX ${shillings(f.moneyBack)}', big: true),
        if (how().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(how(), style: TextStyle(fontSize: 14.5, color: Palette.quiet, height: 1.35)),
        ],
        if (needsManager) ...[
          const Divider(height: 26),
          Text('More than UGX ${shillings(ref.read(settingsProvider).refundApproveAbove)} back needs a manager',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          if (approvers.isEmpty)
            Text('Ask a manager to do this refund.', style: TextStyle(fontSize: 15, color: Palette.bad))
          else ...[
            DropdownButtonFormField<String>(
              initialValue: _approver,
              isDense: true,
              hint: const Text('Manager'),
              decoration: InputDecoration(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
              items: [for (final p in approvers) DropdownMenuItem(value: p.id, child: Text('${p.name} · ${roleLabel(p.role)}'))],
              onChanged: (v) => setState(() => _approver = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _pin,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
              decoration: InputDecoration(isDense: true, hintText: 'Their PIN', border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
            ),
          ],
        ],
      ]),
    );
  }
}
