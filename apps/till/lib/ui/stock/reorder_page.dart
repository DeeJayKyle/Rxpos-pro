import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/missed.dart';
import '../../data/orders.dart';
import '../../data/reorder_levels.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/stock_marks.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Stock > Reorder list: what will run out before the next delivery could arrive, from the rate of sale, and what is at
/// or under its reorder level. Units already on open purchase orders are taken off. Each medicine is bought from its
/// last supplier, the cheapest, or one picked by hand, and "Make purchase orders" makes one order a supplier.
class ReorderPage extends ConsumerStatefulWidget {
  const ReorderPage({super.key});
  @override
  ConsumerState<ReorderPage> createState() => _ReorderPageState();
}

class _ReorderPageState extends ConsumerState<ReorderPage> {
  late int _cover = ref.read(settingsProvider).orderCoverDays;
  late int _lead = ref.read(settingsProvider).orderLeadDays;
  late int _window = ref.read(settingsProvider).orderWindowDays;
  String? _supplier; // null: every supplier
  String _buyFrom = 'last'; // last or cheapest
  final _picked = <String, String>{}; // medicine id -> supplier id picked by hand
  final _left = <String>{}; // medicine ids unticked: left out of the order

  /// The supplier each medicine is bought from, with the unit cost that supplier last charged when known.
  ({String? id, String? name, int? cost}) _source(PurchaseOrders orders, ReorderRow r, Map<String, String> names) {
    final prices = orders.pricesFor(r.productId);
    final hand = _picked[r.productId];
    if (hand != null) {
      final p = prices.where((x) => x.supplierId == hand).firstOrNull;
      return (id: hand, name: names[hand], cost: p?.unitCost);
    }
    if (_buyFrom == 'cheapest' && prices.isNotEmpty) return (id: prices.first.supplierId, name: prices.first.supplier, cost: prices.first.unitCost);
    if (r.supplierId != null && names.containsKey(r.supplierId)) {
      final p = prices.where((x) => x.supplierId == r.supplierId).firstOrNull;
      return (id: r.supplierId, name: r.supplier, cost: p?.unitCost);
    }
    return (id: null, name: null, cost: null);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final all = StockControl(db).reorder(
        today: today, days: _window, leadDays: _lead, coverDays: _cover, wholePacks: ref.watch(settingsProvider).orderWholePacks);
    final orders = PurchaseOrders(db);
    final active = Purchasing(db).suppliers();
    final names = {for (final s in active) s.id: s.name};
    final source = {for (final r in all) r.productId: _source(orders, r, names)};
    final suppliers = {for (final r in all) source[r.productId]!.name ?? 'No supplier yet'}.toList()..sort();
    final rows = _supplier == null ? all : all.where((r) => (source[r.productId]!.name ?? 'No supplier yet') == _supplier).toList();
    final asked = MissedSales(db).asked(from: dayOf(DateTime.parse(today).subtract(const Duration(days: 30))), to: today, notStockedOnly: true);
    final value = rows.fold(0, (a, r) => a + r.qty * (source[r.productId]!.cost ?? r.cost));
    final session = ref.watch(sessionProvider);
    final pharmacy = session.pharmacy;
    final needed = rows.where((r) => r.qty > 0).toList();
    final orderable = needed.where((r) => !_left.contains(r.productId)).toList();
    final ticked = orderable.fold(0, (a, r) => a + r.qty * (source[r.productId]!.cost ?? r.cost));
    final needValue = needed.fold(0, (a, r) => a + r.qty * (source[r.productId]!.cost ?? r.cost));
    final outNow = needed.where((r) => r.stock <= 0).length;
    final levels = levelsFromSales(db, now: ref.watch(clockProvider)());
    return PageFrame(
      title: 'Reorder suggestions',
      trailing: Row(children: [
        Text('${counted(rows.length, 'medicine')} · about UGX ${shillings(value)} at last cost', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(width: 16),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Reorder list',
              subtitle: '${dayShown(today)}${_supplier == null ? '' : ' · $_supplier'}',
              figures: [('Medicines', '${rows.length}'), ('At last cost', 'UGX ${shillings(value)}')],
              tables: [
                ReportTable(
                  heading: 'What to order',
                  columns: ['Medicine', 'In stock', 'Sold in $_window days', 'On order', 'Order', 'Buy from'],
                  right: const {1, 2, 3, 4},
                  rows: [
                    for (final r in rows)
                      [r.name, '${r.stock}', '${r.sold}', r.onOrder > 0 ? '${r.onOrder}' : '', r.qty > 0 ? units(r.qty, r.unit) : 'Covered',
                        source[r.productId]!.name ?? 'No supplier yet'],
                  ],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.copy),
          label: const Text('Copy the order'),
          onPressed: orderable.isEmpty
              ? null
              : () {
                  final text = StringBuffer('Order from $pharmacy, $today\n');
                  for (final r in orderable) {
                    text.writeln('${units(r.qty, r.unit)} ${r.name}');
                  }
                  Clipboard.setData(ClipboardData(text: text.toString()));
                  notify(context, 'The order is copied. Paste it into WhatsApp, an email or a message.');
                },
        ),
        if (session.can('stock_edit')) ...[
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const Key('levels-from-sales'),
            icon: const Icon(Icons.auto_graph),
            label: const Text('Set levels from sales'),
            onPressed: () => _reviewLevels(context, levels),
          ),
        ],
        if (session.can('receive')) ...[
          const SizedBox(width: 10),
          FilledButton.icon(
            icon: const Icon(Icons.assignment_outlined),
            label: Text(orderable.length == needed.length ? 'Make purchase orders' : 'Order ${counted(orderable.length, 'ticked line')}'),
            onPressed: orderable.isEmpty ? null : () => _makeOrders(context, orders, orderable, source),
          ),
        ],
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Need reordering', '${needed.length}', note: 'of ${counted(rows.length, 'medicine')} on the list', hero: true,
              tone: needed.isEmpty ? null : Palette.amber),
          Figure('Order value', 'UGX ${shillings(needValue)}', note: 'at each supplier\'s last cost'),
          Figure('Out of stock now', '$outNow', tone: outNow > 0 ? Palette.bad : null),
          Figure('Reorder levels to update', '${levels.length}', note: 'from ${LevelRule.read(db).days} days of sales'),
        ]),
        const SizedBox(height: 10),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 2, children: [
          const Text('Deliveries take', style: TextStyle(fontSize: 15.5)),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _lead,
            items: [for (final d in ({1, 2, 3, 5, 7, 14, _lead}.toList()..sort())) DropdownMenuItem(value: d, child: Text('$d ${d == 1 ? 'day' : 'days'}'))],
            onChanged: (v) => setState(() => _lead = v ?? _lead),
          ),
          const SizedBox(width: 24),
          const Text('Order enough for', style: TextStyle(fontSize: 15.5)),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _cover,
            items: [for (final d in ({7, 14, 30, 60, _cover}.toList()..sort())) DropdownMenuItem(value: d, child: Text('$d days'))],
            onChanged: (v) => setState(() => _cover = v ?? _cover),
          ),
          const SizedBox(width: 24),
          const Text('Rate of sale from', style: TextStyle(fontSize: 15.5)),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _window,
            items: [for (final d in const [30, 60, 90]) DropdownMenuItem(value: d, child: Text('the last $d days'))],
            onChanged: (v) => setState(() => _window = v ?? _window),
          ),
          const SizedBox(width: 24),
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Text('Buy from', style: TextStyle(fontSize: 15.5)),
            const SizedBox(width: 8),
            DropdownButton<String>(
              value: _buyFrom,
              items: const [
                DropdownMenuItem(value: 'last', child: Text('the last supplier')),
                DropdownMenuItem(value: 'cheapest', child: Text('the cheapest supplier')),
              ],
              onChanged: (v) => setState(() {
                _buyFrom = v ?? _buyFrom;
                _picked.clear();
              }),
            ),
          ]),
          const SizedBox(width: 24),
          DropdownButton<String?>(
            value: _supplier,
            hint: const Text('Every supplier'),
            items: [
              const DropdownMenuItem<String?>(child: Text('Every supplier')),
              for (final s in suppliers) DropdownMenuItem<String?>(value: s, child: Text(s)),
            ],
            onChanged: (v) => setState(() => _supplier = v),
          ),
        ]),
        const SizedBox(height: 8),
        if (needed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Text('${orderable.length} of ${counted(needed.length, 'line')} ticked · about UGX ${shillings(ticked)}',
                  style: TextStyle(fontSize: 15, color: Palette.quiet)),
              const SizedBox(width: 12),
              TextButton(
                onPressed: _left.isEmpty ? null : () => setState(_left.clear),
                child: const Text('Tick all'),
              ),
              TextButton(
                onPressed: orderable.isEmpty ? null : () => setState(() => _left.addAll(needed.map((r) => r.productId))),
                child: const Text('Untick all'),
              ),
              const Spacer(),
              Text('Click a line to tick or untick it', style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
        Expanded(
          child: RowList<ReorderRow>(
            onTap: (r) {
              if (r.qty > 0) setState(() => _left.contains(r.productId) ? _left.remove(r.productId) : _left.add(r.productId));
            },
            cols: [const Col('', width: 44), const Col('Medicine', flex: 3), const Col('In stock', width: 90, right: true), Col('Sold in $_window days', width: 130, right: true),
              const Col('Lasts', width: 100, right: true), const Col('On order', width: 90, right: true), const Col('Order', width: 110, right: true),
              const Col('Buy from', flex: 2)],
            rows: rows,
            emptyIcon: Icons.inventory_2_outlined,
            empty: 'Nothing needs ordering',
            footer: asked.isEmpty
                ? null
                : Padding(
                    padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Asked for but not stocked, last 30 days', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        for (final a in asked) Tag(a.times > 1 ? '${a.name} · ${a.times} times' : a.name, colour: Palette.amber),
                      ]),
                    ]),
                  ),
            cells: (r) => [
              r.qty <= 0
                  ? const SizedBox()
                  : Checkbox(
                      value: !_left.contains(r.productId),
                      semanticLabel: 'Order ${r.name}',
                      onChanged: (v) => setState(() => v == true ? _left.remove(r.productId) : _left.add(r.productId)),
                    ),
              cellText(r.name, style: _left.contains(r.productId) ? quietCell : strongCell),
              InkWell(
                onTap: () => showBatches(context, ref, productId: r.productId, name: r.name),
                child: cellText('${r.stock}', right: true, style: TextStyle(fontSize: 15.5, color: r.stock <= 0 ? Palette.bad : Palette.ink,
                    decoration: TextDecoration.underline, decorationColor: Palette.line, decorationStyle: TextDecorationStyle.dotted)),
              ),
              cellText(r.missed > 0 ? '${r.sold} · ${r.missed} asked' : '${r.sold}', right: true),
              cellText(switch (r.daysLeft) { null => '–', 0 => 'Out now', 1 => '1 day', final d when d > 365 => 'Over a year', final d => '$d days' }, right: true,
                  style: TextStyle(fontSize: 15.5, color: (r.daysLeft ?? 99) <= _lead ? Palette.bad : Palette.ink)),
              cellText(r.onOrder > 0 ? '${r.onOrder}' : '–', right: true, style: r.onOrder > 0 ? cellStyle : quietCell),
              cellText(r.qty <= 0 ? 'Covered' : r.packSize > 1 && r.qty % r.packSize == 0 ? '${r.qty ~/ r.packSize} × ${r.packSize}' : units(r.qty, r.unit),
                  right: true, style: r.qty > 0 ? strongCell : quietCell),
              _BuyFrom(
                choice: source[r.productId]!,
                prices: orders.pricesFor(r.productId),
                suppliers: active,
                onPick: (id) => setState(() => _picked[r.productId] = id),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

extension on _ReorderPageState {
  /// Shows the orders that would be made, one a supplier, then makes them all at once.
  /// RxPOS's "Set reorder levels from sales": each medicine's new level, to look over before it is applied.
  Future<void> _reviewLevels(BuildContext context, List<LevelChange> changes) async {
    final db = ref.read(databaseProvider);
    final rule = LevelRule.read(db);
    if (changes.isEmpty) {
      notify(context, 'Every reorder level already matches the sales of the last ${rule.days} days');
      return;
    }
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Set ${counted(changes.length, 'reorder level')} from sales'),
        content: SizedBox(
          width: 720,
          height: 420,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Level = units sold a day over the last ${rule.days} days × (${rule.lead} days for a delivery + ${rule.safety} safety days). '
                'Only medicines that sold change.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 10),
            Expanded(
              child: RowList<LevelChange>(
                cols: const [Col('Medicine', flex: 3), Col('Sold', width: 80, right: true), Col('A day', width: 80, right: true),
                  Col('In stock', width: 90, right: true), Col('Level now', width: 100, right: true), Col('New level', width: 100, right: true)],
                rows: changes,
                cells: (r) => [
                  Text(r.name, overflow: TextOverflow.ellipsis),
                  Text('${r.sold}'),
                  Text(r.perDay.toStringAsFixed(1)),
                  Text('${r.stock}'),
                  Text('${r.current}'),
                  Text('${r.level}', style: TextStyle(fontWeight: FontWeight.w600, color: r.level > r.current ? Palette.amber : Palette.good)),
                ],
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(key: const Key('apply-levels'), onPressed: () => Navigator.pop(c, true), child: Text('Update ${counted(changes.length, 'level')}')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final n = applyLevels(db, ref.read(sessionProvider), changes, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, 'Reorder levels updated from sales for ${counted(n, 'medicine')}');
  }

  Future<void> _makeOrders(BuildContext context, PurchaseOrders orders, List<ReorderRow> rows,
      Map<String, ({String? id, String? name, int? cost})> source) async {
    final bySupplier = <String, List<ReorderRow>>{};
    final noSupplier = <ReorderRow>[];
    for (final r in rows) {
      final id = source[r.productId]!.id;
      if (id == null) {
        noSupplier.add(r);
      } else {
        bySupplier.putIfAbsent(id, () => []).add(r);
      }
    }
    final session = ref.read(sessionProvider);
    final draft = session.can('approve');
    final yes = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(bySupplier.isEmpty ? 'Pick a supplier first' : 'Make ${counted(bySupplier.length, 'purchase order')}?'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final e in bySupplier.entries) ...[
                Text(source[e.value.first.productId]!.name ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                for (final r in e.value)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(children: [
                      SizedBox(width: 110, child: Text(units(r.qty, r.unit), style: const TextStyle(fontSize: 15))),
                      Expanded(child: Text(r.name, style: const TextStyle(fontSize: 15), overflow: TextOverflow.ellipsis)),
                      source[r.productId]!.cost == null
                          ? Tag('No price', colour: Palette.amber)
                          : Text(shillings(source[r.productId]!.cost! * r.qty), style: const TextStyle(fontSize: 15)),
                    ]),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(children: [
                    const Expanded(child: Text('Expected', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                    Text(shillings(e.value.fold(0, (a, r) => a + r.qty * (source[r.productId]!.cost ?? 0))),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ]),
                ),
                const Divider(height: 22),
              ],
              if (bySupplier.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    const Expanded(child: Text('All the orders', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                    Text('UGX ${shillings(bySupplier.values.expand((l) => l).fold(0, (a, r) => a + r.qty * (source[r.productId]!.cost ?? 0)))}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ]),
                ),
              if (noSupplier.isNotEmpty)
                Text('${counted(noSupplier.length, 'medicine has', 'medicines have')} no supplier yet and ${noSupplier.length == 1 ? 'is' : 'are'} '
                    'left out: ${noSupplier.map((r) => r.name).join(', ')}. Pick a supplier in the Buy from column.',
                    style: TextStyle(fontSize: 14.5, color: Palette.amber)),
              if (bySupplier.isNotEmpty && !draft)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('They are made as requests, for someone who may approve to approve.', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Go back')),
          if (bySupplier.isNotEmpty)
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('Make ${counted(bySupplier.length, 'order')}')),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    try {
      final made = orders.createMany(session, {
        for (final e in bySupplier.entries)
          e.key: [for (final r in e.value) OrderLineInput(r.productId, r.qty, source[r.productId]!.cost)],
      }, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      _picked.clear();
      _left.clear();
      notify(context, '${counted(made.length, 'purchase order')} made: ${made.map((m) => m.$2).join(', ')}. '
          'Find ${made.length == 1 ? 'it' : 'them'} in Stock, Purchase orders.');
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }
}

/// The supplier a medicine will be bought from, with what each supplier last charged, to pick another.
class _BuyFrom extends StatelessWidget {
  const _BuyFrom({required this.choice, required this.prices, required this.suppliers, required this.onPick});
  final ({String? id, String? name, int? cost}) choice;
  final List<SupplierPrice> prices;
  final List<SupplierRow> suppliers;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) {
    final priced = {for (final p in prices) p.supplierId};
    return PopupMenuButton<String>(
      tooltip: 'Buy from another supplier',
      onSelected: onPick,
      itemBuilder: (_) => [
        for (final p in prices) PopupMenuItem(value: p.supplierId, child: Text('${p.supplier} · ${shillings(p.unitCost)} a unit last time')),
        if (prices.isNotEmpty && suppliers.length > prices.length) const PopupMenuDivider(),
        for (final s in suppliers)
          if (!priced.contains(s.id)) PopupMenuItem(value: s.id, child: Text('${s.name} · no price yet')),
      ],
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Row(children: [
          Flexible(
            child: Text(
              choice.name == null ? 'Pick a supplier' : '${choice.name}${choice.cost == null ? '' : ' · ${shillings(choice.cost!)}'}',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, color: choice.name == null ? Palette.amber : Palette.ink),
            ),
          ),
          Icon(Icons.arrow_drop_down, color: Palette.quiet),
        ]),
      ),
    );
  }
}
