import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../data/weekly.dart';
import '../theme.dart';
import 'report_pages.dart' show Bars;

/// "Last week at a glance": shown once a week on each computer to people who see reports.
class WeeklyGlance extends StatelessWidget {
  const WeeklyGlance({super.key, required this.week, required this.onOpen});
  final WeekSummary week;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final n = week.now, b = week.before;
    final pct = changePct(b.sales, n.sales);
    final best = week.bestDay;
    final top = week.top.isEmpty ? null : week.top.first;
    final stood = week.stoodOut.isEmpty ? null : week.stoodOut.first;
    return AlertDialog(
      title: const Text('Last week at a glance'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${week.monday} to ${week.sunday}', style: const TextStyle(fontSize: 13.5, color: Palette.quiet)),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('UGX ${shillings(n.sales)}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            const SizedBox(width: 12),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(pct == 0 ? 'same as before' : '${pct > 0 ? '▲' : '▼'} ${pct.abs()}%',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: pct < 0 ? Palette.bad : Palette.good)),
            ),
          ]),
          const SizedBox(height: 4),
          Text([
            '${n.count} sales',
            if (best != null) 'best day ${weekdayNames[best]}',
          ].join(' · '), style: const TextStyle(fontSize: 14, color: Palette.quiet)),
          const SizedBox(height: 14),
          Bars(values: [for (var i = 0; i < 7; i++) n.dayValue(i)], labels: [for (final d in weekdayNames) d.substring(0, 3)], height: 80, highlightLast: false),
          const SizedBox(height: 10),
          if (top != null) _line('Top seller', top.name),
          if (stood != null) _line('Stood out', '${stood.name}, ${stood.before == 0 ? 'new' : '+${stood.pct}%'}'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            onOpen();
          },
          child: const Text('Full weekly report'),
        ),
      ],
    );
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 90, child: Text(label, style: const TextStyle(fontSize: 14, color: Palette.quiet))),
          Expanded(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600))),
        ]),
      );
}
