import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/stock.dart' show methodWords;
import '../../data/weekly.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';

String _change(int pct) => pct == 0 ? 'same as the week before' : '${pct > 0 ? '▲' : '▼'} ${pct.abs()}% on the week before';

/// Reports > Weekly summary: a week from Monday to Sunday beside the week before it.
class WeeklyPage extends ConsumerStatefulWidget {
  const WeeklyPage({super.key, this.weeksBack = 1});
  final int weeksBack;
  @override
  ConsumerState<WeeklyPage> createState() => _WeeklyPageState();
}

class _WeeklyPageState extends ConsumerState<WeeklyPage> {
  late int _back = widget.weeksBack; // 0: this week, 1: last week

  void _pdf(WeekSummary w) {
    final n = w.now, b = w.before;
    exportReportPdf(context, ref,
        title: 'Weekly summary',
        subtitle: '${w.monday} to ${w.sunday}',
        figures: [
          ('Sales', 'UGX ${shillings(n.sales)}'),
          ('Transactions', '${n.count}'),
          ('Average basket', 'UGX ${shillings(n.basket)}'),
          ('Gross profit', 'UGX ${shillings(n.profit)}'),
        ],
        tables: [
          ReportTable(
            heading: 'Day by day',
            columns: const ['Day', 'This week', 'Week before'],
            right: const {1, 2},
            rows: [for (var i = 0; i < 7; i++) [weekdayNames[i], shillings(n.dayValue(i)), shillings(b.dayValue(i))]],
            totals: ['Total', shillings(n.sales), shillings(b.sales)],
          ),
          ReportTable(
            heading: 'Top sellers',
            columns: const ['Medicine', 'Quantity', 'Amount'],
            right: const {1, 2},
            rows: [for (final t in w.top) [t.name, '${t.qty}', shillings(t.net)]],
          ),
          ReportTable(
            heading: 'Items that stood out',
            columns: const ['Medicine', 'This week', 'Week before', 'Change'],
            right: const {1, 2, 3},
            rows: [for (final c in w.stoodOut) [c.name, shillings(c.now), shillings(c.before), '+${c.pct}%']],
          ),
          ReportTable(
            heading: 'Slowed down',
            columns: const ['Medicine', 'This week', 'Week before', 'Change'],
            right: const {1, 2, 3},
            rows: [for (final c in w.slowed) [c.name, shillings(c.now), shillings(c.before), '${c.pct}%']],
          ),
          ReportTable(
            heading: 'Team',
            columns: const ['Person', 'Sales', 'Amount'],
            right: const {1, 2},
            rows: [for (final p in w.team) [p.name, '${p.sales}', shillings(p.net)]],
          ),
          ReportTable(
            heading: 'Payment methods',
            columns: const ['Method', 'Amount'],
            right: const {1},
            rows: [for (final e in w.methods.entries) [upFirst(methodWords(e.key)), shillings(e.value)]],
          ),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final now = ref.watch(clockProvider)();
    final monday = shiftDay(mondayOf(now), -7 * _back);
    final w = Weekly(ref.watch(databaseProvider)).week(monday);
    final n = w.now, b = w.before;
    final best = w.bestDay;
    return PageFrame(
      title: 'Weekly Summary',
      trailing: Row(children: [
        IconButton(tooltip: 'Earlier', onPressed: () => setState(() => _back++), icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 250,
          child: Text(
              _back == 0 ? 'This week · ${_span(w.monday, w.sunday)}' : _back == 1 ? 'Last week · ${_span(w.monday, w.sunday)}' : _span(w.monday, w.sunday, year: true),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ),
        IconButton(tooltip: 'Later', onPressed: _back == 0 ? null : () => setState(() => _back--), icon: const Icon(Icons.chevron_right)),
        const SizedBox(width: 12),
        PdfButton(onPressed: () => _pdf(w)),
      ]),
      child: ListView(children: [
        FigureRow([
          Figure('Sales', 'UGX ${shillings(n.sales)}', note: _change(changePct(b.sales, n.sales))),
          Figure('Transactions', '${n.count}', note: _change(changePct(b.count, n.count))),
          Figure('Average basket', 'UGX ${shillings(n.basket)}', note: _change(changePct(b.basket, n.basket))),
          Figure('Gross profit', 'UGX ${shillings(n.profit)}', note: _change(changePct(b.profit, n.profit))),
        ]),
        const SizedBox(height: 16),
        _Card(
          title: best == null ? 'Day by day' : 'Day by day · best day ${weekdayNames[best]}',
          child: n.sales == 0 && b.sales == 0
              ? SizedBox(height: 160, child: Center(child: Text('No sales in this week or the week before', style: quietCell)))
              : _PairBars(now: [for (var i = 0; i < 7; i++) n.dayValue(i)], before: [for (var i = 0; i < 7; i++) b.dayValue(i)]),
        ),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: _Card(
              title: 'Top sellers',
              child: _Rows([for (final t in w.top) (t.name, units(t.qty, t.unit), shillings(t.net))], empty: 'Nothing sold this week'),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(children: [
              _Card(
                title: 'Items that stood out',
                child: _Rows([for (final c in w.stoodOut) (c.name, c.before == 0 ? 'new this week' : 'from ${shillings(c.before)}', '+${c.pct}%')],
                    empty: 'Nothing grew much', tone: Palette.good),
              ),
              const SizedBox(height: 16),
              _Card(
                title: 'Slowed down',
                child: _Rows([for (final c in w.slowed) (c.name, 'from ${shillings(c.before)}', '${c.pct}%')], empty: 'Nothing fell by more than 30%', tone: Palette.bad),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _Card(title: 'Team', child: _Rows([for (final p in w.team) (p.name, '${p.sales} sales', shillings(p.net))], empty: 'No sales'))),
          const SizedBox(width: 16),
          Expanded(
            child: _Card(
              title: 'Payment methods',
              child: _Rows([for (final e in w.methods.entries) (upFirst(methodWords(e.key)), '', shillings(e.value))], empty: 'No payments'),
            ),
          ),
        ]),
      ]),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: Palette.softBox(radius: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

class _Rows extends StatelessWidget {
  const _Rows(this.rows, {required this.empty, this.tone});
  final List<(String, String, String)> rows;
  final String empty;
  final Color? tone;
  @override
  Widget build(BuildContext context) => rows.isEmpty
      ? Text(empty, style: TextStyle(color: Palette.quiet))
      : Column(children: [
          for (final (name, note, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5))),
                if (note.isNotEmpty) Text(note, style: TextStyle(fontSize: 13, color: Palette.quiet)),
                const SizedBox(width: 12),
                SizedBox(
                  width: 110,
                  child: Text(value, textAlign: TextAlign.right, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: tone ?? Palette.ink)),
                ),
              ]),
            ),
        ]);
}

/// Each day this week beside the same day the week before.
class _PairBars extends StatelessWidget {
  const _PairBars({required this.now, required this.before});
  final List<int> now;
  final List<int> before;
  @override
  Widget build(BuildContext context) {
    final top = [...now, ...before].fold(0, max);
    const h = 150.0;
    double height(int v) => top <= 0 ? 0 : max(0, v) / top * h;
    Widget bar(int v, Color c, String tip) => Expanded(
          child: Tooltip(
            message: tip,
            child: AnimatedContainer(
              duration: Motion.normal,
              curve: Motion.curve,
              height: height(v),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(color: c, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
            ),
          ),
        );
    return Column(children: [
      SizedBox(
        height: h + 22,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    bar(before[i], Palette.line, '${weekdayNames[i]} the week before: ${shillings(before[i])}'),
                    bar(now[i], Palette.chart, '${weekdayNames[i]}: ${shillings(now[i])}'),
                  ]),
                  const SizedBox(height: 4),
                  Text(weekdayNames[i].substring(0, 3), style: TextStyle(fontSize: 12, color: Palette.quiet)),
                ]),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        _Key(Palette.chart, 'This week'),
        const SizedBox(width: 14),
        _Key(Palette.line, 'Week before'),
      ]),
    ]);
  }
}

class _Key extends StatelessWidget {
  const _Key(this.colour, this.label);
  final Color colour;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
      ]);
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "30 Nov to 6 Dec", or "7 to 13 Dec" inside one month; with the year when asked.
String _span(String from, String to, {bool year = false}) {
  final a = DateTime.parse(from), b = DateTime.parse(to);
  final end = '${b.day} ${_months[b.month - 1]}${year ? ' ${b.year}' : ''}';
  return a.month == b.month ? '${a.day} to $end' : '${a.day} ${_months[a.month - 1]} to $end';
}
