import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/deliveries.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/medicine_finder.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import 'receive_page.dart' show readExpiry;

/// One past delivery, as it stands after any corrections, with the way to correct it.
Future<void> showDelivery(BuildContext context, String purchaseId) =>
    showGlass<void>(context: context, builder: (_) => DeliveryDialog(purchaseId: purchaseId));

class DeliveryDialog extends ConsumerStatefulWidget {
  const DeliveryDialog({super.key, required this.purchaseId});
  final String purchaseId;
  @override
  ConsumerState<DeliveryDialog> createState() => _DeliveryDialogState();
}

/// A line being corrected: the fields as typed, compared with the line as it stands when saving.
class _Edit {
  _Edit(this.line)
      : productId = line?.productId,
        name = line?.name ?? '',
        packs = TextEditingController(text: line == null ? '' : '${line.packs}'),
        size = TextEditingController(text: line == null ? '1' : '${line.packSize}'),
        total = TextEditingController(text: line == null ? '' : '${line.total}'),
        batch = TextEditingController(text: line?.batchNo ?? ''),
        expiry = TextEditingController(text: line?.expiry ?? '');
  final DeliveryLineNow? line; // null for a line being added
  String? productId;
  String name;
  bool remove = false;
  final TextEditingController packs, size, total, batch, expiry;

  void dispose() {
    for (final c in [packs, size, total, batch, expiry]) {
      c.dispose();
    }
  }

  /// The fix this edit asks for, or null when it changes nothing.
  LineFix? fix() {
    final l = line;
    int? n(TextEditingController c) => int.tryParse(c.text.replaceAll(',', '').trim());
    // Typed as on the receive screen (06/2028, 30/06/2028 or 2028-06-30); kept as typed when it cannot be read, so the
    // check that follows names the problem.
    final ex = readExpiry(expiry.text) ?? expiry.text.trim();
    if (l == null) {
      return LineFix(productId: productId, packs: n(packs), packSize: n(size), total: n(total), batchNo: batch.text.trim(), expiry: ex);
    }
    if (remove) return LineFix.remove(l.key);
    final f = LineFix(
      key: l.key,
      productId: productId == l.productId ? null : productId,
      packs: n(packs) == l.packs ? null : n(packs) ?? -1,
      packSize: n(size) == l.packSize ? null : n(size) ?? 0,
      total: n(total) == l.total ? null : n(total) ?? -1,
      batchNo: batch.text.trim() == l.batchNo ? null : batch.text.trim(),
      expiry: ex == (l.expiry ?? '') ? null : ex,
    );
    final same = f.productId == null && f.packs == null && f.packSize == null && f.total == null && f.batchNo == null && f.expiry == null;
    return same ? null : f;
  }
}

class _DeliveryDialogState extends ConsumerState<DeliveryDialog> {
  List<_Edit>? _edits; // set while correcting
  final _reason = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    for (final e in _edits ?? const <_Edit>[]) {
      e.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  void _start(DeliveryDetail d) => setState(() {
        _edits = [for (final l in d.lines) if (!l.removed) _Edit(l)];
        _problem = null;
      });

  Future<void> _pick(_Edit e) async {
    final picked = await showGlass<ProductRow>(
      context: context,
      builder: (c) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SizedBox(height: 460, child: MedicineFinder(onPick: (p) => Navigator.pop(c, p))),
        ),
      ),
    );
    if (picked != null) {
      setState(() {
        e.productId = picked.id;
        e.name = picked.name;
      });
    }
  }

  void _save(DeliveryDetail d) {
    final fixes = [for (final e in _edits!) ?e.fix()];
    try {
      final (_, number) = Deliveries(ref.read(databaseProvider))
          .correct(ref.read(sessionProvider), d.id, fixes, reason: _reason.text, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      for (final e in _edits!) {
        e.dispose();
      }
      setState(() {
        _edits = null;
        _reason.clear();
        _problem = null;
      });
      notify(context, 'Delivery ${d.number} corrected on $number');
    } on StockRefused catch (e) {
      setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final d = Deliveries(ref.watch(databaseProvider)).detail(widget.purchaseId);
    if (d == null) return const AlertDialog(content: Text('That delivery is not on this till'));
    final date = DateFormat('d MMM yyyy, HH:mm');
    final edits = _edits;
    final canCorrect = ref.watch(sessionProvider).can('receive') && ref.watch(sessionProvider).can('stock_edit');
    return Dialog(
      insetPadding: const EdgeInsets.all(32),
      child: SizedBox(
        width: 1040,
        height: 640,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${d.number} · ${d.supplier}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    'Received ${date.format(d.at)}${d.invoiceNo.isEmpty ? '' : ' · invoice ${d.invoiceNo} of ${d.invoiceDate}'}'
                    '${d.total != d.receivedTotal ? ' · UGX ${shillings(d.receivedTotal)} when received' : ''}',
                    style: TextStyle(fontSize: 14, color: Palette.quiet),
                  ),
                ]),
              ),
              Text('UGX ${shillings(d.total)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 16),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.normal,
                child: edits == null ? _lines(d) : _editor(d, edits),
              ),
            ),
            if (edits == null && d.corrections.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('Corrections', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              for (final c in d.corrections)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${c.number} · ${DateFormat('d MMM, HH:mm').format(c.at)} · ${c.user} · '
                    '${c.totalChange == 0 ? 'total unchanged' : 'total ${c.totalChange > 0 ? 'up' : 'down'} UGX ${shillings(c.totalChange.abs())}'} · ${c.reason}',
                    style: TextStyle(fontSize: 13.5, color: Palette.quiet),
                  ),
                ),
            ],
            if (_problem != null)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(_problem!, style: TextStyle(fontSize: 14, color: Palette.bad))),
            const SizedBox(height: 14),
            Row(children: [
              if (edits != null) ...[
                SizedBox(width: 420, child: Field('Why it is being corrected', _reason, hint: 'Such as: invoice said 10 boxes, 8 came')),
                const Spacer(),
                TextButton(onPressed: () => setState(() => _edits = null), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton(onPressed: () => _save(d), child: const Text('Save the correction')),
              ] else ...[
                if (canCorrect) OutlinedButton.icon(onPressed: () => _start(d), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Correct this delivery')),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
              ],
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _lines(DeliveryDetail d) => RowList<DeliveryLineNow>(
        key: const ValueKey('lines'),
        cols: const [
          Col('Medicine', flex: 3),
          Col('Batch', width: 120),
          Col('Expiry', width: 110),
          Col('Units', width: 80, right: true),
          Col('Cost', width: 110, right: true),
          Col('Unit cost', width: 90, right: true),
          Col('In stock', width: 80, right: true),
        ],
        rows: d.lines,
        rowHeight: 44,
        cells: (l) => [
          Row(children: [
            Flexible(child: cellText(l.name, style: l.removed ? TextStyle(fontSize: 14.5, color: Palette.faint, decoration: TextDecoration.lineThrough) : cellStyle)),
            if (l.corrected) ...[const SizedBox(width: 6), Tag(l.removed ? 'Taken off' : 'Corrected', colour: Palette.amber)],
          ]),
          cellText(l.batchNo.isEmpty ? '–' : l.batchNo, style: quietCell),
          cellText(l.expiry ?? '', style: quietCell),
          cellText(l.removed ? '0' : (l.packSize > 1 ? '${l.packs} × ${l.packSize}' : '${l.qty}'), right: true),
          cellText(shillings(l.total), right: true),
          cellText(l.removed ? '' : shillings(l.unitCost), right: true, style: quietCell),
          cellText(l.removed ? '' : '${l.held}', right: true, style: quietCell),
        ],
      );

  Widget _editor(DeliveryDetail d, List<_Edit> edits) {
    InputDecoration deco(String label) => InputDecoration(labelText: label, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)));
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return ListView(key: const ValueKey('edit'), children: [
      for (final e in edits)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Opacity(
            opacity: e.remove ? 0.45 : 1,
            child: Row(children: [
              Expanded(
                flex: 3,
                child: InkWell(
                  onTap: e.remove ? null : () => _pick(e),
                  child: InputDecorator(
                    decoration: deco(e.line == null ? 'Medicine (added line)' : 'Medicine'),
                    child: Text(e.name.isEmpty ? 'Pick the medicine' : e.name, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, color: e.productId != e.line?.productId && e.line != null ? Palette.accent : null)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(width: 80, child: TextField(controller: e.packs, enabled: !e.remove, inputFormatters: digits, decoration: deco('Packs'))),
              const SizedBox(width: 8),
              SizedBox(width: 70, child: TextField(controller: e.size, enabled: !e.remove, inputFormatters: digits, decoration: deco('Per pack'))),
              const SizedBox(width: 8),
              SizedBox(width: 110, child: TextField(controller: e.total, enabled: !e.remove, inputFormatters: digits, decoration: deco('Line cost'))),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: TextField(controller: e.batch, enabled: !e.remove, decoration: deco('Batch'))),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: TextField(controller: e.expiry, enabled: !e.remove, decoration: deco('Expiry'))),
              const SizedBox(width: 8),
              SizedBox(
                width: 100,
                child: e.line == null
                    ? TextButton(onPressed: () => setState(() {
                          edits.remove(e);
                          e.dispose();
                        }), child: const Text('Drop'))
                    : TextButton(onPressed: () => setState(() => e.remove = !e.remove), child: Text(e.remove ? 'Keep it' : 'Take off')),
              ),
            ]),
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () async {
            final e = _Edit(null);
            setState(() => edits.add(e));
            await _pick(e);
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add a line that was left off'),
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Only the difference moves stock. Units already sold are never taken back, so a line can only come down by what its batch '
        'still holds. Today is ${dayShown(dayOf(ref.read(clockProvider)()))}.',
        style: TextStyle(fontSize: 13, color: Palette.quiet),
      ),
    ]);
  }
}

/// Medicines bought from more than one supplier, with each one's latest price.
class SupplierPricesView extends ConsumerStatefulWidget {
  const SupplierPricesView({super.key});
  @override
  ConsumerState<SupplierPricesView> createState() => _SupplierPricesViewState();
}

class _SupplierPricesViewState extends ConsumerState<SupplierPricesView> {
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final rows = Deliveries(ref.watch(databaseProvider)).supplierPrices(query: _search.text.trim());
    final date = DateFormat('d MMM');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        SearchBox(controller: _search, hint: 'Medicine', onChanged: (_) => setState(() {})),
        const SizedBox(width: 16),
        Expanded(
          child: Text('The last price each supplier charged a unit, cheapest first. A gap of 10% or more is marked.',
              style: TextStyle(fontSize: 14, color: Palette.quiet)),
        ),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: RowList<SupplierPrices>(
          cols: const [Col('Medicine', flex: 2), Col('Cheapest', flex: 2), Col('Others', flex: 4), Col('Gap', width: 80, right: true)],
          rows: rows,
          rowHeight: 48,
          empty: 'No medicine has come from more than one supplier yet',
          cells: (r) => [
            cellText(r.name, style: strongCell),
            cellText('${r.prices.first.$1} · ${shillings(r.prices.first.$2)}'),
            cellText([for (final p in r.prices.skip(1)) '${p.$1} ${shillings(p.$2)} (${date.format(p.$3)})'].join(' · '), style: quietCell),
            r.gapPct >= 10 ? Align(alignment: Alignment.centerRight, child: Tag('${r.gapPct}%', colour: Palette.amber)) : cellText('${r.gapPct}%', right: true),
          ],
        ),
      ),
    ]);
  }
}
