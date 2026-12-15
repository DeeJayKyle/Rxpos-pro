import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/analysis.dart';
import '../../data/backoffice.dart';
import '../../data/people.dart';
import '../../data/reports.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/setup_checklist.dart';
import '../widgets/shift_card.dart';
import '../widgets/report_export.dart';
import '../widgets/charts.dart';
import '../widgets/count_up.dart';
import '../widgets/table.dart';

String _ugx(int v) => shillings(v); // a true minus sign for losses, as in every other figure
String _pctWords(double v) => '${v == v.roundToDouble() ? v.round() : v}%';

/// A share drawn as a short bar with its percent beside it, as RxPOS shows payment shares.
class ShareBar extends StatelessWidget {
  const ShareBar(this.fraction, this.words, {super.key});
  final double fraction;
  final String words;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
                value: fraction.clamp(0.0, 1.0), minHeight: 8, backgroundColor: Palette.line, color: Palette.accent, semanticsLabel: words),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(width: 44, child: Text(words, textAlign: TextAlign.right, style: TextStyle(fontSize: 14, color: Palette.quiet))),
      ]);
}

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
                    color: highlightLast && i == values.length - 1 ? Palette.chartHi : Palette.chart,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ),
                const SizedBox(height: 4),
                Text(labels[i], maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: 12, color: Palette.quiet)),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: Palette.softBox(radius: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 10),
          child,
        ]),
      );
}

/// Column headings over a small table inside a box: a label for each column, null width for the one that stretches.
Widget _heads(List<(String, double?)> cols) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        for (final (label, width) in cols)
          if (width == null)
            Expanded(child: Text(label, style: TextStyle(fontSize: 13.5, color: Palette.quiet)))
          else
            SizedBox(width: width, child: Text(label, textAlign: TextAlign.right, style: TextStyle(fontSize: 13.5, color: Palette.quiet))),
      ]),
    );

/// A solid tile at the top of the dashboard: a big figure, what it is, and "More info" to open the page behind it.
class _Tile extends StatelessWidget {
  const _Tile({required this.value, required this.label, required this.fill, required this.icon, this.onTap});
  final String value;
  final String label;
  final Color fill;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    // On a dark look the main colour can sit almost on the page colour: lift it a little, same hue, so the tile stands out.
    final low = contrast(this.fill, Palette.page) < 1.6;
    final fill = low && Palette.now.dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.07), this.fill) : this.fill;
    final ink = Palette.inkOn(fill);
    final band = Color.alphaBlend(Colors.black.withValues(alpha: 0.12), fill);
    return DecoratedBox(
      decoration: Palette.softBox(fill: fill, border: low ? Palette.line : fill),
      child: Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: CountUp(value, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: ink)),
                  ),
                  const SizedBox(height: 6),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: ink)),
                ]),
              ),
              const SizedBox(width: 8),
              Icon(icon, size: 30, color: ink.withValues(alpha: 0.35)),
            ]),
          ),
          Container(
            color: band,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            child: Row(children: [
              Text('More info', style: TextStyle(fontSize: 14.5, color: ink)),
              const SizedBox(width: 6),
              Icon(Icons.arrow_circle_right, size: 18, color: ink),
            ]),
          ),
        ]),
      ),
      ),
    );
  }
}

/// A white card with a title bar, as on the dashboard.
class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.action, this.height});
  final String title;
  final Widget child;
  final Widget? action;
  final double? height;
  @override
  Widget build(BuildContext context) => Container(
        height: height,
        decoration: Palette.softBox(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
            child: Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500))),
              ?action,
            ]),
          ),
          if (height == null)
            Padding(padding: const EdgeInsets.all(16), child: child)
          else
            Expanded(child: Padding(padding: const EdgeInsets.all(16), child: child)),
        ]),
      );
}

/// What the dashboard's best sellers are ranked by: amount, qty or profit. Kept while the app is open.
class DashboardTopBy extends Notifier<String> {
  @override
  String build() => 'amount';
  void set(String v) => state = v;
}

final dashboardTopByProvider = NotifierProvider<DashboardTopBy, String>(DashboardTopBy.new);

/// Reports > Dashboard: today in four tiles, the year month by month, the last 30 days, the best sellers, and what
/// needs attention.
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
    final spentToday = Expenses(db).list(from: today, to: today).fold(0, (a, e) => a + e.amount);
    final from30 = dayOf(now.subtract(const Duration(days: 29)));
    final days = {for (final d in reports.byDay(from: from30, to: today)) d.day: d.net};
    final series = [for (var i = 29; i >= 0; i--) dayOf(now.subtract(Duration(days: i)))];
    final monthKey = DateFormat('yyyy-MM');
    final months = reports.byMonth(from: monthKey.format(DateTime(now.year, now.month - 11)), to: monthKey.format(now));
    // RxPOS's switch on the best sellers: by amount, quantity or profit (profit for those who see the reports)
    final topBy = session.can('reports') ? ref.watch(dashboardTopByProvider) : (ref.watch(dashboardTopByProvider) == 'profit' ? 'amount' : ref.watch(dashboardTopByProvider));
    int measure(ItemLine i) => switch (topBy) { 'qty' => i.qty, 'profit' => i.profit, _ => i.net };
    final top = (reports.byItem(from: from30, to: today)..sort((a, b) => measure(b).compareTo(measure(a)))).take(10).toList();
    final meds = Medicines(db);
    final low = meds.list(filter: 'low').length;
    final out = meds.list(filter: 'out').length;
    final onRecord = db.select('SELECT COUNT(*) AS n FROM product WHERE active = 1 AND is_kit = 0').first['n']! as int;
    final (worth, _, inStock) = meds.stockValue();
    final expiring = StockControl(db).expiring(dayOf(DateTime(now.year, now.month + 3, now.day)));
    final expired = expiring.where((e) => e.expiry.compareTo(today) < 0).length;
    final owedIn = Customers(db).totalOwed();
    final waitingRx = Prescriptions(db).missing().length;
    final duty = onDuty(db, today);
    final hm = DateFormat('HH:mm');
    final core = Palette.core;
    void open(String page) {
      if (mayOpen(session, page)) ref.read(pageProvider.notifier).open(page);
    }

    VoidCallback? link(String page) => mayOpen(session, page) ? () => open(page) : null;

    Widget warn(String text, int n, String page, {Color? colour}) => InkWell(
          onTap: link(page),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: n == 0 ? Palette.good : colour ?? Palette.amber, shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5))),
              Text('$n', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              Icon(Icons.chevron_right, color: Palette.faint),
            ]),
          ),
        );

    Widget pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: a),
          const SizedBox(width: 16),
          Expanded(child: b),
        ]);

    Widget total(String label, String value, Color colour, String page) => DecoratedBox(
        decoration: Palette.softBox(),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: link(page),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: '$label  '),
                  TextSpan(text: value, style: TextStyle(color: colour, fontWeight: FontWeight.w600)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16.5),
              ),
            ),
          ),
        ),
      );

    final head = Palette.menu;
    final headInk = Palette.menuInk;
    final monthTable = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        decoration: BoxDecoration(color: head, borderRadius: const BorderRadius.vertical(top: Radius.circular(6))),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(children: [
          for (final (label, flex, right) in [('Month', 3, false), ('Sales', 2, true), ('Total', 4, true)])
            Expanded(
              flex: flex,
              child: Text(label, textAlign: right ? TextAlign.right : TextAlign.left,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: headInk)),
            ),
        ]),
      ),
      Expanded(
        child: ListView(children: [
          for (final (i, m) in months.reversed.indexed)
            Container(
              color: i.isEven ? Palette.accentWash : null,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(children: [
                Expanded(flex: 3, child: cellText(DateFormat('MMMM yyyy').format(DateTime.parse('${m.month}-01')))),
                Expanded(flex: 2, child: cellText('${m.sales}', right: true)),
                Expanded(flex: 4, child: cellText('UGX ${_ugx(m.net)}', right: true, style: strongCell)),
              ]),
            ),
        ]),
      ),
    ]);

    return PageFrame(
      title: 'Dashboard',
      trailing: Text(DateFormat('EEEE d MMMM').format(now), style: TextStyle(fontSize: 16, color: Palette.quiet)),
      child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        const SetupChecklistCard(),
        const LiveShiftCard(),
        Row(children: [
          for (final (i, tile) in [
            _Tile(value: 'UGX ${shillings(t.net)}', label: t.sales == 0 ? "Today's sales" : "Today's sales (${t.sales})", fill: core[0],
                icon: Icons.point_of_sale, onTap: link('reports.sales')),
            _Tile(value: 'UGX ${shillings(spentToday)}', label: "Today's expenses", fill: core[1],
                icon: Icons.receipt_long, onTap: link('money.expenses')),
            _Tile(value: '${expiring.length}', label: 'Expiring soon',
                fill: Palette.bad, icon: Icons.event_busy, onTap: link('stock.expiry')),
            _Tile(value: '${low + out}', label: out == 0 ? 'Low on stock' : 'Low or out of stock', fill: core[2],
                icon: Icons.inventory_2, onTap: link('stock.reorder')),
          ].indexed) ...[
            if (i > 0) const SizedBox(width: 16),
            Expanded(child: tile),
          ],
        ]),
        const SizedBox(height: 16),
        pair(
          total('Medicines on record', '$onRecord', Palette.good, 'stock.medicines'),
          total('Stock worth at cost', 'UGX ${shillings(worth)}', Palette.accent, 'reports.stock'),
        ),
        const SizedBox(height: 16),
        pair(
          _Card(title: 'Sales by month', height: 356, child: monthTable),
          _Card(
            title: 'Sales against expenses',
            height: 356,
            child: LineChart(
              height: 238,
              labels: [for (final m in months) DateFormat('MMM').format(DateTime.parse('${m.month}-01'))],
              series: [
                ChartSeries('Sales', Palette.accent, [for (final m in months) m.net]),
                ChartSeries('Expenses', _apart(Palette.bad, Palette.accent), [for (final m in months) m.expenses]),
                ChartSeries('Deliveries', core[2], [for (final m in months) m.purchases]),
                ChartSeries('Gross profit', Palette.now.dark ? Palette.ink : Palette.good, [for (final m in months) m.profit], dashed: true),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        pair(
          _Card(
            title: 'Daily sales, last 30 days',
            height: 356,
            child: LineChart(
              height: 238,
              labels: [for (final d in series) DateFormat('d MMM').format(DateTime.parse(d))],
              series: [ChartSeries('Sales, UGX', core[1], [for (final d in series) days[d] ?? 0], fill: true)],
            ),
          ),
          _Card(
            title: 'Top 10 medicines, last 30 days',
            height: 356,
            action: SegmentedButton<String>(
              key: const Key('top-by'),
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                const ButtonSegment(value: 'amount', label: Text('Amount')),
                const ButtonSegment(value: 'qty', label: Text('Quantity')),
                if (session.can('reports')) const ButtonSegment(value: 'profit', label: Text('Profit')),
              ],
              selected: {topBy},
              showSelectedIcon: false,
              onSelectionChanged: (v) => ref.read(dashboardTopByProvider.notifier).set(v.first),
            ),
            child: top.isEmpty
                ? Center(child: Text('No sales in the last 30 days', style: quietCell))
                : SingleChildScrollView(
                    child: SideBars(
                        rows: [for (final i in top) (i.name, measure(i))],
                        value: topBy == 'qty' ? (v) => shillings(v) : null,
                        colour: core[1],
                        lead: core[2]),
                  ),
          ),
        ),
        // Who is on duty today: first sign-in, and their shift.
        if (duty.isNotEmpty) ...[
          const SizedBox(height: 16),
          _Card(
            title: 'On duty today',
            child: Wrap(spacing: 12, runSpacing: 12, children: [
              for (final d in duty)
                Container(
                  width: 300,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: d.onShift ? Palette.accentSoft : Palette.rail,
                      child: Text(d.name.isEmpty ? '?' : d.name[0], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${d.name} · ${roleLabel(d.role)}', maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        Text('In since ${hm.format(d.firstIn)}', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
                        Text(
                          d.shiftFrom == null
                              ? 'No shift today'
                              : d.onShift
                                  ? 'On shift at ${d.till} since ${hm.format(d.shiftFrom!)}'
                                  : 'Shift ${hm.format(d.shiftFrom!)} to ${hm.format(d.shiftTo!)}',
                          style: TextStyle(fontSize: 13.5, color: d.onShift ? Palette.good : Palette.quiet, fontWeight: d.onShift ? FontWeight.w600 : null),
                        ),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 16),
        _Card(
          title: 'Needs attention',
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(children: [
                warn('Out of stock', out, 'stock.medicines', colour: Palette.bad),
                warn('Low, at or under the reorder level', low, 'stock.reorder'),
                warn('Expired, still on the shelf', expired, 'stock.expiry', colour: Palette.bad),
              ]),
            ),
            const SizedBox(width: 32),
            Expanded(
              child: Column(children: [
                warn('Expiring within 3 months', expiring.length - expired, 'stock.expiry'),
                warn('Sales waiting for a prescription', waitingRx, 'sales.prescriptions'),
                InkWell(
                  onTap: link('sales.customers'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      const SizedBox(width: 18),
                      const Expanded(child: Text('Customers owe', style: TextStyle(fontSize: 15.5))),
                      Text('UGX ${shillings(owedIn)}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      Icon(Icons.chevron_right, color: Palette.faint),
                    ]),
                  ),
                ),
              ]),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('$inStock of $onRecord medicines in stock', style: quietCell),
        ),
      ]),
    );
  }
}

/// Reports > Sales and profit: totals, by day, by medicine, by person and by payment, for a stretch of days.
class SalesReportPage extends ConsumerStatefulWidget {
  const SalesReportPage({super.key, this.view = 'medicine', this.title = 'Sales and profit'});

  /// The table it starts on: medicine, day, person, payment or hour.
  final String view;
  final String title;
  @override
  ConsumerState<SalesReportPage> createState() => _SalesReportPageState();
}

class _SalesReportPageState extends ConsumerState<SalesReportPage> {
  Period _period = recall('reports.period1', Period.week);
  late String _view = widget.view;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final reports = Reports(ref.watch(databaseProvider));
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final t = reports.totals(from: from, to: to);
    final (bFrom, bTo) = daysBefore(from, to);
    final b = reports.totals(from: bFrom, to: bTo);
    final byDay = reports.byDay(from: from, to: to);
    final methods = reports.byMethod(from: from, to: to);
    final vatRows = reports.vatByCategory(from: from, to: to);
    final average = reports.averageSale(from: from, to: to);
    final lists = reports.byPriceList(from: from, to: to);
    final daily = reports.dailySales(from: from, to: to);
    final commission = ref.watch(settingsProvider).commissionPct;
    final people = reports.byPerson(from: from, to: to);
    final paidAll = methods.values.fold(0, (a, v) => a + v);
    String share(int v) => paidAll <= 0 ? '0%' : '${(v * 100 / paidAll).round()}%';
    int commissionOf(int v) => (v * commission / 100).round();
    return PageFrame(
      title: widget.title,
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('reports.period1', p))),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Sales and profit',
              subtitle: '${dayShown(from)} to ${dayShown(to)}',
              figures: [
                ('Sales', 'UGX ${shillings(t.salesValue)}'),
                ('Average sale', 'UGX ${shillings(average)}'),
                ('Discounts given', 'UGX ${shillings(t.discounts)}'),
                ('Refunds', 'UGX ${shillings(t.returnsValue)}'),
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
                      [i.name, units(i.qty, i.unit), _ugx(i.net), shillings(i.cost), _ugx(i.profit), '${i.marginPct.toStringAsFixed(0)}%'],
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
                  columns: ['Person', 'Sales', 'Discounts given', 'Takings', if (commission > 0) 'Commission ${_pctWords(commission)}'],
                  right: const {1, 2, 3, 4},
                  rows: [
                    for (final p in people)
                      [p.name, '${p.sales}', shillings(p.discounts), shillings(p.net), if (commission > 0) shillings(commissionOf(p.net))],
                  ],
                ),
                ReportTable(
                  heading: 'By payment',
                  columns: const ['Paid by', 'Share', 'Less refunds'],
                  right: const {1, 2},
                  rows: [for (final e in methods.entries) [upFirst(methodWords(e.key)), share(e.value), _ugx(e.value)]],
                ),
                ReportTable(
                  heading: 'Retail vs wholesale',
                  columns: const ['Price list', 'Less refunds'],
                  right: const {1},
                  rows: [for (final (k, v) in lists) [upFirst(k), _ugx(v)]],
                ),
                vatTable(vatRows),
              ]),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Sales', 'UGX ${shillings(t.salesValue)}', note: counted(t.sales, 'receipt'), change: (t.salesValue, b.salesValue)),
          Figure('Average sale', 'UGX ${shillings(average)}'),
          Figure('Discounts given', 'UGX ${shillings(t.discounts)}', note: 'rewards not counted'),
          Figure('Refunds', 'UGX ${shillings(t.returnsValue)}', note: counted(t.returns, 'credit note'), change: (t.returnsValue, b.returnsValue), upIsGood: false),
          Figure('Without VAT', 'UGX ${shillings(t.netWithoutVat)}', note: 'VAT ${shillings(t.salesVat - t.returnsVat)}'),
          Figure('Profit', 'UGX ${_ugx(t.profit)}',
              note: '${t.marginPct.toStringAsFixed(1)}% margin · cost ${shillings(t.cost)}', tone: t.profit < 0 ? Palette.bad : Palette.good,
              change: (t.profit, b.profit)),
        ]),
        const SizedBox(height: 14),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'medicine', label: Text('By medicine')),
              ButtonSegment(value: 'day', label: Text('By day')),
              ButtonSegment(value: 'person', label: Text('By person')),
              ButtonSegment(value: 'payment', label: Text('By payment')),
              ButtonSegment(value: 'type', label: Text('Retail vs wholesale')),
              ButtonSegment(value: 'hour', label: Text('By hour')),
              ButtonSegment(value: 'vat', label: Text('VAT by category')),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _view = s.first),
          ),
        ])),
        const SizedBox(height: 10),
        Expanded(
          child: switch (_view) {
            'day' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (daily.length > 1 && daily.any((d) => d.$2 > 0))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Daily sales, with VAT', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                      const SizedBox(height: 6),
                      Bars(
                          values: [for (final d in daily) d.$2],
                          labels: [for (final d in daily) DateFormat('d MMM').format(DateTime.parse(d.$1))],
                          height: 90,
                          highlightLast: false),
                    ]),
                  ),
                Expanded(child: RowList<DayLine>(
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
              )),
              ]),
            'person' => RowList<PersonLine>(
                cols: [const Col('Person', flex: 2), const Col('Sales', width: 100, right: true), const Col('Discounts given', width: 160, right: true),
                  const Col('Takings', width: 140, right: true), if (commission > 0) Col('Commission ${_pctWords(commission)}', width: 160, right: true)],
                rows: people,
                empty: 'No sales in this time',
                cells: (p) => [
                  cellText(p.name, style: strongCell),
                  cellText('${p.sales}', right: true),
                  cellText(shillings(p.discounts), right: true),
                  cellText(shillings(p.net), right: true, style: strongCell),
                  if (commission > 0) cellText(shillings(commissionOf(p.net)), right: true),
                ],
              ),
            'payment' => RowList<MapEntry<String, int>>(
                cols: const [Col('Paid by', flex: 2), Col('Share', width: 220), Col('Less refunds', width: 160, right: true)],
                rows: methods.entries.toList(),
                empty: 'No sales in this time',
                cells: (e) => [
                  cellText(upFirst(methodWords(e.key)), style: strongCell),
                  ShareBar(paidAll <= 0 ? 0 : e.value / paidAll, share(e.value)),
                  cellText(_ugx(e.value), right: true),
                ],
              ),
            'type' => RowList<(String, int)>(
                cols: const [Col('Price list', flex: 2), Col('Share', width: 220), Col('Less refunds', width: 160, right: true)],
                rows: lists,
                empty: 'No sales in this time',
                cells: (e) {
                  final all = lists.fold(0, (a, l) => a + l.$2);
                  return [
                    cellText(upFirst(e.$1), style: strongCell),
                    ShareBar(all <= 0 ? 0 : e.$2 / all, all <= 0 ? '0%' : '${(e.$2 * 100 / all).round()}%'),
                    cellText(_ugx(e.$2), right: true),
                  ];
                },
              ),
            'vat' => RowList<VatRow>(
                cols: const [Col('VAT category', flex: 3), Col('EFRIS', width: 80), Col('Sales before VAT', width: 170, right: true),
                  Col('VAT', width: 130, right: true), Col('With VAT', width: 150, right: true)],
                rows: vatRows,
                empty: 'No sales in this time',
                cells: (r) => [
                  cellText(r.label, style: strongCell),
                  cellText(r.efris.isEmpty ? '—' : r.efris, style: quietCell),
                  cellText(_ugx(r.net), right: true),
                  cellText(_ugx(r.tax), right: true, style: strongCell),
                  cellText(_ugx(r.gross), right: true, style: quietCell),
                ],
              ),
            'hour' => Builder(builder: (context) {
                final hours = reports.byHour(from: from, to: to);
                final first = hours.indexWhere((h) => h > 0), last = hours.lastIndexWhere((h) => h > 0);
                if (first < 0) return const EmptyState('No sales in this time', icon: Icons.show_chart);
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
                  cellText(units(i.qty, i.unit), right: true),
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
  Period _period = recall('reports.period2', Period.month);

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final reports = Reports(db);
    final now = ref.watch(clockProvider)();
    final (from, to) = _period.range(now);
    final (cost, retail, lines) = Medicines(db).stockValue();
    final worth = reports.stockWorth(today: dayOf(now));
    final opening = reports.stockValueOn(dayOf(DateTime.parse(from).subtract(const Duration(days: 1))));
    final closing = reports.stockValueOn(to);
    final moves = reports.movements(from: from, to: to);
    final slow = reports.slowMovers(today: dayOf(now));
    final categories = reports.stockByCategory();
    final forms = reports.stockByFormulation();
    return PageFrame(
      title: 'Stock Value',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('reports.period2', p)),
            options: const [Period.today, Period.week, Period.month, Period.lastMonth, Period.quarter]),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Stock value and movements',
              subtitle: '${dayShown(from)} to ${dayShown(to)}',
              figures: [
                ('Stock at cost', 'UGX ${shillings(worth.cost)}'),
                ('Stock at retail', 'UGX ${shillings(worth.retail)}'),
                ('Potential profit', 'UGX ${shillings(worth.potentialProfit)}'),
                ('Expired stock (cost)', 'UGX ${shillings(worth.expired)}'),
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
                  heading: 'By formulation, now',
                  columns: const ['Formulation', 'Medicines', 'At cost', 'At price'],
                  right: const {1, 2, 3},
                  rows: [for (final (name, c, r, n) in forms) [name, '$n', shillings(c), shillings(r)]],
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
          Figure('Stock at cost', 'UGX ${shillings(worth.cost)}', note: '${counted(worth.medicines, 'medicine')} · expired not included'),
          Figure('Stock at retail', 'UGX ${shillings(worth.retail)}', note: 'unexpired stock at today\'s prices'),
          Figure('Potential profit', 'UGX ${shillings(worth.potentialProfit)}', note: 'retail less cost, unexpired stock'),
          Figure('Expired stock (cost)', 'UGX ${shillings(worth.expired)}', note: 'expired batches still in stock',
              tone: worth.expired > 0 ? Palette.bad : null),
        ]),
        const SizedBox(height: 14),
        FigureRow([
          Figure('All stock at cost', 'UGX ${shillings(cost)}', note: 'expired included · ${counted(lines, 'medicine')}'),
          Figure('All stock at price', 'UGX ${shillings(retail)}', note: 'UGX ${shillings(retail - cost)} above cost'),
          Figure('At the start', 'UGX ${shillings(opening)}', note: DateFormat('d MMM').format(DateTime.parse(from))),
          Figure('At the end', 'UGX ${shillings(closing)}', note: DateFormat('d MMM').format(DateTime.parse(to))),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: _Box(
              title: 'How the stock moved',
              child: Column(children: [
                _heads(const [('', null), ('Units', 110.0), ('At cost, UGX', 140.0)]),
                for (final m in moves)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: cellText(movementWords(m.kind))),
                      SizedBox(width: 110, child: cellText(m.units > 0 ? '+${shillings(m.units)}' : shillings(m.units), right: true, style: quietCell)),
                      SizedBox(width: 140, child: cellText(_ugx(m.value), right: true, style: strongCell)),
                    ]),
                  ),
                const Divider(),
                Row(children: [
                  const Expanded(child: Text('Change at cost', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600))),
                  Text(_ugx(closing - opening), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                ]),
                if (moves.fold(0, (a, m) => a + m.value) != closing - opening)
                  Text('The movements and the values disagree. Tell the support team.', style: TextStyle(color: Palette.bad)),
              ]),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _Box(
              title: 'By category, now',
              child: Column(children: [
                _heads(const [('Category', null), ('Items', 56.0), ('At cost', 110.0), ('At price', 110.0)]),
                for (final (name, c, r, n) in categories)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: Tooltip(message: name, child: cellText(name))),
                      SizedBox(width: 56, child: cellText('$n', right: true, style: quietCell)),
                      SizedBox(width: 110, child: cellText(shillings(c), right: true, style: strongCell)),
                      SizedBox(width: 110, child: cellText(shillings(r), right: true, style: quietCell)),
                    ]),
                  ),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _Box(
          key: const Key('by-formulation'),
          title: 'By formulation, now',
          child: Column(children: [
            _heads(const [('Formulation', null), ('Items', 56.0), ('At cost', 110.0), ('At price', 110.0)]),
            for (final (name, c, r, n) in forms)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(child: cellText(name)),
                  SizedBox(width: 56, child: cellText('$n', right: true, style: quietCell)),
                  SizedBox(width: 110, child: cellText(shillings(c), right: true, style: strongCell)),
                  SizedBox(width: 110, child: cellText(shillings(r), right: true, style: quietCell)),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        _Box(
          title: 'Not sold in 90 days',
          child: slow.isEmpty
              ? Text('Everything in stock has sold in the last 90 days', style: quietCell)
              : Column(children: [
                  _heads(const [('Medicine', null), ('In stock', 90.0), ('Last sold', 170.0), ('At cost, UGX', 130.0)]),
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

/// [c], unless it is hard to tell from [other] on a chart (Bordeaux's pink against red, say): then amber.
Color _apart(Color c, Color other) {
  double d(double a, double b) => (a - b) * 255;
  final r = d(c.r, other.r), g = d(c.g, other.g), b = d(c.b, other.b);
  return r * r + g * g + b * b < 100 * 100 ? Palette.amber : c;
}

/// VAT by category for a report's PDF, as RxPOS shows it, after returns.
ReportTable vatTable(List<VatRow> rows) => ReportTable(
      heading: 'VAT by category',
      columns: const ['VAT category', 'EFRIS', 'Sales before VAT', 'VAT', 'With VAT'],
      right: const {2, 3, 4},
      rows: [for (final r in rows) [r.label, r.efris, _ugx(r.net), _ugx(r.tax), _ugx(r.gross)]],
      totals: ['Total', '', _ugx(rows.fold(0, (a, r) => a + r.net)), _ugx(rows.fold(0, (a, r) => a + r.tax)), _ugx(rows.fold(0, (a, r) => a + r.gross))],
    );
