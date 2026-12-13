import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/catalog.dart';
import '../../data/insurers.dart';
import '../../data/quotes.dart';
import '../../data/sales.dart';
import '../../data/shifts.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../money/shift_dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'cart_panel.dart';
import 'dialogs.dart';
import 'pay_panel.dart';
import 'results.dart';
import 'sale_done.dart';

enum TillMode { selling, paying, done }

/// The till: find medicines, build the sale, take payment. Everything works from the keyboard.
class TillPage extends ConsumerStatefulWidget {
  const TillPage({super.key});

  @override
  ConsumerState<TillPage> createState() => TillPageState();
}

class TillPageState extends ConsumerState<TillPage> {
  final query = TextEditingController();
  late final FocusNode searchFocus = FocusNode(onKeyEvent: _onSearchKey);
  List<ProductHit> results = const [];
  int highlight = 0;
  TillMode mode = TillMode.selling;
  SavedSale? lastSale;
  bool lastPrint = true;
  bool lastDrawer = true;

  @override
  void initState() {
    super.initState();
    query.addListener(_search);
  }

  @override
  void dispose() {
    query.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  String get _today => dayOf(ref.read(clockProvider)());

  void _search() {
    final text = query.text;
    final m = RegExp(r'^\s*(\d{1,4})\s*[*x]\s*(.*)$').firstMatch(text);
    final term = m != null ? m.group(2)! : text;
    final quantityOnly = RegExp(r'^\d{1,4}$').hasMatch(text.trim());
    final found = quantityOnly ? const <ProductHit>[] : ref.read(catalogProvider).search(term, _today);
    setState(() {
      results = found;
      highlight = 0;
    });
  }

  void focusSearch() {
    if (mounted && mode == TillMode.selling) searchFocus.requestFocus();
  }

  Cart get cart => ref.read(cartProvider);
  void setCart(Cart c) => ref.read(cartProvider.notifier).set(c);

  void addProduct(ProductHit p, [int qty = 1]) {
    final pack = p.startPack(preferPacks: cart.priceList == PriceList.wholesale);
    setCart(cart.add(p, qty, pack: pack));
    query.clear();
    focusSearch();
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
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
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
        setCart(cart.remove(i));
        return KeyEventResult.handled;
      }
      if (e.character == '+' || k == LogicalKeyboardKey.numpadAdd) {
        setCart(cart.setQty(i, cart.lines[i].qty + 1));
        return KeyEventResult.handled;
      }
      if (e.character == '-' || k == LogicalKeyboardKey.numpadSubtract) {
        setCart(cart.setQty(i, cart.lines[i].qty - 1));
        return KeyEventResult.handled;
      }
      if (e.character == '/' || k == LogicalKeyboardKey.numpadDivide) {
        cyclePack(i);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _enter() {
    final text = query.text.trim();
    if (text.isEmpty) {
      if (!cart.isEmpty) openPay();
      return;
    }
    // A small number on its own sets the quantity of the line just added.
    if (RegExp(r'^\d{1,4}$').hasMatch(text)) {
      final i = cart.lastAdded;
      if (i != null) setCart(cart.setQty(i, int.parse(text)));
      query.clear();
      return;
    }
    if (results.isEmpty) {
      notify(context, 'Nothing matches "$text"', problem: true);
      return;
    }
    final m = RegExp(r'^\s*(\d{1,4})\s*[*x]').firstMatch(text);
    addProduct(results[highlight.clamp(0, results.length - 1)], m == null ? 1 : int.parse(m.group(1)!));
  }

  void clearSale() {
    final before = cart;
    if (before.isEmpty) return;
    ref.read(cartProvider.notifier).clear();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Sale cleared'),
        behavior: SnackBarBehavior.floating,
        width: 520,
        action: SnackBarAction(label: 'Undo', onPressed: () => setCart(before)),
      ));
  }

  void hold() {
    if (cart.isEmpty) return;
    final c = cart;
    final label = '${c.customer?.name ?? 'Walk-in'} · ${c.lines.length} item${c.lines.length == 1 ? '' : 's'} '
        '· UGX ${shillings(c.figures.total)}';
    ref.read(salesProvider).hold(c, ref.read(sessionProvider), label);
    ref.read(cartProvider.notifier).clear();
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, 'Sale held. It waits in Held sales.');
    focusSearch();
  }

  Future<void> pickCustomer() async {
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

  Future<void> openPay() async {
    if (cart.isEmpty) return;
    final session = ref.read(sessionProvider);
    if (ref.read(settingsProvider).shiftRequired && Shifts(ref.read(databaseProvider)).openOn(session.tillCode) == null) {
      if (!session.can('shifts')) {
        notify(context, 'No shift is open on this till. Ask someone who opens shifts to start one.', problem: true);
        return;
      }
      if (!await showStartShift(context, ref) || !mounted) return;
    }
    setState(() => mode = TillMode.paying);
  }

  /// Saves the sale. Returns an error message, or null when it was saved.
  String? complete(Tender tender, {required bool print, required bool drawer}) {
    try {
      final saved = ref.read(salesProvider).complete(
            cart: cart,
            tender: tender,
            session: ref.read(sessionProvider),
            settings: ref.read(settingsProvider),
            now: ref.read(clockProvider)(),
          );
      ref.read(cartProvider.notifier).clear();
      ref.read(dataVersionProvider.notifier).bump();
      setState(() {
        lastSale = saved;
        lastPrint = print;
        lastDrawer = drawer;
        mode = TillMode.done;
      });
      return null;
    } on SaleRefused catch (e) {
      return e.message;
    }
  }

  void newSale([String firstKey = '']) {
    setState(() => mode = TillMode.selling);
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
    final c = ref.read(cartProvider);
    if (c.isEmpty) {
      notify(context, 'Add medicines first, then F10 saves them as a quotation');
      return;
    }
    if (!ref.read(sessionProvider).can('quotes')) {
      notify(context, 'Your role may not make quotations', problem: true);
      return;
    }
    if (c.quoteId != null) {
      notify(context, 'This sale came from a quotation. Take payment to sell it, or Esc to clear it.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Save as a quotation?'),
        content: Text('UGX ${shillings(c.figures.total)} for ${c.lines.length} item${c.lines.length == 1 ? '' : 's'}. '
            'No stock moves and no money is taken. The till is cleared for the next customer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep selling')),
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(d, true), child: const Text('Save quotation')),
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
      notify(context, printed.ok ? 'Quotation $number saved and printed' : 'Quotation $number saved. ${printed.message}');
      focusSearch();
    } on QuoteRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(cartProvider);
    ref.watch(dataVersionProvider);
    final number = ref.read(salesProvider).peekNumber(ref.watch(sessionProvider).tillCode);
    final selling = mode == TillMode.selling;

    final body = switch (mode) {
      TillMode.selling => Row(
          key: const ValueKey('selling'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SearchArea(
                state: this,
                cart: c,
                today: _today,
                warnDays: ref.watch(settingsProvider).expiryWarnDays,
                now: ref.read(clockProvider)(),
              ),
            ),
            const SizedBox(width: 24),
            SizedBox(
              width: 470,
              child: CartPanel(
                cart: c,
                number: number,
                onPay: openPay,
                onCustomer: pickCustomer,
                onInsurance: _insuranceOffered || c.insurance != null ? insurance : null,
                onSelect: (i) {
                  setCart(c.copyWith(lastAdded: i));
                  focusSearch();
                },
                onQty: (i, q) {
                  setCart(c.setQty(i, q));
                  focusSearch();
                },
                onPack: (i, k) {
                  setCart(c.setPack(i, k));
                  focusSearch();
                },
              ),
            ),
          ],
        ),
      TillMode.paying => Row(
          key: const ValueKey('paying'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(14)),
                child: const Text('The till waits while you take payment\nEsc goes back to the sale',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: Palette.quiet, height: 1.6)),
              ),
            ),
            const SizedBox(width: 24),
            SizedBox(
              width: 600,
              child: PayPanel(
                number: number,
                total: c.clientDue,
                dueLabel: c.insurance == null || c.insurerShare == 0 ? 'Total due' : 'Client pays (${c.insurance!.insurerName} pays ${shillings(c.insurerShare)})',
                hasCustomer: c.customer != null,
                settings: ref.watch(settingsProvider),
                onBack: () => newSale(),
                onComplete: complete,
              ),
            ),
          ],
        ),
      TillMode.done => Center(
          key: const ValueKey('done'),
          child: SaleDonePanel(
            sale: lastSale!,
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
              const SingleActivator(LogicalKeyboardKey.f2): hold,
              const SingleActivator(LogicalKeyboardKey.f3): pickCustomer,
              const SingleActivator(LogicalKeyboardKey.f4): discount,
              const SingleActivator(LogicalKeyboardKey.f6): insurance,
              const SingleActivator(LogicalKeyboardKey.f8): openReturns,
              const SingleActivator(LogicalKeyboardKey.f10): saveQuote,
              const SingleActivator(LogicalKeyboardKey.f12): openPay,
            }
          : const {},
      child: Column(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 20),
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
          FKeyBar(onTap: {
            'F2': hold,
            'F3': pickCustomer,
            'F4': discount,
            'F6': insurance,
            'F8': openReturns,
            'F10': saveQuote,
            'F12': openPay,
            'Esc': clearSale,
          }),
        ],
      ]),
    );
  }
}

class FKeyBar extends StatelessWidget {
  const FKeyBar({super.key, required this.onTap});
  final Map<String, VoidCallback> onTap;

  static const _keys = [
    ('F2', 'Hold'),
    ('F3', 'Customer'),
    ('F4', 'Discount'),
    ('F6', 'Insurance'),
    ('F8', 'Returns'),
    ('F10', 'Quote'),
    ('F12', 'Pay'),
    ('Esc', 'Clear'),
  ];

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (final (k, label) in _keys)
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: onTap[k],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Row(children: [
                    KeyCap(k),
                    const SizedBox(width: 10),
                    Text(label, style: const TextStyle(fontSize: 15.5, color: Palette.quiet)),
                  ]),
                ),
              ),
          ]),
        ),
      );
}
