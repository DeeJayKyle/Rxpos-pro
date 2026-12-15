import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart' show shillings;
import '../../data/rxpos_records.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/table.dart';

/// Reports > Sales > Other tills: the pharmacy's sales at its other tills and devices (Windows, Android, the web), as
/// they came through the cloud, analysed. This till's own sales are in the other reports; these are not in its cash-up.
class RxposSalesPage extends ConsumerStatefulWidget {
  const RxposSalesPage({super.key});
  @override
  ConsumerState<RxposSalesPage> createState() => _RxposSalesPageState();
}

const _views = <(String, String)>[
  ('day', 'By day'),
  ('medicine', 'By medicine'),
  ('payment', 'By payment'),
  ('cashier', 'By cashier'),
  ('branch', 'By branch'),
  ('list', 'Every sale'),
];

class _RxposSalesPageState extends ConsumerState<RxposSalesPage> {
  int _days = recall('rxpos.sales.days', 30);
  String _view = recall('rxpos.sales.view', 'day');

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final from = dayOf(DateTime.parse(today).subtract(Duration(days: _days - 1)));
    final sum = RxposRecords(db).summary(from: from, to: today);
    final linked = db.setting('rxpos.token') is String;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        DropdownButton<int>(
          key: const Key('rxpos-days'),
          value: _days,
          items: [
            for (final n in const [1, 7, 30, 90, 365]) DropdownMenuItem(value: n, child: Text(n == 1 ? 'Today' : 'Last $n days')),
          ],
          onChanged: (v) => setState(() => _days = keep('rxpos.sales.days', v ?? _days)),
        ),
        const SizedBox(width: 18),
        DropdownButton<String>(
          key: const Key('rxpos-view'),
          value: _view,
          items: [for (final (v, label) in _views) DropdownMenuItem(value: v, child: Text(label))],
          onChanged: (v) => setState(() => _view = keep('rxpos.sales.view', v ?? _view)),
        ),
        const Spacer(),
        Flexible(
          child: Text('Not in this till\'s cash-up or its own reports', style: quietCell, overflow: TextOverflow.ellipsis),
        ),
      ]),
      const SizedBox(height: 10),
      FigureRow([
        Figure('Sales', '${sum.sales}', note: sum.returns == 0 ? 'at other tills' : 'and ${sum.returns} returns', hero: true),
        Figure('Takings', 'UGX ${shillings(sum.takings)}', note: 'with VAT, less returns'),
        Figure('Profit', 'UGX ${shillings(sum.profit)}', note: sum.cost == 0 ? 'no costs recorded' : '${sum.margin.toStringAsFixed(1)}% margin',
            tone: sum.profit < 0 ? Palette.bad : null),
        Figure('Average sale', 'UGX ${shillings(sum.average)}'),
        Figure('Refunded', '${sum.refunds}', note: sum.refunds == 0 ? null : 'UGX ${shillings(sum.refundedValue)}',
            tone: sum.refunds > 0 ? Palette.amber : null),
      ]),
      const SizedBox(height: 12),
      Expanded(child: _view == 'list' ? _list(context, sum) : _table(sum)),
      if (!linked && sum.all.isEmpty) ...[
        const SizedBox(height: 6),
        Text('Sales at the other tills come here once this till shares with the cloud (Settings > Cloud & Backups).', style: quietCell),
      ],
    ]);
  }

  Widget _table(RxposSalesSummary sum) {
    final (rows, first, sold) = switch (_view) {
      'medicine' => (sum.medicines, 'Medicine', 'Quantity'),
      'payment' => (sum.payments, 'Paid by', 'Sales'),
      'cashier' => (sum.cashiers, 'Cashier', 'Sales'),
      'branch' => (sum.branches, 'Branch', 'Sales'),
      _ => (sum.days, 'Day', 'Sales'),
    };
    final payment = _view == 'payment';
    return RowList<RxposRow>(
      key: ValueKey('rxpos-$_view'),
      cols: [
        Col(first, flex: 3),
        if (!payment) Col(sold, width: 110, right: true),
        const Col('Takings', width: 150, right: true),
        if (!payment) const Col('Profit', width: 150, right: true),
      ],
      rows: rows,
      empty: 'No sales at other tills in these days',
      emptyIcon: Icons.cloud_outlined,
      cells: (r) => [
        cellText(_view == 'day' ? dayShown(r.name) : r.name, style: strongCell),
        if (!payment) cellText('${_view == 'medicine' ? r.qty : r.sales}', right: true),
        cellText(shillings(r.takings), right: true),
        if (!payment) cellText(shillings(r.profit), right: true, style: r.profit < 0 ? strongCell.copyWith(color: Palette.bad) : cellStyle),
      ],
    );
  }

  Widget _list(BuildContext context, RxposSalesSummary sum) => RowList<RxposSale>(
        key: const ValueKey('rxpos-list'),
        cols: const [
          Col('Number', width: 150),
          Col('When', width: 170),
          Col('Client', flex: 2),
          Col('Cashier', flex: 2),
          Col('Paid by', flex: 2),
          Col('Total', width: 130, right: true),
        ],
        rows: sum.all,
        empty: 'No sales at other tills in these days',
        emptyIcon: Icons.cloud_outlined,
        onTap: (s) => _showSale(context, s, sum.branchNames),
        cells: (s) => [
          cellText(s.number.isEmpty ? s.id : s.number, style: strongCell),
          cellText('${dayShown(s.day)} ${_hm(s.at)}'),
          cellText(s.client),
          cellText(s.cashier),
          cellText(s.refunded ? 'Refunded' : s.payments.keys.join(', '), style: s.refunded ? quietCell : cellStyle),
          cellText(shillings(s.total), right: true, style: s.refunded ? quietCell.copyWith(decoration: TextDecoration.lineThrough) : cellStyle),
        ],
      );
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

void _showSale(BuildContext context, RxposSale s, Map<String, String> branches) {
  showGlass<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('${s.isReturn ? 'Credit note' : 'Sale'} ${s.number}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('${dayShown(s.day)} ${_hm(s.at)} · ${branches[s.branch] ?? s.branch} · ${s.cashier}',
                style: quietCell),
            Text('Client: ${s.client}${s.wholesale ? ' · wholesale' : ''}${s.refunded ? ' · refunded' : ''}', style: quietCell),
            const SizedBox(height: 10),
            for (final l in s.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(child: Text('${l.qty} × ${l.name}', style: const TextStyle(fontSize: 15.5))),
                  Text(shillings(l.qty * l.price), style: const TextStyle(fontSize: 15.5)),
                ]),
              ),
            const Divider(),
            if (s.discount != 0) _line('Discount', -s.discount),
            _line('VAT inside', s.tax),
            _line('Total', s.total, strong: true),
            for (final p in s.payments.entries) _line(p.key, p.value),
            if (s.cost > 0) _line('Profit', s.profit),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
    ),
  );
}

Widget _line(String label, int amount, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Expanded(child: Text(label, style: strong ? strongCell : cellStyle)),
        Text('UGX ${shillings(amount)}', style: strong ? strongCell : cellStyle),
      ]),
    );

/// Settings > Cloud & Backups > Everything in the cloud: each kind of record the pharmacy's cloud holds, how many, and
/// each record with all its fields. Nothing here can be changed: it is what the cloud holds.
class RxposEverything extends ConsumerStatefulWidget {
  const RxposEverything({super.key});
  @override
  ConsumerState<RxposEverything> createState() => _RxposEverythingState();
}

class _RxposEverythingState extends ConsumerState<RxposEverything> {
  String? _kind;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final records = RxposRecords(ref.watch(databaseProvider));
    final kinds = records.kinds();
    final kind = kinds.where((k) => k.t == _kind).firstOrNull ?? kinds.firstOrNull;
    final items = kind == null ? const <RxposItem>[] : records.items(kind.t, query: _search.text);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 330,
        child: RowList<RxposKind>(
          key: const Key('rxpos-kinds'),
          cols: const [Col('Kind', flex: 3), Col('Kept', width: 80, right: true)],
          rows: kinds,
          sortable: false,
          empty: 'Nothing from the cloud yet',
          emptyIcon: Icons.cloud_outlined,
          selected: (k) => k.t == kind?.t,
          onTap: (k) => setState(() {
            _kind = k.t;
            _search.clear();
          }),
          cells: (k) => [
            Row(children: [
              SizedBox(width: 22, child: k.usedHere ? Icon(Icons.check, size: 16, color: Palette.good) : null),
              Expanded(child: cellText(k.label, style: k.t == kind?.t ? strongCell : cellStyle)),
            ]),
            cellText('${k.count}', right: true),
          ],
        ),
      ),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (kind != null) ...[
            Row(children: [
              Expanded(
                child: Text(
                    '${kind.label}: ${kind.count} kept${kind.deleted > 0 ? ', ${kind.deleted} deleted' : ''}'
                    '${kind.usedHere ? ' · also on its own page' : ''}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              SearchBox(controller: _search, hint: 'Search ${kind.label.toLowerCase()}', width: 260, onChanged: (_) => setState(() {})),
            ]),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: RowList<RxposItem>(
              key: ValueKey('rxpos-items-${kind?.t}'),
              cols: const [Col('Record', flex: 3), Col('Details', flex: 3), Col('When', width: 190), Col('Amount', width: 130, right: true)],
              rows: items,
              empty: kind == null ? 'Nothing from the cloud yet' : 'None found',
              emptyIcon: Icons.cloud_outlined,
              onTap: (i) => _showRecord(context, i, kind?.label ?? i.t),
              cells: (i) => [
                cellText(i.title, style: strongCell),
                cellText(i.detail, style: quietCell),
                cellText('${dayShown(dayOf(i.when))} ${_hm(i.when)}'),
                cellText(i.amount == null ? '' : shillings(i.amount!), right: true),
              ],
            ),
          ),
          if (items.length >= 500) Padding(padding: const EdgeInsets.only(top: 6), child: Text('The newest 500 are shown: search to find others.', style: quietCell)),
          const SizedBox(height: 6),
          Text('Ticked kinds also have their own page here; the rest are kept as the cloud sent them.', style: quietCell),
        ]),
      ),
    ]);
  }
}

/// Opens Everything in the cloud over the page.
void showRxposEverything(BuildContext context) => showGlass<void>(
      context: context,
      builder: (c) => Dialog(
        child: SizedBox(
          width: 1180,
          height: 720,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(child: Text('Everything in the cloud', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600))),
                IconButton(key: const Key('rxpos-everything-close'), tooltip: 'Close', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
              ]),
              const SizedBox(height: 12),
              const Expanded(child: RxposEverything()),
            ]),
          ),
        ),
      ),
    );

void _showRecord(BuildContext context, RxposItem i, String kind) {
  final text = const JsonEncoder.withIndent('  ').convert(i.rec);
  showGlass<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('$kind: ${i.title}'),
      content: SizedBox(
        width: 620,
        height: 460,
        child: SingleChildScrollView(
          child: SelectableText(
            '${i.deleted ? 'Deleted\n\n' : ''}$text',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
    ),
  );
}
