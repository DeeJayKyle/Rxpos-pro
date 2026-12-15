import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart' show EmptyState;
import 'return_sheet.dart';
import 'sale_detail.dart';

/// Sell > Sales > Returns & Refunds: find the sale by its number or the customer, then take items back.
class ReturnsPage extends ConsumerStatefulWidget {
  const ReturnsPage({super.key});
  @override
  ConsumerState<ReturnsPage> createState() => _ReturnsPageState();
}

class _ReturnsPageState extends ConsumerState<ReturnsPage> {
  final _search = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final q = _search.text.trim();
    final sales = ref.watch(salesProvider).recent(query: q, limit: 60);
    final today = dayOf(ref.watch(clockProvider)());
    final notes = db.select('''
      SELECT r.id, r.number, r.at, r.amount, s.number AS sale_number, u.name,
        (SELECT COALESCE(SUM(amount), 0) FROM refund_payment p WHERE p.return_id = r.id AND p.method <> 'credit') AS back
      FROM sale_return r JOIN sale s ON s.id = r.sale_id JOIN app_user u ON u.id = r.user_id
      WHERE r.day = ? ORDER BY r.at DESC''', [today]);
    final backToday = notes.fold(0, (a, n) => a + (n['back'] as int));
    final time = DateFormat('HH:mm');
    final date = DateFormat('d MMM, HH:mm');
    final head = TextStyle(fontSize: 15, color: Palette.quiet);

    return PageFrame(
      title: 'Returns & Refunds',
      trailing: Text('Today: ${notes.length} ${notes.length == 1 ? 'return' : 'returns'} · UGX ${shillings(backToday)} given back',
          style: const TextStyle(fontSize: 17)),
      child: LayoutBuilder(builder: (context, box) {
        // Too narrow for the table and the side panel (a phone, a tablet upright or beside the menu): the sales
        // only, two lines each; today's credit notes are counted at the top.
        final compact = context.isCompact || box.maxWidth < 900;
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _search,
              focusNode: _focus,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                final open = sales.where((s) => !s.voided && !s.fullyReturned).toList();
                if (open.length == 1) showReturnSheet(context, open.single.id);
              },
              decoration: InputDecoration(
                hintText: 'Sale number from the receipt, or the customer',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 12),
            if (!compact) Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                SizedBox(width: 125, child: Text('Sale', style: head)),
                SizedBox(width: 120, child: Text('When', style: head)),
                Expanded(child: Text('Customer', maxLines: 1, overflow: TextOverflow.ellipsis, style: head)),
                SizedBox(width: 100, child: Text('UGX', textAlign: TextAlign.right, style: head)),
                const SizedBox(width: 140),
              ]),
            ),
            const Divider(),
            Expanded(
              child: sales.isEmpty
                  ? EmptyState(q.isEmpty ? 'No sales yet' : 'No sale matches "$q"', icon: Icons.receipt_long_outlined)
                  : ListView.builder(
                      itemCount: sales.length,
                      itemExtent: compact ? 68 : 54,
                      itemBuilder: (_, i) {
                        final s = sales[i];
                        final done = s.voided || s.fullyReturned;
                        final action = done
                            ? Text(s.voided ? 'Voided' : 'All returned', style: TextStyle(fontSize: 15, color: Palette.quiet))
                            : OutlinedButton(onPressed: () => showReturnSheet(context, s.id), child: Text(s.returned > 0 ? 'Return more' : 'Return'));
                        return InkWell(
                          onTap: () => showSaleDetail(context, s.id),
                          child: Container(
                            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                            child: compact
                                ? Row(children: [
                                    Expanded(
                                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text('${s.number} · ${s.customer ?? 'Walk-in'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                                        Text('${date.format(s.at)} · UGX ${shillings(s.total)}', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                                      ]),
                                    ),
                                    const SizedBox(width: 8),
                                    action,
                                  ])
                                : Row(children: [
                              SizedBox(width: 125, child: Text(s.number, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                              SizedBox(width: 120, child: Text(date.format(s.at), style: const TextStyle(fontSize: 15.5))),
                              Expanded(child: Text(s.customer ?? 'Walk-in', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5))),
                              SizedBox(width: 100, child: Text(shillings(s.total), textAlign: TextAlign.right, style: const TextStyle(fontSize: 16))),
                              SizedBox(
                                width: 140,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: action,
                                ),
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
            ),
          ]),
        ),
        if (!compact) const SizedBox(width: 28),
        if (!compact) SizedBox(
          width: 340,
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: Palette.softBox(radius: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Credit notes today', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Expanded(
                child: notes.isEmpty
                    ? Center(child: Text('No returns today', style: TextStyle(fontSize: 15.5, color: Palette.quiet)))
                    : ListView(children: [
                        for (final n in notes)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: Row(children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${n['number']}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                                  Text('${time.format(DateTime.fromMillisecondsSinceEpoch(n['at'] as int))} · sale ${n['sale_number']} · ${n['name']}',
                                      style: TextStyle(fontSize: 14, color: Palette.quiet)),
                                ]),
                              ),
                              Text('−${shillings(n['amount'] as int)}', style: TextStyle(fontSize: 15.5, color: Palette.bad)),
                            ]),
                          ),
                      ]),
              ),
            ]),
          ),
        ),
      ]);
      }),
    );
  }
}
