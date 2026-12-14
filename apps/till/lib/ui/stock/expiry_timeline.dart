import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';

import '../../core/money.dart';
import '../../data/insights.dart';
import '../../data/stock.dart';
import '../theme.dart';
import '../widgets/table.dart';
import 'expiry_calendar.dart' show ExpiryTone, expiryTone;

/// Stock > Expiry, timeline view: a bar a month for the next twelve, as high as the stock (at cost) that expires in it,
/// with what has already expired first. Clicking a bar lists its batches underneath.
class ExpiryTimeline extends StatefulWidget {
  const ExpiryTimeline({super.key, required this.rows, required this.today, required this.warnDays, required this.onPick});
  final List<ExpiryRow> rows; // every batch with an expiry
  final DateTime today;
  final int warnDays;
  final ValueChanged<ExpiryRow> onPick;
  @override
  State<ExpiryTimeline> createState() => _ExpiryTimelineState();
}

class _ExpiryTimelineState extends State<ExpiryTimeline> {
  int? _picked; // index into the months; null: the first with stock

  Color _colour(ExpiryMonth m) {
    if (m.month == null) return Palette.bad;
    final last = DateTime(m.month!.year, m.month!.month + 1, 0);
    return switch (expiryTone(DateFormat('yyyy-MM-dd').format(last), widget.today, widget.warnDays)) {
      ExpiryTone.expired || ExpiryTone.urgent => Palette.bad,
      ExpiryTone.soon => Palette.amber,
      ExpiryTone.later => Palette.accent,
    };
  }

  @override
  Widget build(BuildContext context) {
    final today = DateFormat('yyyy-MM-dd').format(widget.today);
    final months = expiryMonths(widget.rows, today);
    final top = months.fold(0, (a, m) => m.value > a ? m.value : a);
    final first = months.indexWhere((m) => m.rows.isNotEmpty);
    final picked = _picked ?? (first < 0 ? 1 : first);
    final shown = months[picked];
    final mon = DateFormat('MMM');
    final year = DateFormat('yyyy');
    int sum(Iterable<ExpiryMonth> l) => l.fold(0, (a, m) => a + m.value);
    final day = dayFormat();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Already expired', 'UGX ${shillings(months.first.value)}', tone: months.first.value > 0 ? Palette.bad : null, hero: true),
        Figure('Next 3 months', 'UGX ${shillings(sum(months.skip(1).take(3)))}'),
        Figure('Next 12 months', 'UGX ${shillings(sum(months.skip(1)))}'),
      ]),
      const SizedBox(height: 14),
      SizedBox(
        height: 190,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, m) in months.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == picked,
                label: '${m.month == null ? 'Already expired' : DateFormat('MMMM yyyy').format(m.month!)}: '
                    '${counted(m.rows.length, 'batch', 'batches')}, UGX ${shillings(m.value)} at cost',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _picked = i),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
                    decoration: BoxDecoration(
                      color: i == picked ? Palette.accent.withValues(alpha: 0.08) : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Text(m.value == 0 ? '' : _short(m.value), style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                      const SizedBox(height: 3),
                      Container(
                        height: top == 0 ? 2 : 2 + 120 * m.value / top,
                        decoration: BoxDecoration(
                          color: m.value == 0 ? Palette.line : _colour(m).withValues(alpha: i == picked ? 1 : 0.75),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(m.month == null ? 'Expired' : mon.format(m.month!),
                          style: TextStyle(fontSize: 13.5, fontWeight: i == picked ? FontWeight.w700 : FontWeight.w500,
                              color: m.month == null ? Palette.bad : Palette.ink)),
                      Text(m.month == null ? '' : (m.month!.month == 1 || i == 1 ? year.format(m.month!) : ''),
                          style: TextStyle(fontSize: 11.5, color: Palette.quiet)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      Text(
        '${shown.month == null ? 'Already expired' : DateFormat('MMMM yyyy').format(shown.month!)} · '
        '${counted(shown.rows.length, 'batch', 'batches')} · UGX ${shillings(shown.value)} at cost',
        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 4),
      Expanded(
        child: RowList<ExpiryRow>(
          cols: const [Col('Medicine', flex: 3), Col('Shelf', width: 80), Col('Batch', width: 120), Col('Expires', width: 130),
            Col('Left', width: 100, right: true), Col('Worth at cost', width: 130, right: true)],
          rows: [...shown.rows]..sort((a, b) => b.value.compareTo(a.value)),
          emptyIcon: Icons.event_available,
          empty: shown.month == null ? 'Nothing on the shelves has expired' : 'Nothing expires this month',
          onTap: widget.onPick,
          cells: (r) => [
            cellText(r.name, style: strongCell),
            cellText(r.shelf),
            cellText(r.batchNo.isEmpty ? '–' : r.batchNo),
            cellText(day.format(DateTime.parse(r.expiry)), style: TextStyle(fontSize: 15.5, color: r.expiry.compareTo(today) < 0 ? Palette.bad : Palette.ink)),
            cellText(units(r.qty, r.unit), right: true),
            cellText(shillings(r.value), right: true, style: strongCell),
          ],
        ),
      ),
    ]);
  }

  /// "1.2M", "350K", "900": short enough to sit over a bar.
  static String _short(int v) {
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(v >= 10000000 ? 0 : 1)}M';
    if (v >= 1000) return '${(v / 1000).round()}K';
    return '$v';
  }
}
