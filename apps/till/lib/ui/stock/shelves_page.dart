import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../data/shelves.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/medicine_groups.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../../core/money.dart';
import 'medicines_page.dart' show medicineToOpenProvider;
import 'supplier_returns_page.dart' show returnsOutputProvider;

/// Stock > Shelves: a map of the shelves drawn from the codes on the medicines, and putting medicines on a shelf in bulk.
class ShelvesPage extends ConsumerStatefulWidget {
  const ShelvesPage({super.key});
  @override
  ConsumerState<ShelvesPage> createState() => _ShelvesPageState();
}

class _ShelvesPageState extends ConsumerState<ShelvesPage> {
  String _order = recall<String>('shelves.order', 'name'); // Sort by, as on Inventory (batch 59)
  final _folded = <String>{};
  final _search = TextEditingController();
  final _shelf = TextEditingController();
  final _ticked = <String>{};
  String? _cell; // the shelf picked on the map
  bool _unshelved = false;
  bool _whole = false; // include medicines with no stock

  @override
  void dispose() {
    _search.dispose();
    _shelf.dispose();
    super.dispose();
  }

  void _put(String to) {
    try {
      final n = Shelves(ref.read(databaseProvider)).put(ref.read(sessionProvider), _ticked.toList(), to, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      setState(_ticked.clear);
      final where = shelfSpot(to);
      notify(context, n == 0 ? 'Those medicines were already there' : '$n moved ${where == null ? 'off their shelf' : 'to ${where.named ? to.trim() : where.code}'}');
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  Future<void> _export() async {
    final csv = Shelves(ref.read(databaseProvider)).csv(inStockOnly: !_whole);
    final path = await ref.read(returnsOutputProvider)('Shelves ${dayOf(ref.read(clockProvider)())}.csv', csv);
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    keep('shelves.order', _order);
    final shelves = Shelves(ref.watch(databaseProvider));
    final canEdit = ref.watch(sessionProvider).can('stock_edit');
    final map = shelves.map(inStockOnly: !_whole);
    final rows = shelves.items(query: _search.text, shelf: _cell, unshelvedOnly: _unshelved, inStockOnly: !_whole);
    final items = groupedRows(rows, _order, _folded,
        (r) => (name: r.name, generic: r.generic, category: r.category, form: r.form, shelf: r.shelf));
    final allTicked = rows.isNotEmpty && rows.every((r) => _ticked.contains(r.id));
    return PageFrame(
      title: 'Shelves',
      trailing: Row(children: [
        Checkbox(value: _whole, onChanged: (v) => setState(() => _whole = v ?? false), semanticLabel: 'Include medicines with no stock'),
        const Text('Include medicines with no stock', style: TextStyle(fontSize: 15)),
        const SizedBox(width: 16),
        BusyButton(onPressed: _export, icon: Icons.download_outlined, label: 'Save as CSV', busyLabel: 'Saving…'),
      ]),
      child: Panes(labels: const ['Shelf map', 'Medicines'], children: [
        SizedBox(
          // as wide as the shelves need, so the list beside it keeps the room for medicine names
          width: (74 + map.columns * 62.0).clamp(300, 430),
          child: Panel(
            child: _MapView(
              map: map,
              picked: _cell,
              onPick: (code) => setState(() {
                _cell = _cell == code ? null : code;
                _unshelved = false;
              }),
              onUnshelved: () => setState(() {
                _unshelved = !_unshelved;
                _cell = null;
              }),
              unshelvedOn: _unshelved,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ToolRow(children: [
              SearchBox(controller: _search, hint: 'Medicine, category or shelf', onChanged: (_) => setState(() {})),
              const SizedBox(width: 12),
              if (_cell != null || _unshelved)
                InputChip(
                  label: Text(_unshelved ? 'Not on a shelf' : 'Shelf $_cell'),
                  onDeleted: () => setState(() {
                    _cell = null;
                    _unshelved = false;
                  }),
                ),
              const Spacer(),
              MedicineOrderPicker(
                value: _order,
                onChanged: (v) => setState(() {
                  _order = v;
                  _folded.clear();
                }),
              ),
              const SizedBox(width: 12),
              Text(counted(rows.length, 'medicine'), style: quietCell),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: RowList<Grouped<ShelfItem>>(
                sortable: _order == 'name',
                cols: [
                  if (canEdit) const Col('', width: 44),
                  const Col('Medicine', flex: 3),
                  const Col('Shelf', width: 110),
                  const Col('Category', flex: 2),
                  const Col('In stock', width: 110, right: true),
                ],
                rows: items,
                rowHeight: 44,
                empty: map.isEmpty && _search.text.isEmpty
                    ? 'No shelves yet. Put medicines on shelves (A1, A2, B1…) and the map draws itself.'
                    : 'No medicines match',
                onTap: (g) {
                  final r = g.row;
                  if (r == null) return setState(() => toggleGroup(_folded, g.heading));
                  if (canEdit) return setState(() => _ticked.contains(r.id) ? _ticked.remove(r.id) : _ticked.add(r.id));
                  ref.read(medicineToOpenProvider.notifier).set(r.id);
                  ref.read(pageProvider.notifier).open('stock.medicines');
                },
                cells: (g) => g.isHeading ? headingCells(g, 3, lead: canEdit ? 1 : 0) : _cells(g.row!, canEdit),
              ),
            ),
            if (canEdit) ...[

              const SizedBox(height: 12),
              ToolRow(children: [
                TextButton(
                  onPressed: rows.isEmpty
                      ? null
                      : () => setState(() => allTicked ? _ticked.removeAll(rows.map((r) => r.id)) : _ticked.addAll(rows.map((r) => r.id))),
                  child: Text(allTicked ? 'Untick all' : 'Tick all ${rows.length}'),
                ),
                const Spacer(),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _shelf,
                    decoration: const InputDecoration(labelText: 'Shelf', hintText: 'A3, Fridge…', isDense: true, border: OutlineInputBorder()),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: Palette.bad),
                  onPressed: _ticked.isEmpty
                      ? null
                      : () async {
                          if (await confirmDanger(context,
                              title: 'Take ${_ticked.length == 1 ? 'this medicine' : '${_ticked.length} medicines'} off the shelf?',
                              body: 'They will show no shelf until one is set again.',
                              action: 'Take off shelf')) {
                            _put('');
                          }
                        },
                  child: const Text('Take off shelf')),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: _ticked.isEmpty || _shelf.text.trim().isEmpty ? null : () => _put(_shelf.text),
                  child: Text(_ticked.isEmpty ? 'Put on shelf' : 'Put ${_ticked.length} on shelf'),
                ),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }

  List<Widget> _cells(ShelfItem r, bool canEdit) => [
        if (canEdit)
          Checkbox(value: _ticked.contains(r.id), onChanged: (v) => setState(() => v == true ? _ticked.add(r.id) : _ticked.remove(r.id)), semanticLabel: 'Tick ${r.name}'),
        cellText(r.name, style: strongCell),
        r.shelf.isEmpty ? cellText('–', style: quietCell) : Align(alignment: Alignment.centerLeft, child: Tag(r.shelf)),
        cellText(r.category, style: quietCell),
        cellText(units(r.stock, r.unit), right: true),
      ];
}

class _MapView extends StatelessWidget {
  const _MapView({required this.map, required this.picked, required this.onPick, required this.onUnshelved, required this.unshelvedOn});
  final ShelfMap map;
  final String? picked;
  final void Function(String code) onPick;
  final VoidCallback onUnshelved;
  final bool unshelvedOn;

  @override
  Widget build(BuildContext context) {
    if (map.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text('No shelves yet. Put medicines on shelves (A1, A2, B1…) and the map draws itself.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        ),
      );
    }
    Widget cell(ShelfCell? c, String label) => Padding(
          padding: const EdgeInsets.all(3),
          child: _Cell(
            label: label,
            count: c?.medicines ?? 0,
            picked: c != null && picked == c.spot.code,
            onTap: c == null ? null : () => onPick(c.spot.code),
          ),
        );
    return ListView(children: [
      const Text('Shelf map', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text('Press a shelf to see what is on it', style: quietCell),
      const SizedBox(height: 10),
      if (map.rows.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final row in map.rows)
              Row(children: [
                SizedBox(width: 30, child: Text(row, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Palette.quiet))),
                for (var col = 1; col <= map.columns; col++) cell(map.cells['$row$col'], '$row$col'),
              ]),
          ]),
        ),
      if (map.named.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('Other places', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        const SizedBox(height: 4),
        Wrap(children: [for (final c in map.named) cell(c, c.spot.code)]),
      ],
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: map.unshelved == 0 ? null : onUnshelved,
          child: Text(map.unshelved == 0
              ? 'Every medicine is on a shelf'
              : unshelvedOn
                  ? 'Showing ${map.unshelved} not on a shelf'
                  : '${map.unshelved} not on a shelf yet'),
        ),
      ),
    ]);
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.label, required this.count, required this.picked, required this.onTap});
  final String label;
  final int count;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final empty = onTap == null;
    return Material(
      color: picked ? Palette.accent : (empty ? Colors.transparent : Palette.accent.withValues(alpha: 0.08)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: empty ? Palette.line : (picked ? Palette.accent : Palette.accent.withValues(alpha: 0.35))),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.fast,
          constraints: const BoxConstraints(minWidth: 56),
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(label,
                maxLines: 1,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: picked ? Palette.onAccent : (empty ? Palette.faint : Palette.ink))),
            if (!empty) Text('$count', style: TextStyle(fontSize: 13, color: picked ? Palette.onAccent : Palette.quiet)),
          ]),
        ),
      ),
    );
  }
}
