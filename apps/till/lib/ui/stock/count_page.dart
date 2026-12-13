import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'receive_page.dart' show readExpiry;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Stock > Stock count: count shelves while selling goes on. Each batch keeps the system figure from the moment it was
/// counted, so only the difference is posted, however much is sold meanwhile.
class CountPage extends ConsumerStatefulWidget {
  const CountPage({super.key});
  @override
  ConsumerState<CountPage> createState() => _CountPageState();
}

class _CountPageState extends ConsumerState<CountPage> {
  final _search = TextEditingController();
  final _name = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  StockControl get _control => StockControl(ref.read(databaseProvider));
  void _say(String t) => notify(context, t);
  void _done() => ref.read(dataVersionProvider.notifier).bump();

  void _start() {
    try {
      _control.startCount(ref.read(sessionProvider), name: _name.text, now: ref.read(clockProvider)());
      _name.clear();
      _done();
    } on StockRefused catch (e) {
      _say(e.message);
    }
  }

  Future<void> _post(CountRow c, List<CountLine> lines) async {
    var zero = false;
    final changed = lines.where((l) => l.diff != 0).toList();
    final value = changed.fold(0, (a, l) => a + l.diff * l.cost);
    final ok = await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Post ${c.number}?'),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${lines.length} batches counted, ${changed.length} differ from the system. '
                  'Stock moves by ${value < 0 ? 'UGX ${shillings(-value)} less' : 'UGX ${shillings(value)} more'} at cost.',
                  style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: zero,
                onChanged: (v) => set(() => zero = v ?? false),
                title: const Text('Set batches of these medicines that nobody counted to nought'),
                subtitle: const Text('Use this when the whole shelf was counted and anything not found is gone.'),
              ),
              Text('A posted count cannot be undone. A later mistake is put right with an adjustment.',
                  style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep counting')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Post the count')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final s = _control.post(ref.read(sessionProvider), c.id, zeroUncounted: zero, now: ref.read(clockProvider)());
      _done();
      _say('${c.number} posted: ${s['changed']} batches changed');
    } on StockRefused catch (e) {
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final control = StockControl(ref.watch(databaseProvider));
    final open = control.openCount();
    return PageFrame(
      title: 'Stock count',
      trailing: open == null
          ? Row(children: [
              SizedBox(width: 280, child: Field('Name', _name, hint: 'e.g. Shelf A or Antibiotics')),
              const SizedBox(width: 10),
              Padding(padding: const EdgeInsets.only(bottom: 12), child: FilledButton(onPressed: _start, child: const Text('Start a count'))),
            ])
          : Row(children: [
              Text('${open.number} · ${open.name}', style: const TextStyle(fontSize: 16.5)),
              const SizedBox(width: 16),
              TextButton(
                style: dangerText(),
                onPressed: () async {
                  if (!await confirmDanger(context,
                      title: 'Cancel the count?',
                      body: 'Everything counted so far is thrown away. Stock stays as it was before the count.',
                      action: 'Cancel the count')) {
                    return;
                  }
                  if (!context.mounted) return;
                  try {
                    control.cancelCount(ref.read(sessionProvider), open.id, now: ref.read(clockProvider)());
                    _done();
                  } on StockRefused catch (e) {
                    _say(e.message);
                  }
                },
                child: const Text('Cancel the count'),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _post(open, control.lines(open.id)), child: const Text('Post the count')),
            ]),
      child: open == null ? _History(counts: control.counts()) : _Counting(count: open, search: _search, onChanged: () => setState(() {})),
    );
  }
}

class _Counting extends ConsumerWidget {
  const _Counting({required this.count, required this.search, required this.onChanged});
  final CountRow count;
  final TextEditingController search;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    final meds = Medicines(db);
    final control = StockControl(db);
    final lines = control.lines(count.id);
    final counted = {for (final l in lines) l.batchId: l};
    final found = search.text.trim().length < 2 ? <ProductRow>[] : meds.list(query: search.text).take(6).toList();
    final session = ref.watch(sessionProvider);
    final now = ref.watch(clockProvider);
    final value = lines.fold(0, (a, l) => a + l.diff * l.cost);
    void enter(String batchId, String text) {
      final n = int.tryParse(text.trim());
      if (n == null) return;
      try {
        control.enter(session, count.id, batchId, n, now: now());
        ref.read(dataVersionProvider.notifier).bump();
      } on StockRefused catch (e) {
        notify(context, e.message, problem: true);
      }
    }

    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 470,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchBox(controller: search, hint: 'Find a medicine to count', width: 470, autofocus: true, onChanged: (_) => onChanged()),
          const SizedBox(height: 10),
          if (count.blind)
            Text('Blind count: the system figure stays hidden until the count is posted.', style: quietCell),
          Expanded(
            child: ListView(children: [
              for (final p in found) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Row(children: [
                    Expanded(child: cellText(p.name, style: strongCell)),
                    TextButton(
                      onPressed: () => _foundBatch(context, ref, count.id, p),
                      child: const Text('Batch not listed'),
                    ),
                  ]),
                ),
                for (final b in meds.batches(p.id, withEmpty: true).where((b) => b.qty != 0 || counted.containsKey(b.id)))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Expanded(
                        child: cellText('${b.batchNo.isEmpty ? 'No number' : b.batchNo} · '
                            '${b.expiry == null ? 'no expiry' : DateFormat('MMM yyyy').format(DateTime.parse(b.expiry!))}'
                            '${count.blind ? '' : ' · system ${b.qty}'}'),
                      ),
                      SizedBox(
                        width: 110,
                        child: TextFormField(
                          key: ValueKey('${b.id}-${counted[b.id]?.counted}'),
                          initialValue: counted[b.id]?.counted.toString() ?? '',
                          keyboardType: TextInputType.number,
                          onFieldSubmitted: (t) => enter(b.id, t),
                          decoration: InputDecoration(
                              isDense: true, hintText: 'Counted', border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
                        ),
                      ),
                    ]),
                  ),
              ],
              if (found.isEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 30),
                  child: Text('Type a name or scan a barcode, then type what is on the shelf for each batch and press Enter.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
                ),
            ]),
          ),
        ]),
      ),
      const SizedBox(width: 24),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FigureRow([
            Figure('Batches counted', '${lines.length}'),
            Figure('Differ', '${lines.where((l) => l.diff != 0).length}'),
            Figure('Difference at cost', count.blind ? 'Hidden' : (value < 0 ? '-${shillings(-value)}' : shillings(value)),
                tone: !count.blind && value < 0 ? Palette.bad : null),
          ]),
          const SizedBox(height: 12),
          Expanded(
            child: RowList<CountLine>(
              sortable: false,
              cols: const [Col('Medicine', flex: 2), Col('Batch', width: 120), Col('Counted', width: 90, right: true),
                Col('System', width: 90, right: true), Col('Difference', width: 100, right: true), Col('', width: 48)],
              rows: lines,
              emptyIcon: Icons.fact_check_outlined,
              empty: 'Nothing counted yet',
              cells: (l) => [
                cellText(l.name, style: strongCell),
                cellText(l.batchNo.isEmpty ? '–' : l.batchNo),
                cellText('${l.counted}', right: true, style: strongCell),
                cellText(count.blind ? '?' : '${l.systemQty}', right: true, style: quietCell),
                cellText(count.blind ? '' : (l.diff > 0 ? '+${l.diff}' : '${l.diff}'), right: true,
                    style: TextStyle(fontSize: 15.5, color: l.diff < 0 ? Palette.bad : (l.diff > 0 ? Palette.good : Palette.quiet))),
                IconButton(
                  tooltip: 'Take this line out of the count',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    control.clearLine(count.id, l.batchId);
                    ref.read(dataVersionProvider.notifier).bump();
                  },
                ),
              ],
            ),
          ),
        ]),
      ),
    ]);
  }

  Future<void> _foundBatch(BuildContext context, WidgetRef ref, String countId, ProductRow p) async {
    final batch = TextEditingController();
    final expiry = TextEditingController();
    final qty = TextEditingController();
    await showGlass<bool>(
      context: context,
      builder: (c) => SaveDialog(
        title: 'A batch of ${p.name} not on the system',
        saveLabel: 'Add to the count',
        onSave: () {
          final n = int.tryParse(qty.text.trim());
          if (n == null) return 'Enter how many were found';
          final exp = readExpiry(expiry.text);
          if (exp == null) return 'Enter the expiry, like 06/2028';
          try {
            StockControl(ref.read(databaseProvider))
                .foundBatch(ref.read(sessionProvider), countId, productId: p.id, batchNo: batch.text, expiry: exp, counted: n, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StockRefused catch (e) {
            return e.message;
          }
        },
        body: Column(children: [
          Field('Batch number', batch, autofocus: true),
          Field('Expiry', expiry, hint: 'MM/YYYY'),
          Field('How many on the shelf', qty, digits: true),
        ]),
      ),
    );
    for (final t in [batch, expiry, qty]) {
      disposeLater(t.dispose);
    }
  }
}

class _History extends StatelessWidget {
  const _History({required this.counts});
  final List<CountRow> counts;
  @override
  Widget build(BuildContext context) {
    final date = DateFormat('d MMM yyyy, HH:mm');
    return RowList<CountRow>(
      cols: const [Col('Count', width: 140), Col('Name', flex: 2), Col('Started', width: 170), Col('By', width: 120),
        Col('Batches', width: 80, right: true), Col('Result', flex: 2, right: true)],
      rows: counts,
      emptyIcon: Icons.fact_check_outlined,
      empty: 'No counts yet. Start one above: selling can go on while you count.',
      cells: (c) {
        var result = c.status == 'cancelled' ? 'Cancelled' : 'Open';
        if (c.status == 'posted' && c.summary.isNotEmpty) {
          final s = jsonDecode(c.summary) as Map<String, Object?>;
          final v = (s['value'] as int?) ?? 0;
          result = '${s['changed']} changed · ${v < 0 ? 'UGX ${shillings(-v)} less' : 'UGX ${shillings(v)} more'}';
        }
        return [
          cellText(c.number, style: strongCell),
          cellText(c.name),
          cellText(date.format(c.startedAt)),
          cellText(c.startedBy),
          cellText('${c.lines}', right: true),
          cellText(result, right: true, style: c.status == 'posted' ? cellStyle : quietCell),
        ];
      },
    );
  }
}
