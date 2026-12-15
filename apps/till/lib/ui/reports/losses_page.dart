import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/losses.dart';
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../screen_size.dart';

/// Owner checks > Stock losses: stock taken off or found other than by selling and buying, by reason and by person,
/// with shrinkage against the cost of what was sold.
class LossesPage extends ConsumerStatefulWidget {
  const LossesPage({super.key});
  @override
  ConsumerState<LossesPage> createState() => _LossesPageState();
}

class _LossesPageState extends ConsumerState<LossesPage> {
  Period _period = recall('losses.period', Period.month);

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final now = ref.watch(clockProvider)();
    final (from, to) = _period.range(now);
    final r = stockLosses(db, from: from, to: to);
    final watch = lossWatch(db, now: now, dailyLimit: ref.watch(settingsProvider).dailyLossLimit);
    final pct = r.shrinkagePct;
    return PageFrame(
      title: 'Stock Losses',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('losses.period', p))),
        const SizedBox(width: 8),
        BusyButton(
          onPressed: r.lines.isEmpty
              ? null
              : () async {
                  final path = await ref.read(returnsOutputProvider)('Stock losses $from to $to.csv', r.csv());
                  if (context.mounted) notify(context, 'Saved $path');
                },
          icon: Icons.download_outlined,
          label: 'CSV',
          busyLabel: 'Saving…',
        ),
      ]),
      child: FillColumn(children: [
        if (!watch.clear)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Palette.badSoft, borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, color: Palette.bad),
                const SizedBox(width: 10),
                Expanded(child: Text('Loss watch today: ${watch.words}.', style: TextStyle(fontSize: 15, color: Palette.ink))),
              ]),
            ),
          ),
        FigureRow([
          Figure('Taken off', 'UGX ${shillings(r.takenOff)}', note: 'at cost', hero: true),
          Figure('Found', 'UGX ${shillings(r.found)}', note: 'counted over the system'),
          Figure('Cost of sales', 'UGX ${shillings(r.costOfSales)}', note: 'stock sold, at cost'),
          Figure('Shrinkage', pct == null ? '–' : '${pct.toStringAsFixed(1)}%',
              note: 'of the cost of sales; aim under ${LossReport.benchmarkPct.toStringAsFixed(0)}%',
              tone: pct == null ? null : (pct > LossReport.benchmarkPct ? Palette.bad : Palette.good)),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: Panes(labels: const ['Lines', 'Totals'], crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: 3,
              child: RowList<LossLine>(
                cols: const [
                  Col('Day', width: 120),
                  Col('Medicine', flex: 2),
                  Col('Reason'),
                  Col('By', width: 110),
                  Col('Approved by', width: 120),
                  Col('Qty', width: 70, right: true),
                  Col('UGX', width: 100, right: true),
                ],
                rows: r.lines,
                empty: 'No stock taken off or found in these days',
                emptyIcon: Icons.check_circle_outline,
                cells: (l) => [
                  cellText(dayShown(l.day), style: quietCell),
                  cellText(l.name, style: strongCell),
                  cellText(l.reason),
                  cellText(l.user, style: quietCell),
                  cellText(l.approvedBy, style: quietCell),
                  cellText(l.qty > 0 ? '+${l.qty}' : '${l.qty}', right: true),
                  cellText(shillings(l.value.abs()), right: true,
                      style: TextStyle(fontSize: 15.5, color: l.value < 0 ? Palette.bad : Palette.good)),
                ],
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 300,
              child: ListView(children: [
                _block('By reason', r.byReason),
                const SizedBox(height: 12),
                _block('By person', r.byPerson),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _block(String title, List<(String, int, int)> rows) => Container(
        padding: const EdgeInsets.all(14),
        decoration: Palette.softBox(radius: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (rows.isEmpty) Text('Nothing', style: TextStyle(color: Palette.quiet)),
          for (final (name, off, found) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(name, style: const TextStyle(fontSize: 14.5), overflow: TextOverflow.ellipsis)),
                Text([if (off > 0 || found == 0) '−${shillings(off)}', if (found > 0) '+${shillings(found)}'].join(' · '),
                    style: TextStyle(fontSize: 14.5, color: off > found ? Palette.bad : Palette.good)),
              ]),
            ),
        ]),
      );
}
