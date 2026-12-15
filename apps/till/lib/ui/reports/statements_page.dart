import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../data/reports.dart';
import '../../state/app_state.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import '../screen_size.dart';
import 'report_pages.dart' show vatTable;
import '../../data/report_summary.dart';
import '../widgets/report_line.dart';

/// Reports > Statements: the income statement, what the pharmacy owns and owes on a day, where the cash came from and went,
/// and what was bought from each supplier.
class StatementsPage extends ConsumerStatefulWidget {
  const StatementsPage({super.key, this.only, this.title = 'Statements'});

  /// Show only this one (2 income statement, 0 balance sheet, 1 cash flow, 3 purchases), without the switch.
  final int? only;
  final String title;
  @override
  ConsumerState<StatementsPage> createState() => _StatementsPageState();
}

class _StatementsPageState extends ConsumerState<StatementsPage> {
  late int _tab = widget.only ?? 2; // 2 income statement, 0 balance sheet, 1 cash flow, 3 purchases
  String? _day;
  Period _period = recall('statements.period1', Period.month);

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final money = Money(ref.watch(databaseProvider));
    final reports = Reports(ref.watch(databaseProvider));
    final now = ref.watch(clockProvider)();
    final day = _day ?? dayOf(now);
    return PageFrame(
      title: widget.title,
      trailing: PdfButton(onPressed: () => _pdf(money, reports, day, now)),
      // The switch and its day or period sit above the page: the long title leaves the header room only for the PDF.
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (widget.only == null) Segments(child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 2, label: Text('Income statement')),
              ButtonSegment(value: 0, label: Text('Balance sheet')),
              ButtonSegment(value: 1, label: Text('Cash flow')),
              ButtonSegment(value: 3, label: Text('Purchases')),
            ],
            selected: {_tab},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          )),
          if (_tab == 0)
            SizedBox(width: 200, child: DayField(label: 'On', value: day, last: now, onChanged: (v) => setState(() => _day = v)))
          else
            PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('statements.period1', p))),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.fast,
            child: KeyedSubtree(
                key: ValueKey(_tab),
                child: switch (_tab) {
                  0 => _sheet(money.balanceSheet(day)),
                  1 => _flow(money, now),
                  2 => _income(reports, now),
                  _ => _purchases(reports, now),
                }),
          ),
        ),
      ]),
    );
  }

  ReportTable _table(String heading, List<StatementLine> lines, int total) => ReportTable(
        heading: heading,
        columns: const ['', 'UGX'],
        right: const {1},
        rows: [for (final l in lines) [l.label, shillings(l.amount)]],
        totals: ['Total', shillings(total)],
      );

  List<StatementLine> _incomeLines(IncomeStatement i) => [
        StatementLine('Sales, without VAT, after returns', i.sales),
        StatementLine('Cost of what was sold', -i.costOfSales),
        StatementLine('Gross profit', i.gross),
        for (final (c, a) in i.expenses) StatementLine('Expense: $c', -a),
        if (i.expired != 0) StatementLine('Expired stock written off', -i.expired),
        if (i.otherLoss != 0) StatementLine(i.otherLoss > 0 ? 'Other stock lost' : 'Stock found over losses', -i.otherLoss),
        StatementLine('Total operating expenses', -i.operatingExpenses),
      ];

  void _pdf(Money money, Reports reports, String day, DateTime now) {
    if (_tab == 2 || _tab == 3) {
      final (from, to) = _period.range(now);
      if (_tab == 2) {
        final i = reports.incomeStatement(from: from, to: to);
        exportReportPdf(context, ref,
            title: 'Income statement',
            subtitle: '${dayShown(from)} to ${dayShown(to)}',
            figures: [('Gross profit', 'UGX ${shillings(i.gross)}'), ('Net profit', 'UGX ${shillings(i.net)}'), ('VAT collected', 'UGX ${shillings(i.vat)}')],
            tables: [_table('Income statement', _incomeLines(i), i.net), vatTable(reports.vatByCategory(from: from, to: to))]);
      } else {
        final p = reports.purchasesBySupplier(from: from, to: to);
        exportReportPdf(context, ref,
            title: 'Purchases by supplier',
            subtitle: '${dayShown(from)} to ${dayShown(to)}',
            figures: [('Bought', 'UGX ${shillings(p.fold(0, (a, l) => a + l.total))}'), ('On credit', 'UGX ${shillings(p.fold(0, (a, l) => a + l.onCredit))}')],
            tables: [
              ReportTable(
                heading: 'Deliveries',
                columns: const ['Supplier', 'Deliveries', 'Bought', 'Paid on delivery', 'On credit'],
                right: const {1, 2, 3, 4},
                rows: [for (final l in p) [l.supplier, '${l.deliveries}', shillings(l.total), shillings(l.paidOnDelivery), shillings(l.onCredit)]],
              ),
            ]);
      }
      return;
    }
    if (_tab == 0) {
      final b = money.balanceSheet(day);
      exportReportPdf(context, ref,
          title: 'Balance sheet',
          subtitle: 'As at $day',
          figures: [('Owned', 'UGX ${shillings(b.totalAssets)}'), ('Owed', 'UGX ${shillings(b.totalLiabilities)}'), ("Owner's share", 'UGX ${shillings(b.equity)}')],
          tables: [
            _table('What the pharmacy owns', b.assets, b.totalAssets),
            _table('What the pharmacy owes', b.liabilities, b.totalLiabilities),
          ]);
    } else {
      final (from, to) = _period.range(now);
      final f = money.cashFlow(from: from, to: to);
      exportReportPdf(context, ref,
          title: 'Cash flow',
          subtitle: '${dayShown(from)} to ${dayShown(to)}',
          figures: [('Cash at the start', 'UGX ${shillings(f.opening)}'), ('Cash at the end', 'UGX ${shillings(f.closing)}')],
          tables: [
            _table('From running the pharmacy', f.running, f.netRunning),
            _table('From borrowing', f.borrowing, f.netBorrowing),
          ]);
    }
  }

  Widget _sheet(BalanceSheet b) => ListView(children: [
        FigureRow([
          Figure('Owned', 'UGX ${shillings(b.totalAssets)}'),
          Figure('Owed', 'UGX ${shillings(b.totalLiabilities)}'),
          Figure("Owner's share", 'UGX ${shillings(b.equity)}', tone: b.equity < 0 ? Palette.bad : Palette.good, note: 'owned less owed'),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _block('What the pharmacy owns', b.assets, b.totalAssets)),
          const SizedBox(width: 16),
          Expanded(child: _block('What the pharmacy owes', b.liabilities, b.totalLiabilities)),
        ]),
        if (b.expiredStock > 0)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Expired stock worth UGX ${shillings(b.expiredStock)} at cost is left out of what the pharmacy owns.',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
          ),
      ]);

  Widget _income(Reports reports, DateTime now) {
    final (from, to) = _period.range(now);
    final i = reports.incomeStatement(from: from, to: to);
    return ListView(children: [
      ReportLine(profitSummary(sales: i.sales, profit: i.net, margin: i.sales == 0 ? null : (i.net * 100 / i.sales).round())),
      FigureRow([
        Figure('Sales', 'UGX ${shillings(i.sales)}', note: 'without VAT, after returns'),
        Figure('Gross profit', 'UGX ${shillings(i.gross)}', note: i.sales == 0 ? null : '${(i.gross * 100 / i.sales).round()}% of sales'),
        Figure('Net profit', '${i.net < 0 ? '−' : ''}UGX ${shillings(i.net.abs())}', tone: i.net < 0 ? Palette.bad : Palette.good, hero: true),
        Figure('VAT collected', 'UGX ${shillings(i.vat)}', note: 'owed to URA, not income'),
      ]),
      const SizedBox(height: 16),
      _block('Income statement, ${dayShown(from)} to ${dayShown(to)}', _incomeLines(i), i.net, totalLabel: 'Net profit'),
      const SizedBox(height: 16),
      _vatBlock(reports.vatByCategory(from: from, to: to)),
    ]);
  }

  /// The VAT collected, by category (standard, zero-rated, exempt), as RxPOS shows it beside its income statement.
  Widget _vatBlock(List<VatRow> rows) {
    Widget cell(String t, {bool right = true, bool strong = false}) => Text(t,
        textAlign: right ? TextAlign.right : TextAlign.left,
        style: TextStyle(fontSize: 14.5, fontWeight: strong ? FontWeight.w600 : FontWeight.normal));
    Widget line(String a, String b, String c, String d, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(child: cell(a, right: false, strong: strong)),
            SizedBox(width: 160, child: cell(b, strong: strong)),
            SizedBox(width: 120, child: cell(c, strong: strong)),
            SizedBox(width: 140, child: cell(d, strong: strong)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: Palette.softBox(radius: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('VAT by category', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Palette.ink)),
        const SizedBox(height: 10),
        if (rows.isEmpty) Text('No sales in this time', style: TextStyle(color: Palette.quiet))
        else ...[
          line('', 'Sales before VAT', 'VAT', 'With VAT', strong: true),
          for (final r in rows) line(r.label, shillings(r.net), shillings(r.tax), shillings(r.gross)),
          const Divider(height: 18),
          line('Total', shillings(rows.fold(0, (a, r) => a + r.net)), shillings(rows.fold(0, (a, r) => a + r.tax)),
              shillings(rows.fold(0, (a, r) => a + r.gross)), strong: true),
        ],
      ]),
    );
  }

  Widget _purchases(Reports reports, DateTime now) {
    final (from, to) = _period.range(now);
    final p = reports.purchasesBySupplier(from: from, to: to);
    final top = p.fold<PurchaseLine?>(null, (m, l) => m == null || l.total > m.total ? l : m);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ReportLine(purchasesSummary(bought: p.fold(0, (a, l) => a + l.total), topSupplier: top?.supplier)),
      FigureRow([
        Figure('Bought', 'UGX ${shillings(p.fold(0, (a, l) => a + l.total))}', note: '${p.fold(0, (a, l) => a + l.deliveries)} deliveries'),
        Figure('Paid on delivery', 'UGX ${shillings(p.fold(0, (a, l) => a + l.paidOnDelivery))}'),
        Figure('On credit', 'UGX ${shillings(p.fold(0, (a, l) => a + l.onCredit))}', note: 'paid later from Suppliers'),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: RowList<PurchaseLine>(
          cols: const [
            Col('Supplier', flex: 2),
            Col('Deliveries', width: 110, right: true),
            Col('Bought', width: 140, right: true),
            Col('Paid on delivery', width: 160, right: true),
            Col('On credit', width: 140, right: true),
          ],
          rows: p,
          empty: 'No deliveries in these days',
          emptyIcon: Icons.local_shipping_outlined,
          cells: (l) => [
            cellText(l.supplier, style: strongCell),
            cellText('${l.deliveries}', right: true),
            cellText(shillings(l.total), right: true),
            cellText(shillings(l.paidOnDelivery), right: true),
            cellText(shillings(l.onCredit), right: true, style: l.onCredit > 0 ? strongCell : quietCell),
          ],
        ),
      ),
    ]);
  }

  Widget _flow(Money money, DateTime now) {
    final (from, to) = _period.range(now);
    final f = money.cashFlow(from: from, to: to);
    return ListView(children: [
      FigureRow([
        Figure('Cash at the start', 'UGX ${shillings(f.opening)}', note: 'all accounts, before $from'),
        Figure('Change', '${f.closing - f.opening < 0 ? '−' : '+'}UGX ${shillings((f.closing - f.opening).abs())}',
            tone: f.closing < f.opening ? Palette.bad : Palette.good),
        Figure('Cash at the end', 'UGX ${shillings(f.closing)}', note: 'at the end of $to'),
      ]),
      const SizedBox(height: 16),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _block('From running the pharmacy', f.running, f.netRunning)),
        const SizedBox(width: 16),
        Expanded(child: _block('From borrowing', f.borrowing, f.netBorrowing)),
      ]),
    ]);
  }

  Widget _block(String title, List<StatementLine> lines, int total, {String totalLabel = 'Total'}) => Container(
        padding: const EdgeInsets.all(18),
        decoration: Palette.softBox(radius: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Palette.ink)),
          const SizedBox(height: 10),
          if (lines.isEmpty) Text('Nothing', style: TextStyle(color: Palette.quiet)),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [Expanded(child: Text(l.label, style: const TextStyle(fontSize: 14.5))), SizedBox(width: 140, child: moneyText(l.amount))]),
            ),
          const Divider(height: 18),
          Row(children: [
            Expanded(child: Text(totalLabel, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600))),
            SizedBox(width: 140, child: moneyText(total, strong: true)),
          ]),
        ]),
      );
}
