import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/analysis.dart';
import '../../data/insights.dart';
import '../../data/reports.dart';
import '../../state/app_state.dart';
import '../stock/medicines_page.dart' show medicineToOpenProvider;
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/tills_switch.dart';
import '../../data/report_summary.dart';
import '../widgets/report_line.dart';

void _openMedicine(WidgetRef ref, String id) {
  ref.read(medicineToOpenProvider.notifier).set(id);
  ref.read(pageProvider.notifier).open('stock.medicines');
}

String _pct(double v) => '${v.round()}%';

Widget _csvButton(BuildContext context, WidgetRef ref, String name, String Function() csv, {bool enabled = true}) => BusyButton(
      onPressed: !enabled
          ? null
          : () async {
              final path = await ref.read(returnsOutputProvider)(name, csv());
              if (context.mounted) notify(context, 'Saved $path');
            },
      icon: Icons.download_outlined,
      label: 'CSV',
      busyLabel: 'Saving…',
    );

/// Reports > Profit & margins, as in the RxPOS apps: gross profit and margin for the days against the target, profit
/// by medicine or by category, and today's prices below cost or below the target margin.
class ProfitPage extends ConsumerStatefulWidget {
  const ProfitPage({super.key});
  @override
  ConsumerState<ProfitPage> createState() => _ProfitPageState();
}

class _ProfitPageState extends ConsumerState<ProfitPage> {
  Period _period = recall('profit.period', Period.month);
  String _by = recall('profit.by', 'medicine');

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final target = ref.watch(settingsProvider).targetMarginPct;
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final rows = Reports(db, allTills: ref.watch(allTillsProvider)).profitBy(from: from, to: to, byCategory: _by == 'category');
    final revenue = rows.fold(0, (a, r) => a + r.revenue), cost = rows.fold(0, (a, r) => a + r.cost);
    final margin = revenue > 0 ? (revenue - cost) * 100 / revenue : 0.0;
    final check = marginWatch(db, floorPct: target);
    final below = check.where((r) => r.marginBp < 0).length;
    String csv() {
      final b = StringBuffer('${_by == 'category' ? 'Category' : 'Medicine'},Qty,Sales UGX,Cost UGX,Profit UGX,Margin %\n');
      String q(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
      for (final r in rows) {
        b.writeln([q(r.name), r.qty, r.revenue, r.cost, r.profit, r.marginPct.toStringAsFixed(1)].join(','));
      }
      return b.toString();
    }

    return PageFrame(
      title: 'Profit & margins',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        const TillsSwitch(),
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('profit.period', p))),
        const SizedBox(width: 8),
        if (_by != 'check') _csvButton(context, ref, 'Profit by $_by $from to $to.csv', csv, enabled: rows.isNotEmpty),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReportLine(profitSummary(sales: revenue, profit: revenue - cost, margin: revenue > 0 ? margin.round() : null)),
        FigureRow([
          Figure('Gross profit', 'UGX ${shillings(revenue - cost)}', note: 'on UGX ${shillings(revenue)} sales, without VAT', hero: true,
              tone: revenue - cost < 0 ? Palette.bad : null),
          Figure('Gross margin', _pct(margin.toDouble()), note: 'target $target% (Settings)', tone: margin < target ? Palette.amber : Palette.good),
          Figure('Priced below cost', '$below', note: 'by the last delivery\'s cost', tone: below > 0 ? Palette.bad : null),
          Figure('Below $target% margin', '${check.length - below}', note: 'at today\'s prices'),
        ]),
        const SizedBox(height: 14),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          SegmentedButton<String>(
            segments: [
              const ButtonSegment(value: 'medicine', label: Text('Profit by medicine')),
              const ButtonSegment(value: 'category', label: Text('Profit by category')),
              ButtonSegment(value: 'check', label: Text('Price check (${check.length})')),
            ],
            selected: {_by},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _by = keep('profit.by', s.first)),
          ),
        ])),
        const SizedBox(height: 10),
        Expanded(
          child: _by == 'check'
              ? RowList<MarginLine>(
                  cols: [
                    const Col('Medicine'),
                    const Col('Cost', width: 110, right: true),
                    const Col('Retail', width: 110, right: true),
                    const Col('Margin', width: 100, right: true),
                    Col('Price for $target%', width: 140, right: true),
                  ],
                  rows: check,
                  empty: 'Every medicine makes at least $target% on its last delivery',
                  emptyIcon: Icons.check_circle_outline,
                  onTap: (r) => _openMedicine(ref, r.productId),
                  cells: (r) => [
                    cellText(r.name, style: strongCell),
                    cellText(shillings(r.cost), right: true),
                    cellText(shillings(r.price), right: true),
                    cellText(r.marginBp < 0 ? 'below cost' : '${(r.marginBp / 100).round()}%', right: true,
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: r.marginBp < 0 ? Palette.bad : Palette.amber)),
                    cellText(shillings(r.priceFor(target, roundTo: ref.read(settingsProvider).priceRoundTo)), right: true, style: strongCell),
                  ],
                )
              : RowList<ProfitLine>(
                  cols: [
                    Col(_by == 'category' ? 'Category' : 'Medicine', flex: 3),
                    const Col('Qty', width: 90, right: true),
                    const Col('Sales', width: 130, right: true),
                    const Col('Cost', width: 120, right: true),
                    const Col('Profit', width: 130, right: true),
                    const Col('Margin', width: 90, right: true),
                  ],
                  rows: rows,
                  empty: 'No sales in this time. Choose other dates, or sell at the till and they show here.',
                  onTap: _by == 'medicine' ? (r) => _openMedicine(ref, r.key) : null,
                  cells: (r) => [
                    cellText(r.name, style: strongCell),
                    cellText('${r.qty}', right: true),
                    cellText(shillings(r.revenue), right: true),
                    cellText(shillings(r.cost), right: true, style: quietCell),
                    cellText(shillings(r.profit), right: true, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: r.profit < 0 ? Palette.bad : Palette.ink)),
                    cellText(_pct(r.marginPct), right: true,
                        style: TextStyle(fontSize: 15, color: r.marginPct < 0 ? Palette.bad : r.marginPct < target ? Palette.amber : Palette.quiet)),
                  ],
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Sales are without VAT, after the receipt discount and returns; cost is what the batches sold cost. '
              'Margin is profit as a share of the sales.', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        ),
      ]),
    );
  }
}

/// Reports > Consumption (ABC), as in the RxPOS apps: what each medicine used in the days is worth at cost, ranked A,
/// B and C, the fast movers about to run out, and the stock that did not sell.
class ConsumptionPage extends ConsumerStatefulWidget {
  const ConsumptionPage({super.key});
  @override
  ConsumerState<ConsumptionPage> createState() => _ConsumptionPageState();
}

class _ConsumptionPageState extends ConsumerState<ConsumptionPage> {
  Period _period = recall('consumption.period', Period.month);
  String _view = 'all';

  Color _tone(String c) => switch (c) { 'A' => Palette.good, 'B' => Palette.accent, _ => Palette.quiet };

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final c = Reports(ref.watch(databaseProvider)).consumption(from: from, to: to);
    final out = c.runningOut;
    String days(double? d) => d == null ? '—' : '${d.round()}';
    return PageFrame(
      title: 'Consumption (ABC)',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('consumption.period', p))),
        const SizedBox(width: 8),
        _csvButton(context, ref, 'Consumption ABC $from to $to.csv', c.csv, enabled: c.rows.isNotEmpty),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Consumption (at cost)', 'UGX ${shillings(c.value)}', note: '${c.units} units · ${c.days} day${c.days == 1 ? '' : 's'}', hero: true),
          Figure('Class A', '${c.count('A')}', note: 'UGX ${shillings(c.valueOf('A'))} · the vital few'),
          Figure('Running out (<14 days)', '${out.length}', note: 'at this rate', tone: out.isEmpty ? null : Palette.amber),
          Figure('Not sold (in stock)', '${c.idle.length}', note: 'UGX ${shillings(c.idleValue)} tied up', tone: c.idle.isEmpty ? null : Palette.bad),
        ]),
        const SizedBox(height: 14),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          SegmentedButton<String>(
            segments: [
              const ButtonSegment(value: 'all', label: Text('By medicine (A/B/C)')),
              ButtonSegment(value: 'out', label: Text('Fast movers about to run out (${out.length})')),
              ButtonSegment(value: 'idle', label: Text('In stock but not sold (${c.idle.length})')),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _view = s.first),
          ),
        ])),
        const SizedBox(height: 10),
        Expanded(
          child: switch (_view) {
            'out' => RowList<UseLine>(
                cols: const [Col('Medicine', flex: 3), Col('Class', width: 80), Col('Used/day', width: 110, right: true),
                  Col('In stock', width: 110, right: true), Col('Days left', width: 110, right: true)],
                rows: out,
                sortable: false,
                empty: 'Nothing runs out within 14 days at this rate',
                emptyIcon: Icons.check_circle_outline,
                onTap: (r) => _openMedicine(ref, r.productId),
                cells: (r) => [
                  cellText(r.name, style: strongCell),
                  Align(alignment: Alignment.centerLeft, child: Tag(r.cls, colour: _tone(r.cls))),
                  cellText(r.perDay.toStringAsFixed(1), right: true),
                  cellText('${r.stock}', right: true),
                  cellText(days(r.daysLeft), right: true,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: r.daysLeft! < 7 ? Palette.bad : Palette.amber)),
                ],
              ),
            'idle' => RowList<IdleLine>(
                cols: const [Col('Medicine', flex: 3), Col('Form', width: 160), Col('In stock', width: 110, right: true),
                  Col('Tied up (cost)', width: 150, right: true)],
                rows: c.idle,
                empty: 'Everything in stock sold in these days',
                emptyIcon: Icons.check_circle_outline,
                onTap: (r) => _openMedicine(ref, r.productId),
                cells: (r) => [
                  cellText(r.name, style: strongCell),
                  cellText(r.form, style: quietCell),
                  cellText('${r.stock}', right: true),
                  cellText(shillings(r.value), right: true),
                ],
              ),
            _ => RowList<UseLine>(
                cols: const [Col('Class', width: 70), Col('Medicine', flex: 3), Col('Used', width: 90, right: true),
                  Col('Per day', width: 90, right: true), Col('Value (cost)', width: 130, right: true), Col('Share', width: 80, right: true),
                  Col('In stock', width: 90, right: true), Col('Days left', width: 90, right: true)],
                rows: c.rows,
                sortable: false,
                empty: 'Nothing was sold in these days',
                onTap: (r) => _openMedicine(ref, r.productId),
                cells: (r) => [
                  Align(alignment: Alignment.centerLeft, child: Tag(r.cls, colour: _tone(r.cls))),
                  cellText(r.form.isEmpty ? r.name : '${r.name} · ${r.form}', style: strongCell),
                  cellText('${r.qty}', right: true),
                  cellText(r.perDay.toStringAsFixed(1), right: true),
                  cellText(shillings(r.value), right: true),
                  cellText('${r.sharePct.toStringAsFixed(1)}%', right: true, style: quietCell),
                  cellText(r.stock == null ? '—' : '${r.stock}', right: true),
                  cellText(days(r.daysLeft), right: true,
                      style: TextStyle(fontSize: 15.5, color: (r.daysLeft ?? 99) < 14 ? Palette.amber : Palette.ink)),
                ],
              ),
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Class A is the top 80% of consumption value: few medicines, most of the money, so watch them closely. B is the next 15%, '
              'C the last 5%. Value is units used × today\'s cost.', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        ),
      ]),
    );
  }
}
