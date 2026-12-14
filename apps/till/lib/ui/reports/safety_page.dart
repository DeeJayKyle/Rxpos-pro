import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/safety.dart';
import '../../state/app_state.dart';
import '../sales/sale_detail.dart' show showSaleDetail;
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/forms.dart' show Choice;
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// The discount, in percent, above which a sale shows on the safety check. Kept per pharmacy.
int safetyDiscountPct(WidgetRef ref) => switch (ref.read(databaseProvider).setting('reports.safety_discount')) { final int v => v, _ => 10 };

/// Reports > Safety check: one day's voids, discounts over a set percent, refunds and drawers that did not count right,
/// for the owner to look over. Opens on yesterday, the last whole day. A line with a receipt opens it.
class SafetyPage extends ConsumerStatefulWidget {
  const SafetyPage({super.key});
  @override
  ConsumerState<SafetyPage> createState() => _SafetyPageState();
}

class _SafetyPageState extends ConsumerState<SafetyPage> {
  late DateTime _day = ref.read(clockProvider)().subtract(const Duration(days: 1));

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final now = ref.watch(clockProvider)();
    final today = dayOf(now);
    final day = dayOf(_day);
    final over = safetyDiscountPct(ref);
    final c = safetyCheck(db, day, overPct: over);
    final items = [...c.voids, ...c.discounts, ...c.refunds, ...c.cash, ...c.expired];
    final time = DateFormat('HH:mm');
    final cashNet = SafetyCheck.sum(c.cash);
    String money(List<SafetyItem> l) => l.isEmpty ? 'None' : 'UGX ${shillings(SafetyCheck.sum(l))}';
    return PageFrame(
      title: 'Safety check',
      trailing: Row(children: [
        IconButton(tooltip: 'Day before', onPressed: () => setState(() => _day = _day.subtract(const Duration(days: 1))), icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 170,
          child: Text(
            day == today ? 'Today, so far' : day == dayOf(now.subtract(const Duration(days: 1))) ? 'Yesterday' : DateFormat('EEE d MMM yyyy').format(_day),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500),
          ),
        ),
        IconButton(
          tooltip: 'Day after',
          onPressed: day == today ? null : () => setState(() => _day = _day.add(const Duration(days: 1))),
          icon: const Icon(Icons.chevron_right),
        ),
        IconButton(
          tooltip: 'Pick a day',
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: () async {
            final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2020), lastDate: now);
            if (d != null) setState(() => _day = d);
          },
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FigureRow([
          Figure('Voids', '${c.voids.length}', note: money(c.voids), tone: c.voids.isEmpty ? null : Palette.bad),
          Figure('Discounts over $over%', '${c.discounts.length}', note: money(c.discounts), tone: c.discounts.isEmpty ? null : Palette.amber),
          Figure('Refunds', '${c.refunds.length}', note: money(c.refunds), tone: c.refunds.isEmpty ? null : Palette.amber),
          Figure('Drawers off', '${c.cash.length}',
              note: c.cash.isEmpty ? 'Every count right' : '${cashNet < 0 ? 'Short' : 'Over'} UGX ${shillings(cashNet.abs())} in all',
              tone: cashNet < 0 ? Palette.bad : c.cash.isEmpty ? null : Palette.amber),
          Figure('Expired sold', '${c.expired.length}', note: c.expired.isEmpty ? 'None' : money(c.expired),
              tone: c.expired.isEmpty ? null : Palette.bad),
        ]),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ToolRow(children: [
            Expanded(
              child: Text('A few of these are normal. Look for the same person again and again, voids long after the sale, '
                  'and drawers short on the same till.', style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ),
            const SizedBox(width: 16),
            Text('Show discounts over', style: TextStyle(fontSize: 14, color: Palette.quiet)),
            const SizedBox(width: 8),
            Choice<int>(
              options: const [(5, '5%'), (10, '10%'), (15, '15%'), (20, '20%')],
              value: over,
              onChanged: (v) {
                db.setSetting('reports.safety_discount', v);
                setState(() {});
              },
            ),
          ]),
        ),
        Expanded(
          child: RowList<SafetyItem>(
            cols: const [Col('What', width: 140), Col('Time', width: 70), Col('Who', width: 150), Col('Receipt or till', width: 160),
              Col('Details', flex: 3), Col('UGX', width: 120, right: true)],
            rows: items,
            emptyIcon: Icons.verified_user_outlined,
            empty: 'Nothing to look at: no voids, no discounts over $over%, no refunds, and every drawer counted right',
            onTap: (i) {
              if (i.saleId != null) showSaleDetail(context, i.saleId!);
            },
            cells: (i) => [
              Align(
                alignment: Alignment.centerLeft,
                child: switch (i.kind) {
                  'void' => Tag('Void', colour: Palette.bad),
                  'discount' => Tag('Discount', colour: Palette.amber),
                  'refund' => Tag('Refund', colour: Palette.amber),
                  'expired' => Tag('Expired sold', colour: Palette.bad),
                  _ => Tag(i.amount < 0 ? 'Drawer short' : 'Drawer over', colour: i.amount < 0 ? Palette.bad : Palette.amber),
                },
              ),
              cellText(time.format(i.at), style: quietCell),
              cellText(i.who),
              cellText(i.document, style: strongCell),
              cellText(i.detail, style: quietCell),
              cellText(i.kind == 'cash' && i.amount > 0 ? '+${shillings(i.amount)}' : shillings(i.amount), right: true, style: strongCell),
            ],
          ),
        ),
      ]),
    );
  }
}
