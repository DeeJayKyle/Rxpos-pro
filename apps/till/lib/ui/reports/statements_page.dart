import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../state/app_state.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';

/// Reports > Balance sheet and cash flow: what the pharmacy owns and owes on a day, and where the cash came from and went.
class StatementsPage extends ConsumerStatefulWidget {
  const StatementsPage({super.key});
  @override
  ConsumerState<StatementsPage> createState() => _StatementsPageState();
}

class _StatementsPageState extends ConsumerState<StatementsPage> {
  int _tab = 0;
  String? _day;
  Period _period = Period.month;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final money = Money(ref.watch(databaseProvider));
    final now = ref.watch(clockProvider)();
    final day = _day ?? dayOf(now);
    return PageFrame(
      title: 'Balance sheet and cash flow',
      trailing: PdfButton(onPressed: () => _pdf(money, day, now)),
      // The switch and its day or period sit above the page: the long title leaves the header room only for the PDF.
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SegmentedButton<int>(
            segments: const [ButtonSegment(value: 0, label: Text('Balance sheet')), ButtonSegment(value: 1, label: Text('Cash flow'))],
            selected: {_tab},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
          const Spacer(),
          if (_tab == 0)
            SizedBox(width: 200, child: DayField(label: 'On', value: day, last: now, onChanged: (v) => setState(() => _day = v)))
          else
            PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p)),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.fast,
            child: KeyedSubtree(key: ValueKey(_tab), child: _tab == 0 ? _sheet(money.balanceSheet(day)) : _flow(money, now)),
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

  void _pdf(Money money, String day, DateTime now) {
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
          subtitle: '$from to $to',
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

  Widget _block(String title, List<StatementLine> lines, int total) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Palette.page, border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(12)),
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
            const Expanded(child: Text('Total', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600))),
            SizedBox(width: 140, child: moneyText(total, strong: true)),
          ]),
        ]),
      );
}
