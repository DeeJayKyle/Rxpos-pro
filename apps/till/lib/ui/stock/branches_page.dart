import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/reports.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/table.dart' show Figure, FigureRow;
import '../widgets/page_frame.dart';

/// One branch's figures, as RxPOS's All Branches card shows them.
class BranchFigures {
  const BranchFigures({required this.today, required this.todayN, required this.month, required this.stock, required this.expired, required this.low});
  final int today;
  final int todayN;
  final int month;
  final int stock; // at cost, expired left out
  final int expired;
  final int low;
}

/// This till's branch: sales today and this month (after returns), stock at cost and medicines at or below reorder.
BranchFigures branchFigures(WidgetRef ref) {
  final db = ref.read(databaseProvider);
  final now = ref.read(clockProvider)();
  final today = dayOf(now);
  final first = '${today.substring(0, 8)}01';
  final reports = Reports(db);
  final t = reports.totals(from: today, to: today);
  final m = reports.totals(from: first, to: today);
  final v = db.select('''
    SELECT COALESCE(SUM(CASE WHEN b.expiry IS NULL OR b.expiry >= ? THEN b.qty * b.cost END), 0) AS good,
           COALESCE(SUM(CASE WHEN b.expiry < ? THEN b.qty * b.cost END), 0) AS gone
    FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1''', [today, today]).first;
  final low = [for (final p in Medicines(db).list(filter: 'low')) if (p.reorderLevel > 0) p].length;
  return BranchFigures(
    today: t.salesValue - t.returnsValue,
    todayN: t.sales,
    month: m.salesValue - m.returnsValue,
    stock: v['good']! as int,
    expired: v['gone']! as int,
    low: low,
  );
}

/// All Branches, as RxPOS has it. This till keeps its own branch's records only, so its card is full; the pharmacy's
/// other branches are listed from the shared cloud, and their own tills hold their figures.
class AllBranchesPage extends ConsumerWidget {
  const AllBranchesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final here = branchFigures(ref);
    final others = [
      for (final r in db.select('SELECT name, till_code FROM other_branch WHERE active = 1 ORDER BY name')) (r['name']! as String, r['till_code']! as String),
    ];
    String ugx(int v) => 'UGX ${shillings(v)}';

    Widget kv(String k, String v, {String? note, Color? colour}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(fontSize: 15, color: Palette.quiet))),
            Text(v, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: colour)),
            if (note != null) ...[const SizedBox(width: 8), Text(note, style: TextStyle(fontSize: 13.5, color: Palette.quiet))],
          ]),
        );

    Widget card(String name, List<Widget> children) => SizedBox(
          width: 360,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.business_outlined, size: 20, color: Palette.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                ]),
                const SizedBox(height: 10),
                ...children,
              ]),
            ),
          ),
        );

    return PageFrame(
      title: 'All Branches',
      child: ListView(children: [
        Text('All branches at a glance · this till works as ${session.branch}', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 14),
        FigureRow([
          Figure('Sales today', ugx(here.today), note: '${counted(here.todayN, 'sale')} · ${session.branch}'),
          Figure('Sales this month', ugx(here.month)),
          Figure('Stock value', ugx(here.stock), note: 'at cost · expired ${ugx(here.expired)} not included'),
        ]),
        const SizedBox(height: 16),
        Wrap(spacing: 14, runSpacing: 14, children: [
          card(session.branch, [
            kv('Today', ugx(here.today), note: counted(here.todayN, 'sale')),
            kv('This month', ugx(here.month)),
            kv('Stock value', ugx(here.stock)),
            if (here.expired > 0) kv('Expired, at cost', ugx(here.expired), colour: Palette.bad),
            kv('Low / out of stock', '${here.low}', colour: here.low > 0 ? Palette.warn : null),
            const SizedBox(height: 8),
            Chip(label: const Text('This till'), backgroundColor: Palette.accentSoft),
          ]),
          for (final (name, till) in others)
            card(name, [
              if (till.isNotEmpty) kv('Till', till),
              Text('Its sales and stock are kept on its own tills and reach here through the RxPOS cloud.',
                  style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
        ]),
        const SizedBox(height: 16),
        Text(
            others.isEmpty
                ? 'Other branches appear here once this till is linked to the pharmacy\'s RxPOS cloud. To add, rename or remove a branch, contact your RxPOS provider.'
                : 'To add, rename or remove a branch, contact your RxPOS provider.',
            style: TextStyle(fontSize: 14, color: Palette.quiet)),
      ]),
    );
  }
}
