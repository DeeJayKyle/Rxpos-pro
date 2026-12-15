import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../data/formulations.dart';
import '../../data/labels.dart';
import '../../data/money.dart' show csvCell;
import '../../data/stock.dart';
import '../../data/vat.dart';
import '../../state/app_state.dart';
import '../nav.dart' show mayOpen;
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dispose_later.dart';
import '../widgets/forms.dart';
import '../widgets/glass.dart';
import '../widgets/memo.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'adjust_dialog.dart';
import 'medicines_page.dart' show editMedicine;
import 'supplier_returns_page.dart' show returnsOutputProvider;

// The tabs of Stock > Medicines that RxPOS has beside Inventory: Medicine List, Quick Edit, Stock Card and Formulations.

/// The medicine the Stock Card tab shows, set by pages that open it on one medicine.
class StockCardOf extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

final stockCardOfProvider = NotifierProvider<StockCardOf, String?>(StockCardOf.new);

/// Opens the Stock Card tab on one medicine.
void openStockCard(WidgetRef ref, String productId) {
  ref.read(stockCardOfProvider.notifier).set(productId);
  ref.read(pageProvider.notifier).open('stock.card');
}

String vatLabel(int bp) => bp == 0 ? 'No VAT' : '${(bp / 100).toStringAsFixed(bp % 100 == 0 ? 0 : 2)}%';

/// A medicine's VAT as the list shows it: its category, and the rate it carries now.
String taxLabel(ProductRow p) => switch (TaxCategory.of(p.taxCategory)) {
      TaxCategory.standard => 'Standard ${Vat.pct(p.vatRateBp)}',
      TaxCategory.zero => 'Zero-rated',
      TaxCategory.exempt => 'Exempt',
      null => p.vatRateBp > 0 ? '${Vat.pct(p.vatRateBp)} (default)' : 'Not classified',
    };

/// What on a medicine's record wants a look: RxPOS's "Needs review".
List<String> recordIssues(ProductRow p) => [
      if ((p.barcode ?? '').isEmpty) 'No barcode',
      if (p.category.isEmpty) 'No category',
      if (p.cost == 0) 'No cost',
      if (p.cost > 0 && p.retailPrice < p.cost) 'Price below cost',
      if (p.retailPrice == 0) 'No price',
    ];

// ---------------------------------------------------------------------------------------------------------------------
// Medicine List

class MedicineListPage extends ConsumerStatefulWidget {
  const MedicineListPage({super.key});
  @override
  ConsumerState<MedicineListPage> createState() => _MedicineListPageState();
}

class _MedicineListPageState extends ConsumerState<MedicineListPage> {
  final _search = TextEditingController();
  final _memo = Memo();
  bool _review = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final version = ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final all = _memo.of('rows', (version, _search.text.trim()), () => Medicines(db).list(query: _search.text));
    final issues = _memo.of('issues', (version, _search.text.trim()), () => all.where((p) => recordIssues(p).isNotEmpty).length);
    final rows = _review ? all.where((p) => recordIssues(p).isNotEmpty).toList() : all;
    final packs = _memo.of('packs', version, () => packsOf(db, [for (final p in Medicines(db).list()) p.id]));
    final manage = session.can('stock_edit');
    final seeCost = session.can('cost_view');
    return PageFrame(
      title: 'Medicine List',
      trailing: Row(children: [
        Text(_review ? '$issues records need a look. Open one to fix it; nothing is changed by itself.' : counted(all.length, 'medicine'),
            style: TextStyle(fontSize: 15, color: Palette.quiet)),
        const SizedBox(width: 16),
        _review
            ? FilledButton(key: const Key('needs-review'), onPressed: () => setState(() => _review = false), child: Text('Needs review ($issues)'))
            : OutlinedButton(key: const Key('needs-review'), onPressed: () => setState(() => _review = true), child: Text('Needs review${issues > 0 ? ' ($issues)' : ''}')),
        if (mayOpen(ref.watch(sessionProvider), 'stock.names')) ...[
          const SizedBox(width: 8),
          OutlinedButton.icon(
              key: const Key('tidy-names'),
              onPressed: () => ref.read(pageProvider.notifier).open('stock.names'),
              icon: const Icon(Icons.spellcheck, size: 18),
              label: const Text('Tidy names')),
        ],
        if (manage) ...[
          const SizedBox(width: 8),
          TextButton.icon(onPressed: () => ref.read(pageProvider.notifier).open('stock.names'), icon: const Icon(Icons.auto_fix_high, size: 20), label: const Text('Tidy names')),
          const SizedBox(width: 8),
          FilledButton.icon(onPressed: () => editMedicine(context, ref, null), icon: const Icon(Icons.add), label: const Text('Add a medicine')),
        ],
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [SearchBox(controller: _search, hint: 'Name, generic name or barcode', autofocus: true, onChanged: (_) => setState(() {}))]),
        const SizedBox(height: 12),
        Expanded(
          child: RowList<ProductRow>(
            cols: [
              const Col('Medicine', flex: 3),
              const Col('Formulation', width: 120),
              const Col('Category / class', flex: 2),
              const Col('VAT', width: 110),
              const Col('Sold as', flex: 2),
              if (seeCost) const Col('Cost', width: 90, right: true),
              const Col('Wholesale', width: 100, right: true),
              const Col('Retail', width: 90, right: true),
              const Col('Stock', width: 80, right: true),
            ],
            rows: rows,
            empty: _review ? 'Every record is complete' : (_search.text.isEmpty ? 'No medicines yet' : 'No medicine matches "${_search.text}"'),
            emptyIcon: _review ? Icons.check_circle_outline : Icons.medication_outlined,
            onTap: manage ? (p) => editMedicine(context, ref, p) : (p) => openStockCard(ref, p.id),
            menu: (p) => [
              RowAction('Stock card', (p) => openStockCard(ref, p.id), icon: Icons.receipt_long_outlined),
              if (manage) RowAction('Edit', (p) => editMedicine(context, ref, p), icon: Icons.edit_outlined),
            ],
            cells: (p) => [
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: cellText(p.name, style: strongCell)),
                  if (p.controlled) ...[const SizedBox(width: 6), Tag('CD', colour: Palette.bad)] else if (p.rxOnly) ...[const SizedBox(width: 6), Tag('Rx', colour: Palette.accent)],
                  if (p.refillDays != null) ...[const SizedBox(width: 6), Tag('Chronic', colour: Palette.good)],
                ]),
                if (_review) cellText(recordIssues(p).join(' · '), style: TextStyle(fontSize: 13.5, color: Palette.amber))
                else if (p.generic.isNotEmpty) cellText(p.generic, style: quietCell),
              ]),
              cellText(p.form),
              cellText(p.category.isEmpty ? '—' : p.category, style: p.category.isEmpty ? quietCell : cellStyle),
              cellText(taxLabel(p)),
              cellText([
                p.unit + (p.loose ? '' : ' (not loose)'),
                for (final k in packs[p.id] ?? const <Pack>[]) '${k.name} of ${k.size}',
              ].join(', ')),
              if (seeCost) cellText(p.cost == 0 ? '—' : shillings(p.cost), right: true, style: quietCell),
              cellText(p.wholesalePrice == null ? '—' : shillings(p.wholesalePrice!), right: true),
              cellText(shillings(p.retailPrice), right: true, style: strongCell),
              cellText('${p.stock}', right: true,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.stock <= 0 ? Palette.bad : p.low ? Palette.amber : Palette.ink)),
            ],
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Quick Edit

enum _Q { cost, wholesale, retail, reorder, shelf, barcode }

const _spoken = {_Q.cost: 'Cost', _Q.wholesale: 'Wholesale price', _Q.retail: 'Retail price', _Q.reorder: 'Reorder level', _Q.shelf: 'Shelf', _Q.barcode: 'Barcode'};

class QuickEditPage extends ConsumerStatefulWidget {
  const QuickEditPage({super.key});
  @override
  ConsumerState<QuickEditPage> createState() => _QuickEditPageState();
}

class _QuickEditPageState extends ConsumerState<QuickEditPage> {
  final _search = TextEditingController();
  final _memo = Memo();
  bool _inStock = true;
  final _typed = <String, Map<_Q, String>>{}; // medicine id -> what was typed in each changed cell
  final _fields = <String, TextEditingController>{};

  @override
  void dispose() {
    _search.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _base(ProductRow p, _Q q) => switch (q) {
        _Q.cost => p.cost == 0 ? '' : '${p.cost}',
        _Q.wholesale => p.wholesalePrice == null ? '' : '${p.wholesalePrice}',
        _Q.retail => '${p.retailPrice}',
        _Q.reorder => '${p.reorderLevel}',
        _Q.shelf => p.shelf,
        _Q.barcode => p.barcode ?? '',
      };

  TextEditingController _field(ProductRow p, _Q q) =>
      _fields.putIfAbsent('${p.id}|${q.name}', () => TextEditingController(text: _typed[p.id]?[q] ?? _base(p, q)));

  void _typedIn(ProductRow p, _Q q, String v) {
    setState(() {
      final m = _typed.putIfAbsent(p.id, () => {});
      if (v.trim() == _base(p, q).trim()) {
        m.remove(q);
        if (m.isEmpty) _typed.remove(p.id);
      } else {
        m[q] = v;
      }
    });
  }

  void _discard() {
    setState(() {
      _typed.clear();
      for (final c in _fields.values) {
        c.dispose();
      }
      _fields.clear();
    });
  }

  /// What was typed, as changes to save, or the first thing that is not a number.
  (Map<String, QuickChange>, String?) _changes(Map<String, ProductRow> byId) {
    final out = <String, QuickChange>{};
    for (final e in _typed.entries) {
      final p = byId[e.key];
      if (p == null) continue;
      int? number(_Q q, String what) {
        final t = e.value[q];
        if (t == null) return null;
        final v = amountOf(t.trim().isEmpty ? '0' : t);
        if (v == null) throw '${p.name}: $what is not a number';
        return v;
      }

      try {
        final whole = e.value[_Q.wholesale];
        out[e.key] = QuickChange(
          cost: number(_Q.cost, 'the cost'),
          retail: number(_Q.retail, 'the retail price'),
          wholesale: whole == null || whole.trim().isEmpty ? null : number(_Q.wholesale, 'the wholesale price'),
          clearWholesale: whole != null && whole.trim().isEmpty,
          reorder: number(_Q.reorder, 'the reorder level'),
          shelf: e.value[_Q.shelf],
          barcode: e.value[_Q.barcode],
        );
      } on String catch (problem) {
        return (out, problem);
      }
    }
    return (out, null);
  }

  Future<void> _save(Map<String, ProductRow> byId) async {
    final (changes, problem) = _changes(byId);
    if (problem != null) return notify(context, problem, problem: true);
    if (changes.length > 50 &&
        !await confirmDanger(context,
            title: 'Save ${changes.length} changes?',
            body: 'This changes ${changes.length} medicines at once. Every price and cost change goes to the audit log.',
            action: 'Save all')) {
      return;
    }
    try {
      final n = Medicines(ref.read(databaseProvider)).quickSave(ref.read(sessionProvider), changes, now: ref.read(clockProvider)());
      _discard();
      ref.read(dataVersionProvider.notifier).bump();
      if (mounted) notify(context, '${counted(n, 'medicine')} saved');
    } on StockRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    }
  }

  void _barcodes(List<ProductRow> rows) {
    final missing = [for (final p in rows) if ((p.barcode ?? '').isEmpty && !(_typed[p.id]?.containsKey(_Q.barcode) ?? false)) p.id];
    try {
      final n = ShelfLabels(ref.read(databaseProvider)).makeBarcodes(ref.read(sessionProvider), missing, now: ref.read(clockProvider)());
      for (final id in missing) {
        _fields.remove('$id|barcode')?.dispose();
      }
      ref.read(dataVersionProvider.notifier).bump();
      notify(context, n == 0 ? 'Every medicine shown has a barcode' : '${counted(n, 'barcode')} made');
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final rows = _memo.of('rows', (version, _search.text.trim(), _inStock),
        () => [for (final p in Medicines(db).list(query: _search.text)) if (!_inStock || p.stock > 0) p]);
    final byId = {for (final p in rows) p.id: p};
    final mayCost = session.can('price_set') && session.can('cost_view');
    final mayPrice = session.can('price_set');
    final mayStock = session.can('stock_edit');
    final seeCost = session.can('cost_view');
    bool may(_Q q) => switch (q) { _Q.cost => mayCost, _Q.wholesale || _Q.retail => mayPrice, _ => mayStock };
    final n = _typed.length;
    Widget cell(ProductRow p, _Q q, {double width = 100, bool right = true}) {
      final changed = _typed[p.id]?.containsKey(q) ?? false;
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Semantics(
            label: '${_spoken[q]} of ${p.name}',
            child: TextField(
            key: Key('qe-${p.id}-${q.name}'),
            controller: _field(p, q),
            enabled: may(q),
            textAlign: right ? TextAlign.right : TextAlign.left,
            style: TextStyle(fontSize: 15, fontWeight: changed ? FontWeight.w600 : FontWeight.normal),
            decoration: InputDecoration(
              isDense: true,
              filled: changed,
              fillColor: Palette.amber.withValues(alpha: 0.14),
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
            ),
            onChanged: (v) => _typedIn(p, q, v),
          ),
          ),
        ),
      );
    }

    String margin(ProductRow p) {
      final cost = amountOf(_typed[p.id]?[_Q.cost] ?? '${p.cost}') ?? p.cost;
      final retail = amountOf(_typed[p.id]?[_Q.retail] ?? '${p.retailPrice}') ?? p.retailPrice;
      return cost == 0 || retail == 0 ? '—' : '${((retail - cost) * 100 / retail).round()}%';
    }

    Widget head(String t, double w, {bool right = true}) => SizedBox(
        width: w,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(t, textAlign: right ? TextAlign.right : TextAlign.left, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Palette.quiet))));
    return PageFrame(
      title: 'Quick Edit',
      trailing: Row(children: [
        if (mayStock)
          TextButton.icon(onPressed: () => _barcodes(rows), icon: const Icon(Icons.qr_code_2, size: 20), label: const Text('Generate missing barcodes')),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: n == 0 ? null : _discard, child: const Text('Discard')),
        const SizedBox(width: 8),
        FilledButton(key: const Key('qe-save'), onPressed: n == 0 ? null : () => _save(byId), child: Text(n == 0 ? 'Save changes' : 'Save ${counted(n, 'change')}')),
      ]),
      child: FillColumn(children: [
        ToolRow(children: [
          SearchBox(controller: _search, hint: 'Name, generic name or barcode', onChanged: (_) => setState(() {})),
          const SizedBox(width: 16),
          Choice<bool>(options: const [(true, 'In stock'), (false, 'All medicines')], value: _inStock, onChanged: (v) => setState(() => _inStock = v)),
          const SizedBox(width: 16),
          Expanded(
            child: Text('Type over a cell and save once. Changed cells are marked; every price change goes to the audit log.',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
          ),
        ]),
        const SizedBox(height: 12),
        // The grid keeps its columns; where the screen is narrower (a phone, a tablet upright) it slides sideways.
        Expanded(child: Sideways(width: 1000, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
          child: Row(children: [
            Expanded(child: head('Medicine', 0, right: false)),
            head('In stock', 80),
            if (seeCost) head('Cost', 110),
            head('Wholesale', 110),
            head('Retail', 110),
            if (seeCost) head('Margin', 70),
            head('Reorder at', 90),
            head('Shelf', 90, right: false),
            head('Barcode', 160, right: false),
          ]),
        ),
        Expanded(
          child: rows.isEmpty
              ? EmptyState(_inStock ? 'No medicine in stock matches' : 'No medicine matches', icon: Icons.medication_outlined)
              : ListView.builder(
                  itemCount: rows.length,
                  itemExtent: 50,
                  itemBuilder: (c, i) {
                    final p = rows[i];
                    return Container(
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                      child: Row(children: [
                        Expanded(
                            child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                                child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: strongCell))),
                        SizedBox(width: 80, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: cellText('${p.stock}', right: true))),
                        if (seeCost) cell(p, _Q.cost, width: 110),
                        cell(p, _Q.wholesale, width: 110),
                        cell(p, _Q.retail, width: 110),
                        if (seeCost) SizedBox(width: 70, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: cellText(margin(p), right: true, style: quietCell))),
                        cell(p, _Q.reorder, width: 90),
                        cell(p, _Q.shelf, width: 90, right: false),
                        cell(p, _Q.barcode, width: 160, right: false),
                      ]),
                    );
                  },
                ),
        ),
        ]))),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Stock Card

class StockCardPage extends ConsumerStatefulWidget {
  const StockCardPage({super.key});
  @override
  ConsumerState<StockCardPage> createState() => _StockCardPageState();
}

class _StockCardPageState extends ConsumerState<StockCardPage> {
  final _search = TextEditingController();
  final _memo = Memo();
  String? _picked;

  @override
  void initState() {
    super.initState();
    _picked = ref.read(stockCardOfProvider) ?? recall<String?>('stockcard.picked', null);
    if (ref.read(stockCardOfProvider) != null) Future.microtask(() => ref.read(stockCardOfProvider.notifier).set(null));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static final _date = DateFormat('d MMM yy HH:mm');

  Future<void> _csv(ProductRow p, List<StockCardLine> lines) async {
    final out = StringBuffer('Date,Type,Batch,Reference,By,In,Out,Balance\n');
    for (final l in lines.reversed) {
      out.writeln([_date.format(l.at), l.kindLabel, l.batch, l.document, l.user, l.qty > 0 ? l.qty : '', l.qty < 0 ? -l.qty : '', l.balance]
          .map(csvCell)
          .join(','));
    }
    final path = await ref.read(returnsOutputProvider)('Stock card ${p.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')}.csv', out.toString());
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    keep('stockcard.picked', _picked);
    final version = ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final meds = Medicines(db);
    final session = ref.watch(sessionProvider);
    final list = _memo.of('list', (version, _search.text.trim()), () {
      final l = meds.list(query: _search.text);
      return [...l.where((p) => p.stock > 0), ...l.where((p) => p.stock <= 0)];
    });
    final p = _picked == null ? null : meds.byId(_picked!);
    final lines = p == null ? const <StockCardLine>[] : _memo.of('card', (version, p.id), () => meds.card(p.id, limit: 2000));
    final batches = p == null ? const <BatchRow>[] : meds.batches(p.id);
    final today = dayOf(ref.watch(clockProvider)());
    return PageFrame(
      title: 'Stock Card',
      trailing: p == null
          ? null
          : Row(children: [
              if (session.can('stock_adjust') && batches.isNotEmpty)
                OutlinedButton.icon(onPressed: () => showAdjust(context, ref, p.id), icon: const Icon(Icons.tune), label: const Text('Count / adjust')),
              const SizedBox(width: 8),
              TextButton.icon(onPressed: lines.isEmpty ? null : () => _csv(p, lines), icon: const Icon(Icons.download_outlined, size: 20), label: const Text('CSV')),
            ]),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 260,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SearchBox(controller: _search, hint: 'Find a medicine', width: 260, autofocus: p == null, onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (c, i) {
                  final m = list[i];
                  return ListTile(
                    dense: true,
                    selected: m.id == _picked,
                    title: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
                    trailing: Text(units(m.stock, m.unit), style: TextStyle(fontSize: 13.5, color: m.stock <= 0 ? Palette.bad : Palette.quiet)),
                    onTap: () => setState(() => _picked = m.id),
                  );
                },
              ),
            ),
          ]),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: p == null
              ? const EmptyState('Pick a medicine to see every movement of its stock', icon: Icons.receipt_long_outlined)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(p.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  FigureRow([
                    Figure('In stock here', '${p.stock}', note: p.unit, hero: true),
                    for (final b in batches.take(3))
                      Figure(b.batchNo.isEmpty ? 'No batch number' : 'Batch ${b.batchNo}', '${b.qty}',
                          note: b.expiry == null ? 'no expiry' : 'expires ${b.expiry}',
                          tone: b.expiry != null && b.expiry!.compareTo(today) < 0 ? Palette.bad : null),
                  ]),
                  const SizedBox(height: 14),
                  Expanded(
                    child: RowList<StockCardLine>(
                      sortable: false,
                      cols: const [
                        Col('Date', width: 136),
                        Col('Type', flex: 2),
                        Col('Batch', width: 90),
                        Col('Reference', width: 92),
                        Col('By', flex: 1),
                        Col('In', width: 56, right: true),
                        Col('Out', width: 56, right: true),
                        Col('Balance', width: 80, right: true),
                      ],
                      rows: lines,
                      empty: 'No movements of this medicine yet',
                      emptyIcon: Icons.receipt_long_outlined,
                      cells: (l) => [
                        cellText(_date.format(l.at), style: quietCell),
                        cellText(l.note.isEmpty ? l.kindLabel : '${l.kindLabel} · ${l.note}'),
                        cellText(l.batch.isEmpty ? '—' : l.batch),
                        cellText(l.document.isEmpty ? '—' : l.document),
                        cellText(l.user, style: quietCell),
                        cellText(l.qty > 0 ? '${l.qty}' : '', right: true, style: TextStyle(fontSize: 15.5, color: Palette.good)),
                        cellText(l.qty < 0 ? '${-l.qty}' : '', right: true),
                        cellText('${l.balance}', right: true, style: strongCell),
                      ],
                    ),
                  ),
                ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Formulations

class FormulationsPage extends ConsumerWidget {
  const FormulationsPage({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, Formulation? f) async {
    final name = TextEditingController(text: f?.name ?? '');
    final about = TextEditingController(text: f?.description ?? '');
    final saved = await showGlass<bool>(
      context: context,
      builder: (c) => SaveDialog(
        title: f == null ? 'Add a formulation' : 'Edit ${f.name}',
        onSave: () {
          try {
            Formulations(ref.read(databaseProvider)).save(ref.read(sessionProvider), was: f?.name, name: name.text, description: about.text);
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StockRefused catch (e) {
            return e.message;
          }
        },
        body: Column(mainAxisSize: MainAxisSize.min, children: [
          Field('Name', name, autofocus: f == null),
          Field('Description', about),
          if (f != null && f.medicines > 0)
            Text('A new name is given to the ${counted(f.medicines, 'medicine')} with this formulation.', style: quietCell),
        ]),
      ),
    );
    disposeLater(() {
      name.dispose();
      about.dispose();
    });
    if (saved == true && context.mounted) notify(context, 'Formulation saved');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final rows = Formulations(ref.watch(databaseProvider)).list();
    final manage = ref.watch(sessionProvider).can('stock_edit');
    return PageFrame(
      title: 'Formulations',
      trailing: manage
          ? FilledButton.icon(onPressed: () => _edit(context, ref, null), icon: const Icon(Icons.add), label: const Text('Add a formulation'))
          : null,
      child: RowList<Formulation>(
        cols: const [Col('Name', flex: 2), Col('Description', flex: 4), Col('Medicines', width: 120, right: true)],
        rows: rows,
        onTap: manage ? (f) => _edit(context, ref, f) : null,
        menu: manage
            ? (f) => [
                  RowAction('Edit', (f) => _edit(context, ref, f), icon: Icons.edit_outlined),
                  if (!f.standard && f.medicines == 0)
                    RowAction('Remove', (f) {
                      try {
                        Formulations(ref.read(databaseProvider)).remove(ref.read(sessionProvider), f.name);
                        ref.read(dataVersionProvider.notifier).bump();
                      } on StockRefused catch (e) {
                        notify(context, e.message, problem: true);
                      }
                    }, icon: Icons.delete_outline),
                ]
            : null,
        cells: (f) => [
          cellText(f.name, style: strongCell),
          cellText(f.description.isEmpty ? (f.standard ? 'Standard' : '') : f.description, style: f.description.isEmpty ? quietCell : cellStyle),
          cellText('${f.medicines}', right: true),
        ],
      ),
    );
  }
}
