import 'package:flutter/material.dart';

import '../core/money.dart';
import '../state/customer_display.dart';
import 'theme.dart';

/// The window that faces the client. It needs no sign-in, holds nothing and can change nothing.
class CustomerDisplayApp extends StatelessWidget {
  const CustomerDisplayApp({super.key, required this.feed});
  final Stream<DisplayView> feed;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'RxPos Pro · customer display',
        theme: buildTheme(),
        home: Scaffold(
          body: StreamBuilder<DisplayView>(
            stream: feed,
            builder: (_, snap) => CustomerDisplayView(view: snap.data ?? const DisplayView.idle('')),
          ),
        ),
      );
}

class CustomerDisplayView extends StatelessWidget {
  const CustomerDisplayView({super.key, required this.view});
  final DisplayView view;

  @override
  Widget build(BuildContext context) {
    final v = view;
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 36, 48, 36),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(v.pharmacy, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        const Divider(),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.normal,
            switchInCurve: Motion.curve,
            child: switch (v.kind) {
              'idle' => const Center(
                  key: ValueKey('idle'),
                  child: Text('Welcome. Your items will show here.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 34, color: Palette.quiet)),
                ),
              'done' => Center(
                  key: const ValueKey('done'),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.favorite_outline, size: 64, color: Palette.good),
                    const SizedBox(height: 12),
                    const Text('Thank you!', style: TextStyle(fontSize: 56, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 24),
                    _Big('Total', v.total),
                    _Big('Paid', v.paid),
                    if (v.change > 0) _Big('Change', v.change, strong: true),
                  ]),
                ),
              _ => ListView(key: const ValueKey('sale'), children: [
                  for (final (name, qty, amount) in v.lines)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(children: [
                        Expanded(child: Text(name, style: const TextStyle(fontSize: 26))),
                        SizedBox(width: 180, child: Text(qty, style: const TextStyle(fontSize: 22, color: Palette.quiet))),
                        SizedBox(
                          width: 180,
                          child: Text(shillings(amount), textAlign: TextAlign.right, style: const TextStyle(fontSize: 26)),
                        ),
                      ]),
                    ),
                ]),
            },
          ),
        ),
        if (v.kind == 'sale' || v.kind == 'paying') ...[
          const Divider(),
          if (v.discount > 0) _Row('Discount', '-${shillings(v.discount)}'),
          _Row('Total', 'UGX ${shillings(v.total)}', big: true),
          if (v.kind == 'paying' && v.paid > 0) ...[
            _Row('Paid', shillings(v.paid)),
            _Row('Change', shillings(v.change), big: v.change > 0),
          ],
        ],
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.big = false});
  final String label;
  final String value;
  final bool big;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Text(label, style: TextStyle(fontSize: big ? 34 : 24, color: big ? Palette.ink : Palette.quiet)),
          const Spacer(),
          Text(value, style: TextStyle(fontSize: big ? 52 : 26, fontWeight: big ? FontWeight.w700 : FontWeight.w500)),
        ]),
      );
}

class _Big extends StatelessWidget {
  const _Big(this.label, this.amount, {this.strong = false});
  final String label;
  final int amount;
  final bool strong;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Text(label, style: const TextStyle(fontSize: 28, color: Palette.quiet)),
            const Spacer(),
            Text('UGX ${shillings(amount)}', style: TextStyle(fontSize: strong ? 48 : 32, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}
