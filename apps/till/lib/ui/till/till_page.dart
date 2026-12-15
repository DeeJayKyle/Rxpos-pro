import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clinical.dart';
import '../../core/clock.dart';
import '../../core/device.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../data/clinical_check.dart';
import '../../data/insurers.dart';
import '../../data/loyalty.dart';
import '../../data/missed.dart';
import '../../data/quotes.dart';
import '../../data/sale_edit.dart';
import '../../data/sales.dart';
import '../../data/shop_window.dart';
import '../../data/shifts.dart';
import '../../data/training.dart';
import '../../sync/rxpos_efris.dart' show EfrisQueue;
import '../../print/label_pdf.dart';
import '../../print/pdf_output.dart';
import '../../print/receipt.dart';
import '../../state/touch_state.dart';
import '../../state/sounds_state.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart' show CloudOffline;
import '../../sync/rxpos_link.dart';
import '../../sync/rxpos_momo.dart';
import '../../data/audit.dart';
import '../../state/cart.dart';
import '../../state/customer_display.dart';
import '../money/shift_dialogs.dart';
import '../stock/drug_info_page.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/common.dart';
import '../widgets/dimmable.dart';
import '../widgets/tour.dart';
import 'cart_panel.dart';
import 'sale_checks.dart';
import '../../data/till_checks.dart';
import '../stock/expiry_calendar.dart' show ExpiryTone, expiryTone;
import 'package:intl/intl.dart';
import 'command_bar.dart';
import 'dialogs.dart';
import 'directions_dialog.dart';
import 'pay_panel.dart';
import 'results.dart';
import 'sale_done.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';

enum TillMode { selling, paying, done }

/// The till: find medicines, build the sale, take payment. Everything works from the keyboard.
class TillPage extends ConsumerStatefulWidget {
  const TillPage({super.key});

  @override
  ConsumerState<TillPage> createState() => TillPageState();
}

class TillPageState extends ConsumerState<TillPage> {
  /// Touch screen mode's number pad, shown where the sale was while paying.
  final padKeys = PadKeys();
  final query = TextEditingController();
  late final FocusNode searchFocus = FocusNode(onKeyEvent: _onSearchKey);
  List<ProductHit> results = const [];

  /// Results that stand in for a medicine that is out: their place in [results], and the medicine's name.
  Map<int, String> insteadOf = const {};
  int highlight = 0;
  TillMode mode = TillMode.selling;

  /// On a phone: the sale is showing in place of the search.
  bool _saleOpen = false;
  SavedSale? lastSale;
  ReceiptData? lastPractice; // set when the last sale was a practice sale
  Cart? _checkedCart;
  SafetyResult _safety = const SafetyResult([]);
  String? _safetyReason; // why the pharmacist went ahead with a major finding
  String _reasonFor = ''; // the findings that reason answers

  /// The live safety check, worked out again only when the sale changes.
  SafetyResult get safety {
    final c = cart;
    if (!identical(c, _checkedCart)) {
      _checkedCart = c;
      _safety = checkSale(ref.read(databaseProvider), c);
    }
    return _safety;
  }

  Cart? _loyaltyCart;
  LoyaltyInfo? _loyaltyInfo;

  /// Points and vouchers for this sale, worked out again only when the sale changes.
  LoyaltyInfo? get loyalty {
    final c = cart;
    if (!identical(c, _loyaltyCart)) {
      _loyaltyCart = c;
      _loyaltyInfo = _workOutLoyalty(c);
    }
    return _loyaltyInfo;
  }

  LoyaltyInfo? _workOutLoyalty(Cart c) {
    if (training || c.isEmpty) return null;
    final st = ref.read(settingsProvider);
    final l = Loyalty(ref.read(databaseProvider));
    final member = st.loyaltyOn && c.customer != null;
    final vouchers = c.voucher != null || l.anyActiveVoucher(dayOf(ref.read(clockProvider)()));
    if (!member && !vouchers) return null;
    final points = member ? l.balance(c.customer!.id) : 0;
    final canUse = member ? Loyalty.maxRedeem(points, c.beforeRewards - c.voucherOff, st) : 0;
    return LoyaltyInfo(
      member: member,
      points: points,
      earns: member ? Loyalty.earned(c.clientDue, st) : 0,
      canUse: canUse,
      useWorth: canUse * st.loyaltyWorth,
      vouchers: vouchers,
    );
  }

  void usePoints() {
    final info = loyalty;
    if (info == null || info.canUse <= 0) return;
    setCart(cart.withPoints(info.canUse, ref.read(settingsProvider).loyaltyWorth));
    focusSearch();
  }

  /// Writes how line [i] is to be taken; it prints on the receipt and can print as a label now.
  Future<void> writeDirections(int i) async {
    final l = cart.lines[i];
    final db = ref.read(databaseProvider);
    final style = readReceiptStyle(db, width: 48);
    final result = await editDirections(
      context,
      medicine: l.name,
      qty: l.qty,
      unit: l.unit,
      current: l.directions,
      patient: cart.customer?.name ?? '',
      pharmacy: ref.read(sessionProvider).pharmacy,
      phone: style.phone,
      now: ref.read(clockProvider)(),
      onPrint: (label) async {
        try {
          await ref.read(pdfOutputProvider)('labels', 'label-${DateTime.now().millisecondsSinceEpoch}.pdf', await labelPdf([label]));
          return null;
        } catch (e) {
          return 'The label could not be made: $e';
        }
      },
    );
    if (result != null && mounted) setCart(cart.setDirections(i, result.value));
    focusSearch();
  }

  Future<void> drugInfo(int i) async {
    final l = cart.lines[i];
    final r = ref.read(databaseProvider).select('SELECT generic FROM product WHERE id = ?', [l.productId]);
    await showDrugInfo(context, name: l.name, generic: r.isEmpty ? '' : r.first['generic']! as String);
    focusSearch();
  }

  Future<void> enterVoucher() async {
    final code = TextEditingController();
    String? error;
    final picked = await showGlass<CartVoucher>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, set) {
        void check() {
          try {
            Navigator.pop(d, Loyalty(ref.read(databaseProvider)).check(code.text, customer: cart.customer, today: dayOf(ref.read(clockProvider)())));
          } on LoyaltyRefused catch (e) {
            set(() => error = e.message);
          }
        }

        return AlertDialog(
          title: const Text('Voucher'),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: code,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(hintText: 'Type or scan the voucher code', errorText: error),
              onSubmitted: (_) => check(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(onPressed: check, child: const Text('Use voucher')),
          ],
        );
      }),
    );
    disposeLater(code.dispose);
    if (picked != null && mounted) setCart(cart.withVoucher(picked));
    focusSearch();
  }

  String get _majorKey => safety.findings.where((f) => f.level == SafetyLevel.major).map((f) => f.text).join('|');

  /// A major finding asks once for the pharmacist's reason before payment.
  /// Before payment: expired stock (sell it, and why?), prescription-only medicines (was the prescription
  /// checked?) and controlled medicines (the register details). False when the seller went back.
  Future<bool> _saleChecksCleared() async {
    final checks = TillChecks(ref.read(databaseProvider));
    final expired = checks.expiredNeeded(cart, _today, ref.read(settingsProvider));
    if (expired.isEmpty) {
      if (cart.expiredReason != null) setCart(cart.copyWith(noExpiredReason: true));
    } else if (cart.expiredReason == null) {
      final why = await askSellExpired(context, expired);
      if (why == null || !mounted) return false;
      setCart(cart.copyWith(expiredReason: why));
    }
    final rx = checks.rxOnly(cart);
    if (rx.isNotEmpty && (!await askRxChecked(context, rx) || !mounted)) return false;
    final session = ref.read(sessionProvider);
    final controlled = session.modulesOff.contains('sales.controlled') ? const <String>[] : checks.controlled(cart);
    if (controlled.isNotEmpty) {
      final r = await askRegister(context, ref, cart, controlled);
      if (r == null || !mounted) return false;
      setCart(cart.copyWith(register: r));
    }
    return true;
  }

  Future<bool> _safetyCleared() async {
    final s = safety;
    if (!s.major) return true;
    if (_safetyReason != null && _reasonFor == _majorKey) return true;
    final reason = TextEditingController();
    String? error;
    final ok = await showGlass<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Safety warning before payment'),
          content: SizedBox(
            width: 600,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final f in s.findings.where((f) => f.level == SafetyLevel.major))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(f.text, style: TextStyle(fontSize: 16, color: Palette.bad)),
                ),
              const SizedBox(height: 6),
              Text('To go ahead, say why. It is kept with the sale.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
              const SizedBox(height: 8),
              TextField(
                controller: reason,
                autofocus: true,
                decoration: InputDecoration(hintText: 'For example: prescribed by the doctor, client counselled', errorText: error),
                onSubmitted: (_) {
                  if (reason.text.trim().length < 3) {
                    set(() => error = 'Write a short reason');
                  } else {
                    Navigator.pop(d, true);
                  }
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back to the sale')),
            FilledButton(
              onPressed: () {
                if (reason.text.trim().length < 3) {
                  set(() => error = 'Write a short reason');
                } else {
                  Navigator.pop(d, true);
                }
              },
              child: const Text('Go ahead'),
            ),
          ],
        ),
      ),
    );
    final text = reason.text.trim();
    disposeLater(reason.dispose);
    if (ok != true) return false;
    _safetyReason = text;
    _reasonFor = _majorKey;
    return true;
  }
  bool lastPrint = true;
  bool lastDrawer = true;

  /// URA EFRIS fiscal receipts for this till's sales, asked of the RxPOS cloud every minute while EFRIS is on.
  Timer? _efrisTimer;
  bool _efrisRunning = false;

  Future<void> _runEfris() async {
    if (_efrisRunning || !mounted) return;
    _efrisRunning = true;
    try {
      final changed = await EfrisQueue(ref.read(databaseProvider), ref.read(cloudTransportProvider)).run();
      if (changed > 0 && mounted) ref.read(dataVersionProvider.notifier).bump();
    } catch (_) {
      // Offline, or URA cannot be reached: the next pass tries again.
    } finally {
      _efrisRunning = false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (ref.read(autoSyncProvider)) _efrisTimer = Timer.periodic(EfrisQueue.every, (_) => _runEfris());
    query.addListener(_search);
    // A sale left open when the app closed is back: say so once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final n = ref.read(cartProvider.notifier);
      if (!mounted || !n.restored) return;
      n.restored = false;
      notify(context, 'The sale that was open when RxPos Pro closed is back on the till');
    });
    // Mobile Money received with no sale (the till closed or lost the line before saving): asked of the RxPOS cloud
    // every two minutes, as the RxPOS tills do.
    if (ref.read(autoSyncProvider)) {
      _momoFirst = Timer(const Duration(seconds: 20), _checkMomo);
      _momoTimer = Timer.periodic(MomoRecovery.every, (_) => _checkMomo());
    }
  }

  /// Mobile Money payments the RxPOS cloud received with no sale recorded for them.
  List<OpenPayment> _unrecorded = const [];

  /// The received payment the sale on the till records, and the sale id it was claimed for.
  OpenPayment? _recording;
  String? _recordingId;
  Timer? _momoTimer;
  Timer? _momoFirst;
  bool _checkingMomo = false;

  Future<void> _checkMomo() async {
    if (_checkingMomo || !mounted || training) return;
    final db = ref.read(databaseProvider);
    if (!RxposAccount.read(db).ready) return;
    _checkingMomo = true;
    try {
      final rest = await MomoRecovery(db, ref.read(cloudTransportProvider)).run();
      if (mounted) setState(() => _unrecorded = rest);
    } catch (_) {
      // Offline or refused: the list stays as it was until the next round.
    } finally {
      _checkingMomo = false;
    }
  }

  Future<void> _showUnrecorded() async {
    final picked = await showGlass<(OpenPayment, bool)>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Mobile Money received, no sale recorded'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('These clients paid on their phone, but the sale was never saved. Record the sale, or mark the '
                  'payment handled if it was sorted out another way.', style: TextStyle(fontSize: 14.5, height: 1.4)),
              const SizedBox(height: 12),
              for (final p in _unrecorded)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                          'UGX ${shillings(p.amount)} · ${p.network} · ${p.phone}\n'
                          '${DateFormat('d MMM, HH:mm').format(p.at)}${p.cashier.isEmpty ? '' : ' · asked by ${p.cashier}'}'
                          ' · ID ${p.reference}',
                          style: const TextStyle(fontSize: 14.5, height: 1.4)),
                    ),
                    TextButton(onPressed: () => Navigator.pop(d, (p, false)), child: const Text('Mark handled')),
                    FilledButton(onPressed: () => Navigator.pop(d, (p, true)), child: const Text('Record the sale')),
                  ]),
                ),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
      ),
    );
    if (picked == null || !mounted) return;
    final (p, record) = picked;
    record ? _recordFrom(p) : await _markHandled(p);
  }

  /// Puts the sale the client paid for on the till; paying it records the payment (nothing more is taken).
  void _recordFrom(OpenPayment p) {
    if (cart.isNotEmpty) {
      notify(context, 'Finish or clear the sale on the till first, then record this payment.');
      return;
    }
    final loaded = p.basket == null
        ? null
        : cartFromRxposBasket(ref.read(databaseProvider), p.basket!, today: ref.read(clockProvider)());
    if (loaded != null) ref.read(cartProvider.notifier).set(loaded);
    setState(() {
      _recording = p;
      _recordingId = null;
    });
    notify(context, loaded == null
        ? 'The items of this payment were not kept. Add what the client took (UGX ${shillings(p.amount)}), then pay.'
        : 'The client’s items are on the till. Check them, then pay to record the payment.');
    focusSearch();
  }

  void _stopRecording() => setState(() {
        _recording = null;
        _recordingId = null;
      });

  Future<void> _markHandled(OpenPayment p) async {
    final note = TextEditingController();
    final text = await showGlass<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('Mark UGX ${shillings(p.amount)} from ${p.phone} handled'),
          content: SizedBox(
            width: 460,
            child: TextField(
              controller: note,
              autofocus: true,
              maxLength: 300,
              onChanged: (_) => set(() {}),
              decoration: const InputDecoration(
                  labelText: 'How was it handled', hintText: 'For example: refunded to the client, recorded by hand', isDense: true),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
                onPressed: note.text.trim().length < 3 ? null : () => Navigator.pop(d, note.text.trim()),
                child: const Text('Mark handled')),
          ],
        ),
      ),
    );
    disposeLater(note.dispose);
    if (text == null || !mounted) return;
    final db = ref.read(databaseProvider);
    try {
      await MomoRecovery(db, ref.read(cloudTransportProvider)).settle(p.request, note: text);
      audit(db,
          userId: ref.read(sessionProvider).userId,
          action: 'momo_handled',
          summary: 'Mobile Money UGX ${shillings(p.amount)} from ${p.phone} marked handled: $text',
          detail: {'provider': p.provider, 'ref': p.ref, 'txid': p.txid, 'amount': p.amount},
          now: ref.read(clockProvider)());
      if (!mounted) return;
      setState(() => _unrecorded = [for (final x in _unrecorded) if (x.ref != p.ref) x]);
      notify(context, 'Marked handled');
    } on PaymentTaken catch (e) {
      if (!mounted) return;
      setState(() => _unrecorded = [for (final x in _unrecorded) if (x.ref != p.ref) x]);
      notify(context, e.message, problem: true);
    } on CloudOffline catch (e) {
      if (mounted) notify(context, 'Could not reach the cloud: ${e.message}', problem: true);
    }
  }

  /// Pays the sale on the till with the payment received earlier: claimed with the cloud first (one payment, one
  /// sale, so two tills never record it twice), then saved.
  Future<void> _payRecovered(OpenPayment p) async {
    final due = cart.clientDue;
    if (due != p.amount) {
      notify(context, 'The client paid UGX ${shillings(p.amount)}, but this sale comes to UGX ${shillings(due)}. '
          'Make the items match what they paid.', problem: true);
      return;
    }
    final db = ref.read(databaseProvider);
    final id = _recordingId ?? newId();
    _recordingId = id;
    try {
      await MomoRecovery(db, ref.read(cloudTransportProvider)).settle(p.request, saleId: id);
    } on PaymentTaken catch (e) {
      if (!mounted) return;
      setState(() => _unrecorded = [for (final x in _unrecorded) if (x.ref != p.ref) x]);
      _stopRecording();
      notify(context, '${e.message} The sale on the till was not saved.', problem: true);
      return;
    } on CloudOffline catch (e) {
      if (mounted) notify(context, 'Could not reach the cloud to claim this payment: ${e.message}. Try again when it is back.', problem: true);
      return;
    }
    if (!mounted) return;
    final error = complete(Tender(due, [PaymentPart(PayMethod.mobileMoney, due, reference: p.reference)]),
        print: true, drawer: false, saleId: id);
    if (error != null) {
      // The payment stays claimed for this sale id; paying again after fixing the sale uses the same id.
      notify(context, error, problem: true);
      return;
    }
    final saved = lastSale;
    audit(db,
        userId: ref.read(sessionProvider).userId,
        action: 'momo_recorded',
        summary: 'Mobile Money UGX ${shillings(p.amount)} from ${p.phone} recorded later as sale ${saved?.number ?? id}',
        entity: 'sale',
        entityId: id,
        detail: {'provider': p.provider, 'ref': p.ref, 'txid': p.txid},
        now: ref.read(clockProvider)());
    unawaited(MomoRecovery(db, ref.read(cloudTransportProvider))
        .link(p.request, saleId: id, saleNumber: saved?.number ?? '')
        .catchError((_) {}));
    setState(() {
      _unrecorded = [for (final x in _unrecorded) if (x.ref != p.ref) x];
      _recording = null;
      _recordingId = null;
    });
  }

  @override
  void dispose() {
    _momoTimer?.cancel();
    _momoFirst?.cancel();
    padKeys.dispose();
    query.dispose();
    searchFocus.dispose();
    _efrisTimer?.cancel();
    super.dispose();
  }

  String get _today => dayOf(ref.read(clockProvider)());

  void _search() {
    final text = query.text;
    final m = RegExp(r'^\s*(\d{1,4})\s*[*x]\s*(.*)$').firstMatch(text);
    final term = m != null ? m.group(2)! : text;
    final quantityOnly = RegExp(r'^\d{1,4}$').hasMatch(text.trim());
    final found = quantityOnly ? const <ProductHit>[] : ref.read(catalogProvider).search(term, _today);
    // Under a medicine that is out, up to three in stock with the same active ingredient (for the first two that are
    // out), so the next step is one Down and Enter away.
    final shown = <ProductHit>[];
    final instead = <int, String>{};
    final ids = {for (final h in found) h.id};
    var opened = 0;
    final missed = MissedSales(ref.read(databaseProvider));
    for (final h in found) {
      shown.add(h);
      if (h.stock > 0 || h.kit != null || opened >= 2) continue;
      // The same form first (capsules for capsules), then the rest with that active ingredient.
      final others = missed.alternatives(h.id, _today).where((o) => !ids.contains(o.id)).toList()
        ..sort((a, b) => (a.form == h.form ? 0 : 1).compareTo(b.form == h.form ? 0 : 1));
      if (others.length > 3) others.removeRange(3, others.length);
      if (others.isEmpty) continue;
      opened++;
      for (final o in others) {
        ids.add(o.id);
        instead[shown.length] = h.name;
        shown.add(o);
      }
    }
    setState(() {
      results = shown;
      insteadOf = instead;
      highlight = 0;
    });
  }

  void focusSearch() {
    if (mounted && mode == TillMode.selling) searchFocus.requestFocus();
  }

  Cart get cart => ref.read(cartProvider);
  void setCart(Cart c) => ref.read(cartProvider.notifier).set(c);

  void addProduct(ProductHit p, [int qty = 1, bool checked = false]) {
    if (p.kit != null) {
      _addKit(p, qty);
      return;
    }
    if (!checked && p.stock <= 0) {
      _outOfStock(p, qty);
      return;
    }
    final st = ref.read(settingsProvider);
    final pack = p.startPack(preferPacks: cart.priceList == PriceList.wholesale ? st.wholesaleInPacks : st.retailInPacks);
    setCart(cart.add(p, qty, pack: pack));
    query.clear();
    focusSearch();
    _lowStockHint(p);
  }

  /// Once this sale takes a medicine to its reorder level or under, an amber "only 4 strips left" (once a medicine
  /// a sale, so adding more does not repeat it).
  void _lowStockHint(ProductHit p) {
    if (training || !_hinted.add(p.id)) return;
    final level = ref.read(databaseProvider).select('SELECT reorder_level FROM product WHERE id = ?', [p.id]).firstOrNull?['reorder_level'] as int? ?? 0;
    final inSale = cart.lines.where((l) => l.productId == p.id).fold<int>(0, (s, l) => s + l.qty * l.packSize);
    final left = p.stock - inSale;
    if (level <= 0 || left > level) return;
    notify(context, left <= 0 ? '${p.name}: this sale takes the last ${p.unit}' : '${p.name}: only ${units(left, p.unit)} left after this sale',
        warn: true);
  }

  /// Medicines this sale has already warned about.
  final _hinted = <String>{};

  /// None on the shelf: offer medicines with the same active ingredient, a note that the client asked, and (when the
  /// pharmacy sells below zero) selling it anyway.
  Future<void> _outOfStock(ProductHit p, int qty) async {
    query.clear();
    final missed = MissedSales(ref.read(databaseProvider));
    final others = missed.alternatives(p.id, _today);
    final anyway = ref.read(settingsProvider).allowNegativeStock;
    final pick = await showGlass<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${p.name} is out of stock'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (others.isEmpty)
              const Text('Nothing else on the shelf has the same active ingredient.', style: TextStyle(fontSize: 16))
            else ...[
              Text('In stock with the same active ingredient', style: TextStyle(fontSize: 15, color: Palette.quiet)),
              const SizedBox(height: 6),
              for (final o in others)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(o.name, style: const TextStyle(fontSize: 16)),
                  subtitle: Text('${units(o.stock, o.unit)} in stock'),
                  trailing: Text('UGX ${shillings(o.price(cart.priceList))}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  onTap: () => Navigator.pop(ctx, o),
                ),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (anyway) TextButton(onPressed: () => Navigator.pop(ctx, 'anyway'), child: const Text('Sell it anyway')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'note'),
            child: Text(others.isEmpty ? 'Note that the customer asked' : 'None of these: note it'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (pick is ProductHit) {
      addProduct(pick, qty);
    } else if (pick == 'anyway') {
      addProduct(p, qty, true);
    } else if (pick == 'note') {
      noteAsked(productId: p.id);
    } else {
      focusSearch();
    }
  }

  /// Notes that a client asked for a medicine: one on the list (out of stock) or a name as typed.
  void noteAsked({String? productId, String name = ''}) {
    try {
      _say(MissedSales(ref.read(databaseProvider)).note(ref.read(sessionProvider), productId: productId, name: name, now: ref.read(clockProvider)()));
      if (productId == null) query.clear();
      ref.read(dataVersionProvider.notifier).bump();
    } on SaleRefused catch (e) {
      _say(e.message);
    }
    focusSearch();
  }

  void _say(String text) => notify(context, text);

  /// A kit: its warning first (once a sale), then a check that the stock left after the rest of the sale can make
  /// another. Short of one medicine, the kit goes in and the swap opens for that medicine.
  Future<void> _addKit(ProductHit p, int qty) async {
    final kit = p.kit!;
    query.clear();
    final already = cart.lines.any((l) => l.productId == p.id);
    if (!already && kit.warning.trim().isNotEmpty) {
      final go = await showGlass<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${p.name}: before you sell it'),
          content: SizedBox(
            width: 460,
            child: Text(kit.warning.trim() + (kit.ack ? '\n\nYou will tick that the client was told before charging.' : ''),
                style: const TextStyle(fontSize: 16, height: 1.4)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add the kit')),
          ],
        ),
      );
      if (go != true || !mounted) {
        focusSearch();
        return;
      }
    }
    final catalog = ref.read(catalogProvider);
    final short = <int>[];
    var canMore = 1 << 30;
    for (var i = 0; i < kit.parts.length; i++) {
      final part = kit.parts[i];
      if (part.isService) continue;
      final stock = catalog.byId(part.productId!, _today)?.stock ?? 0;
      final left = stock - cart.unitsOf(part.productId!);
      final can = left < 0 ? 0 : left ~/ part.qty;
      if (can < canMore) canMore = can;
      if (left < qty * part.qty) short.add(i);
    }
    if (short.length > 1 || (short.length == 1 && kit.medicines.length == 1)) {
      _say(canMore <= 0 ? '${p.name}: none can be made' : '${p.name}: only $canMore can be made');
      focusSearch();
      return;
    }
    setCart(cart.add(p, qty));
    if (short.length == 1) {
      final part = kit.parts[short.first];
      _say('${p.name}: ${part.name} is running low. Swap it for another medicine for this sale, or sell fewer kits.');
      final index = cart.lines.indexWhere((l) => l.productId == p.id);
      if (index >= 0) await swapKitPart(index, short.first);
    }
    focusSearch();
  }

  /// For this sale only: another medicine in place of one of a kit's medicines.
  Future<void> swapKitPart(int index, int part) async {
    final line = cart.lines[index];
    final kit = line.kit;
    if (kit == null) return;
    final now = kit.parts[part];
    final originalId = now.originalId ?? now.productId!;
    final originalName = now.swappedFrom.isEmpty ? now.name : now.swappedFrom;
    final inKit = {for (final p in kit.parts) if (p.productId != null) p.productId!};
    final choices = ref.read(kitsProvider).swapChoices(originalId, inKit, _today);
    final catalog = ref.read(catalogProvider);
    final picked = await showGlass<ProductHit>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Swap $originalName in ${line.name}'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('For this sale only: the kit stays as it is.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 10),
            if (choices.isEmpty) const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('No other medicine like it is in stock.', style: TextStyle(fontSize: 16)),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: ListView(shrinkWrap: true, children: [
                if (now.swappedFrom.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.undo),
                    title: Text('Back to $originalName'),
                    onTap: () => Navigator.pop(ctx, catalog.byId(originalId, _today)),
                  ),
                for (final c in choices)
                  ListTile(
                    title: Text(c.name),
                    subtitle: Text('${c.stock} in stock · UGX ${shillings(c.retailPrice)}'),
                    onTap: () => Navigator.pop(ctx, c),
                  ),
              ]),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
      ),
    );
    if (picked == null || !mounted) return;
    final need = cart.lines[index].qty * now.qty;
    final have = picked.stock - cart.unitsOf(picked.id) + (picked.id == now.productId ? need : 0);
    if (have < need) {
      _say('Still not enough: ${picked.name} has ${have < 0 ? 0 : have} left for this sale');
      return;
    }
    setCart(cart.swapKitPart(index, part, picked));
    _say(picked.id == originalId ? 'Back to $originalName in this ${line.name}' : '${picked.name} instead of $originalName in this ${line.name}');
  }

  /// The next way of selling line [i]: single units, then each pack, round again.
  void cyclePack(int i) {
    final l = cart.lines[i];
    final ways = l.choices;
    if (ways.length < 2) return;
    final at = ways.indexWhere((k) => (k?.size ?? 1) == l.packSize);
    setCart(cart.setPack(i, ways[(at + 1) % ways.length]));
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown) {
      if (results.isNotEmpty) setState(() => highlight = (highlight + 1).clamp(0, results.length - 1));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      if (results.isNotEmpty) setState(() => highlight = (highlight - 1).clamp(0, results.length - 1));
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && !HardwareKeyboard.instance.isControlPressed) {
      _enter();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      if (query.text.isNotEmpty) {
        query.clear();
      } else {
        clearSale();
      }
      return KeyEventResult.handled;
    }
    if (query.text.isEmpty && cart.lastAdded != null) {
      final i = cart.lastAdded!;
      if (k == LogicalKeyboardKey.delete) {
        removeLine(i);
        return KeyEventResult.handled;
      }
      if (e.character == '+' || k == LogicalKeyboardKey.numpadAdd) {
        setCart(cart.setQty(i, cart.lines[i].qty + 1));
        return KeyEventResult.handled;
      }
      if (e.character == '-' || k == LogicalKeyboardKey.numpadSubtract) {
        if (cart.lines[i].qty <= 1) {
          removeLine(i);
        } else {
          setCart(cart.setQty(i, cart.lines[i].qty - 1));
        }
        return KeyEventResult.handled;
      }
      if (e.character == '/' || k == LogicalKeyboardKey.numpadDivide) {
        cyclePack(i);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// A code read by the camera: as if typed and Enter pressed (a medicine, a slip).
  void scannedCode(String code) {
    query.text = code;
    _enter();
    focusSearch();
  }

  void _enter() {
    final text = query.text.trim();
    if (text.isEmpty) {
      if (cart.isNotEmpty) openPay();
      return;
    }
    // A small number on its own sets the quantity of the line just added.
    if (RegExp(r'^\d{1,4}$').hasMatch(text)) {
      final i = cart.lastAdded;
      if (i != null) setCart(cart.setQty(i, int.parse(text)));
      query.clear();
      return;
    }
    // A slip from another counter (or an RxPOS till): its code opens that held sale here.
    if (asSlipCode(text) case final code?) {
      final h = ref.read(salesProvider).bySlip(code);
      if (h != null) {
        if (cart.isNotEmpty) {
          notify(context, 'Finish or hold the sale on the till first, then type $code again', problem: true);
          return;
        }
        query.clear();
        setCart(ref.read(salesProvider).resume(h.id));
        ref.read(dataVersionProvider.notifier).bump();
        notify(context, 'Slip $code opened${h.by.isEmpty ? '' : ', held by ${h.by}'}: check the items and charge it');
        return;
      }
      if (results.isEmpty) {
        notify(context, 'No held sale has the slip $code (already paid, or held at another branch?)', problem: true);
        return;
      }
    }
    if (results.isEmpty) {
      ref.read(scanSoundsProvider.notifier).notFound();
      notify(context, Catalog.isBarcode(text) ? 'No medicine has the barcode $text' : 'Nothing matches "$text"', problem: true);
      return;
    }
    final m = RegExp(r'^\s*(\d{1,4})\s*[*x]').firstMatch(text);
    final hit = results[highlight.clamp(0, results.length - 1)];
    final sounds = ref.read(scanSoundsProvider.notifier);
    hit.kit != null || hit.stock > 0 ? sounds.found() : sounds.notFound();
    addProduct(hit, m == null ? 1 : int.parse(m.group(1)!));
  }

  /// Takes line [i] off the sale, offering Undo for a few seconds.
  void removeLine(int i) {
    final before = cart;
    if (i < 0 || i >= before.lines.length) return;
    final name = before.lines[i].name;
    setCart(before.remove(i));
    notify(context, '$name taken off', action: SnackBarAction(label: 'Undo', onPressed: () => setCart(before)), duration: const Duration(seconds: 5));
  }

  void clearSale() {
    final before = cart;
    if (before.isEmpty) return;
    ref.read(cartProvider.notifier).clear();
    notify(context, 'Sale cleared', action: SnackBarAction(label: 'Undo', onPressed: () => setCart(before)), duration: const Duration(seconds: 5));
  }

  bool get training => ref.read(trainingProvider);

  /// A price typed on line [i]. The same as the list price clears its discount; lower becomes a discount, within the
  /// person's own limit; higher is refused, since prices are set in Medicines and prices.
  String? setLinePrice(int i, int typed) {
    final c = cart;
    if (i < 0 || i >= c.lines.length) return null;
    final list = c.lines[i].listPrice(c.priceList);
    final session = ref.read(sessionProvider);
    if (typed == list) {
      setCart(c.setPrice(i, null));
      focusSearch();
      return null;
    }
    // Someone who may change prices at the till sets the price itself, up or down; the sale's audit line says so.
    if (session.can('price_edit') && c.lines[i].kit == null) {
      if (typed <= 0) return 'Type a price above nought';
      setCart(c.setPrice(i, typed));
      focusSearch();
      return null;
    }
    if (typed > list) return 'Higher prices are set in Medicines and prices';
    if (list == 0) return null;
    if (!session.can('discount')) return 'Lower prices need someone who can give discounts';
    final pct = ((list - typed) * 100 / list).round().clamp(1, 100);
    if (pct > session.maxDiscountPct) return 'That is $pct% off; your limit is ${session.maxDiscountPct}%';
    setCart(c.setPctOff(i, pct));
    final now = cart.lines[i].price(c.priceList) * (100 - pct) ~/ 100;
    if (now != typed) notify(context, 'Kept as $pct% off: UGX ${shillings(now)} each');
    focusSearch();
    return null;
  }

  final _cheaperMemo = Memo();

  /// The same medicine for less, for the chosen line, on retail prices only.
  (int, ProductHit, int)? _cheaper(Cart c, int version) {
    final i = c.lastAdded;
    if (i == null || i < 0 || i >= c.lines.length || c.priceList != PriceList.retail) return null;
    final line = c.lines[i];
    if (line.kit != null) return null;
    final hit = _cheaperMemo.of('cheaper', (line.productId, line.units, version),
        () => ref.read(catalogProvider).cheaperSame(line.productId, line.units, _today));
    if (hit == null) return null;
    final saving = (line.unitRetail - hit.retailPrice) * line.units;
    return saving > 0 ? (i, hit, saving) : null;
  }

  final _expiryMemo = Memo();

  /// Each line's batches, first to expire first, said short for the line and in full for its tooltip.
  List<LineExpiry?> _expiries(Cart c, int version) {
    final wants = [for (final l in c.lines) (l.productId, l.kit == null ? l.units : 0)];
    final settings = ref.read(settingsProvider);
    final takes = _expiryMemo.of('expiries', (wants.map((w) => '${w.$1}:${w.$2}').join(','), version, _today),
        () => ref.read(catalogProvider).takesFrom(wants, _today, allowExpired: settings.allowExpiredSales));
    return [for (final (i, t) in takes.indexed) _lineExpiry(t, c.lines[i].baseUnit, settings.expiryWarnDays)];
  }

  LineExpiry? _lineExpiry(List<(String?, int)> takes, String unit, int warnDays) {
    final dated = [for (final e in takes) if (e.$1 != null) e.$1!];
    if (dated.isEmpty) return null;
    final first = dated.first;
    final tone = expiryTone(first, DateTime.parse(_today), warnDays);
    final month = DateFormat('MMM yyyy');
    return LineExpiry(
      'Exp ${first.substring(5, 7)}/${first.substring(2, 4)}${takes.length > 1 ? ' +${takes.length - 1}' : ''}',
      'Sells from the batch that expires first: '
          '${[for (final (e, n) in takes) '${e == null ? 'no expiry' : month.format(DateTime.parse(e))} (${units(n, unit)})'].join(', ')}',
      warn: tone != ExpiryTone.later,
      urgent: tone == ExpiryTone.urgent || tone == ExpiryTone.expired,
    );
  }

  void swapCheaper((int, ProductHit, int) offer) {
    final (i, hit, saving) = offer;
    final before = cart;
    setCart(before.swapLine(i, hit));
    notify(context, 'Swapped to ${hit.name}. The client saves UGX ${shillings(saving)}.',
        action: SnackBarAction(label: 'Undo', onPressed: () => setCart(before)), duration: const Duration(seconds: 6));
    focusSearch();
  }

  Future<void> hold() async {
    if (cart.isEmpty) return;
    if (training) {
      notify(context, 'Practice sales cannot be held. Stop training to hold a real sale.');
      return;
    }
    final c = cart;
    // A short name to find it by in Held sales: the client's name, "lady in red", "boda man".
    final name = await showHoldNameDialog(context, c.customer?.name ?? '');
    if (name == null || !mounted) {
      focusSearch();
      return;
    }
    if (!identical(c, cart)) return;
    final label = '${name.isEmpty ? (c.customer?.name ?? 'Walk-in') : name} · ${c.lines.length} item${c.lines.length == 1 ? '' : 's'} '
        '· UGX ${shillings(c.figures.total)}';
    final held = ref.read(salesProvider).hold(c, ref.read(sessionProvider), label);
    ref.read(cartProvider.notifier).clear();
    ref.read(dataVersionProvider.notifier).bump();
    // Its slip code opens it at any till (and in the RxPOS apps, when shared with them).
    notify(context, 'Sale held: slip ${held.slip}. Type the code at any till to charge it.',
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
            label: 'Print slip',
            onPressed: () async {
              final out = await ref.read(printJobsProvider).slip(held);
              if (mounted) notify(context, out.message, problem: out.failed);
            }));
    focusSearch();
  }

  Future<void> pickCustomer() async {
    if (ref.read(settingsProvider).clientOff) {
      notify(context, 'Client details are off in Settings > Receipts & payments: walk-in sales only.');
      return;
    }
    final picked = await showCustomerPicker(context, ref);
    if (picked == null) {
      focusSearch();
      return;
    }
    setCart(picked.id.isEmpty ? cart.copyWith(walkIn: true) : cart.copyWith(customer: picked));
    focusSearch();
  }

  Future<void> insurance() async {
    if (!_insuranceOffered && cart.insurance == null) return;
    final next = await showInsuranceDialog(context, ref, cart);
    if (next != null) setCart(next);
    focusSearch();
  }

  bool get _insuranceOffered =>
      !ref.read(sessionProvider).modulesOff.contains('sales.insurers') && Insurers(ref.read(databaseProvider)).anyOffered();

  Future<void> discount() async {
    if (cart.isEmpty) return;
    final next = await showDiscountDialog(context, cart, ref.read(sessionProvider).maxDiscountPct);
    if (next != null) setCart(next);
    focusSearch();
  }

  /// The payment method to start on: Alt+1…9 at the till.
  int payWith = 0;

  /// Alt+1…9: payment with the pharmacy's method in that place.
  Future<void> openPayWith(int i) => openPay(method: i);

  /// Alt+R: prints the last receipt again, as RxPOS does.
  Future<void> reprintLast() async {
    final db = ref.read(databaseProvider);
    final id = lastSale?.id ??
        db.select('SELECT id FROM sale WHERE user_id = ? ORDER BY at DESC LIMIT 1', [ref.read(sessionProvider).userId]).firstOrNull?['id'] as String?;
    if (id == null) {
      notify(context, 'No sale yet to print again');
      return;
    }
    final outcome = await ref.read(printJobsProvider).sale(id, copy: true);
    if (mounted) notify(context, outcome.message, problem: true);
  }

  Future<void> openPay({int method = 0}) async {
    if (cart.isEmpty) return;
    payWith = method;
    final session = ref.read(sessionProvider);
    if (!training && ref.read(settingsProvider).shiftRequired && Shifts(ref.read(databaseProvider)).openOn(session.tillCode) == null) {
      if (!session.can('shifts')) {
        notify(context, 'No shift is open on this till. Ask someone who opens shifts to start one.', problem: true);
        return;
      }
      if (!await showStartShift(context, ref) || !mounted) return;
    }
    if (!training && cart.customer == null && ref.read(settingsProvider).clientRequired) {
      notify(context, 'This pharmacy records the client on every sale. Pick or add the client.');
      await pickCustomer();
      if (!mounted || cart.customer == null) return;
    }
    if (!await _safetyCleared() || !mounted || !await _saleChecksCleared() || !mounted) {
      focusSearch();
      return;
    }
    if (_recording case final p? when cart.editing == null && !training) {
      await _payRecovered(p);
      return;
    }
    setState(() => mode = TillMode.paying);
  }

  /// Saves the sale. Returns an error message, or null when it was saved.
  /// A Mobile Money payment the client approved on their phone, to tell the RxPOS cloud which sale recorded it.
  (RxposPayment, String)? _phonePaid;

  /// Asks the client's phone through the RxPOS cloud and waits up to three minutes for them to approve.
  Future<String> askPhone(String phone, int amount) async {
    final db = ref.read(databaseProvider);
    final transport = ref.read(cloudTransportProvider);
    final pharmacy = db.select('SELECT pharmacy FROM branch LIMIT 1').firstOrNull?['pharmacy'] as String? ?? 'Pharmacy';
    final asked = await rxposAskPhone(db, transport,
        phone: phone, amount: amount, reference: 'PP${DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase()}',
        note: '$pharmacy payment', basket: rxposBasket(cart, at: ref.read(clockProvider)()));
    for (var i = 0; i < 45; i++) {
      await Future<void>.delayed(const Duration(seconds: 4));
      if (!mounted || mode != TillMode.paying) throw CloudOffline('Stopped waiting for the client’s phone');
      final st = await rxposPaymentStatus(db, transport, asked).catchError((_) => (status: 'PENDING', reason: '', txid: '', saleNumber: null));
      if (st.status == 'SUCCESSFUL') {
        if (st.saleNumber != null) throw CloudOffline('That payment is already recorded as sale ${st.saleNumber} on another till');
        final txid = st.txid.isEmpty ? asked.ref : st.txid;
        _phonePaid = (asked, txid);
        return txid;
      }
      if (st.status == 'FAILED') {
        throw CloudOffline('The client declined or the payment failed${st.reason.isEmpty ? '' : ': ${st.reason}'}');
      }
    }
    throw CloudOffline('No answer from the client’s phone. Try again, or take the transaction ID from their message.');
  }

  String? complete(Tender tender, {required bool print, required bool drawer, String? saleId}) {
    if (training) {
      try {
        final p = Training(ref.read(databaseProvider)).practise(
              cart: cart,
              tender: tender,
              session: ref.read(sessionProvider),
              settings: ref.read(settingsProvider),
              now: ref.read(clockProvider)(),
            );
        _safetyReason = null;
        ref.read(cartProvider.notifier).clear();
        setState(() {
          lastSale = p.sale;
          lastPractice = p.receipt;
          lastPrint = print;
          lastDrawer = false;
          mode = TillMode.done;
        });
        showOnDisplay();
        return null;
      } on SaleRefused catch (e) {
        return e.message;
      }
    }
    try {
      final saved = cart.editing != null
          ? SaleEdits(ref.read(databaseProvider)).save(
              cart: cart,
              tender: tender,
              session: ref.read(sessionProvider),
              settings: ref.read(settingsProvider),
              now: ref.read(clockProvider)(),
            )
          : ref.read(salesProvider).complete(
              cart: cart,
              tender: tender,
              session: ref.read(sessionProvider),
              settings: ref.read(settingsProvider),
              now: ref.read(clockProvider)(),
              saleId: saleId,
            );
      final checked = safety;
      if (checked.major && _safetyReason != null) {
        recordSafetyReason(ref.read(databaseProvider), ref.read(sessionProvider), saved.id, saved.number, checked, _safetyReason!,
            ref.read(clockProvider)());
      }
      _safetyReason = null;
      if (_phonePaid case (final p, final txid)) {
        _phonePaid = null;
        if (tender.parts.any((x) => x.method == PayMethod.mobileMoney && x.reference == txid)) {
          // The RxPOS cloud keeps it on its list of payments still to record until it knows the sale (sent quietly; the
          // sale itself goes up with the next round anyway).
          unawaited(rxposPaymentRecorded(ref.read(databaseProvider), ref.read(cloudTransportProvider), p, saleId: saved.id, saleNumber: saved.number)
              .catchError((_) {}));
        }
      }
      ref.read(cartProvider.notifier).clear();
      ref.read(dataVersionProvider.notifier).bump();
      setState(() {
        lastSale = saved;
        lastPractice = null;
        lastPrint = print;
        lastDrawer = drawer;
        mode = TillMode.done;
      });
      showOnDisplay();
      return null;
    } on CreditLimitPassed catch (e) {
      _askCreditReason(e.message);
      return '${e.message}. Say why to go on.';
    } on SaleRefused catch (e) {
      return e.message;
    }
  }

  /// Over the client's credit limit, a seller who does not look after the money says why; the sale is then charged
  /// again with Enter and the owner sees the reason in the audit log.
  Future<void> _askCreditReason(String words) async {
    final why = TextEditingController();
    final reason = await showGlass<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Over the credit limit'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('$words.', style: const TextStyle(fontSize: 15, height: 1.4)),
              const SizedBox(height: 12),
              TextField(
                controller: why,
                autofocus: true,
                maxLength: 200,
                onChanged: (_) => set(() {}),
                decoration: InputDecoration(
                    labelText: 'Why', hintText: 'For example: pays on Friday, owner agreed', isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
              ),
              Text('The owner sees this in the audit log.', style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
            FilledButton(
              onPressed: why.text.trim().length >= 3 ? () => Navigator.pop(c, why.text.trim()) : null,
              child: const Text('Go on with credit'),
            ),
          ],
        ),
      ),
    );
    disposeLater(why.dispose);
    if (reason == null || !mounted) return;
    setCart(cart.copyWith(creditReason: reason));
    notify(context, 'Reason kept. Press Enter to charge the sale.');
  }

  void newSale([String firstKey = '']) {
    setState(() => mode = TillMode.selling);
    showOnDisplay();
    query.text = firstKey;
    query.selection = TextSelection.collapsed(offset: firstKey.length);
    WidgetsBinding.instance.addPostFrameCallback((_) => focusSearch());
  }

  void openReturns() {
    if (!ref.read(sessionProvider).can('refund')) {
      notify(context, 'Your role may not give refunds', problem: true);
      return;
    }
    ref.read(pageProvider.notifier).open('sell.returns');
  }

  Future<void> saveQuote() async {
    if (training && cart.isNotEmpty) {
      notify(context, 'Practice sales cannot be saved as proformas. Stop training first.');
      return;
    }
    final c = ref.read(cartProvider);
    if (c.isEmpty) {
      notify(context, 'Add medicines first, then F10 saves them as a proforma');
      return;
    }
    if (!ref.read(sessionProvider).can('quotes')) {
      notify(context, 'Your role may not make proformas', problem: true);
      return;
    }
    if (c.hasRewards) {
      notify(context, 'Take the loyalty points or voucher off first, then save the proforma');
      return;
    }
    if (c.quoteId != null) {
      notify(context, 'This sale came from a proforma. Take payment to sell it, or Esc to clear it.');
      return;
    }
    final ok = await showGlass<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Save as a proforma?'),
        content: Text('UGX ${shillings(c.figures.total)} for ${c.lines.length} item${c.lines.length == 1 ? '' : 's'}. '
            'No stock moves and no money is taken. The till is cleared for the next customer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep selling')),
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(d, true), child: const Text('Save proforma')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final (id, number) = Quotes(ref.read(databaseProvider)).save(c, ref.read(sessionProvider), now: ref.read(clockProvider)());
      ref.read(cartProvider.notifier).clear();
      ref.read(dataVersionProvider.notifier).bump();
      final printed = await ref.read(printJobsProvider).quote(id);
      if (!mounted) return;
      notify(context, printed.ok ? 'Proforma $number saved and printed' : 'Proforma $number saved. ${printed.message}');
      focusSearch();
    } on QuoteRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  /// Keeps the screen that faces the client in step with the till.
  void showOnDisplay({Tender? tender}) {
    final pharmacy = ref.read(sessionProvider).pharmacy;
    final link = ref.read(customerDisplayProvider);
    if (mode == TillMode.done && lastSale != null) {
      final s = lastSale!;
      link.push(DisplayView(kind: 'done', pharmacy: pharmacy, total: s.total - s.insurerShare, paid: s.received, change: s.change));
      return;
    }
    final db = ref.read(databaseProvider);
    link.push(DisplayView.sale(pharmacy, cart,
        tender: mode == TillMode.paying ? tender : null,
        hours: (db.setting('display.hours') as String?) ?? '',
        logo: (db.setting('receipt.logo') as String?) ?? '',
        featured: cart.isEmpty && db.setting('display.shop_window') == true
            ? [
                for (final f in shopWindow(db, dayOf(ref.read(clockProvider)()), warnDays: ref.read(settingsProvider).expiryWarnDays))
                  (f.name, f.detail.isEmpty ? f.why : '${f.detail} · ${f.why}', f.price),
              ]
            : const []));
  }

  Future<void> openDisplay() async {
    final problem = await ref.read(customerDisplayProvider).show();
    if (!mounted) return;
    if (problem != null) {
      notify(context, problem, problem: true);
      return;
    }
    showOnDisplay();
    focusSearch();
  }

  /// Leaves a correction: the past sale stays as it was and the till is empty again.
  /// Keeps the medicines and sells them without the prescription.
  void dropRx() {
    ref.read(cartProvider.notifier).set(cart.copyWith(noRx: true));
    notify(context, 'The prescription was taken off this sale. It stays as it was on the Prescriptions page.');
  }

  void cancelEdit() {
    ref.read(cartProvider.notifier).clear();
    notify(context, 'Correction cancelled. The sale stays as it was.');
    focusSearch();
  }

  void startTraining() {
    if (cart.isNotEmpty) {
      notify(context, 'Finish or clear the sale first, then start training.');
      return;
    }
    ref.read(trainingProvider.notifier).set(true);
    focusSearch();
  }

  void stopTraining() {
    if (cart.isNotEmpty) ref.read(cartProvider.notifier).clear(); // a practice sale never becomes a real one
    ref.read(trainingProvider.notifier).set(false);
    if (mode != TillMode.selling) newSale();
    notify(context, 'Training stopped. Sales are real again.');
    focusSearch();
  }

  @override
  Widget build(BuildContext context) {
    // A new sale may warn about low stock again.
    ref.listen(cartProvider, (_, next) {
      if (next.isEmpty) _hinted.clear();
    });
    ref.listen(cartProvider, (_, _) => showOnDisplay());
    final c = ref.watch(cartProvider);
    final version = ref.watch(dataVersionProvider);
    final cheaper = mode == TillMode.selling ? _cheaper(c, version) : null;
    final expiries = mode == TillMode.selling && c.lines.isNotEmpty ? _expiries(c, version) : null;
    final practising = ref.watch(trainingProvider);
    final number = practising ? 'Practice' : ref.read(salesProvider).peekNumber(ref.watch(sessionProvider).tillCode);
    final selling = mode == TillMode.selling;
    final compact = context.isCompact;
    if (c.lines.isEmpty) _saleOpen = false;

    final settings = ref.watch(settingsProvider);
    final touch = ref.watch(touchModeProvider);
    final night = ref.watch(nightTillProvider);
    final body = switch (mode) {
      TillMode.selling => LayoutBuilder(
          key: const ValueKey('selling'),
          builder: (context, box) {
            final search = SearchArea(
                state: this,
                cart: c,
                today: _today,
                warnDays: settings.expiryWarnDays,
                now: ref.read(clockProvider)(),
              );
            final cartColumn = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (c.editing != null) _EditingBanner(editing: c.editing!, onCancel: cancelEdit),
                if (c.rx != null) _RxBanner(rx: c.rx!, onDrop: dropRx),
                if (_recording != null)
                  _MomoBanner(
                      text: 'Recording UGX ${shillings(_recording!.amount)} paid by ${_recording!.phone} (${_recording!.network}). '
                          'Paying saves this sale with that payment; nothing more is taken.',
                      action: 'Stop',
                      onTap: _stopRecording)
                else if (_unrecorded.isNotEmpty && c.editing == null && !practising)
                  _MomoBanner(
                      text: _unrecorded.length == 1
                          ? '1 Mobile Money payment was received but no sale was recorded for it.'
                          : '${_unrecorded.length} Mobile Money payments were received but no sales were recorded for them.',
                      action: 'Show',
                      onTap: _showUnrecorded),
                Expanded(child: TourTarget(id: 'cart', child: CartPanel(
                dim: night,
                cart: c,
                number: number,
                onPay: openPay,
                onCustomer: ref.watch(settingsProvider).clientOff ? null : pickCustomer,
                onInsurance: _insuranceOffered || c.insurance != null ? insurance : null,
                onSelect: (i) {
                  setCart(cart.copyWith(lastAdded: i));
                  focusSearch();
                },
                onQty: (i, q) {
                  if (q <= 0) {
                    removeLine(i);
                  } else {
                    setCart(cart.setQty(i, q));
                  }
                  focusSearch();
                },
                onPack: (i, k) {
                  setCart(cart.setPack(i, k));
                  focusSearch();
                },
                onPrice: setLinePrice,
                cheaper: cheaper == null ? null : (name: cheaper.$2.name, saving: cheaper.$3),
                onCheaper: cheaper == null ? null : () => swapCheaper(cheaper),
                expiries: expiries,
                onSwap: (i, part) async {
                  await swapKitPart(i, part);
                  focusSearch();
                },
                onTold: (i, v) => setCart(cart.setTold(i, v)),
                onDirections: writeDirections,
                onDrugInfo: ref.read(sessionProvider).modulesOff.contains('stock.druginfo') ? null : drugInfo,
                safety: safety,
                loyalty: loyalty,
                onUsePoints: usePoints,
                onRemovePoints: () => setCart(c.withPoints(0, 0)),
                onVoucher: enterVoucher,
                onRemoveVoucher: () => setCart(c.withVoucher(null)),
              ))),
              ]);
            if (compact) {
              // A phone: the search fills the screen and a bar at the foot shows the sale; tap it to see the sale.
              final showSale = _saleOpen && c.lines.isNotEmpty;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: showSale ? cartColumn : search),
                if (!showSale && c.lines.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  PhoneSaleBar(cart: c, onOpen: () => setState(() => _saleOpen = true), onPay: openPay),
                ],
                if (showSale) ...[
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: () => setState(() => _saleOpen = false),
                    icon: const Icon(Icons.search),
                    label: const Text('Add more items', style: TextStyle(fontSize: 16)),
                  ),
                ],
              ]);
            }
            // A tablet or a PC: the search on the left, the sale on the right (narrower on a small tablet).
            final cartWidth = box.maxWidth >= 1100 ? 470.0 : (box.maxWidth * 0.44).clamp(300.0, 470.0);
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: search),
              SizedBox(width: box.maxWidth < 900 ? 14 : 24),
              SizedBox(width: cartWidth, child: cartColumn),
            ]);
          },
        ),
      TillMode.paying => LayoutBuilder(
          key: const ValueKey('paying'),
          builder: (context, box) {
            // On a phone or a small tablet the payment takes the whole width; the screen's own keyboard types amounts.
            if (box.maxWidth < 1000) {
              return Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: PayPanel(
                number: number,
                total: c.clientDue,
                dueLabel: c.insurance == null || c.insurerShare == 0 ? 'Total due' : 'Client pays (${c.insurance!.insurerName} pays ${shillings(c.insurerShare)})',
                hasCustomer: c.customer != null,
                settings: settings,
                onBack: () => newSale(),
                onComplete: complete,
                startWith: payWith,
                onTender: (t) => showOnDisplay(tender: t),
                pad: null,
                askPhone: RxposAccount.read(ref.read(databaseProvider)).ready && !training ? askPhone : null,
                clientPhone: c.customer == null
                    ? ''
                    : (ref.read(databaseProvider).select('SELECT phone FROM customer WHERE id = ?', [c.customer!.id]).firstOrNull?['phone']
                            as String? ??
                        ''),
              )),
              );
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: touch
                  ? Container(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                      decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(14)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Tap in the amount received', style: TextStyle(fontSize: 17, color: Palette.quiet)),
                        const SizedBox(height: 14),
                        Expanded(child: NumberPad(onKey: padKeys.press)),
                      ]),
                    )
                  : Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(14)),
                      child: Text('The till waits while you take payment\nEsc goes back to the sale',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: Palette.quiet, height: 1.6)),
                    )),
              const SizedBox(width: 24),
              SizedBox(width: 600, child: PayPanel(
                number: number,
                total: c.clientDue,
                dueLabel: c.insurance == null || c.insurerShare == 0 ? 'Total due' : 'Client pays (${c.insurance!.insurerName} pays ${shillings(c.insurerShare)})',
                hasCustomer: c.customer != null,
                settings: settings,
                onBack: () => newSale(),
                onComplete: complete,
                startWith: payWith,
                onTender: (t) => showOnDisplay(tender: t),
                pad: touch ? padKeys : null,
                askPhone: RxposAccount.read(ref.read(databaseProvider)).ready && !training ? askPhone : null,
                clientPhone: c.customer == null
                    ? ''
                    : (ref.read(databaseProvider).select('SELECT phone FROM customer WHERE id = ?', [c.customer!.id]).firstOrNull?['phone']
                            as String? ??
                        ''),
              )),
            ]);
          },
        ),
      TillMode.done => Center(
          key: const ValueKey('done'),
          child: SaleDonePanel(
            sale: lastSale!,
            practice: lastPractice,
            cashier: ref.watch(sessionProvider).userName,
            print: lastPrint,
            drawer: lastDrawer,
            onNewSale: newSale,
          ),
        ),
    };

    return CallbackShortcuts(
      bindings: selling
          ? {
              // The RxPOS till's keys: F2 / F3 retail or wholesale, F8 back to the search, F9 or Ctrl+Enter charge,
              // F10 proforma (quote), Alt+H hold, Alt+C client, Alt+D discount, Alt+R the last receipt again, Alt+1…9 pay by that method.
              const SingleActivator(LogicalKeyboardKey.f8): () => searchFocus.requestFocus(),
              const SingleActivator(LogicalKeyboardKey.f9): () => openPayWith(0),
              const SingleActivator(LogicalKeyboardKey.enter, control: true): () => openPayWith(0),
              const SingleActivator(LogicalKeyboardKey.f12): () => openPayWith(0),
              const SingleActivator(LogicalKeyboardKey.f10): saveQuote,
              const SingleActivator(LogicalKeyboardKey.keyH, alt: true): hold,
              const SingleActivator(LogicalKeyboardKey.keyC, alt: true): pickCustomer,
              const SingleActivator(LogicalKeyboardKey.keyD, alt: true): discount,
              const SingleActivator(LogicalKeyboardKey.keyI, alt: true): insurance,
              const SingleActivator(LogicalKeyboardKey.keyT, alt: true): openReturns,
              const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () => showCommandBar(context, this),
              const SingleActivator(LogicalKeyboardKey.keyR, alt: true): reprintLast,
              for (var i = 0; i < 9; i++) SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), alt: true): () => openPayWith(i),
            }
          : const {},
      child: Column(children: [
        AnimatedSize(
          duration: Motion.normal,
          curve: Motion.curve,
          child: practising ? TrainingBanner(onStop: stopTraining) : const SizedBox(width: double.infinity),
        ),
        Expanded(
          child: Padding(
            padding: compact ? const EdgeInsets.fromLTRB(10, 10, 10, 8) : const EdgeInsets.fromLTRB(28, 22, 28, 20),
            child: AnimatedSwitcher(
              duration: Motion.normal,
              switchInCurve: Motion.curve,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0.015, 0), end: Offset.zero).animate(a),
                  child: child,
                ),
              ),
              child: body,
            ),
          ),
        ),
        if (selling) ...[
          const Divider(),
          TourTarget(id: 'keys', child: Dimmable(dim: ref.watch(nightTillProvider), child: FKeyBar(trailing: TillOptions(state: this), onTap: {
            'Alt+H': hold,
            'Alt+C': pickCustomer,
            'Alt+D': discount,
            'Alt+I': insurance,
            'Alt+T': openReturns,
            'F10': saveQuote,
            'F9': openPay,
            'Esc': clearSale,
          }))),
        ],
      ]),
    );
  }
}

class FKeyBar extends StatelessWidget {
  const FKeyBar({super.key, required this.onTap, this.trailing});
  final Map<String, VoidCallback> onTap;
  final Widget? trailing;

  static const _keys = [
    ('Alt+H', 'Hold'),
    ('Alt+C', 'Client'),
    ('Alt+D', 'Discount'),
    ('Alt+I', 'Insurance'),
    ('Alt+T', 'Returns'),
    ('F10', 'Quote'),
    ('F9', 'Charge'),
    ('Esc', 'Clear'),
  ];

  @override
  Widget build(BuildContext context) {
    // A touch screen has no F keys: the buttons show their words alone.
    final touch = onAndroid;
    final items = [
      for (final (k, label) in _keys)
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap[k],
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: touch ? 12 : 6, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (!touch) ...[KeyCap(k), const SizedBox(width: 10)],
              Text(label, style: TextStyle(fontSize: 15.5, color: touch ? Palette.ink : Palette.quiet)),
            ]),
          ),
        ),
    ];
    return SizedBox(
      height: 58,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: touch ? 6 : 22),
        child: Row(children: [
          // When the keys do not all fit (a phone, a small tablet) they slide sideways.
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: items),
                ),
              ),
            ),
          ),
          ?trailing,
        ]),
      ),
    );
  }
}


/// On a phone: the sale at the foot of the till, its count and total, with Pay.
class PhoneSaleBar extends StatelessWidget {
  const PhoneSaleBar({super.key, required this.cart, required this.onOpen, required this.onPay});
  final Cart cart;
  final VoidCallback onOpen;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    final items = cart.lines.length;
    return Material(
      color: Palette.rail,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('$items ${items == 1 ? 'item' : 'items'} · see the sale', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                Text(shillings(cart.clientDue), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              ]),
            ),
            SizedBox(width: 120, child: TillButton(label: 'Pay', primary: true, height: 52, fontSize: 20, onPressed: onPay)),
          ]),
        ),
      ),
    );
  }
}


/// Shown across the till while training is on.
class TrainingBanner extends StatelessWidget {
  const TrainingBanner({super.key, required this.onStop});
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: Palette.amberSoft,
        padding: const EdgeInsets.fromLTRB(28, 8, 18, 8),
        child: Row(children: [
          Icon(Icons.school_outlined, color: Palette.amber),
          const SizedBox(width: 12),
          const Expanded(
            child: Text('Training mode · practice only: nothing is saved (no sale, stock, money or sync)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          TextButton(onPressed: onStop, child: const Text('Stop training', style: TextStyle(fontSize: 16))),
        ]),
      );
}

/// The till's own options, at the end of the key bar.
class TillOptions extends ConsumerWidget {
  const TillOptions({super.key, required this.state});
  final TillPageState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final practising = ref.watch(trainingProvider);
    return PopupMenuButton<String>(
      tooltip: 'Till options',
      position: PopupMenuPosition.over,
      onSelected: (v) {
        switch (v) {
          case 'training':
            practising ? state.stopTraining() : state.startTraining();
          case 'practice':
            showPracticeReceipts(context, ref);
          case 'commands':
            showCommandBar(context, state);
          case 'display':
            state.openDisplay();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'training', child: Text(practising ? 'Stop training' : 'Start training (practice sales)')),
        const PopupMenuItem(value: 'practice', child: Text('Practice receipts')),
        const PopupMenuItem(value: 'commands', child: Text('Command bar  ·  Ctrl+J')),
        const PopupMenuItem(value: 'display', child: Text('Customer display (screen facing the client)')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(children: [
          Badge(isLabelVisible: practising, smallSize: 9, backgroundColor: Palette.amber, child: Icon(Icons.tune, color: Palette.quiet)),
          const SizedBox(width: 10),
          Text('Options', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        ]),
      ),
    );
  }
}

/// The last practice sales kept on this till.
Future<void> showPracticeReceipts(BuildContext context, WidgetRef ref) async {
  final list = Training(ref.read(databaseProvider)).recent();
  await showGlass<void>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Practice receipts'),
      content: SizedBox(
        width: 560,
        child: list.isEmpty
            ? const Text('No practice sales yet. Start training from Options to practise without saving anything.')
            : ListView(shrinkWrap: true, children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('The last 20 stay on this till. None of them is a sale.', style: TextStyle(color: Palette.quiet)),
                ),
                for (final r in list)
                  ListTile(
                    dense: true,
                    title: Text('${r.number} · ${r.lines.length} item${r.lines.length == 1 ? '' : 's'} · UGX ${shillings(r.total)}'),
                    subtitle: Text('${receiptTime(r.at)} · ${r.cashier}'),
                    trailing: TextButton(
                      onPressed: () async {
                        final o = await ref.read(printJobsProvider).practice(r, copy: true);
                        if (d.mounted) notify(d, o.message);
                      },
                      child: const Text('Print'),
                    ),
                  ),
              ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
    ),
  );
}


/// Above the cart while a past sale is being corrected.
class _EditingBanner extends StatelessWidget {
  const _EditingBanner({required this.editing, required this.onCancel});
  final CartEditing editing;
  final VoidCallback onCancel;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(Icons.edit_note, color: Palette.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Correcting ${editing.number}. Paying takes it back and saves this sale in its place.',
                style: TextStyle(fontSize: 14.5, color: Palette.ink)),
          ),
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ]),
      );
}

/// Mobile Money received with no sale, or the sale on the till recording one.
class _MomoBanner extends StatelessWidget {
  const _MomoBanner({required this.text, required this.action, required this.onTap});
  final String text;
  final String action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(Icons.phone_android, color: Palette.amber),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 14.5, color: Palette.ink))),
          TextButton(onPressed: onTap, child: Text(action)),
        ]),
      );
}

class _RxBanner extends StatelessWidget {
  const _RxBanner({required this.rx, required this.onDrop});
  final CartRx rx;
  final VoidCallback onDrop;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        decoration: BoxDecoration(color: Palette.goodSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(Icons.medication_outlined, color: Palette.good),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                '${rx.label.isEmpty ? 'Prescription for ${rx.patient}' : rx.label} · ${rx.prescriber}'
                '${rx.diagnosis.isEmpty ? '' : ' · ${rx.diagnosis}'}. Paying saves it with the sale.',
                style: TextStyle(fontSize: 14.5, color: Palette.ink)),
          ),
          TextButton(onPressed: onDrop, child: const Text('Take off')),
        ]),
      );
}
