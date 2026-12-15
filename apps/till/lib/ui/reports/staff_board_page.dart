import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/day_checks.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/tills_switch.dart';

/// Team and care > Staff sales board, for the owner only: each person's sales in a month, best first, with what they
/// gave off, took back and voided beside it.
class StaffBoardPage extends ConsumerStatefulWidget {
  const StaffBoardPage({super.key});
  @override
  ConsumerState<StaffBoardPage> createState() => _StaffBoardPageState();
}

class _StaffBoardPageState extends ConsumerState<StaffBoardPage> {
  late DateTime _month = () {
    final now = ref.read(clockProvider)();
    return DateTime(now.year, now.month);
  }();

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    ref.watch(dataVersionProvider);
    final key = DateFormat('yyyy-MM').format(_month);
    final board = staffBoard(ref.watch(databaseProvider), key, allTills: ref.watch(allTillsProvider));
    final total = board.fold(0, (a, s) => a + s.total);
    final count = board.fold(0, (a, s) => a + s.sales);
    final best = board.isEmpty ? 0 : board.map((s) => s.total).reduce((a, b) => a > b ? a : b);
    final thisMonth = _month.year == now.year && _month.month == now.month;
    return PageFrame(
      title: 'Staff Sales Board',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        const TillsSwitch(),
        IconButton(
          tooltip: 'Month before',
          onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
          icon: const Icon(Icons.chevron_left),
        ),
        SizedBox(
          width: 150,
          child: Text(DateFormat('MMMM yyyy').format(_month), textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
        IconButton(
          tooltip: 'Month after',
          onPressed: thisMonth ? null : () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
          icon: const Icon(Icons.chevron_right),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Team sales', 'UGX ${shillings(total)}', hero: true),
          Figure('Sales made', '$count'),
          Figure('Average sale', count == 0 ? '–' : 'UGX ${shillings(total ~/ count)}'),
          Figure('People selling', '${board.where((s) => s.sales > 0).length}'),
        ]),
        const SizedBox(height: 18),
        Text('Only you see this board. Voided sales do not count toward a person\'s total; they are shown on the right.',
            style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const SizedBox(height: 10),
        Expanded(
          child: board.isEmpty
              ? Center(child: Text('No sales in ${DateFormat('MMMM').format(_month)} yet.', style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : Sideways(width: 820, child: ListView(children: [
                  _Head(),
                  for (var i = 0; i < board.length; i++) _Row(rank: i + 1, s: board[i], share: best == 0 ? 0 : board[i].total / best, ofTeam: total == 0 ? 0 : board[i].total / total),
                ])),
        ),
      ]),
    );
  }
}

const _w = [56.0, 0.0, 110.0, 80.0, 120.0, 110.0, 110.0, 70.0]; // 0: takes the rest

class _Head extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 13.5, color: Palette.quiet);
    Widget cell(int i, String t, {bool right = true}) =>
        _w[i] == 0 ? Expanded(child: Text(t, style: style)) : SizedBox(width: _w[i], child: Text(t, textAlign: right ? TextAlign.right : TextAlign.left, style: style));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Row(children: [
        cell(0, '', right: false),
        cell(1, 'Person'),
        cell(2, 'Sold, UGX'),
        cell(3, 'Sales'),
        cell(4, 'Average, UGX'),
        cell(5, 'Discounts'),
        cell(6, 'Returns'),
        cell(7, 'Voids'),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.rank, required this.s, required this.share, required this.ofTeam});
  final int rank;
  final StaffMonth s;
  final double share; // of the best person's total, for the bar
  final double ofTeam;
  @override
  Widget build(BuildContext context) {
    const medal = [Color(0xFFD4A72C), Color(0xFF9AA3AE), Color(0xFFB2733F)];
    Widget num(int i, String t, {Color? tone, bool strong = false}) => SizedBox(
        width: _w[i],
        child: Text(t, textAlign: TextAlign.right, style: TextStyle(fontSize: 15.5, color: tone, fontWeight: strong ? FontWeight.w600 : null)));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Row(children: [
        SizedBox(
          width: _w[0],
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: rank <= 3 && s.sales > 0 ? medal[rank - 1] : Palette.page,
                  border: Border.all(color: rank <= 3 && s.sales > 0 ? Colors.transparent : Palette.line)),
              child: Text('$rank', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: rank <= 3 && s.sales > 0 ? Colors.white : Palette.quiet)),
            ),
          ),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
              const SizedBox(width: 8),
              Flexible(
                child: Text('${s.role[0].toUpperCase()}${s.role.substring(1)} · ${(ofTeam * 100).round()}% of the team',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
              ),
            ]),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(children: [
                Container(height: 8, color: Palette.line.withValues(alpha: 0.6)),
                FractionallySizedBox(widthFactor: share.clamp(0, 1).toDouble(), child: Container(height: 8, color: Palette.chart)),
              ]),
            ),
          ]),
        ),
        num(2, shillings(s.total), strong: true),
        num(3, '${s.sales}'),
        num(4, shillings(s.average)),
        num(5, s.discount == 0 ? '–' : shillings(s.discount)),
        num(6, s.returns == 0 ? '–' : shillings(s.returns)),
        num(7, s.voids == 0 ? '–' : '${s.voids}', tone: s.voids > 0 ? Palette.bad : null),
      ]),
    );
  }
}
