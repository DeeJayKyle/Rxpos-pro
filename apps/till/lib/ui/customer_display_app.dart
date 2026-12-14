import 'dart:async';

import 'package:flutter/material.dart';

import '../core/money.dart';
import '../print/logo.dart';
import '../state/customer_display.dart';
import 'theme.dart';
import 'widgets/receipt_paper.dart';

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
    if (v.kind == 'idle') return _Idle(view: v);
    final selling = v.kind == 'sale' || v.kind == 'paying';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(48, 30, 48, 12),
        child: Text(v.pharmacy, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
      ),
      const Divider(indent: 48, endIndent: 48),
      Expanded(
        flex: 2,
        child: AnimatedSwitcher(
          duration: Motion.normal,
          switchInCurve: Motion.curve,
          child: v.kind == 'done'
              ? Center(
                  key: const ValueKey('done'),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.favorite_outline, size: 64, color: Palette.good),
                    const SizedBox(height: 12),
                    const Text('Thank you!', style: TextStyle(fontSize: 56, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 24),
                    _Big('Total', v.total),
                    _Big('Paid', v.paid),
                    if (v.change > 0) _Big('Change', v.change, strong: true),
                  ]),
                )
              : _SaleLines(key: const ValueKey('sale'), lines: v.lines),
        ),
      ),
      // The lower third: the running total, big enough to read from across the counter.
      if (selling)
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height / 3 - 36),
          child: AnimatedContainer(
            duration: Motion.normal,
            margin: const EdgeInsets.fromLTRB(32, 8, 32, 28),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
            decoration: BoxDecoration(color: Palette.accentWash, borderRadius: BorderRadius.circular(20)),
            alignment: Alignment.center,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (v.discount > 0) _Row('Discount', '-${shillings(v.discount)}'),
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text('Total', style: TextStyle(fontSize: 34, color: Palette.quiet)),
                const Spacer(),
                Text('UGX ', style: TextStyle(fontSize: 34, color: Palette.quiet)),
                // the figure rolls to its new value as lines are added
                TweenAnimationBuilder<double>(
                  tween: Tween(end: v.total.toDouble()),
                  duration: Motion.of(context, Motion.normal),
                  curve: Motion.curve,
                  builder: (_, t, _) => Text(shillings(t.round()),
                      style: const TextStyle(fontSize: 76, fontWeight: FontWeight.w700, height: 1.1, fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ]),
              if (v.kind == 'paying' && v.paid > 0) ...[
                _Row('Paid', shillings(v.paid)),
                _Row('Change', shillings(v.change), big: v.change > 0),
              ],
            ]),
          ),
        ),
    ]);
  }
}

/// The sale's lines; each new one slides in, and the newest stays in view.
class _SaleLines extends StatefulWidget {
  const _SaleLines({super.key, required this.lines});
  final List<(String, String, int)> lines;
  @override
  State<_SaleLines> createState() => _SaleLinesState();
}

class _SaleLinesState extends State<_SaleLines> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_SaleLines old) {
    super.didUpdateWidget(old);
    if (widget.lines.length > old.lines.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.normal, curve: Motion.curve);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 8),
        children: [
          for (final (i, (name, qty, amount)) in widget.lines.indexed)
            _SlideIn(
              key: ValueKey('$i:$name'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(children: [
                  Expanded(child: Text(name, style: const TextStyle(fontSize: 26))),
                  SizedBox(width: 180, child: Text(qty, style: TextStyle(fontSize: 22, color: Palette.quiet))),
                  SizedBox(
                    width: 180,
                    child: Text(shillings(amount), textAlign: TextAlign.right, style: const TextStyle(fontSize: 26)),
                  ),
                ]),
              ),
            ),
        ],
      );
}

class _SlideIn extends StatefulWidget {
  const _SlideIn({super.key, required this.child});
  final Widget child;
  @override
  State<_SlideIn> createState() => _SlideInState();
}

class _SlideInState extends State<_SlideIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 320))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _c, curve: Motion.curve);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(position: Tween(begin: const Offset(0.08, 0), end: Offset.zero).animate(a), child: widget.child),
    );
  }
}

/// Short, general advice; nothing here replaces asking the pharmacist.
const healthTips = [
  'Finish every course of antibiotics, even when you feel better.',
  'Sleep under a treated mosquito net every night.',
  'Keep medicines in a cool, dry place, out of children\'s reach.',
  'Check the expiry date before you take any medicine.',
  'Wash your hands with soap before eating and after the toilet.',
  'Ask the pharmacist before mixing medicines with herbs or alcohol.',
  'With diarrhoea, drink oral rehydration salts. Ask us how to mix them.',
  'Drink clean water: boiled, filtered or treated.',
  'Know your blood pressure. Ask us to check it.',
  'Never share medicines prescribed for someone else.',
];

/// No sale open: the pharmacy's name and logo, its hours, and a health tip that changes every few seconds.
class _Idle extends StatefulWidget {
  const _Idle({required this.view});
  final DisplayView view;
  @override
  State<_Idle> createState() => _IdleState();
}

class _IdleState extends State<_Idle> {
  Timer? _turn;
  int _tip = 0;

  @override
  void initState() {
    super.initState();
    // With the shop window on, a medicine every eight seconds and a health tip after every second one.
    _turn = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted) setState(() => _tip++);
    });
  }

  /// The medicine to show now, or null for a health tip: two medicines, then a tip, round again.
  (String, String, int)? get _slide {
    final f = widget.view.featured;
    if (f.isEmpty || _tip % 3 == 2) return null;
    return f[(_tip ~/ 3 * 2 + _tip % 3) % f.length];
  }

  int get _tipIndex => (widget.view.featured.isEmpty ? _tip : _tip ~/ 3) % healthTips.length;

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final logo = ReceiptLogo.decode(v.logo);
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 36, 48, 36),
      // the full width, so everything is centred on the screen
      child: Column(crossAxisAlignment: CrossAxisAlignment.center, mainAxisSize: MainAxisSize.max, children: [
        const SizedBox(width: double.infinity),
        const Spacer(),
        if (logo != null) ...[
          CustomPaint(size: Size(logo.width * 140 / logo.height, 140), painter: LogoPainter(logo, ink: Palette.ink)),
          const SizedBox(height: 22),
        ],
        Text(v.pharmacy.isEmpty ? 'Welcome' : v.pharmacy,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text('Welcome. Your items will show here.', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, color: Palette.quiet)),
        if (v.hours.isNotEmpty) ...[
          const SizedBox(height: 18),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.schedule_outlined, size: 26, color: Palette.quiet),
            const SizedBox(width: 10),
            Text(v.hours, style: TextStyle(fontSize: 22, color: Palette.quiet)),
          ]),
        ],
        const Spacer(),
        if (_slide case (final name, final detail, final price))
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 700),
            child: Container(
              key: ValueKey(name),
              constraints: const BoxConstraints(maxWidth: 820),
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 22),
              decoration: BoxDecoration(color: Palette.accentSoft, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                Icon(Icons.medication_outlined, size: 44, color: Palette.accent),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700)),
                    if (detail.isNotEmpty) Text(detail, style: TextStyle(fontSize: 20, color: Palette.quiet)),
                    const SizedBox(height: 4),
                    Text('Ask our pharmacist for advice.', style: TextStyle(fontSize: 18, color: Palette.quiet)),
                  ]),
                ),
                Text('UGX ${shillings(price)}', style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w700)),
              ]),
            ),
          )
        else
        Container(
          constraints: const BoxConstraints(maxWidth: 820),
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 18),
          decoration: BoxDecoration(color: Palette.goodSoft, borderRadius: BorderRadius.circular(18)),
          child: Row(children: [
            Icon(Icons.lightbulb_outline, size: 32, color: Palette.good),
            const SizedBox(width: 16),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 700),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: Text(healthTips[_tipIndex], key: ValueKey(_tipIndex), style: const TextStyle(fontSize: 24, height: 1.3)),
              ),
            ),
          ]),
        ),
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
            Text(label, style: TextStyle(fontSize: 28, color: Palette.quiet)),
            const Spacer(),
            Text('UGX ${shillings(amount)}', style: TextStyle(fontSize: strong ? 48 : 32, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}
