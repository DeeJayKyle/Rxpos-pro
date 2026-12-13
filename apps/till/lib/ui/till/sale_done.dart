import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/money.dart';
import '../../data/sales.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// After a sale: the change to give, receipt and drawer, and straight on to the next customer.
class SaleDonePanel extends StatefulWidget {
  const SaleDonePanel({
    super.key,
    required this.sale,
    required this.cashier,
    required this.print,
    required this.drawer,
    required this.onNewSale,
  });

  final SavedSale sale;
  final String cashier;
  final bool print;
  final bool drawer;
  final void Function([String firstKey]) onNewSale;

  @override
  State<SaleDonePanel> createState() => _SaleDonePanelState();
}

class _SaleDonePanelState extends State<SaleDonePanel> {
  late final FocusNode focus = FocusNode(onKeyEvent: _onKey);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void _later(String what) => notify(context, '$what comes with receipt printers and sharing, in the next part of phase 2.');

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.escape) {
      widget.onNewSale();
      return KeyEventResult.handled;
    }
    // Some keyboards and scanners send no character with the key, so fall back to the key's own label.
    final label = k.keyLabel;
    final ch = e.character ?? (label.length == 1 ? label.toLowerCase() : null);
    if (ch == 'p' || ch == 'P') {
      _later('Reprinting');
      return KeyEventResult.handled;
    }
    if (ch == 'e' || ch == 'E') {
      _later('Email receipts');
      return KeyEventResult.handled;
    }
    if (ch == 'w' || ch == 'W') {
      _later('WhatsApp receipts');
      return KeyEventResult.handled;
    }
    // Scanning or typing the next item starts the next sale with it.
    if (ch != null && ch.length == 1 && RegExp(r'[0-9A-Za-z]').hasMatch(ch)) {
      widget.onNewSale(ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sale;
    final cash = s.methods.contains(PayMethod.cash);
    final paidBy = s.methods.toSet().map((m) => m.label.toLowerCase()).join(' and ');
    return Focus(
      focusNode: focus,
      autofocus: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: Panel(
          padding: const EdgeInsets.fromLTRB(40, 28, 40, 24),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.6, end: 1),
                  duration: Motion.normal,
                  curve: Curves.easeOutBack,
                  builder: (_, t, child) => Transform.scale(scale: t, child: child),
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Palette.goodSoft,
                      shape: BoxShape.circle,
                      border: Border.all(color: Palette.good, width: 2.5),
                    ),
                    child: const Icon(Icons.check, size: 44, color: Palette.good),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text('Sale complete', textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text('Sale ${s.number} · paid in $paidBy · served by ${widget.cashier}',
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, color: Palette.quiet)),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
                decoration: BoxDecoration(
                  color: Palette.goodSoft,
                  border: Border.all(color: Palette.good, width: 2.2),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(cash ? 'Change to give' : 'Paid in full', style: const TextStyle(fontSize: 22)),
                    const SizedBox(height: 8),
                    Text('Received ${shillings(s.received)} · Total ${shillings(s.total)}',
                        style: const TextStyle(fontSize: 17, color: Palette.quiet)),
                  ]),
                  const Spacer(),
                  Text('UGX ${shillings(s.change)}', style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w700, letterSpacing: -1)),
                ]),
              ),
              if (s.short.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Sold more ${s.short.join(', ')} than the system showed in stock. Count the shelf when you can: '
                  'it shows in stock problems.',
                  style: const TextStyle(fontSize: 15.5, color: Palette.warn),
                ),
              ],
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                  child: _StatusCard(
                    icon: Icons.receipt_outlined,
                    text: widget.print ? 'No receipt printer set up yet' : 'No receipt asked for',
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: _StatusCard(
                    icon: Icons.point_of_sale_outlined,
                    text: widget.drawer ? 'Cash drawer opens once the printer is set up' : 'Cash drawer stays closed',
                  ),
                ),
              ]),
              const SizedBox(height: 18),
              const Text('Send the receipt again', style: TextStyle(fontSize: 16, color: Palette.quiet)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: TillButton(label: 'Reprint (P)', height: 56, fontSize: 17, onPressed: () => _later('Reprinting'))),
                const SizedBox(width: 24),
                Expanded(child: TillButton(label: 'Email (E)', height: 56, fontSize: 17, onPressed: () => _later('Email receipts'))),
                const SizedBox(width: 24),
                Expanded(
                    child: TillButton(label: 'WhatsApp (W)', height: 56, fontSize: 17, onPressed: () => _later('WhatsApp receipts'))),
              ]),
              const SizedBox(height: 22),
              TillButton(label: 'New sale (Enter)', primary: true, height: 66, fontSize: 23, onPressed: widget.onNewSale),
              const SizedBox(height: 12),
              const Text('Or scan the next item: a new sale starts by itself',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icon, color: Palette.quiet),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16.5))),
        ]),
      );
}
