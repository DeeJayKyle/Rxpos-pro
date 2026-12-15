import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/drug_class.dart';
import '../../data/shelves.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'receive_page.dart' show readExpiry;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/manager_pin.dart';
import '../widgets/common.dart';
import '../screen_size.dart';
import '../widgets/camera_scan.dart';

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
  final _size = TextEditingController(text: '20');
  bool _blind = true;
  String _scope = 'all';
  String? _pick; // the shelf or formulation

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    _size.dispose();
    super.dispose();
  }

  StockControl get _control => StockControl(ref.read(databaseProvider));
  void _say(String t) => notify(context, t);
  void _done() => ref.read(dataVersionProvider.notifier).bump();

  void _start() {
    try {
      final choices = _control.countChoices();
      final pick = _pick ?? (_scope == 'shelf' ? choices.shelves.firstOrNull : _scope == 'form' ? choices.forms.firstOrNull : null);
      _control.startCount(ref.read(sessionProvider), name: _name.text, blind: _blind, now: ref.read(clockProvider)(),
          scope: CountScope(_scope, pick: pick, size: int.tryParse(_size.text.trim()) ?? 20));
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
              Text('${lines.length} batches counted, ${changed.length} ${changed.length == 1 ? 'differs' : 'differ'} from the system. '
                  'Stock moves by ${value < 0 ? 'UGX ${shillings(-value)} less' : 'UGX ${shillings(value)} more'} at cost.',
                  style: const TextStyle(fontSize: 16)),
              if (c.blind && changed.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('The system figures, now the counting is done:', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: SingleChildScrollView(
                    child: Column(children: [
                      for (final l in changed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(children: [
                            Expanded(child: Text('${l.name}${l.batchNo.isEmpty ? '' : ' · ${l.batchNo}'}', overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14.5))),
                            SizedBox(width: 150, child: Text('counted ${l.counted}, system ${l.expected}', textAlign: TextAlign.right,
                                style: TextStyle(fontSize: 14, color: Palette.quiet))),
                            SizedBox(width: 60, child: Text(l.diff > 0 ? '+${l.diff}' : '${l.diff}', textAlign: TextAlign.right,
                                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: l.diff < 0 ? Palette.bad : Palette.good))),
                          ]),
                        ),
                    ]),
                  ),
                ),
              ],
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
    if (ok != true || !mounted) return;
    final session = ref.read(sessionProvider);
    String? post({String? approverId, String? pin}) {
      try {
        final s = _control.post(session, c.id, zeroUncounted: zero, now: ref.read(clockProvider)(), approverId: approverId, approverPin: pin);
        _done();
        _say('${c.number} posted: ${s['changed']} batches changed');
        return null;
      } on StockRefused catch (e) {
        return e.message;
      }
    }

    // A line losing more than the limit is refused until a manager approves it with their PIN.
    final problem = post();
    if (problem == null || !mounted) return;
    if (!problem.contains('a manager must approve')) {
      _say(problem);
      return;
    }
    await withManagerPin(context,
        title: 'A manager must approve this count',
        why: '$problem. Recount the line first if unsure.',
        approvers: _control.approvers(session.userId),
        action: 'Approve and post',
        attempt: (id, pin) => post(approverId: id, pin: pin));
  }

  /// RxPOS's choice of what to count: everything, a shelf, a formulation, expiring stock, the highest value items, a
  /// random spot check, or scan as you go.
  Widget _scopePicker() {
    final choices = _control.countChoices();
    const words = {
      'all': 'Full stock take', 'shelf': 'One shelf', 'form': 'One formulation', 'expiring': 'Expiring stock',
      'value': 'Highest value items', 'random': 'Random spot check', 'empty': 'Scan as you go',
    };
    final list = _scope == 'shelf' ? choices.shelves : choices.forms;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      DropdownButton<String>(
        key: const Key('count-scope'),
        value: _scope,
        items: [
          for (final k in CountScope.kinds)
            if ((k != 'shelf' || choices.shelves.isNotEmpty) && (k != 'form' || choices.forms.isNotEmpty))
              DropdownMenuItem(value: k, child: Text(words[k]!)),
        ],
        onChanged: (v) => setState(() {
          _scope = v ?? _scope;
          _pick = null;
        }),
      ),
      if (_scope == 'shelf' || _scope == 'form') ...[
        const SizedBox(width: 8),
        DropdownButton<String>(
          key: const Key('count-pick'),
          value: list.contains(_pick) ? _pick : list.firstOrNull,
          items: [for (final x in list) DropdownMenuItem(value: x, child: Text(x))],
          onChanged: (v) => setState(() => _pick = v),
        ),
      ],
      if (_scope == 'value' || _scope == 'random') ...[
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: TextField(
            key: const Key('count-size'),
            controller: _size,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(isDense: true, labelText: 'How many'),
          ),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final control = StockControl(ref.watch(databaseProvider));
    final open = control.openCount();
    return PageFrame(
      title: 'Stock Count',
      trailing: open == null
          ? Row(children: [
              SizedBox(width: 220, child: Field('Name', _name, hint: 'e.g. Shelf A or Antibiotics')),
              const SizedBox(width: 12),
              Padding(padding: const EdgeInsets.only(bottom: 12), child: _scopePicker()),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Tooltip(
                  message: 'Counters do not see the system figure until the count is posted, so they count what is there',
                  child: Row(children: [
                    Switch(value: _blind, onChanged: (v) => setState(() => _blind = v)),
                    const SizedBox(width: 6),
                    const Text('Blind count', style: TextStyle(fontSize: 15.5)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Padding(padding: const EdgeInsets.only(bottom: 12), child: FilledButton(onPressed: _start, child: const Text('Start a count'))),
            ])
          : Row(children: [
              Text('${open.number} · ${open.name}${open.scopeLabel.isEmpty ? '' : ' · ${open.scopeLabel}'}', style: const TextStyle(fontSize: 16.5)),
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
              if (ref.watch(sessionProvider).can('stock_adjust'))
                FilledButton(onPressed: () => _post(open, control.lines(open.id)), child: const Text('Post the count'))
              else
                const Tooltip(message: 'Someone who may correct stock posts the count', child: FilledButton(onPressed: null, child: Text('Post the count'))),
            ]),
      child: open == null ? _History(counts: control.counts()) : _Counting(count: open, search: _search, onChanged: () => setState(() {})),
    );
  }
}

class _Counting extends ConsumerStatefulWidget {
  const _Counting({required this.count, required this.search, required this.onChanged});
  final CountRow count;
  final TextEditingController search;
  final VoidCallback onChanged;
  @override
  ConsumerState<_Counting> createState() => _CountingState();
}

class _CountingState extends ConsumerState<_Counting> {
  late bool _byShelf = widget.count.scope != 'empty'; // scan as you go starts on Find
  String? _shelf; // shelf key; null: the first not yet done
  String _by = recall<String>('count.by', 'shelf'); // walk the count by shelf, or by class, area or form (batch 59)

  CountRow get count => widget.count;
  TextEditingController get search => widget.search;

  void _enter(String batchId, String text) {
    final n = int.tryParse(text.trim());
    if (n == null) return;
    try {
      StockControl(ref.read(databaseProvider)).enter(ref.read(sessionProvider), count.id, batchId, n, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  /// One batch to count: its number and expiry (and the system figure unless blind), and a box for what is there.
  Widget _batch(String id, String batchNo, String? expiry, int qty, Map<String, CountLine> counted) {
    final done = counted[id];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Icon(done == null ? Icons.radio_button_unchecked : Icons.check_circle, size: 18, color: done == null ? Palette.line : Palette.good),
        const SizedBox(width: 8),
        Expanded(
          child: cellText('${batchNo.isEmpty ? 'No number' : batchNo} · '
              '${expiry == null ? 'no expiry' : DateFormat('MMM yyyy').format(DateTime.parse(expiry))}'
              '${count.blind ? '' : ' · system $qty'}'),
        ),
        SizedBox(
          width: 110,
          child: TextFormField(
            key: ValueKey('$id-${done?.counted}'),
            initialValue: done?.counted.toString() ?? '',
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            onFieldSubmitted: (t) => _enter(id, t),
            decoration: InputDecoration(isDense: true, hintText: 'Counted', border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
          ),
        ),
      ]),
    );
  }

  Widget _medicineHead(String name, VoidCallback notListed) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Row(children: [
          Expanded(child: cellText(name, style: strongCell)),
          TextButton(onPressed: notListed, child: const Text('Batch not listed')),
        ]),
      );

  static String _place(CountShelf x) => x.isShelf && x.key.isNotEmpty ? 'Shelf ${x.label}' : x.label;

  Widget _shelves(List<CountShelf> shelves, Map<String, CountLine> counted) {
    if (shelves.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 30),
        child: Text('No stock to count.', textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
      );
    }
    final at = shelves.indexWhere((x) => x.key == _shelf);
    final i = at >= 0 ? at : (shelves.indexWhere((x) => !x.done) < 0 ? 0 : shelves.indexWhere((x) => !x.done));
    final shelf = shelves[i];
    _shelf ??= shelf.key; // stay on this shelf as it fills up, until Next is pressed
    final total = shelves.fold(0, (a, x) => a + x.batches);
    final done = shelves.fold(0, (a, x) => a + x.counted);
    final shelvesDone = shelves.where((x) => x.done).length;
    void go(int n) => setState(() => _shelf = shelves[n].key);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(tooltip: _by == 'shelf' ? 'Shelf before' : 'Group before', onPressed: i == 0 ? null : () => go(i - 1), icon: const Icon(Icons.chevron_left)),
        Expanded(
          child: DropdownButton<int>(
            isExpanded: true,
            value: i,
            items: [
              for (final (n, x) in shelves.indexed)
                DropdownMenuItem(
                  value: n,
                  child: Row(children: [
                    Icon(x.done ? Icons.check_circle : Icons.shelves, size: 18, color: x.done ? Palette.good : Palette.quiet),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_place(x), style: const TextStyle(fontSize: 15.5))),
                    Text('${x.counted} of ${x.batches}', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                  ]),
                ),
            ],
            onChanged: (n) => n == null ? null : go(n),
          ),
        ),
        IconButton(tooltip: _by == 'shelf' ? 'Next shelf' : 'Next group', onPressed: i == shelves.length - 1 ? null : () => go(i + 1), icon: const Icon(Icons.chevron_right)),
      ]),
      const SizedBox(height: 6),
      Semantics(
        label: 'Progress: $done of $total batches counted',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 8, backgroundColor: Palette.line, color: Palette.good),
        ),
      ),
      const SizedBox(height: 4),
      // the way on sits beside the progress, so it is in view however long the shelf is
      Row(children: [
        Expanded(
          child: Text('$done of $total batches counted · $shelvesDone of ${shelves.length} shelves done',
              style: TextStyle(fontSize: 14, color: Palette.quiet)),
        ),
        if (shelf.done && i < shelves.length - 1)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: FilledButton.icon(
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: Text('Next: ${shelves[i + 1].isShelf && shelves[i + 1].key.isNotEmpty ? 'shelf ${shelves[i + 1].label}' : shelves[i + 1].label}'),
              onPressed: () => go(i + 1),
            ),
          ),
      ]),
      Expanded(
        child: ListView(children: [
          for (final m in shelf.medicines) ...[
            _medicineHead(m.name, () => _foundBatch(context, ref, count.id, m.id, m.name)),
            for (final b in m.batches) _batch(b.id, b.batchNo, b.expiry, b.qty, counted),
          ],
          const SizedBox(height: 14),
          if (shelvesDone == shelves.length)
            Text('Every shelf is counted. Post the count when you are ready.', style: TextStyle(fontSize: 15, color: Palette.good)),
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final meds = Medicines(db);
    final control = StockControl(db);
    final lines = control.lines(count.id);
    final counted = {for (final l in lines) l.batchId: l};
    final found = search.text.trim().length < 2 ? <ProductRow>[] : meds.list(query: search.text).take(6).toList();
    final value = lines.fold(0, (a, l) => a + l.diff * l.cost);

    return Panes(labels: const ['Count', 'So far'], crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 470,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Segments(child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(_by == 'shelf' ? 'Shelf by shelf' : 'Group by group'), icon: const Icon(Icons.shelves)),
              const ButtonSegment(value: false, label: Text('Find a medicine'), icon: Icon(Icons.search)),
            ],
            selected: {_byShelf},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _byShelf = v.first),
          )),
          const SizedBox(height: 10),
          if (count.blind)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('Blind count: the system figures stay hidden until the count is posted.', style: quietCell),
            ),
          Expanded(
            child: _byShelf
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Text('Go by', style: TextStyle(fontSize: 15, color: Palette.quiet)),
                      const SizedBox(width: 10),
                      DropdownButton<String>(
                        key: const Key('count-by'),
                        value: _by,
                        underline: const SizedBox(),
                        items: [
                          for (final (k, label) in medicineOrders)
                            if (k != 'name') DropdownMenuItem(value: k, child: Text(label)),
                        ],
                        onChanged: (v) => setState(() {
                          _by = keep('count.by', v ?? 'shelf');
                          _shelf = null;
                        }),
                      ),
                    ]),
                    Expanded(child: _shelves(countByShelf(db, count.id, by: _by), counted)),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SearchBox(controller: search, hint: 'Find a medicine to count', width: 470, autofocus: true, onChanged: (_) => widget.onChanged(),
                        extra: CameraScanButton(onCode: (code) {
                          search.text = code;
                          widget.onChanged();
                        })),
                    Expanded(
                      child: ListView(children: [
                        for (final p in found) ...[
                          _medicineHead(p.name, () => _foundBatch(context, ref, count.id, p.id, p.name)),
                          for (final b in meds.batches(p.id, withEmpty: true).where((b) => b.qty != 0 || counted.containsKey(b.id)))
                            _batch(b.id, b.batchNo, b.expiry, b.qty, counted),
                        ],
                        if (found.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 30),
                            child: Text('Type a name or scan a barcode, then type what is on the shelf for each batch and press Enter.',
                                textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
                          ),
                      ]),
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
            Figure('Differ', count.blind ? 'Hidden' : '${lines.where((l) => l.diff != 0).length}'),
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
                cellText(count.blind ? '?' : '${l.expected}', right: true, style: quietCell),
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

  Future<void> _foundBatch(BuildContext context, WidgetRef ref, String countId, String productId, String name) async {
    final batch = TextEditingController();
    final expiry = TextEditingController();
    final qty = TextEditingController();
    await showGlass<bool>(
      context: context,
      builder: (c) => SaveDialog(
        title: 'A batch of $name not on the system',
        saveLabel: 'Add to the count',
        onSave: () {
          final n = int.tryParse(qty.text.trim());
          if (n == null) return 'Enter how many were found';
          final exp = readExpiry(expiry.text);
          if (exp == null) return 'Enter the expiry, like 06/2028';
          try {
            StockControl(ref.read(databaseProvider))
                .foundBatch(ref.read(sessionProvider), countId, productId: productId, batchNo: batch.text, expiry: exp, counted: n, now: ref.read(clockProvider)());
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
          cellText(c.blind ? '${c.name} · blind' : c.name),
          cellText(date.format(c.startedAt)),
          cellText(c.startedBy),
          cellText('${c.lines}', right: true),
          cellText(result, right: true, style: c.status == 'posted' ? cellStyle : quietCell),
        ];
      },
    );
  }
}
