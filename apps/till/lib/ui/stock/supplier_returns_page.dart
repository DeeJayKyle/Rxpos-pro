import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/stock.dart';
import '../../data/supplier_returns.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// A batch to start a new return with, set by the Expiry page's Return button.
class BatchToReturn extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

final batchToReturnProvider = NotifierProvider<BatchToReturn, String?>(BatchToReturn.new);

/// Where the returns CSV goes: saved in Documents and opened. Tests swap it.
final returnsOutputProvider = Provider<Future<String> Function(String name, String csv)>((ref) => (name, csv) async {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}RxPos Pro exports')..createSync(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsString(csv);
      await launchUrl(Uri.file(file.path));
      return file.path;
    });

/// Stock > Returns to supplier: stock sent back, settled by a credit note or by money back.
class SupplierReturnsPage extends ConsumerStatefulWidget {
  const SupplierReturnsPage({super.key});
  @override
  ConsumerState<SupplierReturnsPage> createState() => _SupplierReturnsPageState();
}

class _SupplierReturnsPageState extends ConsumerState<SupplierReturnsPage> {
  final _search = TextEditingController();
  String? _picked;

  @override
  void initState() {
    super.initState();
    final start = ref.read(batchToReturnProvider);
    if (start != null) {
      Future.microtask(() {
        ref.read(batchToReturnProvider.notifier).set(null);
        if (mounted) _new(startBatch: start);
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _new({String? startBatch}) async {
    final db = ref.read(databaseProvider);
    final book = SupplierReturns(db);
    final today = dayOf(ref.read(clockProvider)());
    final suppliers = Purchasing(db).suppliers();
    final lines = <_Line>[];
    String? supplierId;
    var settled = 'credit';
    var method = 'cash';
    final creditNo = TextEditingController();
    final note = TextEditingController();
    final find = TextEditingController();
    void addBatch(ReturnableBatch b, void Function(void Function()) set) => set(() {
          if (lines.any((l) => l.b.batchId == b.batchId)) return;
          lines.add(_Line(b, SupplierReturns.defaultReason(b, today)));
          supplierId ??= b.supplierId;
          find.clear();
        });
    if (startBatch != null) {
      final b = book.batch(startBatch);
      if (b != null && b.qty > 0) {
        lines.add(_Line(b, SupplierReturns.defaultReason(b, today)));
        supplierId = b.supplierId;
      }
    }
    String? number;
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final matches = find.text.trim().isEmpty ? const <ReturnableBatch>[] : book.batches(query: find.text, limit: 8);
        final total = lines.fold(0, (a, l) => a + l.total);
        return SaveDialog(
          title: 'New return to supplier',
          width: 860,
          saveLabel: 'Save the return',
          onSave: () {
            final out = <SupplierReturnLine>[];
            for (final l in lines) {
              final q = int.tryParse(l.qty.text.trim());
              final c = amountOf(l.credit.text);
              if (q == null) return '${l.b.name}: enter how many go back';
              if (c == null) return '${l.b.name}: enter the credit for each';
              out.add(SupplierReturnLine(batchId: l.b.batchId, qty: q, unitCredit: c, reason: l.reason));
            }
            try {
              number = book.save(ref.read(sessionProvider),
                  supplierId: supplierId, lines: out, settled: settled, creditNoteNo: creditNo.text, refundMethod: method, note: note.text,
                  now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(supplierId),
                  isExpanded: true,
                  initialValue: supplierId,
                  decoration: InputDecoration(labelText: 'Supplier', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  items: [for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.name))],
                  onChanged: (v) => set(() => supplierId = v),
                ),
              ),
              const SizedBox(width: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'credit', label: Text('Credit note')),
                  ButtonSegment(value: 'refund', label: Text('Money back')),
                ],
                selected: {settled},
                onSelectionChanged: (v) => set(() => settled = v.first),
              ),
            ]),
            const SizedBox(height: 10),
            if (settled == 'credit')
              Field('Credit note number', creditNo, hint: 'Optional: what the supplier wrote on their note')
            else
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: method,
                decoration: InputDecoration(
                    labelText: 'The money came back by', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Cash, into the drawer')),
                  DropdownMenuItem(value: 'bank', child: Text('Bank')),
                  DropdownMenuItem(value: 'mobile_money', child: Text('Mobile money')),
                ],
                onChanged: (v) => set(() => method = v ?? method),
              ),
            const SizedBox(height: 14),
            TextField(
              controller: find,
              autofocus: lines.isEmpty,
              decoration: InputDecoration(
                hintText: 'Medicine or batch number, then Enter to add the first',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onChanged: (_) => set(() {}),
              onSubmitted: (_) {
                if (matches.isNotEmpty) addBatch(matches.first, set);
              },
            ),
            for (final b in matches)
              ListTile(
                dense: true,
                title: Text(b.name),
                subtitle: Text('Batch ${b.batchNo.isEmpty ? '(no number)' : b.batchNo} · expires ${expiryLabel(b.expiry)} · ${units(b.qty, b.unit)} in stock'),
                trailing: b.expiredOn(today) ? Tag('Expired', colour: Palette.bad) : null,
                onTap: () => addBatch(b, set),
              ),
            const SizedBox(height: 10),
            if (lines.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('Add the medicines going back. Each line takes stock out of one batch.', style: quietCell),
              ),
            for (var i = 0; i < lines.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Expanded(
                    flex: 3,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(lines[i].b.name, style: strongCell),
                      Text('Batch ${lines[i].b.batchNo.isEmpty ? '(no number)' : lines[i].b.batchNo} · ${expiryLabel(lines[i].b.expiry)} · '
                          '${lines[i].b.qty} in stock', style: quietCell),
                    ]),
                  ),
                  SizedBox(width: 90, child: Field('Qty', lines[i].qty, digits: true)),
                  const SizedBox(width: 8),
                  SizedBox(width: 120, child: Field('Credit each', lines[i].credit, digits: true)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: lines[i].reason,
                      decoration: InputDecoration(labelText: 'Reason', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                      items: [for (final r in supplierReturnReasons) DropdownMenuItem(value: r, child: Text(r))],
                      onChanged: (v) => set(() => lines[i].reason = v ?? lines[i].reason),
                    ),
                  ),
                  SizedBox(width: 100, child: Text(shillings(lines[i].total), textAlign: TextAlign.right, style: strongCell)),
                  IconButton(tooltip: 'Take it out', onPressed: () => set(() => lines.removeAt(i).dispose()), icon: const Icon(Icons.close)),
                ]),
              ),
            if (lines.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: Text(settled == 'credit' ? 'Off what you owe: UGX ${shillings(total)}' : 'Money back: UGX ${shillings(total)}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
            Field('Note', note, hint: 'Optional'),
          ]),
        );
      }),
    );
    for (final l in lines) {
      disposeLater(l.dispose);
    }
    for (final t in [creditNo, note, find]) {
      disposeLater(t.dispose);
    }
    if (number != null && mounted) {
      notify(context, book.doneWords(number!));
      final saved = book.list(query: number!).firstOrNull;
      if (saved != null) setState(() => _picked = saved.id);
    }
  }

  Future<void> _export() async {
    final csv = SupplierReturns(ref.read(databaseProvider)).csv(query: _search.text);
    final stamp = DateFormat('yyyy-MM-dd-HHmm').format(ref.read(clockProvider)());
    final path = await ref.read(returnsOutputProvider)('returns-to-suppliers-$stamp.csv', csv);
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final session = ref.watch(sessionProvider);
    final book = SupplierReturns(ref.watch(databaseProvider));
    final rows = book.list(query: _search.text);
    final picked = rows.where((r) => r.id == _picked).firstOrNull;
    final credited = rows.fold(0, (a, r) => a + r.total);
    final mayReturn = session.can('receive') || session.can('count');
    return PageFrame(
      title: 'Returns to supplier',
      trailing: Row(children: [
        OutlinedButton(onPressed: rows.isEmpty ? null : _export, child: const Text('Export CSV')),
        const SizedBox(width: 10),
        if (mayReturn) FilledButton.icon(onPressed: () => _new(), icon: const Icon(Icons.add), label: const Text('New return')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SearchBox(controller: _search, hint: 'Return, supplier or medicine', autofocus: true, onChanged: (_) => setState(() {})),
          const SizedBox(width: 16),
          Text('${counted(rows.length, 'return')} · UGX ${shillings(credited)} credited or refunded', style: quietCell),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<SupplierReturnRow>(
                cols: [
                  if (picked == null) const Col('Date', width: 110),
                  const Col('Return', width: 130),
                  const Col('Supplier', flex: 2),
                  if (picked == null) const Col('Items', flex: 3),
                  if (picked == null) const Col('Settled by', flex: 2),
                  const Col('Value', width: 120, right: true),
                ],
                rows: rows,
                selected: (r) => r.id == _picked,
                onTap: (r) => setState(() => _picked = _picked == r.id ? null : r.id),
                emptyIcon: Icons.assignment_return_outlined,
                emptyAction: mayReturn ? OutlinedButton.icon(onPressed: () => _new(), icon: const Icon(Icons.add), label: const Text('New return')) : null,
                empty: 'No returns yet. Expired, damaged or wrong stock goes back here, with a credit note or money back.',
                cells: (r) => [
                  if (picked == null) cellText(DateFormat('d MMM yyyy').format(r.at), style: quietCell),
                  cellText(r.number),
                  cellText(r.supplier, style: strongCell),
                  if (picked == null) cellText(r.itemsShort, style: quietCell),
                  if (picked == null) Tag(r.settled == 'credit' ? r.settledWords : 'Refund', colour: r.settled == 'credit' ? Palette.accent : Palette.good),
                  cellText(shillings(r.total), right: true, style: strongCell),
                ],
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 560,
              child: picked == null ? const SizedBox() : _Detail(r: picked, lines: book.lines(picked.id), onClose: () => setState(() => _picked = null)),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Line {
  _Line(this.b, this.reason)
      : qty = TextEditingController(text: '${b.qty}'),
        credit = TextEditingController(text: '${b.cost}');
  final ReturnableBatch b;
  final TextEditingController qty;
  final TextEditingController credit;
  String reason;

  int get total => (int.tryParse(qty.text.trim()) ?? 0) * (amountOf(credit.text) ?? 0);

  void dispose() {
    qty.dispose();
    credit.dispose();
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.r, required this.lines, required this.onClose});
  final SupplierReturnRow r;
  final List<SupplierReturnDetailLine> lines;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Return ${r.number}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
          IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close)),
        ]),
        Text('${r.supplier} · ${DateFormat('d MMM yyyy, HH:mm').format(r.at)} · by ${r.user}', style: quietCell),
        const SizedBox(height: 12),
        FigureRow([
          Figure(r.settled == 'credit' ? 'Off what you owe' : 'Money back', shillings(r.total), tone: Palette.good),
          Figure(r.settled == 'credit' ? 'Credit note' : 'Refund', r.settled == 'credit' ? (r.creditNoteNo.isEmpty ? 'Waiting' : r.creditNoteNo) : methodWords(r.refundMethod)),
        ]),
        const SizedBox(height: 14),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${units(l.qty, l.unit)} · ${l.name}', style: const TextStyle(fontSize: 15.5)),
                  Text('Batch ${l.batchNo.isEmpty ? '(no number)' : l.batchNo} · ${expiryLabel(l.expiry)} · ${l.reason}', style: quietCell),
                ]),
              ),
              Text(shillings(l.total), style: strongCell),
            ]),
          ),
        if (r.note.isNotEmpty) ...[const SizedBox(height: 10), Text(r.note, style: const TextStyle(fontSize: 15))],
      ]);
}
