import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/reports.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';

String _ugx(int v) => v < 0 ? '-${shillings(-v)}' : shillings(v);

/// Bars for a short series, drawn plainly: the tallest bar fills the height.
class Bars extends StatelessWidget {
  const Bars({super.key, required this.values, required this.labels, this.height = 150, this.highlightLast = true});
  final List<int> values;
  final List<String> labels;
  final double height;
  final bool highlightLast;
  @override
  Widget build(BuildContext context) {
    final top = values.fold(0, max);
    return SizedBox(
      height: height + 22,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            child: Tooltip(
              message: '${labels[i]}: ${_ugx(values[i])}',
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                AnimatedContainer(
                  duration: Motion.normal,
                  curve: Motion.curve,
                  height: top <= 0 ? 0 : max(0, values[i]) / top * height,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: highlightLast && i == values.length - 1 ? Palette.accent : Palette.accentSoft,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ),
                const SizedBox(height: 4),
                Text(labels[i], maxLines: 1, overflow: TextOverflow.clip, style: const TextStyle(fontSize: 12, color: Palette.quiet)),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child, this.action});
  final String title;
  final Widget child;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            ?action,
          ]),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

/// Reports > Dashboard: today at a glance, and what needs attention.
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final now = ref.watch(clockProvider)();
    final today = dayOf(now);
    final reports = Reports(db);
    final t = reports.totals(from: today, to: today);
    final y = dayOf(now.subtract(const Duration(days: 1)));
    final yt = reports.totals(from: y, to: y);
    final from14 = dayOf(now.subtract(const Duration(days: 13)));
    final days = {for (final d in reports.byDay(from: from14, to: today)) d.day: d};
    final series = [for (var i = 13; i >= 0; i--) dayOf(now.subtract(Duration(days: i)))];
    final top = reports.byItem(from: dayOf(now.subtract(const Duration(days: 6))), to: today, limit: 6);
    final meds = Medicines(db);
    final low = meds.list(filter: 'low').length;
    final out = meds.list(filter: 'out').length;
    final expiring = StockControl(db).expiring(dayOf(DateTime(now.year, now.month + 3, now.day)));
    final expired = expiring.where((e) => e.expiry.compareTo(today) < 0).length;
    final owedIn = Customers(db).totalOwed();
    final owedOut = Purchasing(db).suppliers().fold(0, (a, s) => a + s.owed);
    final waitingRx = Prescriptions(db).missing().length;
    void open(String page) {
      if (mayOpen(session, page)) ref.read(pageProvider.notifier).open(page);
    }

    Widget warn(String text, int n, String page, {Color colour = Palette.amber}) => InkWell(
          onTap: () => open(page),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: n == 0 ? Palette.good : colour, shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5))),
              Text('$n', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              const Icon(Icons.chevron_right, color: Palette.faint),
            ]),
          ),
        );

    return PageFrame(
      title: 'Dashboard',
      trailing: Text(DateFormat('EEEE d MMMM').format(now), style: const TextStyle(fontSize: 16, color: Palette.quiet)),
      child: ListView(children: [
        FigureRow([
          Figure('Sales today', 'UGX ${shillings(t.net)}', note: '${counted(t.sales, 'sale')} · yesterday ${shillings(yt.net)}'),
          Figure('Profit today', 'UGX ${_ugx(t.profit)}', note: t.netWithoutVat == 0 ? 'no sales yet' : '${t.marginPct.toStringAsFixed(0)}% margin'),
          Figure('Average sale', 'UGX ${shillings(t.average)}', note: t.returns == 0 ? 'no returns' : counted(t.returns, 'return')),
          Figure('Customers owe', 'UGX ${shillings(owedIn)}', note: 'owed to suppliers ${shillings(owedOut)}'),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 3,
            child: _Box(
              title: 'Sales, last 14 days',
              child: Bars(
                values: [for (final d in series) days[d]?.net ?? 0],
                labels: [for (final d in series) DateFormat('d').format(DateTime.parse(d))],
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 2,
            child: _Box(
              title: 'Needs attention',
              child: Column(children: [
                warn('Out of stock', out, 'stock.medicines', colour: Palette.bad),
                warn('Low, at or under the reorder level', low, 'stock.reorder'),
                warn('Expired, still on the shelf', expired, 'stock.expiry', colour: Palette.bad),
                warn('Expiring within 3 months', expiring.length - expired, 'stock.expiry'),
                warn('Sales waiting for a prescription', waitingRx, 'sales.prescriptions'),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _Box(
          title: 'Best sellers, last 7 days',
          action: TextButton(onPressed: () => open('reports.sales'), child: const Text('Sales and profit')),
          child: top.isEmpty
              ? const Text('No sales in the last 7 days', style: quietCell)
              : Column(children: [
                  for (final i in top)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(children: [
                        Expanded(child: cellText(i.name)),
                        SizedBox(width: 120, child: cellText('${i.qty} ${i.unit}', right: true, style: quietCell)),
                        SizedBox(width: 130, child: cellText('UGX ${shillings(i.net)}', right: true, style: strongCell)),
                      ]),
                    ),
                ]),
        ),
      ]),
    );
  }
}

/// Reports > Sales and profit: totals, by day, by medicine, by person and by payment, for a stretch of days.
class SalesReportPage extends ConsumerStatefulWidget {
  const SalesReportPage({super.key});
  @override
  ConsumerState<SalesReportPage> createState() => _SalesReportPageState();
}

class _SalesReportPageState extends ConsumerState<SalesReportPage> {
  Period _period = Period.week;
  String _view = 'medicine';

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final reports = Reports(ref.watch(databaseProvider));
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final t = reports.totals(from: from, to: to);
    final byDay = reports.byDay(from: from, to: to);
    final methods = reports.byMethod(from: from, to: to);
    return PageFrame(
      title: 'Sales and profit',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p)),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Sales and profit',
              subtitle: '$from to $to',
              figures: [
                ('Sales', 'UGX ${shillings(t.salesValue)}'),
                ('Returns', 'UGX ${shillings(t.returnsValue)}'),
                ('Without VAT', 'UGX ${shillings(t.netWithoutVat)}'),
                ('Cost of goods', 'UGX ${shillings(t.cost)}'),
                ('Profit', 'UGX ${_ugx(t.profit)}'),
                ('Margin', '${t.marginPct.toStringAsFixed(1)}%'),
              ],
              tables: [
                ReportTable(
                  heading: 'By medicine',
                  columns: const ['Medicine', 'Sold', 'After returns, no VAT', 'Cost', 'Profit', 'Margin'],
                  right: const {1, 2, 3, 4, 5},
                  rows: [
                    for (final i in reports.byItem(from: from, to: to))
                      [i.name, '${i.qty} ${i.unit}', _ugx(i.net), shillings(i.cost), _ugx(i.profit), '${i.marginPct.toStringAsFixed(0)}%'],
                  ],
                ),
                ReportTable(
                  heading: 'By day',
                  columns: const ['Day', 'Sales', 'After returns, no VAT', 'Profit'],
                  right: const {1, 2, 3},
                  rows: [for (final d in byDay) [d.day, '${d.sales}', _ugx(d.net), _ugx(d.profit)]],
                ),
                ReportTable(
                  heading: 'By person',
                  columns: const ['Person', 'Sales', 'Discounts given', 'Takings'],
                  right: const {1, 2, 3},
                  rows: [for (final p in reports.byPerson(from: from, to: to)) [p.name, '${p.sales}', shillings(p.discounts), shillings(p.net)]],
                ),
                ReportTable(
                  heading: 'By payment',
                  columns: const ['Paid by', 'Less refunds'],
                  right: const {1},
                  rows: [for (final e in methods.entries) [upFirst(methodWords(e.key)), _ugx(e.value)]],
                ),
              ]),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Sales', 'UGX ${shillings(t.salesValue)}', note: '${counted(t.sales, 'sale')} · discounts ${shillings(t.discounts)}'),
          Figure('Returns', 'UGX ${shillings(t.returnsValue)}', note: counted(t.returns, 'credit note')),
          Figure('Without VAT', 'UGX ${shillings(t.netWithoutVat)}', note: 'VAT ${shillings(t.salesVat - t.returnsVat)}'),
          Figure('Cost of goods', 'UGX ${shillings(t.cost)}', note: 'from the batches sold'),
          Figure('Profit', 'UGX ${_ugx(t.profit)}', note: '${t.marginPct.toStringAsFixed(1)}% margin', tone: t.profit < 0 ? Palette.bad : Palette.good),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'medicine', label: Text('By medicine')),
              ButtonSegment(value: 'day', label: Text('By day')),
              ButtonSegment(value: 'person', label: Text('By person')),
              ButtonSegment(value: 'payment', label: Text('By payment')),
              ButtonSegment(value: 'hour', label: Text('By hour')),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _view = s.first),
          ),
        ]),
        const SizedBox(height: 10),
        Expanded(
          child: switch (_view) {
            'day' => RowList<DayLine>(
                cols: const [Col('Day', flex: 2), Col('Sales', width: 100, right: true), Col('After returns, no VAT', width: 200, right: true),
                  Col('Profit', width: 140, right: true)],
                rows: byDay.reversed.toList(),
                empty: 'No sales in this time',
                cells: (d) => [
                  cellText(DateFormat('EEE d MMM yyyy').format(DateTime.parse(d.day))),
                  cellText('${d.sales}', right: true),
                  cellText(_ugx(d.net), right: true),
                  cellText(_ugx(d.profit), right: true, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: d.profit < 0 ? Palette.bad : Palette.ink)),
                ],
              ),
            'person' => RowList<PersonLine>(
                cols: const [Col('Person', flex: 2), Col('Sales', width: 100, right: true), Col('Discounts given', width: 160, right: true),
                  Col('Takings', width: 140, right: true)],
                rows: reports.byPerson(from: from, to: to),
                empty: 'No sales in this time',
                cells: (p) => [
                  cellText(p.name, style: strongCell),
                  cellText('${p.sales}', right: true),
                  cellText(shillings(p.discounts), right: true),
                  cellText(shillings(p.net), right: true, style: strongCell),
                ],
              ),
            'payment' => RowList<MapEntry<String, int>>(
                cols: const [Col('Paid by', flex: 2), Col('Less refunds', width: 160, right: true)],
                rows: methods.entries.toList(),
                empty: 'No sales in this time',
                cells: (e) => [cellText(upFirst(methodWords(e.key)), style: strongCell), cellText(_ugx(e.value), right: true)],
              ),
            'hour' => Builder(builder: (context) {
                final hours = reports.byHour(from: from, to: to);
                final first = hours.indexWhere((h) => h > 0), last = hours.lastIndexWhere((h) => h > 0);
                if (first < 0) return const Center(child: Text('No sales in this time', style: TextStyle(fontSize: 16, color: Palette.quiet)));
                final range = [for (var h = first; h <= last; h++) h];
                return Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Bars(values: [for (final h in range) hours[h]], labels: [for (final h in range) '$h:00'], height: 220, highlightLast: false),
                  ),
                );
              }),
            _ => RowList<ItemLine>(
                cols: const [Col('Medicine', flex: 3), Col('Sold', width: 110, right: true), Col('After returns, no VAT', width: 190, right: true),
                  Col('Cost', width: 120, right: true), Col('Profit', width: 120, right: true), Col('Margin', width: 90, right: true)],
                rows: reports.byItem(from: from, to: to),
                empty: 'No sales in this time',
                cells: (i) => [
                  cellText(i.name, style: strongCell),
                  cellText('${i.qty} ${i.unit}', right: true),
                  cellText(_ugx(i.net), right: true),
                  cellText(shillings(i.cost), right: true, style: quietCell),
                  cellText(_ugx(i.profit), right: true, style: TextStyle(fontSize: 15.5, color: i.profit < 0 ? Palette.bad : Palette.ink)),
                  cellText('${i.marginPct.toStringAsFixed(0)}%', right: true, style: quietCell),
                ],
              ),
          },
        ),
      ]),
    );
  }
}

/// Reports > Stock value and movements: what the stock is worth now and how it moved in a stretch of days.
class StockReportPage extends ConsumerStatefulWidget {
  const StockReportPage({super.key});
  @override
  ConsumerState<StockReportPage> createState() => _StockReportPageState();
}

class _StockReportPageState extends ConsumerState<StockReportPage> {
  Period _period = Period.month;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final reports = Reports(db);
    final now = ref.watch(clockProvider)();
    final (from, to) = _period.range(now);
    final (cost, retail, lines) = Medicines(db).stockValue();
    final opening = reports.stockValueOn(dayOf(DateTime.parse(from).subtract(const Duration(days: 1))));
    final closing = reports.stockValueOn(to);
    final moves = reports.movements(from: from, to: to);
    final slow = reports.slowMovers(today: dayOf(now));
    final categories = reports.stockByCategory();
    return PageFrame(
      title: 'Stock value and movements',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p),
            options: const [Period.today, Period.week, Period.month, Period.lastMonth, Period.quarter]),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Stock value and movements',
              subtitle: '$from to $to',
              figures: [
                ('Worth now at cost', 'UGX ${shillings(cost)}'),
                ('Worth now at price', 'UGX ${shillings(retail)}'),
                ('At the start', 'UGX ${shillings(opening)}'),
                ('At the end', 'UGX ${shillings(closing)}'),
              ],
              tables: [
                ReportTable(
                  heading: 'How the stock moved',
                  columns: const ['Movement', 'Units', 'At cost'],
                  right: const {1, 2},
                  rows: [for (final m in moves) [movementWords(m.kind), '${m.units}', _ugx(m.value)]],
                  totals: ['Change at cost', '', _ugx(closing - opening)],
                ),
                ReportTable(
                  heading: 'By category, now',
                  columns: const ['Category', 'Medicines', 'At cost', 'At price'],
                  right: const {1, 2, 3},
                  rows: [for (final (name, c, r, n) in categories) [name, '$n', shillings(c), shillings(r)]],
                ),
                ReportTable(
                  heading: 'Not sold in 90 days',
                  columns: const ['Medicine', 'In stock', 'At cost', 'Last sold'],
                  right: const {1, 2},
                  rows: [for (final (name, qty, value, last) in slow) [name, '$qty', shillings(value), last ?? 'never']],
                ),
              ]),
        ),
      ]),
      child: ListView(children: [
        FigureRow([
          Figure('Worth now at cost', 'UGX ${shillings(cost)}', note: '${counted(lines, 'medicine')} in stock'),
          Figure('Worth now at price', 'UGX ${shillings(retail)}', note: 'UGX ${shillings(retail - cost)} above cost'),
          Figure('At the start', 'UGX ${shillings(opening)}', note: DateFormat('d MMM').format(DateTime.parse(from))),
          Figure('At the end', 'UGX ${shillings(closing)}', note: DateFormat('d MMM').format(DateTime.parse(to))),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: _Box(
              title: 'How the stock moved',
              child: Column(children: [
                for (final m in moves)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: cellText(movementWords(m.kind))),
                      SizedBox(width: 110, child: cellText(m.units > 0 ? '+${shillings(m.units)}' : '-${shillings(-m.units)}', right: true, style: quietCell)),
                      SizedBox(width: 140, child: cellText(_ugx(m.value), right: true, style: strongCell)),
                    ]),
                  ),
                const Divider(),
                Row(children: [
                  const Expanded(child: Text('Change at cost', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600))),
                  Text(_ugx(closing - opening), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                ]),
                if (moves.fold(0, (a, m) => a + m.value) != closing - opening)
                  const Text('The movements and the values disagree. Tell the support team.', style: TextStyle(color: Palette.bad)),
              ]),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _Box(
              title: 'By category, now',
              child: Column(children: [
                for (final (name, c, r, n) in categories)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: cellText('$name ($n)')),
                      SizedBox(width: 130, child: cellText(shillings(c), right: true, style: strongCell)),
                      SizedBox(width: 130, child: cellText(shillings(r), right: true, style: quietCell)),
                    ]),
                  ),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _Box(
          title: 'Not sold in 90 days',
          child: slow.isEmpty
              ? const Text('Everything in stock has sold in the last 90 days', style: quietCell)
              : Column(children: [
                  for (final (name, qty, value, last) in slow.take(15))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(children: [
                        Expanded(child: cellText(name)),
                        SizedBox(width: 90, child: cellText('$qty', right: true)),
                        SizedBox(width: 170, child: cellText(last == null ? 'never sold' : 'last ${DateFormat('d MMM yy').format(DateTime.parse(last))}',
                            right: true, style: quietCell)),
                        SizedBox(width: 130, child: cellText(shillings(value), right: true, style: strongCell)),
                      ]),
                    ),
                ]),
        ),
      ]),
    );
  }
}
