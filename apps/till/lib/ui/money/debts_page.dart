import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../data/stock.dart' show methodWords;
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/record_link.dart';
import '../widgets/table.dart';
import 'money_widgets.dart';
import '../widgets/common.dart';

/// Money > Debtors and creditors: who owes the pharmacy and whom the pharmacy owes, on one page.
class DebtsPage extends ConsumerStatefulWidget {
  const DebtsPage({super.key, this.owedToUs = true});
  final bool owedToUs; // Debtors, or Creditors: each its own entry, as in the RxPOS apps
  @override
  ConsumerState<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends ConsumerState<DebtsPage> {
  final _search = TextEditingController();
  late final bool _owedToUs = widget.owedToUs;

  static const _kinds = {'customer': 'Customer', 'insurer': 'Insurer', 'supplier': 'Supplier'};

  /// "2 customers · 1 insurer", in the order customers, insurers, suppliers; "Nobody" when empty.
  static String _who(List<DebtRow> rows) {
    if (rows.isEmpty) return 'Nobody';
    final parts = [
      for (final (k, one, many) in const [('customer', 'customer', 'customers'), ('insurer', 'insurer', 'insurers'), ('supplier', 'supplier', 'suppliers')])
        if (rows.where((d) => d.kind == k).length case final n when n > 0) counted(n, one, many),
    ];
    return parts.join(' · ');
  }
  static const _pages = {'customer': 'sales.customers', 'insurer': 'sales.insurers', 'supplier': 'money.suppliers'};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final money = Money(ref.watch(databaseProvider));
    final all = money.debts();
    final owedToUs = all.where((d) => d.amount > 0).toList();
    final weOwe = all.where((d) => d.amount < 0).toList();
    final q = _search.text.trim().toLowerCase();
    final rows = [for (final d in _owedToUs ? owedToUs : weOwe) if (q.isEmpty || d.name.toLowerCase().contains(q) || d.phone.contains(q)) d];
    return PageFrame(
      title: _owedToUs ? 'Debtors' : 'Creditors',
      trailing: Row(children: [
        SearchBox(controller: _search, hint: 'Name or phone', width: 200, onChanged: (_) => setState(() {})),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Debtors and creditors',
              subtitle: 'As at ${dayShown(dayOf(ref.read(clockProvider)()))}',
              tables: [
                ReportTable(
                  heading: 'Owe the pharmacy',
                  columns: const ['Name', 'Kind', 'Phone', 'UGX'],
                  right: const {3},
                  rows: [for (final d in owedToUs) [d.name, _kinds[d.kind]!, d.phone, shillings(d.amount)]],
                  totals: ['Total', '', '', shillings(owedToUs.fold(0, (a, d) => a + d.amount))],
                ),
                ReportTable(
                  heading: 'The pharmacy owes',
                  columns: const ['Name', 'Kind', 'Phone', 'UGX'],
                  right: const {3},
                  rows: [for (final d in weOwe) [d.name, d.kind == 'customer' ? 'Credit held' : _kinds[d.kind]!, d.phone, shillings(-d.amount)]],
                  totals: ['Total', '', '', shillings(weOwe.fold(0, (a, d) => a - d.amount))],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        BusyButton(
          onPressed: () async {
            final path = await ref.read(returnsOutputProvider)('Debtors and creditors ${dayOf(ref.read(clockProvider)())}.csv', money.debtsCsv(all));
            if (context.mounted) notify(context, 'Saved $path');
          },
          icon: Icons.download_outlined,
          label: 'CSV',
          busyLabel: 'Saving…',
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Owed to the pharmacy', 'UGX ${shillings(owedToUs.fold(0, (a, d) => a + d.amount))}', note: _who(owedToUs)),
          Figure('The pharmacy owes', 'UGX ${shillings(weOwe.fold(0, (a, d) => a - d.amount))}', note: _who(weOwe)),
        ]),
        const SizedBox(height: 16),
        Expanded(
          flex: 3,
          child: RowList<DebtRow>(
            cols: const [Col('Name', flex: 3), Col('Kind', width: 120), Col('Phone', width: 150), Col('UGX', width: 140, right: true)],
            total: _search.text.trim().isEmpty ? null : (_owedToUs ? owedToUs : weOwe).length,
            filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
            rows: rows,
            emptyIcon: Icons.handshake_outlined,
            empty: _owedToUs ? 'Nobody owes the pharmacy' : 'The pharmacy owes nobody',
            onTap: (d) => ref.read(pageProvider.notifier).open(_pages[d.kind]!),
            cells: (d) => [
              RecordLink(d.name,
                  style: strongCell,
                  onTap: () => openRecord(ref, switch (d.kind) { 'supplier' => 'money.suppliers', 'insurer' => 'sales.insurers', _ => 'sales.customers' }, d.id)),
              cellText(d.kind == 'customer' && d.amount < 0 ? 'Credit held' : _kinds[d.kind]!, style: quietCell),
              d.phone.isEmpty ? cellText('–', style: quietCell) : cellText(d.phone),
              moneyText(d.amount.abs(), strong: true),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text('Payment history', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Expanded(
          flex: 2,
          child: RowList<BalancePayment>(
            cols: const [Col('Date', width: 170), Col('Payment', width: 130), Col('Name', flex: 3), Col('Method', width: 140), Col('Note', flex: 2),
              Col('Amount', width: 140, right: true)],
            rows: money.paymentHistory(received: _owedToUs),
            emptyIcon: Icons.receipt_long_outlined,
            empty: _owedToUs ? 'No payments received on a balance yet' : 'No payments made to suppliers yet',
            cells: (p) => [
              cellText(DateFormat('d MMM yyyy HH:mm').format(p.at), style: quietCell),
              cellText(p.number),
              cellText(p.name, style: strongCell),
              cellText(upFirst(methodWords(p.method))),
              cellText(p.note, style: quietCell),
              moneyText(p.amount),
            ],
          ),
        ),
      ]),
    );
  }
}
