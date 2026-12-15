import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../core/pricing.dart';
import '../../data/drug_class.dart';
import '../../data/catalog.dart';
import '../../data/standard_catalogue.dart';
import '../../data/formulations.dart';
import '../../data/stock.dart';
import '../../data/vat.dart';
import '../../sync/rxpos_accounts.dart' show rxposLinked;
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/page_frame.dart';
import '../widgets/stock_marks.dart';
import '../widgets/table.dart';
import 'adjust_dialog.dart';
import 'bulk_dialog.dart';
import 'medicine_tabs.dart' show openStockCard;
import 'recall_dialog.dart';
import 'receive_page.dart' show readExpiry;
import 'labels_page.dart' show labelsToPrintProvider;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';

/// Stock > Medicines and prices: every medicine with its stock, prices and batches. One click shows its batches and
/// stock card; editing is a dialog, so the list never moves under the person.
/// A medicine to open on the Medicines page, set by pages that link to it (the expiry calendar, shelves).
class MedicineToOpen extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

final medicineToOpenProvider = NotifierProvider<MedicineToOpen, String?>(MedicineToOpen.new);

class MedicinesPage extends ConsumerStatefulWidget {
  const MedicinesPage({super.key});
  @override
  ConsumerState<MedicinesPage> createState() => _MedicinesPageState();
}

class _MedicinesPageState extends ConsumerState<MedicinesPage> {
  final _search = TextEditingController();
  final _memo = Memo();
  String _filter = 'all';
  String? _picked;
  String _order = recall<String>('medicines.order', 'name'); // Sort by: name, or grouped by class, area, form or shelf
  final _folded = <String>{};

  @override
  void initState() {
    super.initState();
    _picked = ref.read(medicineToOpenProvider) ?? recall<String?>('medicines.picked', null);
    if (_picked != null) Future.microtask(() => ref.read(medicineToOpenProvider.notifier).set(null));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit(ProductRow? p) async {
    final saved = await editMedicine(context, ref, p);
    if (saved != null) setState(() => _picked = saved);
  }

  @override
  Widget build(BuildContext context) {
    keep('medicines.picked', _picked); // the row chosen is still chosen when the page is opened again
    final version = ref.watch(dataVersionProvider);
    final meds = Medicines(ref.watch(databaseProvider));
    final session = ref.watch(sessionProvider);
    final rows = _memo.of('rows', (version, _search.text.trim(), _filter), () => meds.list(query: _search.text, filter: _filter));
    final today = dayOf(ref.watch(clockProvider)());
    final picked = _picked == null ? null : meds.byId(_picked!);
    final (cost, retail, _) = _memo.of('worth', version, meds.stockValue);
    final canEdit = session.can('stock_edit');
    final seeCost = session.can('cost_view');
    keep('medicines.order', _order);
    final items = _order == 'name'
        ? [for (final p in rows) _Item(p)]
        : [
            for (final (g, ps) in _memo.of('groups', (rows, _order), () => groupMedicines(rows, _order, _groupable))) ...[
              _Item(null, heading: g, count: ps.length, folded: _folded.contains(g)),
              if (!_folded.contains(g)) for (final p in ps) _Item(p),
            ],
          ];
    return PageFrame(
      title: 'Inventory',
      trailing: Row(children: [
        Text(seeCost ? 'Stock at cost UGX ${shillings(cost)} · at price UGX ${shillings(retail)}' : 'Stock at price UGX ${shillings(retail)}', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(width: 20),
        if (canEdit) FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('Add a medicine')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ToolRow(children: [
          Expanded(child: SearchBox(controller: _search, hint: 'Name, generic name or barcode', autofocus: true, onChanged: (_) => setState(() {}))),
          const SizedBox(width: 16),
          Segments(child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'all', label: Text('All')),
              ButtonSegment(value: 'low', label: Text('Low')),
              ButtonSegment(value: 'out', label: Text('Out of stock')),
              ButtonSegment(value: 'inactive', label: Text('Turned off')),
            ],
            selected: {_filter},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _filter = s.first),
          )),
          const SizedBox(width: 16),
          Text('Sort by', style: TextStyle(fontSize: 15, color: Palette.quiet)),
          const SizedBox(width: 8),
          DropdownButton<String>(
            key: const Key('medicine-order'),
            value: _order,
            underline: const SizedBox(),
            items: [for (final (k, label) in medicineOrders) DropdownMenuItem(value: k, child: Text(label))],
            onChanged: (v) => setState(() {
              _order = v ?? 'name';
              _folded.clear();
            }),
          ),
          const SizedBox(width: 12),
          if (canEdit && rows.isNotEmpty)
            Tooltip(
              message: 'Change prices, category, reorder level or VAT of every medicine shown',
              child: TextButton.icon(
                onPressed: () => showBulkChange(context, ref, rows),
                icon: const Icon(Icons.edit_note, size: 20),
                label: Text(rows.length == 1 ? 'Change this 1' : 'Change these ${rows.length}'),
              ),
            )
          else
            Text(counted(rows.length, 'medicine'), style: TextStyle(fontSize: 15, color: Palette.quiet)),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<_Item>(
                sortable: _order == 'name',
                cols: [
                  const Col('Medicine', flex: 3),
                  const Col('Shelf', width: 70),
                  const Col('In stock', width: 110, right: true),
                  const Col('Price', width: 90, right: true),
                  if (seeCost) const Col('Cost', width: 80, right: true),
                  const Col('Next expiry', width: 120, right: true),
                  const Col('', width: 120, right: true),
                ],
                total: _search.text.trim().isEmpty ? null : _memo.of('total', (version, _filter), () => meds.list(filter: _filter).length),
                filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
                rows: items,
                selected: (i) => i.p?.id == _picked,
                onTap: (i) => setState(() {
                  final p = i.p;
                  if (p == null) {
                    _folded.contains(i.heading) ? _folded.remove(i.heading) : _folded.add(i.heading);
                  } else {
                    _picked = _picked == p.id ? null : p.id;
                  }
                }),
                menu: (i) => i.p == null ? const [] : [
                  RowAction('Open', (i) => setState(() => _picked = i.p!.id), icon: Icons.open_in_new),
                  if (canEdit) RowAction('Edit', (i) => _edit(i.p), icon: Icons.edit_outlined),
                  if (session.can('stock_adjust') && i.p!.stock > 0) RowAction('Count / adjust', (i) => showAdjust(context, ref, i.p!.id), icon: Icons.tune),
                  if (!session.modulesOff.contains('stock.labels'))
                    RowAction('Shelf label', (i) {
                      ref.read(labelsToPrintProvider.notifier).set([i.p!.id]);
                      ref.read(pageProvider.notifier).open('stock.labels');
                    }, icon: Icons.qr_code_2),
                ],
                emptyIcon: Icons.medication_outlined,
                emptyAction: canEdit && _search.text.isEmpty ? OutlinedButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('Add a medicine')) : null,
                empty: _search.text.isEmpty ? 'No medicines here' : 'No medicine matches "${_search.text}"',
                cells: (i) => i.p == null ? _headingCells(i, seeCost) : _cells(i.p!, seeCost, today),
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 470,
              child: picked == null ? const SizedBox() : _Detail(p: picked, onEdit: canEdit ? () => _edit(picked) : null, onClose: () => setState(() => _picked = null)),
            ),
          ]),
        ),
      ]),
    );
  }

  List<Widget> _headingCells(_Item i, bool seeCost) => [
        Row(children: [
          AnimatedRotation(turns: i.folded ? -0.25 : 0, duration: const Duration(milliseconds: 150), child: const Icon(Icons.expand_more, size: 20)),
          const SizedBox(width: 6),
          Flexible(child: cellText(i.heading, style: strongCell)),
          const SizedBox(width: 6),
          cellText('(${i.count})', style: quietCell),
        ]),
        for (var k = 0; k < (seeCost ? 6 : 5); k++) const SizedBox(),
      ];

  List<Widget> _cells(ProductRow p, bool seeCost, String today) => [
                  Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    cellText(p.name, style: strongCell),
                    if (p.generic.isNotEmpty || p.form.isNotEmpty)
                      cellText([p.form, p.generic].where((s) => s.isNotEmpty).join(' · '), style: quietCell),
                  ]),
                  cellText(p.shelf),
                  StockBar(stock: p.stock, reorderLevel: p.reorderLevel, label: units(p.stock, p.unit)),
                  cellText(shillings(p.retailPrice), right: true),
                  if (seeCost) cellText(p.cost == 0 ? '' : shillings(p.cost), right: true, style: quietCell),
                  cellText(p.nextExpiry == null ? '' : _month(p.nextExpiry!), right: true,
                      style: TextStyle(fontSize: 15.5, color: p.stock <= 0 ? Palette.quiet : expiryTone(p.nextExpiry, today))),
                  Wrap(spacing: 4, alignment: WrapAlignment.end, children: [
                    if (p.controlled) Tag('CD', colour: Palette.bad) else if (p.rxOnly) Tag('Rx', colour: Palette.accent),
                    if (p.active && p.stock <= 0) Tag('Out', colour: Palette.bad) else if (p.low) Tag('Low', colour: Palette.amber),
                  ]),
                ];
}

/// A row of the list: a medicine, or a group's heading (tap to fold).
class _Item {
  const _Item(this.p, {this.heading = '', this.count = 0, this.folded = false});
  final ProductRow? p;
  final String heading;
  final int count;
  final bool folded;
}

Groupable _groupable(ProductRow p) => (name: p.name, generic: p.generic, category: p.category, form: p.form, shelf: p.shelf);

String _month(String day) => DateFormat('MMM yyyy').format(DateTime.parse(day));

class _Detail extends ConsumerWidget {
  const _Detail({required this.p, required this.onEdit, required this.onClose});
  final ProductRow p;
  final VoidCallback? onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = Medicines(ref.watch(databaseProvider));
    final batches = meds.batches(p.id);
    final card = meds.card(p.id, limit: 60);
    final today = dayOf(ref.watch(clockProvider)());
    final canAdjust = ref.watch(sessionProvider).can('stock_adjust');
    final date = DateFormat('d MMM HH:mm');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close)),
      ]),
      // Everything under the name scrolls together, so a short window never squeezes the stock card out.
      Expanded(
        child: ListView(children: [
      Text([p.pack, if (p.barcode != null) 'barcode ${p.barcode}', if (p.category.isNotEmpty) p.category].where((s) => s.isNotEmpty).join(' · '),
          style: quietCell),
      const SizedBox(height: 14),
      FigureRow([
        Figure('In stock', '${p.stock}', note: p.unit),
        Figure('Price', shillings(p.retailPrice), note: p.wholesalePrice == null ? 'no wholesale' : 'wholesale ${shillings(p.wholesalePrice!)}'),
        if (ref.watch(sessionProvider).can('cost_view'))
          Figure('Margin', p.marginPct == null ? '–' : '${p.marginPct}%', note: p.cost == 0 ? 'no cost yet' : 'cost ${shillings(p.cost)}',
            tone: (p.marginPct ?? 1) <= 0 ? Palette.bad : null),
      ]),
      const SizedBox(height: 14),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (onEdit != null) OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
        if (canAdjust && batches.isNotEmpty)
          OutlinedButton.icon(
              onPressed: () => showAdjust(context, ref, p.id), icon: const Icon(Icons.tune), label: const Text('Count / adjust')),
        OutlinedButton.icon(
            onPressed: () => openStockCard(ref, p.id), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Stock card')),
        if (onEdit != null)
          OutlinedButton.icon(
              onPressed: () => showChangeUnit(context, ref, p), icon: const Icon(Icons.call_split), label: const Text('Change the unit')),
        if (!ref.watch(sessionProvider).modulesOff.contains('stock.labels'))
          OutlinedButton.icon(
            onPressed: () {
              ref.read(labelsToPrintProvider.notifier).set([p.id]);
              ref.read(pageProvider.notifier).open('stock.labels');
            },
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Shelf label'),
          ),
      ]),
      const SizedBox(height: 16),
      const Text('Batches', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      if (batches.isEmpty) Text('No stock. Receive a delivery to add a batch.', style: quietCell),
      for (final b in batches)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 110, child: cellText(b.batchNo.isEmpty ? 'No number' : b.batchNo)),
            Expanded(
              child: cellText(b.expiry == null ? 'No expiry' : 'Expires ${_month(b.expiry!)}',
                  style: TextStyle(fontSize: 15.5, color: expiryTone(b.expiry, today))),
            ),
            SizedBox(width: 70, child: cellText('${b.qty}', right: true, style: strongCell)),
            SizedBox(width: 90, child: cellText(ref.watch(sessionProvider).can('cost_view') ? '@ ${shillings(b.cost)}' : '', right: true, style: quietCell)),
            IconButton(
              tooltip: 'Recall this batch',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 30, height: 22),
              onPressed: () => showRecall(context, ref, b.id),
              icon: const Icon(Icons.campaign_outlined, size: 18),
            ),
          ]),
        ),
      const SizedBox(height: 16),
      const Text('Stock card', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
          for (final l in card)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
              child: Row(children: [
                SizedBox(width: 100, child: cellText(date.format(l.at), style: quietCell)),
                Expanded(child: cellText(l.document.isEmpty ? l.kindLabel : '${l.kindLabel} ${l.document}')),
                SizedBox(
                    width: 60,
                    child: cellText(l.qty > 0 ? '+${l.qty}' : '${l.qty}', right: true,
                        style: TextStyle(fontSize: 15.5, color: l.qty > 0 ? Palette.good : Palette.ink))),
                SizedBox(width: 60, child: cellText('${l.balance}', right: true, style: strongCell)),
              ]),
            ),
        ]),
      ),
    ]);
  }
}

/// Adds or edits a medicine. Returns its id when saved.
Future<String?> editMedicine(BuildContext context, WidgetRef ref, ProductRow? p) async {
  final name = TextEditingController(text: p?.name ?? '');
  final generic = TextEditingController(text: p?.generic ?? '');
  final aliases = TextEditingController(text: p?.aliases.join(', ') ?? '');
  final pack = TextEditingController(text: p?.pack ?? '');
  final unit = TextEditingController(text: p?.unit ?? 'strip');
  final barcode = TextEditingController(text: p?.barcode ?? '');
  final price = TextEditingController(text: p == null ? '' : '${p.retailPrice}');
  final wholesale = TextEditingController(text: p?.wholesalePrice == null ? '' : '${p!.wholesalePrice}');
  final reorder = TextEditingController(text: p == null ? '10' : '${p.reorderLevel}');
  final shelf = TextEditingController(text: p?.shelf ?? '');
  final category = TextEditingController(text: p?.category ?? '');
  final refill = TextEditingController(text: p?.refillDays == null ? '' : '${p!.refillDays}');
  final cost = TextEditingController(text: p == null || p.cost == 0 ? '' : '${p.cost}');
  final openQty = TextEditingController();
  final openBatch = TextEditingController();
  final openExpiry = TextEditingController();
  final rules = ref.read(settingsProvider);
  var form = p?.form ?? 'Tablets';
  var rxOnly = p?.rxOnly ?? false;
  var controlled = p?.controlled ?? false;
  var active = p?.active ?? true;
  var loose = p?.loose ?? true;
  int? sellAs = p?.sellAs;
  final db = ref.read(databaseProvider);
  // On a till that shares through the cloud, a medicine taken from the standard list is the one the other tills have.
  final shared = rxposLinked(db);
  CatalogueEntry? fromList;
  // Its VAT category, as in the RxPOS apps: '' is not classified yet (the pharmacy's default applies).
  final vatRules = Vat(db);
  var taxCat = TaxCategory.of(p?.taxCategory)?.code ?? '';
  final forms = Formulations(db).names();
  final packRows = <_PackRow>[
    for (final k in (p == null ? const <Pack>[] : packsOf(db, [p.id])[p.id] ?? const <Pack>[])) _PackRow.of(k),
  ];
  String? id;
  await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: p == null ? 'Add a medicine' : 'Edit ${p.name}',
        width: 640,
        onSave: () {
          final retail = amountOf(price.text);
          if (retail == null) return 'Enter the price';
          final ws = wholesale.text.trim().isEmpty ? null : amountOf(wholesale.text);
          if (wholesale.text.trim().isNotEmpty && ws == null) return 'The wholesale price is not a number';
          final level = int.tryParse(reorder.text.trim().isEmpty ? '0' : reorder.text.trim());
          if (level == null) return 'The reorder level is not a number';
          final every = refill.text.trim().isEmpty ? null : int.tryParse(refill.text.trim());
          if (refill.text.trim().isNotEmpty && every == null) return 'Repeat every: write a number of days';
          final unitCost = cost.text.trim().isEmpty ? null : amountOf(cost.text);
          if (cost.text.trim().isNotEmpty && unitCost == null) return 'The cost is not a number';
          OpeningStock? opening;
          if (p == null && openQty.text.trim().isNotEmpty) {
            final q = int.tryParse(openQty.text.trim());
            if (q == null) return 'Opening stock: write how many';
            final exp = openExpiry.text.trim().isEmpty ? null : readExpiry(openExpiry.text);
            if (q > 0 && exp == null) return 'Give the expiry of the opening stock, like 06/2028';
            opening = OpeningStock(qty: q, batchNo: openBatch.text, expiry: exp);
          }
          final packs = <Pack>[];
          for (final r in packRows) {
            if (r.name.text.trim().isEmpty && r.size.text.trim().isEmpty) continue;
            final size = int.tryParse(r.size.text.trim());
            if (size == null) return 'Say how many units are in each pack';
            final pr = r.price.text.trim().isEmpty ? null : amountOf(r.price.text);
            if (r.price.text.trim().isNotEmpty && pr == null) return 'A pack price is not a number';
            final pw = r.wholesale.text.trim().isEmpty ? null : amountOf(r.wholesale.text);
            if (r.wholesale.text.trim().isNotEmpty && pw == null) return 'A pack wholesale price is not a number';
            packs.add(Pack(r.name.text, size, retailPrice: pr, wholesalePrice: pw));
          }
          if (sellAs != null && !packs.any((k) => k.size == sellAs)) sellAs = null;
          try {
            id = Medicines(ref.read(databaseProvider)).save(
                ref.read(sessionProvider),
                ProductInput(
                    id: p?.id, standardId: shared && fromList != null && name.text.trim() == fromList!.name ? fromList!.id : null,
                    name: name.text, generic: generic.text, form: form, pack: pack.text, unit: unit.text,
                    barcode: barcode.text, retailPrice: retail, wholesalePrice: ws, taxCategory: taxCat, reorderLevel: level,
                    shelf: shelf.text, category: category.text, rxOnly: rxOnly || controlled, controlled: controlled, active: active,
                    packs: packs, loose: loose, sellAs: sellAs, aliases: [aliases.text], refillDays: every, cost: unitCost,
                    opening: opening),
                now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StockRefused catch (e) {
            return e.message;
          }
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Field('Name, with strength', name, required: true, autofocus: p == null),
          // A new medicine: names from the standard list, to fill in its generic name, form and unit with one click.
          if (p == null)
            FutureBuilder<StandardCatalogue>(
              future: StandardCatalogue.load(),
              builder: (_, snap) => ValueListenableBuilder<TextEditingValue>(
                valueListenable: name,
                builder: (_, typed, _) {
                  final list = snap.data;
                  if (list == null) return const SizedBox.shrink();
                  final have = {for (final r in db.select('SELECT lower(name) AS n FROM product')) r['n']! as String};
                  final hits = list.search(typed.text, have: have);
                  if (hits.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text('From the standard list:', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                      for (final e in hits)
                        ActionChip(
                          label: Text(e.name, style: const TextStyle(fontSize: 13.5)),
                          tooltip: [e.generic, e.form].where((x) => x.isNotEmpty).join(' · '),
                          onPressed: () => set(() {
                            name.text = e.name;
                            name.selection = TextSelection.collapsed(offset: e.name.length);
                            if (e.generic.isNotEmpty) generic.text = e.generic;
                            form = e.form;
                            if (e.unit.isNotEmpty) unit.text = e.unit;
                            // Shared through the cloud: the list's prices and barcode, as the other tills show it.
                            if (shared) {
                              fromList = e;
                              if (price.text.trim().isEmpty && e.price > 0) price.text = '${e.price}';
                              if (wholesale.text.trim().isEmpty && e.wholesalePrice > 0) wholesale.text = '${e.wholesalePrice}';
                              if (cost.text.trim().isEmpty && e.cost > 0) cost.text = '${e.cost}';
                              if (barcode.text.trim().isEmpty) barcode.text = e.barcode;
                            }
                          }),
                        ),
                    ]),
                  );
                },
              ),
            ),
          Field('Also called', aliases, hint: 'Other names clients use, separated by commas'),
          Row(children: [
            Expanded(child: Field('Generic name', generic)),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                      isExpanded: true,
                  initialValue: forms.contains(form) ? form : 'Other',
                  decoration: InputDecoration(labelText: 'Form', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  items: [for (final f in forms) DropdownMenuItem(value: f, child: Text(f))],
                  onChanged: (v) => set(() => form = v ?? form),
                ),
              ),
            ),
          ]),
          Row(children: [
            Expanded(child: Field('Pack note', pack, hint: 'e.g. 100 ml bottle')),
            const SizedBox(width: 12),
            SizedBox(width: 140, child: Field('Single unit', unit, hint: 'tablet')),
            const SizedBox(width: 12),
            Expanded(child: Field('Barcode', barcode)),
          ]),
          Row(children: [
            Expanded(child: Field('Cost of one, UGX', cost, digits: true, hint: 'What you pay for one')),
            const SizedBox(width: 12),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.calculate_outlined, size: 18),
                label: Text('Prices from cost (+${rules.retailMarkupPct}%)'),
                onPressed: () {
                  final c = amountOf(cost.text) ?? 0;
                  if (c <= 0) return;
                  set(() {
                    price.text = '${priceFromCost(c, rules.retailMarkupPct, roundTo: rules.priceRoundTo)}';
                    wholesale.text = '${priceFromCost(c, rules.wholesaleMarkupPct, roundTo: rules.priceRoundTo)}';
                  });
                },
              ),
            ),
          ]),
          FieldRow(children: [
            Expanded(child: Field('Price of one, UGX', price, required: true, digits: true)),
            const SizedBox(width: 12),
            Expanded(child: Field('Wholesale price, UGX', wholesale, digits: true, hint: 'Leave empty for none')),
            const SizedBox(width: 12),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: taxCat,
              decoration: InputDecoration(
                  labelText: 'VAT category', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  helperText: 'VAT is inside the price at the till. Exempt and zero-rated medicines carry none.'),
              items: [
                for (final c in TaxCategory.values) DropdownMenuItem(value: c.code, child: Text(vatRules.label(c))),
                DropdownMenuItem(value: '', child: Text('Not classified (${vatRules.label(vatRules.unclassified).toLowerCase()} for now)')),
              ],
              onChanged: (v) => set(() => taxCat = v ?? taxCat),
            ),
          ),
          FieldRow(children: [
            SizedBox(width: 130, child: Field('Reorder at', reorder, digits: true)),
            const SizedBox(width: 12),
            SizedBox(width: 120, child: Field('Shelf', shelf)),
            const SizedBox(width: 12),
            Expanded(child: Field('Category', category)),
            const SizedBox(width: 12),
            SizedBox(width: 190, child: Field('Refill every, days', refill, digits: true, hint: 'Chronic medicines')),
          ]),
          if (p == null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 8),
              child: Text('Stock already on the shelf (leave empty when it comes with a delivery)',
                  style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ),
            FieldRow(children: [
              SizedBox(width: 150, child: Field('Opening stock', openQty, digits: true, hint: 'Units')),
              const SizedBox(width: 12),
              Expanded(child: Field('Batch number', openBatch)),
              const SizedBox(width: 12),
              SizedBox(width: 160, child: Field('Expiry', openExpiry, hint: 'MM/YYYY')),
            ]),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Text('Packs: sold by the strip or box. Leave a pack price empty to charge the price of one times the units.',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
          ),
          for (var i = 0; i < packRows.length; i++)
            Row(children: [
              SizedBox(width: 150, child: Field('Pack name', packRows[i].name, hint: 'Strip')),
              const SizedBox(width: 10),
              SizedBox(width: 100, child: Field('Units in it', packRows[i].size, digits: true)),
              const SizedBox(width: 10),
              Expanded(child: Field('Price, UGX', packRows[i].price, digits: true)),
              const SizedBox(width: 10),
              Expanded(child: Field('Wholesale, UGX', packRows[i].wholesale, digits: true)),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: IconButton(
                  tooltip: 'Remove this pack',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => set(() => packRows.removeAt(i).dispose()),
                ),
              ),
            ]),
          Row(children: [
            TextButton.icon(
              onPressed: packRows.length >= 4 ? null : () => set(() => packRows.add(_PackRow.of(null))),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add a pack'),
            ),
            const Spacer(),
            if (packRows.isNotEmpty) ...[
              Text('Till starts on ', style: TextStyle(fontSize: 15, color: Palette.quiet)),
              SizedBox(
                width: 170,
                child: DropdownButton<int?>(
                  isExpanded: true,
                  value: packRows.any((r) => int.tryParse(r.size.text.trim()) == sellAs) ? sellAs : null,
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('One at a time')),
                    for (final r in packRows)
                      if ((int.tryParse(r.size.text.trim()) ?? 0) >= 2)
                        DropdownMenuItem<int?>(
                            value: int.parse(r.size.text.trim()),
                            child: Text('${r.name.text.trim().isEmpty ? 'Pack' : r.name.text.trim()} of ${r.size.text.trim()}')),
                  ],
                  onChanged: (v) => set(() => sellAs = v),
                ),
              ),
            ],
          ]),
          Wrap(spacing: 18, children: [
            if (packRows.isNotEmpty) _Tick('Sold one at a time too', loose, (v) => set(() => loose = v)),
            _Tick('Prescription only', rxOnly || controlled, controlled ? null : (v) => set(() => rxOnly = v)),
            _Tick('Controlled drug', controlled, (v) => set(() => controlled = v)),
            _Tick('On sale', active, (v) => set(() => active = v)),
          ]),
        ]),
      ),
    ),
  );
  for (final t in [name, generic, aliases, pack, unit, barcode, price, wholesale, reorder, shelf, category, refill, cost, openQty,
    openBatch, openExpiry]) {
    disposeLater(t.dispose);
  }
  for (final r in packRows) {
    disposeLater(r.dispose);
  }
  return id;
}

class _PackRow {
  _PackRow.of(Pack? k)
      : name = TextEditingController(text: k?.name ?? ''),
        size = TextEditingController(text: k == null ? '' : '${k.size}'),
        price = TextEditingController(text: k?.retailPrice == null ? '' : '${k!.retailPrice}'),
        wholesale = TextEditingController(text: k?.wholesalePrice == null ? '' : '${k!.wholesalePrice}');
  final TextEditingController name;
  final TextEditingController size;
  final TextEditingController price;
  final TextEditingController wholesale;
  void dispose() {
    for (final t in [name, size, price, wholesale]) {
      t.dispose();
    }
  }
}

class _Tick extends StatelessWidget {
  const _Tick(this.label, this.value, this.onChanged);
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Checkbox(value: value, onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false)),
        Text(label, style: TextStyle(fontSize: 15.5, color: onChanged == null ? Palette.faint : Palette.ink)),
      ]);
}


/// Sells a medicine by a smaller unit from now on (a box of 100 becomes 100 tablets).
Future<void> showChangeUnit(BuildContext context, WidgetRef ref, ProductRow p) async {
  final unit = TextEditingController();
  final per = TextEditingController();
  final packName = TextEditingController(text: p.unit.isEmpty ? '' : '${p.unit[0].toUpperCase()}${p.unit.substring(1)}');
  await showGlass<bool>(
    context: context,
    builder: (c) => SaveDialog(
      title: 'Change the unit of ${p.name}',
      saveLabel: 'Change the unit',
      onSave: () {
        final n = int.tryParse(per.text.trim());
        if (n == null) return 'Say how many of the new unit are in one ${p.unit}';
        try {
          Medicines(ref.read(databaseProvider))
              .changeUnit(ref.read(sessionProvider), p.id, newUnit: unit.text, perOld: n, packName: packName.text, now: ref.read(clockProvider)());
          ref.read(dataVersionProvider.notifier).bump();
          return null;
        } on StockRefused catch (e) {
          return e.message;
        }
      },
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('It is sold by the ${p.unit} now, at UGX ${shillings(p.retailPrice)}, with ${p.stock} in stock. '
            'After the change the stock is counted in the new unit, its price is the old price shared out, and a '
            '${p.unit} stays on the till as a pack at its old price. Past sales keep the unit they were sold in.',
            style: TextStyle(fontSize: 15, color: Palette.quiet)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Field('New unit', unit, required: true, autofocus: true, hint: 'tablet')),
          const SizedBox(width: 12),
          SizedBox(width: 250, child: Field('How many in one ${p.unit}', per, required: true, digits: true)),
          const SizedBox(width: 12),
          Expanded(child: Field('The old unit as a pack', packName)),
        ]),
      ]),
    ),
  );
  disposeLater(() {
    unit.dispose();
    per.dispose();
    packName.dispose();
  });
}
