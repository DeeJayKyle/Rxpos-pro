import 'package:flutter/material.dart';
import '../../core/device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/sales.dart';
import '../../print/print_jobs.dart';
import '../../print/receipt.dart';
import '../../print/receipt_pdf.dart';
import '../widgets/a4_out.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/rxpos_efris.dart';
import '../sales/prescriptions_page.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'share_receipt.dart';

/// After a sale: the change to give, receipt and drawer, and straight on to the next customer.
class SaleDonePanel extends ConsumerStatefulWidget {
  const SaleDonePanel({
    super.key,
    required this.sale,
    required this.cashier,
    required this.print,
    required this.drawer,
    required this.onNewSale,
    this.practice,
  });

  /// The receipt of a practice sale in training mode. Nothing of it was saved.
  final ReceiptData? practice;

  final SavedSale sale;
  final String cashier;
  final bool print;
  final bool drawer;
  final void Function([String firstKey]) onNewSale;

  @override
  ConsumerState<SaleDonePanel> createState() => _SaleDonePanelState();
}

class _SaleDonePanelState extends ConsumerState<SaleDonePanel> {
  late final FocusNode focus = FocusNode(onKeyEvent: _onKey);
  bool busy = false;
  PrintOutcome? outcome;
  bool copy = false;
  String? rxItems;

  bool get _practice => widget.practice != null;

  void _checkRx() {
    if (_practice) return;
    final session = ref.read(sessionProvider);
    rxItems = session.modulesOff.contains('sales.prescriptions') ? null : Prescriptions(ref.read(databaseProvider)).needs(widget.sale.id);
  }

  Future<void> _recordRx() async {
    final saved = await recordPrescription(context, ref, saleId: widget.sale.id, saleNumber: widget.sale.number, items: rxItems ?? '');
    if (!mounted) return;
    if (saved) setState(_checkRx);
    focus.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    _checkRx();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
    if (widget.print || widget.drawer) _print(print: widget.print, drawer: widget.drawer);
  }

  Future<void> _print({required bool print, required bool drawer, bool asCopy = false}) async {
    if (busy) return;
    setState(() => busy = true);
    final jobs = ref.read(printJobsProvider);
    if (!_practice && print && !asCopy) await _waitForFiscal();
    if (!mounted) return;
    final r = _practice
        ? (print ? await jobs.practice(widget.practice!, copy: asCopy) : const PrintOutcome.skipped('Receipt not printed'))
        : await jobs.sale(widget.sale.id, print: print, drawer: drawer, copy: asCopy);
    if (!mounted) return;
    setState(() {
      busy = false;
      outcome = r;
      copy = asCopy;
    });
  }

  /// URA EFRIS: the receipt printed after a sale waits at most 15 seconds for the fiscal number, as the RxPOS tills
  /// do, so it carries the FDN and QR code. Offline it prints at once and says the fiscal receipt is pending; a reprint
  /// from Sales History carries it once it comes.
  Future<void> _waitForFiscal() async {
    final db = ref.read(databaseProvider);
    final queue = EfrisQueue(db, ref.read(cloudTransportProvider));
    if (!queue.on || fiscalOf(db, widget.sale.id) != null) return;
    final until = DateTime.now().add(const Duration(seconds: 15));
    Future<void> tries() async {
      while (mounted && DateTime.now().isBefore(until)) {
        await ref.read(syncProvider.notifier).tick(); // the sale reaches the cloud first
        try {
          if (await queue.sale(widget.sale.id) != null) return;
        } on NotSyncedYet {
          // not there yet: once more in a moment
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }

    try {
      await tries().timeout(const Duration(seconds: 15));
    } catch (_) {
      // Offline, too slow, or URA refused it: the receipt says pending, and the queue keeps trying.
    }
  }

  void _reprint() => _print(print: true, drawer: false, asCopy: true);

  void _retry() => _print(print: widget.print, drawer: widget.drawer);

  String get _receiptText {
    if (busy) return copy ? 'Printing a copy...' : 'Printing the receipt...';
    final o = outcome;
    if (o == null) return widget.print ? 'Receipt waiting' : 'No receipt asked for';
    return o.message;
  }

  bool get _cash => widget.sale.methods.contains(PayMethod.cash);

  String get _drawerText {
    if (_practice) return 'Practice sale: the drawer stays closed';
    if (!widget.drawer) return 'Cash drawer stays closed';
    if (!_cash) return 'No cash taken, so the drawer stays closed';
    if (busy && !copy) return 'Opening the drawer...';
    final o = outcome;
    if (o != null && o.noPrinter) return 'Cash drawer opens once the printer is set up';
    if (o == null || copy) return 'Drawer opened with the receipt';
    return o.ok ? 'Drawer opened' : 'Drawer did not open';
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  Future<void> _share(ShareWay way) async {
    if (_practice) return;
    final error = await shareReceipt(ref.read(databaseProvider), widget.sale.id, way);
    if (error != null && mounted) notify(context, error);
  }

  /// Saves the receipt as a PDF the width of the paper roll and opens it.
  Future<void> _pdf() async {
    final db = ref.read(databaseProvider);
    final r = widget.practice ?? ReceiptData.load(db, widget.sale.id);
    if (r == null) return;
    final width = ref.read(printerSetupProvider).width;
    await openA4(context, ref, folder: 'receipts', file: 'receipt-${r.number}.pdf', what: 'Receipt ${r.number}',
        make: () => receiptPdf(layoutReceipt(r, readReceiptStyle(db, width: width)), width: width));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.f9 && rxItems != null) {
      _recordRx();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.escape) {
      widget.onNewSale();
      return KeyEventResult.handled;
    }
    // Some keyboards and scanners send no character with the key, so fall back to the key's own label.
    final label = k.keyLabel;
    final ch = e.character ?? (label.length == 1 ? label.toLowerCase() : null);
    if (ch == 'p' || ch == 'P') {
      _reprint();
      return KeyEventResult.handled;
    }
    if (ch == 'e' || ch == 'E') {
      _share(ShareWay.email);
      return KeyEventResult.handled;
    }
    if (ch == 'w' || ch == 'W') {
      _share(ShareWay.whatsapp);
      return KeyEventResult.handled;
    }
    if (ch == 'd' || ch == 'D') {
      _pdf();
      return KeyEventResult.handled;
    }
    if ((ch == 'r' || ch == 'R') && outcome != null && outcome!.failed) {
      _retry();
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
    final paidBy = [
      ...s.methods.toSet().map((m) => m.label.toLowerCase()),
      if (s.insurerShare > 0) 'billed to ${s.insurerName}',
    ].join(' and ');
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
                  // the ring sweeps round, then the tick draws itself in
                  tween: Tween(begin: 0, end: 1),
                  duration: Motion.of(context, const Duration(milliseconds: 560)),
                  curve: Curves.easeOutCubic,
                  builder: (_, t, _) => SizedBox(
                    width: 72,
                    height: 72,
                    child: CustomPaint(painter: _DrawnTick(t, ring: Palette.good, fill: Palette.goodSoft)),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(_practice ? 'Practice sale done' : 'Sale complete',
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                  _practice
                      ? '${s.number} · nothing was saved · served by ${widget.cashier}'
                      : 'Sale ${s.number} · paid in $paidBy · served by ${widget.cashier}',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: Palette.quiet)),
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
                    Text(
                        s.insurerShare > 0
                            ? 'Received ${shillings(s.received)} · Client pays ${shillings(s.total - s.insurerShare)} · ${s.insurerName} pays ${shillings(s.insurerShare)}'
                            : 'Received ${shillings(s.received)} · Total ${shillings(s.total)}',
                        style: TextStyle(fontSize: 17, color: Palette.quiet)),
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
                  style: TextStyle(fontSize: 15.5, color: Palette.warn),
                ),
              ],
              if (rxItems != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 10, 12, 10),
                  decoration: BoxDecoration(border: Border.all(color: Palette.amber), borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    Icon(Icons.medical_information_outlined, color: Palette.amber),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text('Prescription needed: $rxItems. Record it now or later.',
                          style: const TextStyle(fontSize: 16.5)),
                    ),
                    TextButton(onPressed: _recordRx, child: Text(keyless('Record it (F9)'), style: const TextStyle(fontSize: 16))),
                  ]),
                ),
              ],
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                  child: _StatusCard(
                    icon: Icons.receipt_outlined,
                    text: _receiptText,
                    failed: !busy && outcome != null && outcome!.failed && !copy,
                    action: !busy && outcome != null && outcome!.failed ? ('Retry (R)', _retry) : null,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: _StatusCard(
                    icon: Icons.point_of_sale_outlined,
                    text: _drawerText,
                    failed: _drawerText == 'Drawer did not open',
                  ),
                ),
              ]),
              const SizedBox(height: 18),
              Text('Send the receipt again', style: TextStyle(fontSize: 16, color: Palette.quiet)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: TillButton(label: 'Reprint (P)', height: 56, fontSize: 17, onPressed: busy ? null : _reprint)),
                const SizedBox(width: 24),
                Expanded(
                    child: TillButton(
                        label: 'Email (E)', height: 56, fontSize: 17, onPressed: _practice ? null : () => _share(ShareWay.email))),
                const SizedBox(width: 24),
                Expanded(
                    child: TillButton(
                        label: 'WhatsApp (W)',
                        height: 56,
                        fontSize: 17,
                        onPressed: _practice ? null : () => _share(ShareWay.whatsapp))),
                const SizedBox(width: 24),
                Expanded(child: TillButton(label: 'PDF (D)', height: 56, fontSize: 17, onPressed: _pdf)),
              ]),
              const SizedBox(height: 22),
              TillButton(label: keyless('New sale (Enter)'), primary: true, height: 66, fontSize: 23, onPressed: widget.onNewSale),
              const SizedBox(height: 12),
              Text('Or scan the next item: a new sale starts by itself',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.icon, required this.text, this.failed = false, this.action});
  final IconData icon;
  final String text;
  final bool failed;
  final (String, VoidCallback)? action;
  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.normal,
        constraints: const BoxConstraints(minHeight: 62),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
        decoration: BoxDecoration(
          color: failed ? Palette.badSoft : null,
          border: Border.all(color: failed ? Palette.bad : Palette.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icon, color: failed ? Palette.bad : Palette.quiet),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: TextStyle(fontSize: 16.5, color: failed ? Palette.bad : Palette.ink))),
          if (action != null) TextButton(onPressed: action!.$2, child: Text(action!.$1, style: const TextStyle(fontSize: 16))),
        ]),
      );
}

/// A tick in a circle, drawn as far as [t] (0 to 1): the ring first, then the tick.
class _DrawnTick extends CustomPainter {
  _DrawnTick(this.t, {required this.ring, required this.fill});
  final double t;
  final Color ring;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 2;
    final ringT = (t / 0.55).clamp(0.0, 1.0);
    final tickT = ((t - 0.45) / 0.55).clamp(0.0, 1.0);
    canvas.drawCircle(c, r, Paint()..color = fill.withValues(alpha: fill.a * ringT));
    final stroke = Paint()
      ..color = ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -1.5708, 6.2832 * ringT, false, stroke);
    if (tickT == 0) return;
    final tick = Path()
      ..moveTo(size.width * 0.29, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.66)
      ..lineTo(size.width * 0.72, size.height * 0.36);
    final metric = tick.computeMetrics().first;
    canvas.drawPath(metric.extractPath(0, metric.length * tickT), stroke..strokeWidth = 5);
  }

  @override
  bool shouldRepaint(_DrawnTick old) => old.t != t || old.ring != ring;
}
