import 'package:flutter/material.dart';
import '../screen_size.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../data/kits.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/medicine_finder.dart';
import '../widgets/page_frame.dart';
import '../widgets/common.dart' show confirmDanger, notify;
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';

/// Stock > Kits: sets of medicines (and services) sold as one item from their medicines' stock.
class KitsPage extends ConsumerStatefulWidget {
  const KitsPage({super.key});
  @override
  ConsumerState<KitsPage> createState() => _KitsPageState();
}

class _KitsPageState extends ConsumerState<KitsPage> {
  final _search = TextEditingController();
  final _memo = Memo(); // the whole-list count, kept while a search is typed
  String? _picked = recall<String?>('kits.picked', null);
  bool _salesView = recall<bool>('kits.sales', false);
  int _days = recall<int>('kits.days', 30);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _today => dayOf(ref.read(clockProvider)());

  Future<void> _delete(KitRow k) async {
    if (!await confirmDanger(context,
        title: 'Delete ${k.name}?',
        body: 'The kit is no longer sold. Its past sales, and the stock its medicines used, stay as they are.',
        action: 'Delete kit')) {
      return;
    }
    try {
      Kits(ref.read(databaseProvider)).delete(ref.read(sessionProvider), k.id, now: ref.read(clockProvider)());
      if (_picked == k.id) _picked = null;
      ref.read(dataVersionProvider.notifier).bump();
    } on StockRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    }
  }

  Future<void> _edit(KitRow? k, {KitTemplate? template, List<KitPart>? templateParts}) async {
    final name = TextEditingController(text: k?.name ?? template?.name ?? '');
    final barcode = TextEditingController(text: k?.barcode ?? '');
    final warning = TextEditingController(text: k?.info.warning ?? template?.warning ?? '');
    final price = TextEditingController(text: k?.fixedPrice == null ? '' : '${k!.fixedPrice}');
    final wholesale = TextEditingController(text: k?.fixedWholesale == null ? '' : '${k!.fixedWholesale}');
    var ack = k?.info.ack ?? false;
    var color = k?.info.color ?? 0;
    var active = k?.active ?? true;
    final meds = <_MedLine>[
      for (final p in (k?.info.medicines ?? templateParts ?? const <KitPart>[])) _MedLine(p.productId!, p.name, p.qty),
    ];
    final services = <_ServiceLine>[for (final p in k?.info.services ?? const <KitPart>[]) _ServiceLine(p.name, p.price)];
    String? id;
    var belowCostOk = false;
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: k == null ? 'New kit' : 'Edit ${k.name}',
          width: 780,
          onSave: () {
            final parts = <KitPart>[
              for (final m in meds) KitPart(productId: m.id, name: m.name, qty: int.tryParse(m.qty.text.trim()) ?? 0),
              for (final sv in services)
                if (sv.name.text.trim().isNotEmpty || sv.price.text.trim().isNotEmpty)
                  KitPart(name: sv.name.text, price: amountOf(sv.price.text) ?? -1),
            ];
            final fixed = price.text.trim().isEmpty ? null : amountOf(price.text);
            if (price.text.trim().isNotEmpty && fixed == null) return 'The kit price is not an amount';
            final fixedW = wholesale.text.trim().isEmpty ? null : amountOf(wholesale.text);
            if (wholesale.text.trim().isNotEmpty && fixedW == null) return 'The wholesale price is not an amount';
            try {
              id = ref.read(kitsProvider).save(
                    ref.read(sessionProvider),
                    KitInput(id: k?.id, name: name.text, barcode: barcode.text, color: color, warning: warning.text, ack: ack,
                        fixedPrice: fixed, fixedWholesale: fixedW, vatRateBp: k?.vatRateBp ?? 0, active: active, parts: parts),
                    belowCostOk: belowCostOk,
                    now: ref.read(clockProvider)(),
                  );
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on KitBelowCost catch (e) {
              set(() => belowCostOk = true);
              return 'The price is below what the medicines cost (UGX ${shillings(e.cost)}). Save again to keep it.';
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FieldRow(children: [
              Expanded(flex: 3, child: Field('Kit name', name, autofocus: k == null && template == null)),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: Field('Barcode', barcode, hint: 'Optional')),
            ]),
            Wrap(runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Colour on the till', style: quietCell),
              const SizedBox(width: 12),
              for (var c = 0; c < kitColors.length; c++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => set(() => color = c),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Color(kitColors[c]),
                        shape: BoxShape.circle,
                        border: Border.all(color: c == color ? Palette.ink : Colors.transparent, width: 2.5),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            const Text('Medicines', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            for (var i = 0; i < meds.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Expanded(child: Text(meds[i].name, style: const TextStyle(fontSize: 16))),
                  SizedBox(width: 110, child: Field('In one kit', meds[i].qty, digits: true)),
                  IconButton(tooltip: 'Take it out', onPressed: () => set(() => meds.removeAt(i)), icon: const Icon(Icons.close)),
                ]),
              ),
            MedicineFinder(
              width: 520,
              onPick: (p) => set(() {
                if (!meds.any((m) => m.id == p.id)) meds.add(_MedLine(p.id, p.name, 1));
              }),
            ),
            const SizedBox(height: 14),
            const Text('Services', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text('Such as a consultation or a dressing, with their own price.', style: quietCell),
            const SizedBox(height: 6),
            for (var i = 0; i < services.length; i++)
              Row(children: [
                Expanded(flex: 3, child: Field('Service', services[i].name)),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: Field('Price, UGX', services[i].price, digits: true)),
                IconButton(tooltip: 'Take it out', onPressed: () => set(() => services.removeAt(i)), icon: const Icon(Icons.close)),
              ]),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => set(() => services.add(_ServiceLine('', 0))),
                icon: const Icon(Icons.add),
                label: const Text('Add a service'),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Field('Kit price, UGX', price, digits: true, hint: 'Empty: the sum of its parts')),
              const SizedBox(width: 12),
              Expanded(child: Field('Wholesale price, UGX', wholesale, digits: true, hint: 'Empty: as the kit price')),
            ]),
            Field('Warning to give the client', warning, lines: 2, hint: 'Optional, such as: finish the whole course'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('The cashier ticks that the client was told before charging'),
              value: ack,
              onChanged: (v) => set(() => ack = v ?? false),
            ),
            if (k != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('On: sold at the till'),
                value: active,
                onChanged: (v) => set(() => active = v),
              ),
          ]),
        ),
      ),
    );
    for (final t in [name, barcode, warning, price, wholesale]) {
      disposeLater(t.dispose);
    }
    for (final m in meds) {
      disposeLater(m.qty.dispose);
    }
    for (final sv in services) {
      disposeLater(sv.name.dispose);
      disposeLater(sv.price.dispose);
    }
    if (id != null) setState(() => _picked = id);
  }

  Future<void> _fromTemplate() async {
    final choices = ref.read(kitsProvider).templates();
    final picked = await showGlass<(KitTemplate, List<KitPart>)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start from a ready-made kit'),
        content: SizedBox(
          width: 520,
          child: choices.isEmpty
              ? const Text('None of the ready-made kits match medicines on your list.', style: TextStyle(fontSize: 16))
              : ListView(shrinkWrap: true, children: [
                  for (final c in choices)
                    ListTile(
                      title: Text(c.$1.name),
                      subtitle: Text(c.$2.map((p) => '${p.qty} × ${p.name}').join(' · ')),
                      onTap: () => Navigator.pop(ctx, c),
                    ),
                ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
      ),
    );
    if (picked != null && mounted) await _edit(null, template: picked.$1, templateParts: picked.$2);
  }

  @override
  Widget build(BuildContext context) {
    keep('kits.picked', _picked); // the row chosen is still chosen when the page is opened again
    final version = ref.watch(dataVersionProvider);
    final session = ref.watch(sessionProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final kits = ref.watch(kitsProvider);
    final rows = kits.list(today, query: _search.text);
    final picked = rows.where((r) => r.id == _picked).firstOrNull;
    final mayChange = session.can('stock_edit');
    return PageFrame(
      title: 'Kits',
      trailing: Row(children: [
        if (mayChange) OutlinedButton(onPressed: _fromTemplate, child: const Text('Ready-made kits')),
        const SizedBox(width: 10),
        if (mayChange) FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New kit')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SegmentedButton<bool>(
            key: const Key('kits-view'),
            segments: const [ButtonSegment(value: false, label: Text('Kits')), ButtonSegment(value: true, label: Text('Kit sales'))],
            selected: {_salesView},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _salesView = keep('kits.sales', v.first)),
          ),
          const SizedBox(width: 16),
          if (_salesView)
            DropdownButton<int>(
              key: const Key('kits-days'),
              value: _days,
              items: [for (final n in const [7, 30, 90, 365]) DropdownMenuItem(value: n, child: Text('Last $n days'))],
              onChanged: (v) => setState(() => _days = keep('kits.days', v ?? _days)),
            )
          else
            Expanded(child: SearchBox(controller: _search, hint: 'Kit name or barcode', autofocus: true, onChanged: (_) => setState(() {}))),
        ]),
        const SizedBox(height: 12),
        if (_salesView) Expanded(child: _KitSales(days: _days, today: today)) else Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<KitRow>(
                cols: [
                  const Col('Kit', flex: 2),
                  if (picked == null) const Col('Contents', flex: 3),
                  const Col('Can make', width: 100, right: true),
                  if (picked == null) const Col('Runs out first', flex: 2),
                  const Col('Price', width: 110, right: true),
                  if (picked == null) const Col('Margin', width: 110, right: true),
                ],
                total: _search.text.trim().isEmpty ? null : _memo.of('total', (version, today), () => kits.list(today).length),
                filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
                rows: rows,
                selected: (r) => r.id == _picked,
                onTap: (r) => setState(() => _picked = _picked == r.id ? null : r.id),
                menu: mayChange
                    ? (r) => [
                          RowAction('Edit', (r) => _edit(r), icon: Icons.edit_outlined),
                          RowAction('Delete kit', (r) => _delete(r), icon: Icons.delete_outline),
                        ]
                    : null,
                emptyIcon: Icons.medical_services_outlined,
                emptyAction: mayChange ? OutlinedButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New kit')) : null,
                empty: 'No kits yet. A kit sells several medicines (and services) as one item, from their own stock.',
                cells: (r) => [
                  Row(children: [
                    Container(width: 10, height: 10, decoration: BoxDecoration(color: Color(kitColors[r.info.color % kitColors.length]), shape: BoxShape.circle)),
                    const SizedBox(width: 10),
                    Expanded(child: cellText(r.active ? r.name : '${r.name} (off)', style: r.active ? strongCell : quietCell)),
                  ]),
                  if (picked == null) cellText(r.info.contents, style: quietCell),
                  cellText(r.info.canMake == null ? 'Any' : '${r.info.canMake}', right: true,
                      style: (r.info.canMake ?? 99) <= 3 ? strongCell.copyWith(color: Palette.amber) : cellStyle),
                  if (picked == null) cellText('  ${r.info.runsOutFirst ?? ''}', style: quietCell),
                  cellText(shillings(r.price), right: true, style: strongCell),
                  if (picked == null)
                    cellText(shillings(r.margin), right: true, style: r.margin < 0 ? strongCell.copyWith(color: Palette.bad) : quietCell),
                ],
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 520,
              child: picked == null
                  ? const SizedBox()
                  : _Detail(k: picked, mayChange: mayChange, onEdit: () => _edit(picked), onClose: () => setState(() => _picked = null),
                      today: _today),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _MedLine {
  _MedLine(this.id, this.name, int qty) : qty = TextEditingController(text: '$qty');
  final String id;
  final String name;
  final TextEditingController qty;
}

class _ServiceLine {
  _ServiceLine(String name, int price)
      : name = TextEditingController(text: name),
        price = TextEditingController(text: price == 0 ? '' : '$price');
  final TextEditingController name;
  final TextEditingController price;
}

class _Detail extends ConsumerWidget {
  const _Detail({required this.k, required this.mayChange, required this.onEdit, required this.onClose, required this.today});
  final KitRow k;
  final bool mayChange;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final String today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = dayOf(DateTime.parse(today).subtract(const Duration(days: 29)));
    final sold = ref.watch(kitsProvider).sales(from: from, to: today).where((s) => s.kitId == k.id).firstOrNull;
    final catalog = ref.watch(catalogProvider);
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(k.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close)),
      ]),
      Text([if (k.barcode != null) k.barcode!, k.active ? 'On at the till' : 'Off'].join(' · '), style: quietCell),
      const SizedBox(height: 12),
      FigureRow([
        Figure('Can make', k.info.canMake == null ? 'Any' : '${k.info.canMake}', tone: (k.info.canMake ?? 99) <= 3 ? Palette.amber : Palette.ink),
        Figure('Price', shillings(k.price)),
        Figure('Cost', shillings(k.info.cost)),
      ]),
      const SizedBox(height: 12),
      const Text('In one kit', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      for (final p in k.info.parts)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(p.isService ? '${p.name} (service)' : '${p.qty} × ${p.name}', style: const TextStyle(fontSize: 15.5))),
            if (p.isService)
              Text(shillings(p.price), style: quietCell)
            else ...[
              if (p.name == k.info.runsOutFirst) ...[Tag('Runs out first', colour: Palette.amber), const SizedBox(width: 10)],
              Text(_stockWords(catalog.byId(p.productId!, today)?.stock ?? 0, p.qty), style: quietCell),
            ],
          ]),
        ),
      if (k.info.warning.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text('Warning${k.info.ack ? ' (the cashier ticks it)' : ''}: ${k.info.warning}', style: TextStyle(fontSize: 15, color: Palette.amber)),
      ],
      const SizedBox(height: 14),
      Text('Last 30 days: ${sold == null ? 'none sold' : '${sold.units} sold, UGX ${shillings(sold.takings)} before VAT, profit UGX ${shillings(sold.profit)}'}',
          style: const TextStyle(fontSize: 15)),
      if (ref.watch(kitsProvider).earliestExpiry(k.id) case final e?)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Earliest expiry ${expiryLabel(e)}', key: const Key('kit-expiry'), style: TextStyle(fontSize: 15, color: Palette.quiet)),
        ),
      const SizedBox(height: 14),
      if (mayChange) Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: onEdit, child: const Text('Edit'))),
    ]));
  }
}

/// "48 in stock, enough for 24": a part's stock and how many kits it alone could make.
String _stockWords(int stock, int qty) => stock <= 0 ? 'None in stock' : '$stock in stock, enough for ${stock ~/ qty}';

/// RxPOS's Kit sales: each kit sold in the days, with takings and profit, and the totals.
class _KitSales extends ConsumerWidget {
  const _KitSales({required this.days, required this.today});
  final int days;
  final String today;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final from = dayOf(DateTime.parse(today).subtract(Duration(days: days - 1)));
    final rows = ref.watch(kitsProvider).sales(from: from, to: today);
    final n = rows.fold(0, (a, r) => a + r.units);
    final takings = rows.fold(0, (a, r) => a + r.takings);
    final profit = rows.fold(0, (a, r) => a + r.profit);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Kits sold', '$n', note: 'last $days days, less returns', hero: true),
        Figure('Takings', 'UGX ${shillings(takings)}', note: 'before VAT'),
        Figure('Profit', 'UGX ${shillings(profit)}', note: takings <= 0 ? null : '${(profit * 100 / takings).round()}% of takings',
            tone: profit < 0 ? Palette.bad : null),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: RowList<KitSalesLine>(
          cols: const [Col('Kit', flex: 3), Col('Sold', width: 90, right: true), Col('Takings', width: 140, right: true),
            Col('Profit', width: 140, right: true)],
          rows: rows,
          empty: 'No kits sold in this period',
          emptyIcon: Icons.medical_services_outlined,
          cells: (r) => [
            cellText(r.name, style: strongCell),
            cellText('${r.units}', right: true),
            cellText(shillings(r.takings), right: true),
            cellText(shillings(r.profit), right: true, style: r.profit < 0 ? strongCell.copyWith(color: Palette.bad) : cellStyle),
          ],
        ),
      ),
      const SizedBox(height: 6),
      Text('Profit is the kit\'s price before VAT less what its medicines cost when it was sold.', style: quietCell),
    ]);
  }
}
