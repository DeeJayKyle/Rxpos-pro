import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/stock_sheet.dart';
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

String _ugx(int v) => v < 0 ? '-${shillings(-v)}' : shillings(v);

/// Reports > Daily stock sheet: one line a day with sales, stock at the start and end, what was added and sold at
/// cost, profit and expenses. The same figures save as CSV for a spreadsheet.
class StockSheetPage extends ConsumerStatefulWidget {
  const StockSheetPage({super.key});
  @override
  ConsumerState<StockSheetPage> createState() => _StockSheetPageState();
}

class _StockSheetPageState extends ConsumerState<StockSheetPage> {
  Period _period = Period.month;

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
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p), options: const [Period.week, Period.month, Period.lastMonth, Period.quarter]),
        const SizedBox(width: 12),
        OutlinedButton.icon(onPressed: () => _save(from, to), icon: const Icon(Icons.download_outlined), label: const Text('Save as CSV')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Sales', 'UGX ${_ugx(sum((d) => d.sales))}', note: '${sum((d) => d.count)} sales'),
          Figure('Profit', 'UGX ${_ugx(sum((d) => d.profit))}', note: 'after the cost of what sold'),
          Figure('Expenses', 'UGX ${_ugx(sum((d) => d.expenses))}'),
          Figure('Stock added', 'UGX ${_ugx(sum((d) => d.purchases))}', note: 'at cost'),
          Figure('Other changes', 'UGX ${_ugx(sum((d) => d.other))}', note: 'write-offs, counts, expiry',
              tone: sum((d) => d.other) < 0 ? Palette.bad : null),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: RowList<SheetDay>(
            cols: const [
              Col('Day', width: 120),
              Col('Sales', flex: 2, right: true),
              Col('Profit', flex: 2, right: true),
              Col('Expenses', flex: 2, right: true),
              Col('Opening', flex: 2, right: true),
              Col('Added', flex: 2, right: true),
              Col('Sold at cost', flex: 2, right: true),
              Col('Other', flex: 2, right: true),
              Col('Closing', flex: 2, right: true),
              Col('Cash', flex: 2, right: true),
              Col('Mobile', flex: 2, right: true),
            ],
            rows: newest,
            rowHeight: 44,
            empty: 'No days in this period',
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
