import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/clock.dart';
import '../core/money.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'theme.dart';
import 'widgets/common.dart';

class _PageFrame extends StatelessWidget {
  const _PageFrame({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            const Spacer(),
            ?trailing,
          ]),
          const SizedBox(height: 18),
          Expanded(child: child),
        ]),
      );
}

/// A page that is planned but not built yet: says what it will hold and when.
class PlannedPage extends StatelessWidget {
  const PlannedPage({super.key, required this.page});
  final NavPage page;
  @override
  Widget build(BuildContext context) => _PageFrame(
        title: page.title,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(page.holds, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, height: 1.5)),
              const SizedBox(height: 12),
              Text('Not built yet · ${page.phase}', style: const TextStyle(fontSize: 15, color: Palette.quiet)),
            ]),
          ),
        ),
      );
}

class HeldSalesPage extends ConsumerWidget {
  const HeldSalesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final held = ref.watch(salesProvider).held();
    final time = DateFormat('HH:mm');
    return _PageFrame(
      title: 'Held sales',
      child: held.isEmpty
          ? const Center(child: Text('No held sales. F2 on the till holds a sale.', style: TextStyle(fontSize: 16, color: Palette.quiet)))
          : ListView(children: [
              for (final h in held)
                Container(
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(children: [
                    SizedBox(width: 80, child: Text(time.format(h.at), style: const TextStyle(fontSize: 16, color: Palette.quiet))),
                    Expanded(child: Text(h.label, style: const TextStyle(fontSize: 17))),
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
                ),
            ]),
    );
  }
}

class SalesHistoryPage extends ConsumerWidget {
  const SalesHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final day = dayOf(ref.read(clockProvider)());
    final sales = ref.watch(salesProvider).recent(day: day);
    final total = sales.where((s) => !s.voided).fold(0, (a, s) => a + s.total);
    final time = DateFormat('HH:mm');
    const head = TextStyle(fontSize: 15, color: Palette.quiet);
    return _PageFrame(
      title: 'Sales history',
      trailing: Text('Today: ${sales.length} ${sales.length == 1 ? 'sale' : 'sales'} · UGX ${shillings(total)}', style: const TextStyle(fontSize: 17)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            SizedBox(width: 150, child: Text('Sale', style: head)),
            SizedBox(width: 90, child: Text('Time', style: head)),
            SizedBox(width: 80, child: Text('Items', style: head)),
            Expanded(child: Text('Paid by', style: head)),
            SizedBox(width: 160, child: Text('Served by', style: head)),
            SizedBox(width: 140, child: Text('UGX', textAlign: TextAlign.right, style: head)),
          ]),
        ),
        const Divider(),
        Expanded(
          child: sales.isEmpty
              ? const Center(child: Text('No sales yet today', style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : ListView.builder(
                  itemCount: sales.length,
                  itemExtent: 52,
                  itemBuilder: (_, i) {
                    final s = sales[i];
                    return Container(
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                      child: Row(children: [
                        SizedBox(width: 150, child: Text(s.number, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                        SizedBox(width: 90, child: Text(time.format(s.at), style: const TextStyle(fontSize: 16))),
                        SizedBox(width: 80, child: Text('${s.lines}', style: const TextStyle(fontSize: 16))),
                        Expanded(child: Text(s.methods, style: const TextStyle(fontSize: 16))),
                        SizedBox(width: 160, child: Text(s.userName, style: const TextStyle(fontSize: 16))),
                        SizedBox(
                          width: 140,
                          child: Text(shillings(s.total),
                              textAlign: TextAlign.right, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        ),
                      ]),
                    );
                  },
                ),
        ),
        const SizedBox(height: 10),
        const Text('Opening a sale, reprinting and voiding come in the next part of phase 2.', style: TextStyle(color: Palette.quiet)),
      ]),
    );
  }
}
