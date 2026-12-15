import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/insights.dart';
import '../../state/app_state.dart';
import '../stock/medicines_page.dart' show medicineToOpenProvider;
import '../theme.dart';
import '../widgets/forms.dart' show Choice;
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/tills_switch.dart';
import '../screen_size.dart';

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
String _hour(int h) => '${h.toString().padLeft(2, '0')}:00';
String _day(String d) => dayFormat().format(DateTime.parse(d));

/// Reports > Busy hours: each weekday by the hour, shaded by what was sold, so rotas and breaks fit the shop.
class BusyHoursPage extends ConsumerStatefulWidget {
  const BusyHoursPage({super.key});
  @override
  ConsumerState<BusyHoursPage> createState() => _BusyHoursPageState();
}

class _BusyHoursPageState extends ConsumerState<BusyHoursPage> {
  int _weeks = 4;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final b = busyHours(ref.watch(databaseProvider), from: daysAgo(today, _weeks * 7 - 1), to: today, allTills: ref.watch(allTillsProvider));
    final (first, last) = b.hours;
    final most = b.most;
    final all = b.cells.expand((d) => d);
    final sales = all.fold(0, (a, c) => a + c.sales);
    final amount = all.fold(0, (a, c) => a + c.amount);
    final peak = b.peak;
    final byDay = [for (final d in b.cells) d.fold(0, (a, c) => a + c.amount)];
    final bestDay = byDay.indexOf(byDay.reduce((a, c) => c > a ? c : a));
    return PageFrame(
      title: 'Busy Hours',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        const TillsSwitch(),
        Choice<int>(
          options: const [(4, '4 weeks'), (13, '3 months'), (52, '12 months')],
          value: _weeks,
          onChanged: (v) => setState(() => _weeks = v),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Busiest hour', peak == null ? '–' : '${_days[peak.$1]} ${_hour(peak.$2)}', hero: true),
          Figure('Busiest day', amount == 0 ? '–' : _days[bestDay]),
          Figure('Sales', '$sales'),
          Figure('Taken', 'UGX ${shillings(amount)}'),
        ]),
        const SizedBox(height: 16),
        Text('Each square is one hour of one weekday over the last ${_weeks == 52 ? '12 months' : _weeks == 13 ? '3 months' : '4 weeks'}: '
            'the darker, the more was sold. Point at a square for its figures. Voided sales are left out.',
            style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const SizedBox(height: 14),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final columns = last - first + 1;
            final cell = ((box.maxWidth - 110) / columns).clamp(24.0, 64.0);
            return SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const SizedBox(width: 110),
                  for (var h = first; h <= last; h++)
                    SizedBox(width: cell, child: Text(h.toString().padLeft(2, '0'), textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Palette.quiet))),
                ]),
                const SizedBox(height: 6),
                for (var d = 0; d < 7; d++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(children: [
                      SizedBox(width: 110, child: Text(_days[d], style: const TextStyle(fontSize: 15))),
                      for (var h = first; h <= last; h++) _Square(day: d, hour: h, cell: b.cells[d][h], most: most, size: cell),
                    ]),
                  ),
                const SizedBox(height: 10),
                Row(children: [
                  Text('Fewer sales', style: TextStyle(fontSize: 13, color: Palette.quiet)),
                  const SizedBox(width: 8),
                  for (final t in const [0.0, 0.25, 0.5, 0.75, 1.0])
                    Container(
                      width: 22,
                      height: 14,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(color: _shade(t), borderRadius: BorderRadius.circular(3)),
                    ),
                  const SizedBox(width: 5),
                  Text('More', style: TextStyle(fontSize: 13, color: Palette.quiet)),
                ]),
              ]),
            );
          }),
        ),
      ]),
    );
  }
}

/// From the page colour to the look's accent: one colour, light to strong.
Color _shade(double t) => t <= 0 ? Palette.rail : Color.lerp(Palette.accent.withValues(alpha: 0.12), Palette.accent, t)!;

class _Square extends StatelessWidget {
  const _Square({required this.day, required this.hour, required this.cell, required this.most, required this.size});
  final int day;
  final int hour;
  final HourCell cell;
  final int most;
  final double size;
  @override
  Widget build(BuildContext context) {
    final words = cell.sales == 0
        ? '${_days[day]} ${_hour(hour)}: no sales'
        : '${_days[day]} ${_hour(hour)} to ${_hour(hour + 1)}: ${cell.sales} sale${cell.sales == 1 ? '' : 's'}, UGX ${shillings(cell.amount)}';
    return Tooltip(
      message: words,
      waitDuration: const Duration(milliseconds: 250),
      child: Semantics(
        label: words,
        child: Container(
          width: size - 3,
          height: 34,
          margin: const EdgeInsets.only(right: 3),
          decoration: BoxDecoration(color: _shade(most == 0 ? 0 : cell.amount / most), borderRadius: BorderRadius.circular(4)),
        ),
      ),
    );
  }
}

/// Reports > Stock health: what sits unsold, what earns too little, what earns the most, and what suppliers charge.
class StockHealthPage extends ConsumerStatefulWidget {
  const StockHealthPage({super.key, this.deadOnly = false, this.only, this.title});

  /// Show only this view, without the switch: 'margin' (Price check) or 'abc' (ABC groups).
  final String? only;
  final String? title;

  /// Stock > Reorder & Dead Stock > Dead stock: only the medicines not selling.
  final bool deadOnly;
  @override
  ConsumerState<StockHealthPage> createState() => _StockHealthPageState();
}

enum _View { dead, margin, abc, prices }

class _StockHealthPageState extends ConsumerState<StockHealthPage> {
  late _View _view = switch (widget.only) { 'margin' => _View.margin, 'abc' => _View.abc, _ => _View.dead };
  int _deadDays = 90;
  Period _period = Period.quarter;
  int _priceMonths = 12;

  int get _floor => switch (ref.read(databaseProvider).setting('reports.margin_floor')) { final int v => v, _ => ref.read(settingsProvider).targetMarginPct };

  void _openMedicine(String id) {
    ref.read(medicineToOpenProvider.notifier).set(id);
    ref.read(pageProvider.notifier).open('stock.medicines');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final now = ref.watch(clockProvider)();
    final today = dayOf(now);
    final body = switch (_view) {
      _View.dead => _dead(deadStock(db, since: daysAgo(today, _deadDays))),
      _View.margin => _margins(marginWatch(db, floorPct: _floor)),
      _View.abc => _abc(() {
          final (from, to) = _period.range(now);
          return abc(db, from: from, to: to);
        }()),
      _View.prices => _prices(priceTrends(db, since: dayOf(DateTime(now.year, now.month - _priceMonths, now.day)))),
    };
    if (widget.deadOnly) return PageFrame(title: 'Dead stock', child: _dead(deadStock(db, since: daysAgo(today, _deadDays))));
    if (widget.only != null) return PageFrame(title: widget.title ?? 'Stock health', child: body);
    return PageFrame(
      title: 'Stock Health',
      trailing: Choice<_View>(
        options: const [(_View.dead, 'Not selling'), (_View.margin, 'Price check'), (_View.abc, 'ABC groups'), (_View.prices, 'Supplier prices')],
        value: _view,
        onChanged: (v) => setState(() => _view = v),
      ),
      child: body,
    );
  }

  Widget _bar(String words, Widget choice) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: ToolRow(children: [
          Expanded(child: Text(words, style: TextStyle(fontSize: 14, color: Palette.quiet))),
          const SizedBox(width: 16),
          choice,
        ]),
      );

  Widget _dead(List<DeadLine> rows) {
    final tied = rows.fold(0, (a, r) => a + r.value);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Money tied up', 'UGX ${shillings(tied)}', hero: true),
        Figure('Medicines', '${rows.length}'),
        Figure('Never sold', '${rows.where((r) => r.lastSold == null).length}'),
      ]),
      const SizedBox(height: 16),
      _bar('In stock with no sale in $_deadDays days, the most money first. Think of a price cut, a return to the supplier '
          'or a transfer to a branch that sells it.',
          Choice<int>(options: const [(60, '60 days'), (90, '90 days'), (180, '180 days')], value: _deadDays, onChanged: (v) => setState(() => _deadDays = v))),
      Expanded(
        child: RowList<DeadLine>(
          cols: const [Col('Medicine'), Col('In stock', width: 130, right: true), Col('Value at cost', width: 140, right: true), Col('Last sold', width: 150, right: true)],
          rows: rows,
          empty: 'Everything in stock has sold in the last $_deadDays days',
          emptyIcon: Icons.check_circle_outline,
          onTap: (r) => _openMedicine(r.productId),
          cells: (r) => [
            cellText(r.name, style: strongCell),
            cellText(units(r.stock, r.unit), right: true),
            cellText(shillings(r.value), right: true, style: strongCell),
            cellText(r.lastSold == null ? 'Never' : _day(r.lastSold!), right: true, style: quietCell),
          ],
        ),
      ),
    ]);
  }

  String _pct(int bp) => '${(bp / 100).toStringAsFixed(bp.abs() < 1000 ? 1 : 0)}%';

  Widget _margins(List<MarginLine> rows) {
    final floor = _floor;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Under $floor% margin', '${rows.length}', hero: true),
        Figure('Selling below cost', '${rows.where((r) => r.marginBp < 0).length}'),
        Figure('Fell since the delivery before', '${rows.where((r) => r.beforeBp != null && r.beforeBp! > r.marginBp).length}'),
      ]),
      const SizedBox(height: 16),
      _bar('Today\'s price against what the last delivery cost a unit (or the cost typed on the medicine), on the price without VAT. '
              'Open a medicine to change its price.',
          Choice<int>(
            options: const [(10, '10%'), (15, '15%'), (20, '20%'), (25, '25%'), (30, '30%')],
            value: floor,
            onChanged: (v) {
              ref.read(databaseProvider).setSetting('reports.margin_floor', v);
              setState(() {});
            },
          )),
      Expanded(
        child: RowList<MarginLine>(
          cols: [
            const Col('Medicine'),
            const Col('Price', width: 100, right: true),
            const Col('Last cost', width: 100, right: true),
            const Col('Margin', width: 90, right: true),
            const Col('Before', width: 90, right: true),
            Col('Price for $floor%', width: 130, right: true),
            const Col('Supplier', width: 170),
            const Col('Delivered', width: 130, right: true),
          ],
          rows: rows,
          empty: 'Every medicine makes at least $floor% on its last delivery',
          emptyIcon: Icons.check_circle_outline,
          onTap: (r) => _openMedicine(r.productId),
          cells: (r) => [
            cellText(r.name, style: strongCell),
            cellText(shillings(r.price), right: true),
            cellText(shillings(r.cost), right: true),
            cellText(_pct(r.marginBp), right: true, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: r.marginBp < 0 ? Palette.warn : Palette.amber)),
            cellText(r.beforeBp == null ? '–' : _pct(r.beforeBp!), right: true, style: quietCell),
            cellText(shillings(r.priceFor(floor, roundTo: ref.read(settingsProvider).priceRoundTo)), right: true, style: strongCell),
            cellText(r.supplier.isEmpty ? 'Cost typed' : r.supplier, style: quietCell),
            cellText(r.day.isEmpty ? '–' : _day(r.day), right: true, style: quietCell),
          ],
        ),
      ),
    ]);
  }

  Widget _abc(List<AbcLine> rows) {
    int count(String g) => rows.where((r) => r.group == g).length;
    double share(String g) => rows.where((r) => r.group == g).fold(0.0, (a, r) => a + r.sharePct);
    Color tone(String g) => switch (g) { 'A' => Palette.good, 'B' => Palette.accent, _ => Palette.quiet };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        for (final g in const ['A', 'B', 'C'])
          Figure('Group $g', '${count(g)} medicine${count(g) == 1 ? '' : 's'}', note: '${share(g).toStringAsFixed(0)}% of sales', hero: g == 'A'),
      ]),
      const SizedBox(height: 16),
      _bar('A: the few that bring the first 80% of sales; never let them run out. B: the next 15%. C: the long tail; order them lean.',
          PeriodPicker(value: _period, options: const [Period.month, Period.lastMonth, Period.quarter], onChanged: (p) => setState(() => _period = p))),
      Expanded(
        child: RowList<AbcLine>(
          cols: const [
            Col('Medicine'),
            Col('Group', width: 80),
            Col('Sales, without VAT', width: 170, right: true),
            Col('Share', width: 90, right: true),
            Col('Running total', width: 130, right: true),
          ],
          rows: rows,
          sortable: false,
          empty: 'No sales in this time',
          onTap: (r) => _openMedicine(r.item.productId),
          cells: (r) => [
            cellText(r.item.name, style: strongCell),
            Align(alignment: Alignment.centerLeft, child: Tag(r.group, colour: tone(r.group))),
            cellText(shillings(r.item.net), right: true),
            cellText('${r.sharePct.toStringAsFixed(1)}%', right: true, style: quietCell),
            cellText('${r.runningPct.toStringAsFixed(1)}%', right: true, style: quietCell),
          ],
        ),
      ),
    ]);
  }

  Widget _prices(List<PriceTrend> rows) {
    final up = rows.where((r) => (r.changePct ?? 0) > 0).length;
    final down = rows.where((r) => (r.changePct ?? 0) < 0).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Medicines delivered', '${rows.length}', hero: true),
        Figure('Cost went up', '$up'),
        Figure('Cost went down', '$down'),
      ]),
      const SizedBox(height: 16),
      _bar('What each delivery cost a unit, oldest to newest, and the supplier who charged the least in that time.',
          Choice<int>(options: const [(6, '6 months'), (12, '12 months'), (24, '2 years')], value: _priceMonths, onChanged: (v) => setState(() => _priceMonths = v))),
      Expanded(
        child: RowList<PriceTrend>(
          cols: const [
            Col('Medicine'),
            Col('Cost a unit, by delivery', width: 260),
            Col('Change', width: 90, right: true),
            Col('Cheapest', width: 230),
          ],
          rows: rows,
          empty: 'No deliveries in this time',
          onTap: (r) => _openMedicine(r.productId),
          cells: (r) {
            final c = r.changePct;
            return [
              cellText(r.name, style: strongCell),
              cellText([for (final p in r.points.length > 6 ? r.points.sublist(r.points.length - 6) : r.points) shillings(p.unitCost)].join(' → '), style: quietCell),
              cellText(c == null ? '–' : '${c > 0 ? '+' : ''}${c.toStringAsFixed(1)}%',
                  right: true, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: c == null || c == 0 ? Palette.quiet : (c > 0 ? Palette.warn : Palette.good))),
              cellText('${shillings(r.cheapest.unitCost)} · ${r.cheapest.supplier}'),
            ];
          },
        ),
      ),
    ]);
  }
}
