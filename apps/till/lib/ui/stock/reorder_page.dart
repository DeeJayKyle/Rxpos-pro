import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Stock > Reorder list: what will run out before the next delivery could arrive, from the rate of sale, and what is at
/// or under its reorder level. The list can be copied to send to a supplier.
class ReorderPage extends ConsumerStatefulWidget {
  const ReorderPage({super.key});
  @override
  ConsumerState<ReorderPage> createState() => _ReorderPageState();
}

class _ReorderPageState extends ConsumerState<ReorderPage> {
  int _cover = 14;
  int _lead = 3;
  String? _supplier; // null: every supplier

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final all = StockControl(db).reorder(today: today, leadDays: _lead, coverDays: _cover);
    final suppliers = {for (final r in all) r.supplier ?? 'No supplier yet'}.toList()..sort();
    final rows = _supplier == null ? all : all.where((r) => (r.supplier ?? 'No supplier yet') == _supplier).toList();
    final value = rows.fold(0, (a, r) => a + r.qty * r.cost);
    final pharmacy = ref.watch(sessionProvider).pharmacy;
    return PageFrame(
      title: 'Reorder list',
      trailing: Row(children: [
        Text('${counted(rows.length, 'medicine')} · about UGX ${shillings(value)} at last cost', style: const TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(width: 16),
        OutlinedButton.icon(
          icon: const Icon(Icons.copy),
          label: const Text('Copy the order'),
          onPressed: rows.isEmpty
              ? null
              : () {
                  final text = StringBuffer('Order from $pharmacy, $today\n');
                  for (final r in rows) {
                    text.writeln('${r.qty} ${r.unit} ${r.name}');
                  }
                  Clipboard.setData(ClipboardData(text: text.toString()));
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('The order is copied. Paste it into WhatsApp, an email or a message.')));
                },
        ),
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
            cols: const [Col('Medicine', flex: 3), Col('In stock', width: 100, right: true), Col('Sold in 30 days', width: 140, right: true),
              Col('Lasts', width: 110, right: true), Col('Order', width: 110, right: true), Col('Last bought from', flex: 2)],
            rows: rows,
            empty: 'Nothing needs ordering',
            cells: (r) => [
              cellText(r.name, style: strongCell),
              cellText('${r.stock}', right: true, style: TextStyle(fontSize: 15.5, color: r.stock <= 0 ? Palette.bad : Palette.ink)),
              cellText('${r.sold}', right: true),
              cellText(r.daysLeft == null ? '-' : (r.daysLeft == 0 ? 'Out now' : '${r.daysLeft} days'), right: true,
                  style: TextStyle(fontSize: 15.5, color: (r.daysLeft ?? 99) <= _lead ? Palette.bad : Palette.ink)),
              cellText('${r.qty} ${r.unit}', right: true, style: strongCell),
              cellText('  ${r.supplier ?? '-'}', style: quietCell),
            ],
          ),
        ),
      ]),
    );
  }
}
