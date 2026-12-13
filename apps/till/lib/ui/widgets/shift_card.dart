import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/shifts.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';

/// The open shift on this till, live: float, cash sales, cash given back, paid in and out, and the cash the drawer
/// should hold, as one sum. Nothing when no shift is open; only the sales count under a blind cash-up.
class LiveShiftCard extends ConsumerWidget {
  const LiveShiftCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider); // every sale, return and cash move changes it
    final session = ref.watch(sessionProvider);
    final shifts = Shifts(ref.watch(databaseProvider));
    final shift = shifts.openOn(session.tillCode);
    if (shift == null) return const SizedBox.shrink();
    final f = shifts.figures(shift.id);
    final blind = ref.watch(settingsProvider).blindCashUp && !session.can('money');
    final parts = [
      ('Float', f.float, ''),
      ('Cash sales', f.cashSales, '+'),
      if (f.cashRefunds > 0) ('Given back', f.cashRefunds, '−'),
      if (f.paidIn > 0) ('Paid in', f.paidIn, '+'),
      if (f.paidOut > 0) ('Paid out', f.paidOut, '−'),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: Palette.softBox(),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: mayOpen(session, 'money.shifts') ? () => ref.read(pageProvider.notifier).open('money.shifts') : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: Palette.good, shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Shift open', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  Text('since ${DateFormat('HH:mm').format(shift.openedAt)} · ${shift.userName} · ${f.salesCount == 1 ? '1 sale' : '${f.salesCount} sales'}',
                      style: TextStyle(fontSize: 14, color: Palette.quiet)),
                ]),
                const SizedBox(width: 24),
                if (blind)
                  Expanded(child: Text('Blind cash-up: the drawer is counted at close.', style: TextStyle(fontSize: 15, color: Palette.quiet)))
                else ...[
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Row(children: [
                        for (final (label, value, sign) in parts) _Part(label: label, value: value, sign: sign),
                        _Part(label: 'Expected cash', value: f.expected, sign: '=', strong: true),
                      ]),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Part extends StatelessWidget {
  const _Part({required this.label, required this.value, required this.sign, this.strong = false});
  final String label;
  final int value;
  final String sign;
  final bool strong;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (sign.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
            child: Text(sign, style: TextStyle(fontSize: 20, color: Palette.quiet)),
          ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(label, style: TextStyle(fontSize: 13, color: Palette.quiet)),
          Text(shillings(value),
              style: TextStyle(
                  fontSize: strong ? 21 : 18,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                  color: strong ? Palette.accent : Palette.ink,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ]);
}
