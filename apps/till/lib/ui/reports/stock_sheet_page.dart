import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/stock_sheet.dart';
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';

String _ugx(int v) => shillings(v); // negatives with a true minus sign

/// Reports > Daily stock sheet: one line a day with sales, stock at the start and end, what was added and sold at
/// cost, profit and expenses. The same figures save as CSV for a spreadsheet.
class StockSheetPage extends ConsumerStatefulWidget {
  const StockSheetPage({super.key});
  @override
  ConsumerState<StockSheetPage> createState() => _StockSheetPageState();
}

class _StockSheetPageState extends ConsumerState<StockSheetPage> {
  Period _period = recall('stock_sheet.period1', Period.month);

  Future<void> _save(String from, String to) async {
    final csv = StockSheet(ref.read(databaseProvider)).csv(from: from, to: to);
    final path = await ref.read(returnsOutputProvider)('Daily stock sheet $from to $to.csv', csv);
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final days = StockSheet(ref.watch(databaseProvider)).days(from: from, to: to);
    int sum(int Function(SheetDay d) f) => days.fold(0, (a, d) => a + f(d));
    final newest = days.reversed.toList();
    return PageFrame(
      title: 'Daily stock sheet',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('stock_sheet.period1', p)), options: const [Period.week, Period.month, Period.lastMonth, Period.quarter]),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Daily stock sheet',
              subtitle: '${dayShown(from)} to ${dayShown(to)}',
              figures: [
                ('Sales', 'UGX ${_ugx(sum((d) => d.sales))}'),
                ('Profit', 'UGX ${_ugx(sum((d) => d.profit))}'),
                ('Expenses', 'UGX ${_ugx(sum((d) => d.expenses))}'),
                ('Stock added', 'UGX ${_ugx(sum((d) => d.purchases))}'),
              ],
              tables: [
                ReportTable(
                  heading: 'Day by day',
                  columns: const ['Day', 'Sales', 'Profit', 'Expenses', 'Opening', 'Added', 'Sold at cost', 'Other', 'Closing'],
                  right: const {1, 2, 3, 4, 5, 6, 7, 8},
                  rows: [
                    for (final d in days)
                      [dayShown(d.day), _ugx(d.sales), _ugx(d.profit), _ugx(d.expenses), _ugx(d.opening), _ugx(d.purchases), _ugx(d.soldCost), _ugx(d.other), _ugx(d.closing)],
                  ],
                  totals: ['Total', _ugx(sum((d) => d.sales)), _ugx(sum((d) => d.profit)), _ugx(sum((d) => d.expenses)), '', _ugx(sum((d) => d.purchases)),
                    _ugx(sum((d) => d.soldCost)), _ugx(sum((d) => d.other)), ''],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        BusyButton(onPressed: () => _save(from, to), icon: Icons.download_outlined, label: 'Save as CSV', busyLabel: 'Saving…'),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Sales', 'UGX ${_ugx(sum((d) => d.sales))}', note: '${sum((d) => d.count)} sales'),
          Figure('Profit', 'UGX ${_ugx(sum((d) => d.profit))}', note: 'after cost'),
          Figure('Expenses', 'UGX ${_ugx(sum((d) => d.expenses))}'),
          Figure('Stock added', 'UGX ${_ugx(sum((d) => d.purchases))}', note: 'at cost'),
          Figure('Other changes', 'UGX ${_ugx(sum((d) => d.other))}', note: 'counts, write-offs, expired stock',
              tone: sum((d) => d.other) < 0 ? Palette.bad : null),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: RowList<SheetDay>(
            cols: const [
              Col('Day', width: 124),
              Col('Sales', flex: 5, right: true),
              Col('Profit', flex: 5, right: true),
              Col('Expenses', flex: 6, right: true),
              Col('Opening', flex: 6, right: true),
              Col('Added', flex: 6, right: true),
              Col('Sold at cost', flex: 7, right: true),
              Col('Other', flex: 6, right: true),
              Col('Closing', flex: 7, right: true),
              Col('Cash', flex: 5, right: true),
              Col('Mobile', flex: 5, right: true),
            ],
            rows: newest,
            rowHeight: 44,
            empty: 'No days in this period',
            totals: [
              cellText('Total', style: strongCell),
              for (final v in [
                newest.fold<int>(0, (s, d) => s + d.sales),
                newest.fold<int>(0, (s, d) => s + d.profit),
                newest.fold<int>(0, (s, d) => s + d.expenses),
              ])
                cellText(_ugx(v), right: true, style: strongCell),
              const SizedBox(),
              cellText(_ugx(newest.fold<int>(0, (s, d) => s + d.purchases)), right: true, style: strongCell),
              cellText(_ugx(newest.fold<int>(0, (s, d) => s + d.soldCost)), right: true, style: strongCell),
              Builder(builder: (_) {
                final other = newest.fold<int>(0, (s, d) => s + d.other);
                return cellText(_ugx(other), right: true, style: strongCell.copyWith(color: other < 0 ? Palette.bad : null));
              }),
              const SizedBox(),
              cellText(_ugx(newest.fold<int>(0, (s, d) => s + d.cash)), right: true, style: strongCell),
              cellText(_ugx(newest.fold<int>(0, (s, d) => s + d.mobileMoney)), right: true, style: strongCell),
            ],
            cells: (d) => [
              cellText(sheetDayName(d.day), style: strongCell),
              cellText(_ugx(d.sales), right: true),
              cellText(_ugx(d.profit), right: true, style: TextStyle(fontSize: 15.5, color: d.profit < 0 ? Palette.bad : Palette.ink)),
              cellText(_ugx(d.expenses), right: true, style: quietCell),
              cellText(_ugx(d.opening), right: true, style: quietCell),
              cellText(_ugx(d.purchases), right: true),
              cellText(_ugx(d.soldCost), right: true),
              cellText(_ugx(d.other), right: true, style: TextStyle(fontSize: 15.5, color: d.other < 0 ? Palette.bad : Palette.quiet)),
              cellText(_ugx(d.closing), right: true, style: strongCell),
              cellText(_ugx(d.cash), right: true, style: quietCell),
              cellText(_ugx(d.mobileMoney), right: true, style: quietCell),
            ],
          ),
        ),
      ]),
    );
  }
}
