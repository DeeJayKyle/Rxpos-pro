import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/sales_lines.dart';
import '../../state/app_state.dart';
import '../money/money_widgets.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';

/// Reports > Sales lines: every medicine on every receipt, with what it brought in and what it made.
class SalesLinesPage extends ConsumerStatefulWidget {
  const SalesLinesPage({super.key});
  @override
  ConsumerState<SalesLinesPage> createState() => _SalesLinesPageState();
}

class _SalesLinesPageState extends ConsumerState<SalesLinesPage> {
  final _medicine = TextEditingController();
  Period _period = Period.week;
  String _cashier = '';
  String _type = '';
  String _method = '';
  String _customer = '';

  static const _methods = [('', 'Any payment'), ('cash', 'Cash'), ('mobile_money', 'Mobile money'), ('card', 'Card'), ('credit', 'On credit')];
  static const _types = [('', 'Retail and wholesale'), ('retail', 'Retail'), ('wholesale', 'Wholesale')];

  @override
  void dispose() {
    _medicine.dispose();
    super.dispose();
  }

  SalesLinesFilter get _filter => SalesLinesFilter(
        cashierId: _cashier.isEmpty ? null : _cashier,
        priceList: _type.isEmpty ? null : _type,
        method: _method.isEmpty ? null : _method,
        customerId: _customer.isEmpty ? null : _customer,
        medicine: _medicine.text,
      );

  String _pct(int? bp) => bp == null ? '' : '${(bp / 100).toStringAsFixed(1)}%';

  String _subtitle(String from, String to, List<(String, String)> people, List<(String, String)> clients) => [
        '$from to $to',
        if (_cashier.isNotEmpty) 'Dispenser: ${people.firstWhere((p) => p.$1 == _cashier).$2}',
        if (_type.isNotEmpty) upFirst(_type),
        if (_method.isNotEmpty) _methods.firstWhere((m) => m.$1 == _method).$2,
        if (_customer.isNotEmpty) 'Customer: ${clients.firstWhere((c) => c.$1 == _customer).$2}',
        if (_medicine.text.trim().isNotEmpty) 'Medicine: ${_medicine.text.trim()}',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final book = SalesLines(db);
    final rows = book.lines(from: from, to: to, filter: _filter);
    final people = [for (final r in db.select('SELECT id, name FROM app_user ORDER BY name COLLATE NOCASE')) (r['id']! as String, r['name']! as String)];
    final clients = [
      for (final r in db.select('SELECT DISTINCT c.id, c.name FROM customer c JOIN sale s ON s.customer_id = c.id ORDER BY c.name COLLATE NOCASE'))
        (r['id']! as String, r['name']! as String),
    ];
    final amount = rows.fold(0, (a, r) => a + r.amount);
    final profit = rows.fold(0, (a, r) => a + r.profit);
    final qty = rows.fold(0, (a, r) => a + r.qty);
    final receipts = {for (final r in rows) r.receipt}.length;
    final medicines = {for (final r in rows) r.productId}.length;
    final below = rows.where((r) => r.belowCost).length;
    final margin = amount == 0 ? null : (profit * 10000 / amount).round();
    final date = DateFormat('d MMM HH:mm');
    final figures = [
      ('Amount', 'UGX ${shillings(amount)}', '${rows.length} lines · $receipts receipts'),
      ('Profit', 'UGX ${shillings(profit)}', margin == null ? '' : '${_pct(margin)} margin'),
      ('Quantity sold', '$qty', '$medicines medicines'),
      ('Sold below cost', '$below', below == 0 ? 'none' : 'lines'),
    ];
    return PageFrame(
      title: 'Sales lines',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p)),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Sales lines from $from to $to',
              subtitle: _subtitle(from, to, people, clients),
              figures: [for (final f in figures) (f.$1, f.$2)],
              tables: [
                ReportTable(
                  heading: '',
                  columns: const ['Date', 'Customer', 'Dispenser', 'Receipt', 'Trade name', 'Generic', 'Qty', 'Payment', 'Amount', 'Profit', 'Margin'],
                  right: const {6, 8, 9, 10},
                  rows: [
                    for (final r in rows)
                      [date.format(r.at), r.customer, r.cashier, r.receipt, r.name, r.generic, '${r.qty}', r.payment, shillings(r.amount), shillings(r.profit), _pct(r.marginBp)],
                  ],
                  totals: ['${rows.length} lines', '', '', '', '', '', '$qty', '', shillings(amount), shillings(profit), _pct(margin)],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () async {
            final path = await ref.read(returnsOutputProvider)('Sales lines $from to $to.csv', book.csv(rows));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved $path')));
          },
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('CSV'),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          for (final f in figures) Figure(f.$1, f.$2, note: f.$3.isEmpty ? null : f.$3, tone: f.$1 == 'Sold below cost' && below > 0 ? Palette.bad : null),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          SearchBox(controller: _medicine, hint: 'Medicine, trade or generic name', width: 260, onChanged: (_) => setState(() {})),
          const SizedBox(width: 10),
          Expanded(child: pickField('Dispenser', _cashier, [('', 'Everyone'), ...people], (v) => setState(() => _cashier = v))),
          const SizedBox(width: 10),
          Expanded(child: pickField('Sales type', _type, _types, (v) => setState(() => _type = v))),
          const SizedBox(width: 10),
          Expanded(child: pickField('Payment', _method, _methods, (v) => setState(() => _method = v))),
          const SizedBox(width: 10),
          Expanded(child: pickField('Customer', _customer, [('', 'Everyone'), ...clients], (v) => setState(() => _customer = v))),
        ]),
        Expanded(
          child: RowList<SaleLineRow>(
            cols: const [Col('Date', width: 104), Col('Customer', flex: 2), Col('Dispenser', width: 110), Col('Receipt', width: 128), Col('Medicine', flex: 3),
              Col('Qty', width: 64, right: true), Col('Payment', width: 120), Col('Amount', width: 104, right: true), Col('Profit', width: 96, right: true),
              Col('Margin', width: 84, right: true)],
            rows: rows,
            empty: 'No lines sold in this time',
            onTap: (r) => ref.read(pageProvider.notifier).open('sales.history'),
            cells: (r) => [
              cellText(date.format(r.at), style: quietCell),
              cellText(r.customer.isEmpty ? 'Walk-in' : r.customer),
              cellText(r.cashier),
              Row(children: [Flexible(child: cellText(r.receipt)), if (r.isReturn) ...[const SizedBox(width: 6), const Tag('return', colour: Palette.amber)]]),
              cellText(r.generic.isEmpty ? r.name : '${r.name} · ${r.generic}', style: strongCell),
              cellText('${r.qty}', right: true),
              cellText(upFirst(r.payment)),
              cellText(shillings(r.amount), right: true, style: strongCell),
              moneyText(r.profit),
              r.belowCost
                  ? const Align(alignment: Alignment.centerRight, child: Tag('loss', colour: Palette.bad))
                  : cellText(_pct(r.marginBp), right: true, style: quietCell),
            ],
          ),
        ),
      ]),
    );
  }
}
