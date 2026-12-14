import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/clock.dart';
import '../core/money.dart';
import '../data/sales.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'sales/return_sheet.dart';
import 'sales/sale_detail.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/glass.dart';
import 'widgets/page_frame.dart';
import 'widgets/record_link.dart';
import 'widgets/table.dart';
import 'widgets/day_picker.dart';

/// A page that is planned but not built yet: says what it will hold and when.
class PlannedPage extends StatelessWidget {
  const PlannedPage({super.key, required this.page});
  final NavPage page;
  @override
  Widget build(BuildContext context) => PageFrame(
        title: page.title,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(page.holds, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, height: 1.5)),
              const SizedBox(height: 12),
              Text('Not built yet · ${page.phase}', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ]),
          ),
        ),
      );
}

class HeldSalesPage extends ConsumerWidget {
  const HeldSalesPage({super.key});

  /// "12 min", "3 h", "2 days": how long a sale has been waiting.
  static String waited(Duration d) => d.inMinutes < 60
      ? '${d.inMinutes < 1 ? 1 : d.inMinutes} min'
      : d.inHours < 48
          ? '${d.inHours} h'
          : '${d.inDays} days';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final held = ref.watch(salesProvider).held();
    final time = DateFormat('HH:mm');
    final now = ref.read(clockProvider)();
    return PageFrame(
      title: 'Held sales',
      child: held.isEmpty
          ? const EmptyState('No held sales. F2 on the till holds a sale.', icon: Icons.pause_circle_outline)
          : ListView(children: [
              for (final h in held)
                Builder(builder: (context) {
                  final age = now.difference(h.at);
                  // A sale left more than four hours is probably forgotten: it shows in red.
                  final old = age > const Duration(hours: 4);
                  return Container(
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      SizedBox(
                        width: 110,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(time.format(h.at), style: TextStyle(fontSize: 16, color: Palette.quiet)),
                          Text('${waited(age)} ago',
                              style: TextStyle(fontSize: 14, color: old ? Palette.bad : Palette.quiet, fontWeight: old ? FontWeight.w600 : null)),
                        ]),
                      ),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(h.label, style: const TextStyle(fontSize: 17)),
                          Text(
                              '${h.cart.lines.length} item${h.cart.lines.length == 1 ? '' : 's'} · UGX ${shillings(h.cart.figures.total)}'
                              '${h.by.isEmpty ? '' : ' · held by ${h.by}'}',
                              style: TextStyle(fontSize: 14, color: Palette.quiet)),
                        ]),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: Palette.bad),
                        onPressed: () async {
                          final ok = await showGlass<bool>(
                            context: context,
                            builder: (d) => AlertDialog(
                              title: const Text('Throw this held sale away?'),
                              content: Text('"${h.label}": nothing was sold, so no stock or money moves. The audit log keeps a line.'),
                              actions: [
                                TextButton(autofocus: true, onPressed: () => Navigator.pop(d, false), child: const Text('Keep it')),
                                FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: Palette.bad),
                                  onPressed: () => Navigator.pop(d, true),
                                  child: const Text('Throw it away'),
                                ),
                              ],
                            ),
                          );
                          if (ok != true) return;
                          try {
                            ref.read(salesProvider).discardHeld(h.id, ref.read(sessionProvider), now: ref.read(clockProvider)());
                            ref.read(dataVersionProvider.notifier).bump();
                          } on SaleRefused catch (e) {
                            if (context.mounted) notify(context, e.message, problem: true);
                          }
                        },
                        child: const Text('Throw away'),
                      ),
                      const SizedBox(width: 8),
                      TillButton(
                        label: 'Take back to the till',
                        height: 42,
                        onPressed: () {
                          if (!ref.read(cartProvider).isEmpty) {
                            notify(context, 'Finish or hold the sale on the till first', problem: true);
                            return;
                          }
                          ref.read(cartProvider.notifier).set(ref.read(salesProvider).resume(h.id));
                          ref.read(dataVersionProvider.notifier).bump();
                          ref.read(pageProvider.notifier).open('sell.till');
                        },
                      ),
                    ]),
                  );
                }),
            ]),
    );
  }
}

class SalesHistoryPage extends ConsumerStatefulWidget {
  const SalesHistoryPage({super.key});
  @override
  ConsumerState<SalesHistoryPage> createState() => _SalesHistoryPageState();
}

class _SalesHistoryPageState extends ConsumerState<SalesHistoryPage> {
  final _search = TextEditingController();
  String? _day; // null: today
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _shift(String day, int by) {
    final d = DateTime.parse(day).add(Duration(days: by));
    return dayOf(d);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final now = ref.read(clockProvider)();
    final today = dayOf(now);
    final day = _day ?? today;
    final searching = _query.trim().isNotEmpty;
    // A search looks through every day; otherwise the list is the chosen day's.
    final sales = ref.watch(salesProvider).recent(day: searching ? null : day, query: _query);
    final kept = sales.where((s) => !s.voided).toList();
    final total = kept.fold(0, (a, s) => a + s.total - s.returned);
    final voided = sales.length - kept.length;
    final dayWords = day == today
        ? 'Today'
        : day == _shift(today, -1)
            ? 'Yesterday'
            : DateFormat('EEE d MMM yyyy').format(DateTime.parse(day));
    final time = DateFormat(searching ? 'd MMM HH:mm' : 'HH:mm');

    Future<void> pick() async {
      final picked = await pickDay(context, title: 'Show the sales of', initial: DateTime.parse(day), first: DateTime(now.year - 5), last: now);
      if (picked != null) setState(() => _day = dayOf(picked));
    }

    return PageFrame(
      title: 'Sales history',
      trailing: Text(
        searching
            ? '${counted(sales.length, 'sale')} found'
            : '${counted(kept.length, 'sale')}${voided > 0 ? ' · $voided voided' : ''} · UGX ${shillings(total)}',
        style: const TextStyle(fontSize: 17),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(
            tooltip: 'Day before',
            onPressed: searching ? null : () => setState(() => _day = _shift(day, -1)),
            icon: const Icon(Icons.chevron_left),
          ),
          SizedBox(
            width: 210,
            child: OutlinedButton.icon(
              onPressed: searching ? null : pick,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(dayWords, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          IconButton(
            tooltip: 'Day after',
            onPressed: searching || day == today ? null : () => setState(() => _day = _shift(day, 1)),
            icon: const Icon(Icons.chevron_right),
          ),
          if (day != today && !searching)
            TextButton(onPressed: () => setState(() => _day = null), child: const Text('Today')),
          const Spacer(),
          SearchBox(
            controller: _search,
            hint: 'Sale number or customer, any day',
            width: 320,
            onChanged: (v) => setState(() => _query = v),
          ),
        ]),
        const SizedBox(height: 8),
        Expanded(
          child: RowList<SaleSummary>(
            cols: const [
              Col('Sale', width: 140),
              Col('Time', width: 120),
              Col('Items', width: 70, right: true),
              Col('Paid by', flex: 3),
              Col('Customer', flex: 2),
              Col('Served by', width: 130),
              Col('UGX', width: 120, right: true),
            ],
            rows: sales,
            emptyIcon: Icons.receipt_long_outlined,
            empty: searching ? 'No sale matches "${_query.trim()}"' : (day == today ? 'No sales yet today' : 'No sales on this day'),
            onTap: (s) => showSaleDetail(context, s.id),
            menu: (s) => [
              RowAction('Open', (s) => showSaleDetail(context, s.id), icon: Icons.open_in_new),
              if (ref.read(sessionProvider).can('refund')) RowAction('Return items', (s) => showReturnSheet(context, s.id), icon: Icons.undo),
            ],
            cells: (s) => [
              cellText(s.number, style: strongCell),
              cellText(time.format(s.at)),
              cellText('${s.lines}', right: true),
              cellText(
                s.voided ? '${s.methods} · voided' : (s.returned > 0 ? '${s.methods} · ${s.fullyReturned ? 'all returned' : 'part returned'}' : s.methods),
                style: TextStyle(fontSize: 15.5, color: s.voided || s.returned > 0 ? Palette.bad : Palette.ink),
              ),
              s.customer == null ? cellText('Walk-in', style: quietCell) : RecordLink(s.customer!, onTap: () => openCustomerNamed(ref, s.customer!)),
              cellText(s.userName),
              cellText(shillings(s.total),
                  right: true,
                  style: s.voided ? strongCell.copyWith(color: Palette.faint, decoration: TextDecoration.lineThrough) : strongCell),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text('Click a sale to see it, print a copy or take items back. The total leaves out voided sales and money given back.',
            style: TextStyle(color: Palette.quiet)),
      ]),
    );
  }
}
