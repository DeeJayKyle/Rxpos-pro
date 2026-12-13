import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/missed.dart';
import '../../data/orders.dart';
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
  int _cover = 14;
  int _lead = 3;
  String? _supplier; // null: every supplier
  String _buyFrom = 'last'; // last or cheapest
  final _picked = <String, String>{}; // medicine id -> supplier id picked by hand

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
    final all = StockControl(db).reorder(today: today, leadDays: _lead, coverDays: _cover);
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
    final orderable = rows.where((r) => r.qty > 0).toList();
    return PageFrame(
      title: 'Reorder list',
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
                  columns: const ['Medicine', 'In stock', 'Sold in 30 days', 'On order', 'Order', 'Buy from'],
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
        if (session.can('receive')) ...[
          const SizedBox(width: 10),
          FilledButton.icon(
            icon: const Icon(Icons.assignment_outlined),
            label: const Text('Make purchase orders'),
            onPressed: orderable.isEmpty ? null : () => _makeOrders(context, orders, orderable, source),
          ),
        ],
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Text('Deliveries take', style: TextStyle(fontSize: 15.5)),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _lead,
            items: [for (final d in const [1, 2, 3, 5, 7, 14]) DropdownMenuItem(value: d, child: Text('$d ${d == 1 ? 'day' : 'days'}'))],
            onChanged: (v) => setState(() => _lead = v ?? _lead),
          ),
          const SizedBox(width: 24),
          const Text('Order enough for', style: TextStyle(fontSize: 15.5)),
          const SizedBox(width: 8),
          DropdownButton<int>(
            value: _cover,
            items: [for (final d in const [7, 14, 30, 60]) DropdownMenuItem(value: d, child: Text('$d days'))],
            onChanged: (v) => setState(() => _cover = v ?? _cover),
          ),
          const SizedBox(width: 24),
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
        Expanded(
          child: RowList<ReorderRow>(
            cols: const [Col('Medicine', flex: 3), Col('In stock', width: 90, right: true), Col('Sold in 30 days', width: 130, right: true),
              Col('Lasts', width: 100, right: true), Col('On order', width: 90, right: true), Col('Order', width: 110, right: true),
              Col('Buy from', flex: 2)],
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
              cellText(r.name, style: strongCell),
              InkWell(
                onTap: () => showBatches(context, ref, productId: r.productId, name: r.name),
                child: cellText('${r.stock}', right: true, style: TextStyle(fontSize: 15.5, color: r.stock <= 0 ? Palette.bad : Palette.ink,
                    decoration: TextDecoration.underline, decorationColor: Palette.line, decorationStyle: TextDecorationStyle.dotted)),
              ),
              cellText(r.missed > 0 ? '${r.sold} · ${r.missed} asked' : '${r.sold}', right: true),
              cellText(switch (r.daysLeft) { null => '–', 0 => 'Out now', 1 => '1 day', final d when d > 365 => 'Over a year', final d => '$d days' }, right: true,
                  style: TextStyle(fontSize: 15.5, color: (r.daysLeft ?? 99) <= _lead ? Palette.bad : Palette.ink)),
              cellText(r.onOrder > 0 ? '${r.onOrder}' : '–', right: true, style: r.onOrder > 0 ? cellStyle : quietCell),
              cellText(r.qty > 0 ? units(r.qty, r.unit) : 'Covered', right: true, style: r.qty > 0 ? strongCell : quietCell),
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
                const SizedBox(height: 12),
              ],
              if (noSupplier.isNotEmpty)
                Text('${counted(noSupplier.length, 'medicine has', 'medicines have')} no supplier yet and ${noSupplier.length == 1 ? 'is' : 'are'} '
                    'left out: ${noSupplier.map((r) => r.name).join(', ')}. Pick a supplier in the Buy from column.',
                    style: TextStyle(fontSize: 14.5, color: Palette.amber)),
              if (bySupplier.isNotEmpty && !draft)
                Padding(
                  padding: EdgeInsets.only(top: 8),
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
