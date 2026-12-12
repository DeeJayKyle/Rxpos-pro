import '../../inventory/presentation/branch_stock.dart' show BranchStockButton;
import '../../../core/presentation/pharmacy_logo.dart' show pharmacyLogoProvider;
import 'dart:async';
import 'dart:convert';

import '../../../core/theme/line_colors.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'customer_display.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:rxpos/core/platform.dart';

import '../../../core/data/device_settings.dart';
import '../../../core/data/pharmacy_providers.dart';
import '../../../core/rules/fefo.dart' show sellable;
import '../../../core/rules/gs1.dart';
import '../../../core/rules/kits.dart';
import '../../kits/presentation/kit_widgets.dart';
import '../../../core/rules/insurance.dart';
import '../../../core/rules/dates.dart';
import '../../../core/entities/people.dart';
import '../../../core/rules/permissions.dart';
import '../../../core/data/record_store.dart';
import '../../../core/entities/draft.dart';
import '../../../core/entities/product.dart';
import '../../../core/entities/sale.dart';
import '../../../core/entities/settings.dart' show PharmacySettings;
import '../../../core/presentation/backdrop.dart';
import '../../../core/presentation/hardware_hud.dart';
import '../../../core/presentation/keys_host.dart' show tillOwnsCtrlK;
import '../../../core/presentation/resizable.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/rules/drug_class.dart';
import '../../../core/theme/design_tokens.dart';
import '../../../core/rules/money.dart';
import '../../../core/rules/packs.dart';
import '../../../core/rules/search.dart';
import '../../auth/application/session_controller.dart';
import '../application/sale_controller.dart';
import '../domain/cart.dart';
import '../../../core/rules/tenders.dart' show settleSplit;
import '../domain/scan_buffer.dart';
import 'camera_scan.dart';
import 'checkout_dialogs.dart';
import 'fkey_bar.dart';
import 'pos_dialogs.dart';
import 'receipt.dart';
import '../../../core/presentation/page_tip.dart';
import '../../../core/rules/stock.dart' show mainBranch;
import '../../../screens/ai_vision_scanner_screen.dart';
import '../../../theme/rxpos_theme.dart';
import '../../../widgets/clinical_safety_pill.dart';
import '../../../widgets/fefo_batch_badge.dart';
import '../../../widgets/glow_status_chip.dart';

/// The till. Type or scan to add (Enter adds the exact barcode, or the first match); F8 back to the search, F9
/// charge, Alt+H hold the sale. On a phone the sale opens from the bar at the bottom.
class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key, this.wholesale = false});

  final bool wholesale;

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _q = '';

  /// The search waits this long after the last key before it filters (Enter acts at once).
  static const _searchPause = Duration(milliseconds: 120);
  Timer? _searchTimer;
  // Speed: the medicine list on screen, worked out again only when the medicines, the stock, the filter, the
  // favourites or the search change, not on every tap that changes the cart (each was a sort of ~12,700 medicines).
  Object? _listKey;
  ({List<Product> searchPool, List<Product> results})? _list;

  /// A keyboard-wedge scanner's burst, caught when nothing (or no text field) has focus; the search box takes its own.
  final _scan = ScanBuffer();

  /// The search box's Enter as last built (it needs the data and the results of this build).
  VoidCallback? _submitNow;

  /// A scan with the search box unfocused goes into the box and through its Enter. Never on a touch screen, never over
  /// a dialog or while another text field is typed in, and the search box's own typing is left to the box.
  bool _onScanKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || tokensOf(context).touch) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final f = FocusManager.instance.primaryFocus;
    final fc = f?.context;
    // a text field's focus node sits on a Focus inside its EditableText, so look up the tree as well
    if (f == _searchFocus || fc?.widget is EditableText || fc?.findAncestorStateOfType<EditableTextState>() != null) {
      _scan.reset();
      return false;
    }
    final enter = e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter;
    final code = _scan.key(character: e.character, enter: enter, at: e.timeStamp);
    final submit = _submitNow;
    if (code == null || submit == null) return false;
    _search.text = code;
    submit();
    return true; // the Enter that ended the scan is not passed on (it would press the focused button)
  }

  /// True while a sale is being charged: Charge is disabled and a second F9 / tap does nothing.
  final _charging = ValueNotifier<bool>(false);

  /// Back to the search box, on a keyboard device only: on a touch screen it would pop the on-screen keyboard up.
  void _focusSearch() {
    if (mounted && !tokensOf(context).touch) _searchFocus.requestFocus();
  }

  void _searchChanged(String v) {
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchPause, () {
      if (mounted) setState(() => _q = v);
    });
  }

  /// 'instock' (the default: the owner's rule 2026-11-20), '' all, 'fav', 'kits' or 'cat:' + a category (like the
  /// React till's filters); no Recent list
  String _view = 'instock';

  SaleController get _sale => ref.read(saleControllerProvider(widget.wholesale).notifier);

  void _say(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? Theme.of(context).colorScheme.error : null));
  }

  Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } on CartProblem catch (e) {
      _say(e.message, error: true);
    }
  }

  /// Add a medicine; when only expired stock is left, the pharmacist may sell it with a reason.
  Future<void> _add(Product p) => _try(() async {
    try {
      await _sale.add(p);
      HapticFeedback.lightImpact(); // a light tap on phones: it was added (2026-11-18)
    } on OnlyExpiredLeft {
      if (!mounted) return;
      final why = await askExpiredReason(context, p.name);
      if (why != null) await _sale.add(p, expiredReason: why);
    }
  });

  /// 1.10 a kit (src/pages/POS.jsx addKit): its warning first (once per sale), then one more kit if its medicines (after
  /// any swap) make one; when one is short, offer to swap it for this sale
  Future<void> _addKit(PharmacyData d, KitView k) => _try(() async {
    final inCart = ref.read(saleControllerProvider(widget.wholesale)).lines.any((l) => l.id == k.id);
    if (!inCart && k.warning.isNotEmpty) {
      final ok = await confirmAction(context, '${k.name}: before you sell it',
          '${k.warning}${k.ack ? '\n\nYou will tick that the client was told before charging.' : ''}', 'Add the kit');
      if (!ok) return;
    }
    try {
      await _sale.addKit(k.rec);
    } on KitShort catch (e) {
      _say(e.message, error: e.component == null);
      if (e.component != null && mounted) await _swapDialog(d, k.rec, e.component!.swappedFrom.isNotEmpty ? e.component!.swappedFrom : e.component!.productId);
    }
  });

  Future<void> _swapDialog(PharmacyData d, Map<String, Object?> rec, String from) => kitSwapDialog(context, ref, d, rec, from, widget.wholesale, _say);

  /// Alt+→ / Alt+←: carry on with the next / previous held sale (the current one is held).
  Future<void> _switchHeld(int by) async {
    final d = await ref.read(pharmacyProvider.future);
    final held = heldSales(d, widget.wholesale);
    if (held.isEmpty) return;
    await _sale.resume(by > 0 ? held.first : held.last);
  }

  /// Step 21 (core/rules/gs1.dart): a scanned pack's 2D code names the medicine and its batch, which is sold from
  /// first; an expired pack is refused at once.
  Future<Product?> _scanPack(PharmacyData d, Gs1 g) async {
    final p = d.byGtin(g.gtin);
    if (p == null) {
      _say('No medicine has the product number ${g.gtin}', error: true);
      return null;
    }
    if (g.expiry.isNotEmpty && daysUntil(g.expiry) < 0) {
      _say('This ${p.name} pack expired on ${g.expiry}: take it off the shelf, don\'t sell it', error: true);
      return null;
    }
    ref.read(lastScanProvider.notifier).now();
    await _add(p);
    final b = g.batch.isEmpty ? null : d.stock.batchesOf(p.id).where((x) => x.batch == g.batch && x.qty > 0).firstOrNull;
    if (b != null) _sale.preferBatch(p.id, b.id);
    return p;
  }

  Future<void> _submitSearch(PharmacyData d, List<Product> results) async {
    final code = _search.text.trim();
    if (code.isEmpty) return;
    final g = parseGs1(code);
    if (g != null) {
      await _scanPack(d, g);
      _clearSearch();
      return;
    }
    final kitCode = d.tillKits.where((k) => k.barcode.isNotEmpty && k.barcode == code).firstOrNull;
    if (kitCode != null) {
      ref.read(lastScanProvider.notifier).now(); // a kit's label scans too
      await _addKit(d, kitCode);
      _clearSearch();
      return;
    }
    final byCode = d.byBarcode[code];
    if (byCode != null) {
      ref.read(lastScanProvider.notifier).now(); // for the hardware status bar
      await _add(byCode);
      _clearSearch();
      return;
    }
    if (results.isNotEmpty) {
      await _add(results.first);
      _clearSearch();
    } else {
      _say('No medicine matches "$code"');
    }
  }

  void _clearSearch() {
    _searchTimer?.cancel();
    _search.clear();
    setState(() => _q = '');
    _focusSearch();
  }

  /// The sale line the keyboard works on: the chosen one (Alt+↑/↓), else the last (src/pages/POS.jsx lineAt).
  CartLine? _lineAt() {
    final s = ref.read(saleControllerProvider(widget.wholesale));
    if (s.lines.isEmpty) return null;
    return s.cursor >= 0 && s.cursor < s.lines.length ? s.lines[s.cursor] : s.lines.last;
  }

  bool get _typingElsewhere {
    final f = FocusManager.instance.primaryFocus;
    return f != null && f != _searchFocus && f.context?.widget is EditableText;
  }

  bool get _searchEmpty => _search.text.trim().isEmpty;

  /// Alt+↑ / Alt+↓: choose a line of the sale.
  void _moveCursor(int by) {
    final s = ref.read(saleControllerProvider(widget.wholesale));
    if (s.lines.isEmpty) return;
    final cur = s.cursor >= 0 && s.cursor < s.lines.length ? s.cursor : s.lines.length - 1;
    _sale.cursor((cur + by).clamp(0, s.lines.length - 1));
  }

  /// + / −: one more or one less of the chosen line (from the empty search box); Delete removes it.
  KeyEventResult _lineKey(KeyEvent e) {
    if (e is! KeyDownEvent || _typingElsewhere) return KeyEventResult.ignored;
    final l = _lineAt();
    if (l == null) return KeyEventResult.ignored;
    final k = e.logicalKey, ch = e.character;
    final plus = ch == '+' || k == LogicalKeyboardKey.numpadAdd || k == LogicalKeyboardKey.add;
    final minus = ch == '-' || k == LogicalKeyboardKey.numpadSubtract || k == LogicalKeyboardKey.minus;
    if ((plus || minus) && _searchEmpty) {
      _sale.step(l.id, plus ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.delete && _searchEmpty) {
      _sale.remove(l.id);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Alt+1…9: the payment method in that place.
  Future<void> _methodKey(int n) async {
    final d = await ref.read(pharmacyProvider.future);
    if (n <= d.methods.length) _sale.method(d.methods[n - 1]);
  }

  /// F10: save the sale as a proforma (staff who may).
  Future<void> _proformaKey() async {
    final d = await ref.read(pharmacyProvider.future);
    final can = ref.read(permissionsProvider).value ?? const <String>{};
    if (!can.contains('proformas') || d.features['proformas'] == false || ref.read(saleControllerProvider(widget.wholesale)).lines.isEmpty) return;
    await _try(() async {
      final pf = await _sale.proformaNow();
      if (mounted) _say('Proforma ${pf['number']} saved (see Proformas)');
    });
  }

  /// Alt+D: the discount (staff who may).
  Future<void> _discountKey() async {
    final can = ref.read(permissionsProvider).value ?? const <String>{};
    if (!can.contains('pos.discount')) return;
    final v = await askNumber(context, 'Discount (amount)', ref.read(saleControllerProvider(widget.wholesale)).discount);
    if (v != null) _sale.discount(v);
  }

  /// Alt+R: the last receipt at this branch again.
  Future<void> _lastReceipt() async {
    final d = await ref.read(pharmacyProvider.future);
    final sales = (await ref.read(recordStoreProvider).rows('sales')).where((x) => '${x['branchId'] ?? mainBranch}' == d.branch).toList()
      ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    if (!mounted) return;
    if (sales.isEmpty) return _say('No sale at this branch yet', error: true);
    final phone = d.customers.where((x) => x.id == sales.first['customerId'] && x.id != walkIn).firstOrNull?.phone ?? '';
    await showReceipt(context, sales.first, d.settings, phone: phone);
  }

  /// Charge once: a second F9, Ctrl+Enter or tap while a sale is being charged is ignored.
  Future<void> _charge() async {
    if (_charging.value) return;
    _charging.value = true;
    try {
      await _chargeNow();
    } finally {
      _charging.value = false;
    }
  }

  Future<void> _chargeNow() async {
    final d = await ref.read(pharmacyProvider.future);
    final s = ref.read(saleControllerProvider(widget.wholesale));
    if (s.lines.isEmpty || !mounted) return;
    final method = s.method ?? d.methods.first;
    // step 20: the role's discount ceiling (a proforma's discount was set by whoever made the quotation)
    final session0 = ref.read(sessionControllerProvider).value;
    final roles = (await ref.read(recordStoreProvider).rows('roles')).map(Role.fromRecord); // straight from the device (nothing on the till watches roles)
    if (!mounted) return;
    final maxDisc = maxDiscountOf(roles, session0?.role ?? '');
    final sub = totalsOf(s.lines, discount: s.discount, settings: d.settings).subtotal;
    if (maxDisc != null && s.discount > 0 && sub > 0 && s.proforma == null && s.discount / sub * 100 > maxDisc + 1e-9) {
      _say('Your role may give at most ${maxDisc % 1 == 0 ? maxDisc.toInt() : maxDisc}% discount (${d.settings.money((sub * maxDisc / 100).floorToDouble())} on this sale)', error: true);
      return;
    }
    // step 22: an insured sale needs the client and their member number before anything is asked
    final ins = s.insured;
    if (ins != null && s.customerId == walkIn) return _say('Choose the insured client for this sale', error: true);
    if (ins != null && ins.memberNo.trim().isEmpty) return _say('Enter the client\'s ${ins.insurerName} member number', error: true);
    // RxPOS 1.25: the parts of a split payment add up, and a part on credit needs a registered client
    if (method.id == splitMethod.id) {
      final due0 = dueOf(ins, totalsOf(s.lines, discount: s.discount, settings: d.settings).total, d.settings);
      final settled = settleSplit([for (final p in s.parts) splitPart(p.method, p.amount, d.methods, d.settings)], due0,
          decimals: d.settings.decimalPlaces, fmt: d.settings.money);
      if (!settled.ok) return _say(settled.error!, error: true);
      if (settled.credit > 0 && s.customerId == walkIn) return _say('Select a registered customer for a credit sale', error: true);
    }
    ControlledEntry? cd;
    MomoPaid? momo;
    var rx = false;
    if (s.lines.any((l) => l.controlled)) {
      final scanned = rxScanFor[widget.wholesale];
      cd = await askControlled(context, patient: scanned != null && scanned.patient.isNotEmpty ? scanned.patient : s.customerId == walkIn ? '' : s.customerName, prescriber: scanned?.prescriber ?? '');
      if (cd == null) return;
    } else if (s.lines.any((l) => l.rx)) {
      rx = await confirm(
        context,
        'Prescription-only medicine',
        'Confirm that a valid prescription has been checked for the Rx items in this sale.',
        'Prescription verified',
      );
      if (!rx) return;
    }
    final due = dueOf(ins, totalsOf(s.lines, discount: s.discount, settings: d.settings).total, d.settings);
    // training mode: a practice receipt, nothing saved, no phone ever asked to pay
    if (ref.read(tillTrainingProvider)) {
      final split = method.id == splitMethod.id
          ? settleSplit([for (final p in s.parts) splitPart(p.method, p.amount, d.methods, d.settings)], due, decimals: d.settings.decimalPlaces, fmt: d.settings.money)
          : null;
      final rec = split != null
          ? await _sale.practice(method: method.name, paid: split.paid, tendered: split.tendered, payments: split.payments)
          : await _sale.practice(method: method.name, paid: due, tendered: s.tendered);
      if (!mounted) return;
      await showReceipt(context, rec, d.settings);
      _focusSearch();
      return;
    }
    if (method.type == 'momo' && due > 0 && mounted) {
      final total = due; // the client's part of an insured sale
      final phone = d.customers.where((x) => x.id == s.customerId && x.id != walkIn).firstOrNull?.phone ?? '';
      momo = await askMomo(
        context,
        total: total,
        amount: formatMoney(total, currency: d.settings.currency),
        phone: phone,
      );
      if (momo == null) return;
    }
    final client = d.customers.where((x) => x.id == s.customerId && x.id != walkIn).firstOrNull;
    // step 8: a credit sale over the client's limit: Finance roles go on; others give a reason (audited, flagged)
    // (a split sale with a part on credit too, RxPOS 1.25)
    Map<String, Object?>? creditOver;
    if (method.type == 'credit' || method.id == splitMethod.id) {
      final over = await _sale.creditCheck();
      if (over != null) {
        final can = ref.read(permissionsProvider).value ?? const <String>{};
        final base = <String, Object?>{'limit': over.limit, 'owed': over.owed, 'adds': over.adds};
        if (can.contains('finance')) {
          creditOver = {...base, 'finance': true};
        } else {
          if (!mounted) return;
          String m(double v) => formatMoney(v, currency: d.settings.currency, decimals: d.settings.decimalPlaces);
          final why = await askCreditReason(context, client: s.customerName, owed: m(over.owed), adds: m(over.adds), limit: m(over.limit));
          if (why == null) return;
          creditOver = {...base, 'reason': why};
        }
      }
    }
    try {
      final sale = await _sale.complete(controlled: cd, momo: momo?.momo, rxChecked: rx, creditOver: creditOver);
      if (displayChannelAvailable) displaySend(_lastDisplay = displayDone(sale, d.settings, logo: ref.read(pharmacyLogoProvider) ?? ''));
      if (!mounted) return;
      rxScanFor.remove(widget.wholesale);
      await showReceipt(context, sale, d.settings, phone: client?.phone ?? '', autoPrint: d.settings.autoPrint);
      _focusSearch();
    } on CartProblem catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('The sale was NOT recorded. $e', error: true); // the sale stays on the screen to charge again
    }
  }

  Map<String, Object?>? _lastDisplay;
  void Function()? _displayHello;

  @override
  void initState() {
    super.initState();
    // a customer display opened later asks for the sale as it is now
    if (displayChannelAvailable) _displayHello = displayListen((m) { if (m['hello'] == true && _lastDisplay != null) displaySend(_lastDisplay!); });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusSearch());
    HardwareKeyboard.instance.addHandler(_onScanKey);
  }

  @override
  void dispose() {
    _displayHello?.call();
    HardwareKeyboard.instance.removeHandler(_onScanKey);
    tillOwnsCtrlK.value = false;
    _searchTimer?.cancel();
    _charging.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(pharmacyProvider);
    // the customer display in another browser window follows this till's sale
    if (displayChannelAvailable) {
      ref.listen(saleControllerProvider(widget.wholesale), (_, s) {
        final d = data.value;
        if (d != null) displaySend(_lastDisplay = displayMessage(s, d.settings, logo: ref.read(pharmacyLogoProvider) ?? ''));
      });
    }
    return data.when(
      skipLoadingOnReload: true, // a sync refreshing the data keeps the till (and the sale on it) on screen
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not open the pharmacy on this device: $e')),
      data: (d) {
        final favs = _favs(ref.watch(deviceValueProvider('pos-favs')).value);
        // a typed search looks through every medicine (an out-of-stock one is found and says so); before typing, the
        // list follows the chip, A–Z
        final listKey = (d, _view, _q, _view == 'fav' ? (List.of(favs)..sort()).join(',') : '');
        if (_list == null || _listKey != listKey) {
          final pool = filterProducts(d, _view, favs: favs);
          final searchPool = _view == 'instock' ? filterProducts(d, '', favs: favs) : pool;
          _listKey = listKey;
          _list = (
            searchPool: searchPool,
            results: _view == 'kits'
                ? const <Product>[]
                : _q.trim().isEmpty
                ? ([for (final p in pool) (p.name.toLowerCase(), p)]..sort((a, b) => a.$1.compareTo(b.$1))).take(120).map((x) => x.$2).toList()
                : searchProducts(searchPool, _q, stockOf: (p) => d.stockOf(p.id)).take(120).toList(),
          );
        }
        final searchPool = _list!.searchPool, results = _list!.results;
        // 1.10 kits first (all, in stock and the Kits filter), matched by name, what they hold or their barcode
        final ql = _q.trim().toLowerCase();
        final kits = _view == '' || _view == 'instock' || _view == 'kits'
            ? [
                for (final k in d.tillKits)
                  if ((ql.isEmpty || '${k.name} ${k.contents} ${k.barcode}'.toLowerCase().contains(ql)) && (_view != 'instock' || ql.isNotEmpty || k.stock > 0)) k,
              ]
            : const <KitView>[];
        final wide = windowClass(context) == WindowClass.expanded;
        final stored = ref.watch(deviceValueProvider('pos-layout')).value;
        final layout = posLayouts.any((x) => x.$1 == stored) ? stored! : 'standard';
        final advanced = wide && layout == 'advanced';
        tillOwnsCtrlK.value = advanced; // Ctrl+K opens the till's command bar, not the app's search
        final productPanel = _ProductPanel(
          wholesale: widget.wholesale,
          data: d,
          results: results,
          controller: _search,
          focus: _searchFocus,
          onChanged: _searchChanged,
          onSubmit: _submitNow = () {
            // Enter acts on what is typed now, not on the last (debounced) filter
            _searchTimer?.cancel();
            final q = _search.text;
            if (q == _q) {
              _submitSearch(d, results);
              return;
            }
            setState(() => _q = q);
            _submitSearch(
                d, _view == 'kits' || q.trim().isEmpty ? const <Product>[] : searchProducts(searchPool, q, stockOf: (p) => d.stockOf(p.id)).take(120).toList());
          },
          onPick: _add,
          kits: kits,
          onKit: (k) => _addKit(d, k),
          view: _view,
          favs: favs,
          categories: categoriesOf(d.products),
          onView: (v) => setState(() => _view = v),
          onStar: (p) => _toggleFav(favs, p.id),
          layout: wide ? layout : null,
          onLayout: (v) => ref.read(deviceValueProvider('pos-layout').notifier).set(v),
          onCommand: advanced ? () => _openCommandBar(d) : null,
          onCamera: onAndroid
              ? () async {
                  await scanContinuous(context, title: 'Scan items into the sale', onCode: (code) async {
                    final g = parseGs1(code);
                    if (g != null) {
                      final sp = await _scanPack(d, g);
                      return sp == null ? null : '${sp.name} added${g.batch.isEmpty ? '' : ' (batch ${g.batch})'}';
                    }
                    final kc = d.tillKits.where((k) => k.barcode.isNotEmpty && k.barcode == code.trim()).firstOrNull;
                    if (kc != null) {
                      await _addKit(d, kc);
                      return '${kc.name} added';
                    }
                    final p = d.byBarcode[code.trim()];
                    if (p == null) return null;
                    ref.read(lastScanProvider.notifier).now();
                    await _add(p);
                    return '${p.name} added';
                  });
                  _focusSearch();
                }
              : null,
        );
        final touch = Theme.of(context).platform == TargetPlatform.android;
        final products = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // the first visit: a 5-step tour, then the tip
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: PageTour(id: 'pos', userId: ref.watch(sessionControllerProvider).value?.userId ?? '', steps: const [
              ('Find or scan', 'Type a medicine\'s name, or scan its barcode: it goes straight on the sale.'),
              ('The client', 'Choose the client for loyalty, credit, allergies and their history. Walk-in is fine too.'),
              ('How they pay', 'Pick Cash, Mobile Money, Card… For cash, type what they give you to see the change.'),
              ('Charge', 'Charge (F9) records the sale and takes it from stock. The receipt comes next.'),
              ('Hold', 'Serving someone else? Hold this sale (Alt+H) and pick it up again from its tab.'),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: PageTip(
              id: 'pos',
              title: 'Selling quickly',
              text: touch
                  ? 'Tap a medicine to add it. The sale waits at the bottom with the total and Charge; tap it to see the lines. The camera button scans barcodes.'
                  : 'Type or scan to add, ↑↓ and Enter to pick. Alt+H holds a sale while you serve the next customer, F9 charges. Press ? for every shortcut.',
            ),
          ),
          Expanded(child: productPanel),
        ]);
        final hasStrip = wide && layout != 'classic' && d.settings.clientCapture != 'off';
        // 1.14.0: one place to choose the client: with the client strip on screen the sale panel has no second picker
        final sale = _SalePanel(wholesale: widget.wholesale, data: d, onCharge: _charge, charging: _charging, onError: (m) => _say(m, error: true), advanced: advanced, clientStrip: hasStrip);
        final client = hasStrip
            ? _ClientStrip(wholesale: widget.wholesale, data: d, focus: _clientFocus, onDone: _focusSearch)
            : null;
        final till = Focus(
          // "?" opens the shortcuts, except while typing
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent && e.character == '?' && FocusManager.instance.primaryFocus?.context?.widget is! EditableText) {
              showKeyboardHelp(context);
              return KeyEventResult.handled;
            }
            return _lineKey(e);
          },
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.f2): _searchFocus.requestFocus,
              const SingleActivator(LogicalKeyboardKey.f1): () => showKeyboardHelp(context),
              const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _switchHeld(1),
              const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _switchHeld(-1),
              const SingleActivator(LogicalKeyboardKey.f8): _searchFocus.requestFocus,
              const SingleActivator(LogicalKeyboardKey.f9): _charge,
              const SingleActivator(LogicalKeyboardKey.enter, control: true): _charge,
              const SingleActivator(LogicalKeyboardKey.keyH, alt: true): () => _try(_sale.hold),
              const SingleActivator(LogicalKeyboardKey.keyC, alt: true): _clientFocus.requestFocus,
              const SingleActivator(LogicalKeyboardKey.keyD, alt: true): _discountKey,
              const SingleActivator(LogicalKeyboardKey.keyR, alt: true): _lastReceipt,
              const SingleActivator(LogicalKeyboardKey.f10): _proformaKey,
              const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => _moveCursor(-1),
              const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => _moveCursor(1),
              for (final (i, k) in const [
                LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5,
                LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
              ].indexed)
                SingleActivator(k, alt: true): () => _methodKey(i + 1),
              if (advanced) const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => _openCommandBar(d),
            },
            child: wide
                // the sale panel's width is dragged on the handle beside it (kept on this device)
                ? ResizableSplit(
                    storeKey: 'pos-sale-w',
                    initial: tokensOf(context).splitPane ? 520 : 460,
                    leftMin: client != null && advanced ? 630 : 360,
                    left: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Advanced UI: three columns (client · medicines · sale); Standard: the client strip over the medicines
                        if (client != null && advanced) SizedBox(width: 270, child: client),
                        Expanded(child: client != null && !advanced ? Column(children: [client, Expanded(child: products)]) : products),
                      ],
                    ),
                    right: sale,
                  )
                : Column(
                    children: [
                      Expanded(child: products),
                      _SaleBar(wholesale: widget.wholesale, data: d, open: () => _openSale(sale), onCharge: _charge),
                    ],
                  ),
          ),
        );
        // the F-key legend under the till on a computer (src/components/FKeyBar.jsx; fkey_bar.dart)
        if (touch || !wide || ref.watch(deviceValueProvider('pos-fkeys')).value == 'off') return till;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: till),
          FKeyBar(
            items: fkeyItems(can: (x) => (ref.read(permissionsProvider).value ?? const <String>{}).contains(x), wholesale: widget.wholesale),
            onGo: (to) => context.go(to),
            onRun: (a) => switch (a) { 'search' => _searchFocus.requestFocus(), 'charge' => _charge(), 'proforma' => _proformaKey(), _ => showKeyboardHelp(context) },
            onHide: () => ref.read(deviceValueProvider('pos-fkeys').notifier).set('off'),
          ),
        ]);
      },
    );
  }

  final _clientFocus = FocusNode();

  Future<void> _openCommandBar(PharmacyData d) async {
    final pay = await showAppDialog<bool>(
      context: context,
      builder: (_) => _CommandBar(wholesale: widget.wholesale, data: d, onAdd: _add),
    );
    if (pay == true) await _charge();
    _focusSearch();
  }

  static Set<String> _favs(String? raw) {
    try {
      return raw == null ? <String>{} : {for (final x in jsonDecode(raw) as List) '$x'};
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _toggleFav(Set<String> favs, String id) async {
    final next = favs.contains(id) ? ({...favs}..remove(id)) : {...favs, id};
    await ref.read(deviceValueProvider('pos-favs').notifier).set(jsonEncode([...next]));
  }

  /// Phones: the sale as a docked sheet dragged up and down by its handle (DraggableScrollableSheet), 90 % high when
  /// opened, down to 45 % to see the medicines behind it, or swiped away; lines swipe left to remove.
  void _openSale(Widget sale) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .9,
      minChildSize: .45,
      maxChildSize: .97,
      snap: true,
      snapSizes: const [.45, .9],
      builder: (ctx, scroll) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(kBentoRadiusLarge)),
        child: Material(
          color: Theme.of(ctx).colorScheme.surface,
          child: Column(children: [
            // the handle: dragging here moves the sheet (the lines below keep their own scrolling)
            SingleChildScrollView(
              controller: scroll,
              child: SizedBox(
                height: 28,
                width: double.infinity,
                child: Center(child: Container(width: 40, height: 5, decoration: BoxDecoration(color: Theme.of(ctx).colorScheme.outline, borderRadius: BorderRadius.circular(3)))),
              ),
            ),
            Expanded(child: sale),
          ]),
        ),
      ),
    ),
  );
}

/// The till's layouts, chosen per device (like the React till).
const posLayouts = [('classic', 'Classic'), ('standard', 'Standard'), ('advanced', 'Advanced UI')];

/// Standard and Advanced layouts: find the client by name or phone (Alt+C), with their loyalty and balance.
class _ClientStrip extends ConsumerStatefulWidget {
  const _ClientStrip({required this.wholesale, required this.data, required this.focus, required this.onDone});
  final bool wholesale;
  final PharmacyData data;
  final FocusNode focus;
  final VoidCallback onDone;
  @override
  ConsumerState<_ClientStrip> createState() => _ClientStripState();
}

class _ClientStripState extends ConsumerState<_ClientStrip> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _pick(String id, String name) {
    ref.read(saleControllerProvider(widget.wholesale).notifier).customer(id, name);
    _q.clear();
    setState(() {});
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    final s = ref.watch(saleControllerProvider(widget.wholesale));
    final d = widget.data;
    final q = _q.text.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'\D'), '');
    final found = q.isEmpty
        ? d.customers.take(0).toList()
        : d.customers
            .where((c) => c.id != walkIn && (c.name.toLowerCase().contains(q) || (digits.length >= 3 && c.phone.replaceAll(RegExp(r'\D'), '').contains(digits))))
            .take(6)
            .toList();
    final c = d.customers.where((x) => x.id == s.customerId && x.id != walkIn).firstOrNull;
    final sales = (ref.watch(tableProvider('sales')).value ?? const []).where((x) => c != null && x['customerId'] == c.id).length;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 0),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.people_outline, size: 18),
            const SizedBox(width: 6),
            Text('Client', style: th.textTheme.titleSmall),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const Key('find-client'),
                controller: _q,
                focusNode: widget.focus,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => found.isEmpty ? null : _pick(found.first.id, found.first.name),
                decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 18), hintText: windowClass(context) == WindowClass.compact ? 'Find client: name or phone' : 'Find client: name or phone  (Alt+C)'),
              ),
            ),
          ]),
          for (final x in found)
            ListTile(dense: true, title: Text(x.name), subtitle: x.phone.isEmpty ? null : Text(x.phone), onTap: () => _pick(x.id, x.name)),
          if (q.isNotEmpty && found.isEmpty) Text('No client matches “${_q.text.trim()}”', style: th.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
            Text(c?.name ?? 'Walk-in customer', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (c != null && c.phone.isNotEmpty) Text(c.phone, style: th.textTheme.bodySmall),
            if (c != null && sales >= 3) const Chip(label: Text('Loyal client'), visualDensity: VisualDensity.compact),
            if (c != null && c.allergies.isNotEmpty) Chip(label: Text('Allergies: ${c.allergies}'), backgroundColor: th.colorScheme.errorContainer, visualDensity: VisualDensity.compact),
            if (c != null) TextButton(onPressed: () => _pick(walkIn, 'Walk-in Customer'), child: const Text('Back to walk-in')),
            // 1.14.0: the one place to choose the client on this layout, so adding a new one is here too
            if ((ref.watch(permissionsProvider).value ?? const <String>{}).contains('customers'))
              TextButton.icon(
                key: const Key('strip-add-client'),
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: const Text('New client'),
                onPressed: () async {
                  final rec = await askNewClient(context);
                  if (rec == null) return;
                  final saved = await ref.read(recordStoreProvider).update((d) => d.put('customers', rec));
                  _pick(saved['id'] as String, saved['name'] as String);
                },
              ),
          ]),
        ]),
      ),
    );
  }
}

/// Advanced UI command bar (Ctrl+K): a command for a numbered line, or a medicine's name to add it. Pops true to charge.
class _CommandBar extends ConsumerStatefulWidget {
  const _CommandBar({required this.wholesale, required this.data, required this.onAdd});
  final bool wholesale;
  final PharmacyData data;
  final Future<void> Function(Product) onAdd;
  @override
  ConsumerState<_CommandBar> createState() => _CommandBarState();
}

class _CommandBarState extends ConsumerState<_CommandBar> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String _msg = '';
  int _hi = 0;

  bool get _isCmd => RegExp(r'^([+-]\s?qty|qty|void|disc|hold|pay|checkout|charge)\b', caseSensitive: false).hasMatch(_text.text.trim());

  List<Product> get _found => !_isCmd && _text.text.trim().length >= 2
      ? searchProducts(widget.data.products, _text.text, stockOf: (p) => widget.data.stockOf(p.id)).where((p) => widget.data.stockOf(p.id) > 0).take(6).toList()
      : const [];

  Future<void> _go() async {
    final found = _found;
    if (!_isCmd && found.isNotEmpty) {
      final p = found[_hi.clamp(0, found.length - 1)];
      await widget.onAdd(p);
      setState(() {
        _text.clear();
        _msg = 'Added ${p.name}';
      });
    } else {
      final can = ref.read(permissionsProvider).value ?? const <String>{};
      final r = await ref.read(saleControllerProvider(widget.wholesale).notifier).command(_text.text, canEditPrice: can.contains('pos.price_edit'));
      if (!mounted) return;
      if (r.pay) return Navigator.pop(context, true);
      setState(() {
        _msg = r.error ?? 'Done';
        if (r.error == null) _text.clear();
      });
    }
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    final s = ref.watch(saleControllerProvider(widget.wholesale));
    final found = _found;
    final good = _msg.startsWith('Done') || _msg.startsWith('Added');
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(top: 80, left: 24, right: 24),
      child: SizedBox(
        width: 600,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(() => _hi = (_hi + 1).clamp(0, found.isEmpty ? 0 : found.length - 1)),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(() => _hi = (_hi - 1).clamp(0, found.isEmpty ? 0 : found.length - 1)),
            },
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                key: const Key('command-bar'),
                controller: _text,
                focusNode: _focus,
                autofocus: true,
                onChanged: (_) => setState(() {
                  _msg = '';
                  _hi = 0;
                }),
                onSubmitted: (_) => _go(),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.keyboard_command_key), hintText: '+qty 2 · void 2 · disc 2 10 · disc 10 · hold · pay · or a medicine', suffixText: 'Esc'),
              ),
              for (var i = 0; i < found.length; i++)
                ListTile(
                  dense: true,
                  selected: i == _hi,
                  title: Text(found[i].name),
                  trailing: Text('${widget.data.settings.money(priceOf(found[i], wholesale: widget.wholesale))} · ${formatQty(widget.data.stockOf(found[i].id))} in stock'),
                  onTap: () {
                    _hi = i;
                    _go();
                  },
                ),
              if (_msg.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg, style: TextStyle(color: good ? context.tones.ok : th.colorScheme.error))),
              const SizedBox(height: 8),
              Wrap(spacing: 12, runSpacing: 4, children: [
                if (s.lines.isEmpty) Text("No lines yet: type a medicine's name to add one.", style: th.textTheme.bodySmall),
                for (var i = 0; i < s.lines.length; i++)
                  Text('${i + 1}  ${s.lines[i].name} × ${s.lines[i].pack != null ? '${formatQty(s.lines[i].count)} ${s.lines[i].pack!.name.toLowerCase()}' : formatQty(s.lines[i].qty)}'),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Held sales at this branch for this till, oldest first.
List<Draft> heldSales(PharmacyData d, bool wholesale) =>
    d.drafts.where((x) => x.kind == 'sale' && (x.mode.isEmpty || x.mode == (wholesale ? 'wholesale' : 'retail'))).toList()
      ..sort((a, b) => a.order.compareTo(b.order));

/// The medicines sold most recently at [branch]: the first 40 distinct, newest first (React: Recent filter).
List<String> recentIds(List<Map<String, Object?>> sales, String branch) {
  final list = sales.map(Sale.fromRecord).where((s) => s.branchId == branch && s.status != 'Refunded').toList()..sort((a, b) => b.date.compareTo(a.date));
  final out = <String>[];
  for (final s in list) {
    for (final i in s.items) {
      if (!out.contains(i.id)) out.add(i.id);
      if (out.length >= 40) return out;
    }
  }
  return out;
}

/// Up to 14 categories, as the till's filter chips.
List<String> categoriesOf(List<Product> products) {
  final out = <String>[];
  for (final p in products) {
    final c = p.category.trim();
    if (c.isNotEmpty && !out.contains(c)) out.add(c);
    if (out.length >= 14) break;
  }
  return out;
}

List<Product> filterProducts(PharmacyData d, String view, {required Set<String> favs}) {
  if (view == 'instock') return d.products.where((p) => d.stockOf(p.id) > 0).toList();
  if (view == 'fav') return d.products.where((p) => favs.contains(p.id)).toList();
  if (view.startsWith('cat:')) return d.products.where((p) => p.category.trim() == view.substring(4)).toList();
  return d.products;
}

class _ProductPanel extends StatelessWidget {
  const _ProductPanel({
    required this.wholesale,
    required this.data,
    required this.results,
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onSubmit,
    required this.onPick,
    this.onCamera,
    this.view = '',
    this.favs = const {},
    this.categories = const [],
    this.onView,
    this.onStar,
    this.layout,
    this.onLayout,
    this.onCommand,
    this.kits = const [],
    this.onKit,
  });
  /// 1.10 kits shown first on the till (core/rules/kits.dart), and what a tap on one does
  final List<KitView> kits;
  final ValueChanged<KitView>? onKit;
  /// the till's layout on wide screens (null on a phone: no choice)
  final String? layout;
  final ValueChanged<String>? onLayout;
  final VoidCallback? onCommand;
  final String view;
  final Set<String> favs;
  final List<String> categories;
  final ValueChanged<String>? onView;
  final ValueChanged<Product>? onStar;

  final bool wholesale;
  final PharmacyData data;
  final List<Product> results;
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final ValueChanged<Product> onPick;
  final VoidCallback? onCamera;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = data.settings;
    final phone = windowClass(context) == WindowClass.compact;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  wholesale ? 'Wholesale' : 'Point of sale',
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              // with large text in a narrow panel the count and the layout menu shrink instead of running off the side;
              // on a phone (1.14.0) the count and the second-screen button make way so the title is not cut off
              if (!phone) Flexible(child: Text('${data.products.length} medicines', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall)),
              if (!phone) IconButton(
                key: const Key('pos-display'),
                tooltip: 'Customer display: a second window or screen facing the client',
                icon: const Icon(Icons.connected_tv_outlined),
                onPressed: () => displayChannelAvailable ? openDisplayWindow() : GoRouter.of(context).push('/display'),
              ),
              Consumer(builder: (context, ref, _) {
                final on = ref.watch(tillTrainingProvider);
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: FilterChip(
                    key: const Key('pos-training'),
                    avatar: const Icon(Icons.school_outlined, size: 16),
                    label: const Text('Training'),
                    tooltip: 'Practise on the till: nothing is saved',
                    selected: on,
                    showCheckmark: false,
                    onSelected: (v) => ref.read(tillTrainingProvider.notifier).set(v),
                  ),
                );
              }),
              if (onCommand != null) IconButton(tooltip: 'Command bar (Ctrl+K)', icon: const Icon(Icons.keyboard_command_key), onPressed: onCommand),
              if (layout != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: DropdownButton<String>(
                      key: const Key('pos-layout'),
                      value: layout,
                      isDense: true,
                      isExpanded: true,
                      underline: const SizedBox(),
                      items: [for (final (k, label) in posLayouts) DropdownMenuItem(value: k, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis))],
                      onChanged: (v) => onLayout?.call(v!),
                    ),
                  ),
                ),
              ],
            ],
          ),
          Consumer(builder: (context, ref, _) => !ref.watch(tillTrainingProvider)
              ? const SizedBox.shrink()
              : Container(
                  key: const Key('training-banner'),
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: context.tones.warnSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: context.tones.warn, width: 1.5)),
                  child: Row(children: [
                    Icon(Icons.school_outlined, size: 18, color: context.tones.warn),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Training mode · practice only: nothing is saved (no sale, stock, money or sync)', style: TextStyle(color: context.tones.warn, fontWeight: FontWeight.w600))),
                    TextButton(onPressed: () => ref.read(tillTrainingProvider.notifier).set(false), child: const Text('Stop training')),
                  ]),
                )),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focus,
                  onChanged: onChanged,
                  onSubmitted: (_) => onSubmit(),
                  // the keyboard shortcut only where there is a keyboard-sized screen (1.14.0: not on phones)
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: windowClass(context) == WindowClass.compact ? 'Search medicine or scan barcode…' : 'Search medicine or scan barcode…  (F8)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              if (onCamera != null) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(onPressed: onCamera, icon: const Icon(Icons.qr_code_scanner), tooltip: 'Scan with the camera'),
              ],
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(
              key: const Key('pos-filters'),
              scrollDirection: Axis.horizontal,
              children: [
                for (final (v, label) in [
                  ('instock', 'In stock'),
                  ('', 'All'),
                  ('fav', 'Favourites'),
                  if (data.tillKits.isNotEmpty) ('kits', 'Kits'),
                  for (final c in categories) ('cat:$c', c),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      avatar: v == 'fav' && view != v ? Icon(Icons.star_rounded, size: 18, color: context.tones.warn) : null,
                      label: Text(label),
                      selected: view == v,
                      onSelected: (_) => onView?.call(v),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: results.isEmpty && kits.isEmpty
                ? Center(
                    child: Text(
                      view == 'fav'
                          ? 'No favourites yet. Tap the star on a medicine to keep it here.'
                          : view == 'instock'
                          ? 'Nothing in stock here yet'
                          : 'No medicines here',
                    ),
                  )
                : GridView.builder(
                    // taller cards when the phone's text size is larger (accessibility), so nothing is cut off
                    // card size and spacing come from the design tokens (Target Tap: big cards, Split-Pane: dense)
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: tokensOf(context).tileWidth,
                      // + a row for the FEFO expiry badge, + 8 for the React look's roomier card padding (#66: the price,
                      // a tag and the stock note wrapping to two lines overflowed by 6 px)
                      mainAxisExtent: MediaQuery.textScalerOf(context).scale(tokensOf(context).tileHeight + 32 + 20), // + a third line for a long name (1.14.0)
                      crossAxisSpacing: tokensOf(context).gap,
                      mainAxisSpacing: tokensOf(context).gap,
                    ),
                    itemCount: kits.length + results.length,
                    itemBuilder: (_, i) {
                      if (i < kits.length) return _KitTile(v: kits[i], wholesale: wholesale, settings: s, onTap: onKit);
                      final p = results[i - kits.length];
                      final stock = data.stockOf(p.id);
                      final out = stock <= 0;
                      final low = !out && p.reorder > 0 && stock <= p.reorder;
                      // the batch the till sells first (FEFO): its expiry as a traffic light
                      final first = data.stock.batchesOf(p.id).where((b) => b.qty > 0 && b.expiry.isNotEmpty).firstOrNull;
                      final tk = tokensOf(context);
                      // Target Tap: a stripe in the colour of the medicine's therapeutic area (the name keeps full contrast)
                      final area = tk.colorCoded ? areaColors[drugClassOf(p).area] : null;
                      return Card(
                        margin: tk.hardShadow > 0 ? EdgeInsets.only(right: tk.hardShadow, bottom: tk.hardShadow) : EdgeInsets.zero,
                        clipBehavior: area != null ? Clip.antiAlias : Clip.none,
                        child: InkWell(
                          onTap: out ? null : () => onPick(p),
                          borderRadius: BorderRadius.circular(tk.radius),
                          child: Container(
                            decoration: area == null ? null : BoxDecoration(border: Border(left: BorderSide(color: area, width: 8))),
                            padding: EdgeInsets.all(tk.cardPadding),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // A5: the medicine's photo, or its first letter
                                    Padding(padding: const EdgeInsets.only(right: 8, top: 2), child: MedThumb(key: ValueKey('thumb-${p.id}'), name: p.name, photo: '${p.raw['photo'] ?? ''}')),
                                    Expanded(
                                      child: Text(
                                        p.name,
                                        maxLines: 3, // 1.14.0: the tile has room for a long name's third line
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    // step 24: a screen reader (and the tooltip) says what the star does; a full 48 px target
                                    IconButton(
                                      key: Key('star-${p.id}'),
                                      tooltip: favs.contains(p.id) ? 'Remove ${p.name} from favourites' : 'Add ${p.name} to favourites',
                                      onPressed: onStar == null ? null : () => onStar!(p),
                                      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                                      padding: EdgeInsets.zero,
                                      icon: Icon(
                                        favs.contains(p.id) ? Icons.star : Icons.star_border,
                                        size: 20,
                                        color: favs.contains(p.id) ? context.tones.warn : t.hintColor,
                                      ),
                                    ),
                                  ],
                                ),
                                Text.rich(
                                  TextSpan(children: [
                                    if (shelfLabel(p).isNotEmpty) ...[
                                      WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(Icons.shelves, size: 12, color: t.colorScheme.tertiary)),
                                      TextSpan(text: ' ${shelfLabel(p)}  ', style: TextStyle(color: t.colorScheme.tertiary, fontWeight: FontWeight.w700)),
                                    ],
                                    TextSpan(text: [p.generic, p.form].where((x) => x.isNotEmpty).join(' · ')),
                                  ]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.textTheme.bodySmall,
                                ),
                                // the stock pill beside the expiry pill (2026-11-18); out of stock in the one real red
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                    if (first != null) FefoBatchBadge(expiry: first.expiry, warnDays: data.settings.expiryWarnDays.round()),
                                    if (out) BranchStockButton(product: p, label: false), // G4: out here: in the other branches?
                                    Container(
                                      key: Key('stock-pill-${p.id}'),
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        color: out ? context.tones.blockSoft : t.colorScheme.surfaceContainerHighest,
                                        border: out ? Border.all(color: context.tones.block) : null,
                                      ),
                                      child: Text(
                                        out ? 'Out of stock' : '${formatQty(stock)} left',
                                        maxLines: 1,
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: out ? context.tones.block : low ? context.tones.warn : t.colorScheme.onSurfaceVariant),
                                      ),
                                    ),
                                  ]),
                                ),
                                const Spacer(),
                                // the price is never cut: when the stock note doesn't fit beside it, it goes under it
                                SizedBox(
                                  width: double.infinity,
                                  child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 4,
                                  children: [
                                    Text(
                                        formatMoney(
                                          priceOf(p, wholesale: wholesale),
                                          currency: s.currency,
                                          decimals: s.decimalPlaces,
                                        ),
                                        maxLines: 1,
                                        // in the text colour: solid colour is kept for Charge (one strong button per area, 18 Nov 2026)
                                        style: TextStyle(color: t.colorScheme.onSurface, fontWeight: FontWeight.w800),
                                      ),
                                    if (p.controlled) const _Tag('CD · NDA', danger: true) else if (p.rx) const _Tag('Rx only'),
                                  ],
                                ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Swap one of a kit's medicines for another for this sale only (recommendation 3)
Future<void> kitSwapDialog(BuildContext context, WidgetRef ref, PharmacyData d, Map<String, Object?> rec, String from, bool wholesale,
  void Function(String msg, {bool error}) say) async {
final sale = ref.read(saleControllerProvider(wholesale).notifier);
  final line = ref.read(saleControllerProvider(wholesale)).lines.where((l) => l.id == '${rec['id']}').firstOrNull;
  final per = kitParts(rec['kit'] is Map ? (rec['kit'] as Map).cast<String, Object?>() : const {}).stock.where((x) => x.$1 == from).firstOrNull?.$2 ?? 1;
  final need = per * (line?.qty ?? 1);
  final own = d.byId[from];
  final inKit = {for (final x in kitParts(rec['kit'] is Map ? (rec['kit'] as Map).cast<String, Object?>() : const {}).stock) x.$1};
  var q = '';
  final to = await showAppDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final pool = d.products.where((p) => !inKit.contains(p.id) && sellable(d.stock.batchesOf(p.id)) >= need).toList();
      final list = (q.trim().isEmpty ? pool : searchProducts(pool, q, stockOf: (p) => d.stockOf(p.id))).take(12).toList();
      return AlertDialog(
        title: Text('Swap ${own?.name ?? 'a medicine'} in ${rec['name']}'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('For this sale only: the substitute leaves stock instead, and the receipt and the audit log say so. ${formatQty(need)} needed.',
                style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 8),
            TextField(key: const Key('swap-search'), autofocus: true, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search a substitute…'), onChanged: (v) => set(() => q = v)),
            const SizedBox(height: 8),
            if ((line?.kit?.swaps ?? const {}).containsKey(from))
              TextButton(onPressed: () => Navigator.pop(c, from), child: Text('Back to ${own?.name ?? "the kit's own"}')),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final p in list)
                  ListTile(key: Key('swap-${p.id}'), dense: true, title: Text(p.name), subtitle: Text('${formatQty(sellable(d.stock.batchesOf(p.id)))} in stock'), onTap: () => Navigator.pop(c, p.id)),
                if (list.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('Nothing with ${formatQty(need)} in stock${q.trim().isEmpty ? '' : ' matches "$q"'}')),
              ]),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel'))],
      );
    }),
  );
  if (to == null) return;
  try {
    await sale.swapKitPart(rec, from, to);
    if (to != from) say('${d.byId[to]?.name} instead of ${own?.name} in this ${rec['name']}');
  } on CartProblem catch (e) {
    say(e.message, error: true);
  }
}

/// 1.10 a kit on the till (src/pages/POS.jsx kit-tile): its colour, icon, a KIT badge, what it holds, how many can
/// be made and its warning, so it never looks like a medicine
class _KitTile extends StatelessWidget {
  const _KitTile({required this.v, required this.wholesale, required this.settings, this.onTap});
  final KitView v;
  final bool wholesale;
  final PharmacySettings settings;
  final ValueChanged<KitView>? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), tk = tokensOf(context), c = kitColor(v.color);
    final out = v.stock <= 0;
    final short = kitShortText(v);
    return Card(
      key: Key('kit-${v.id}'),
      margin: EdgeInsets.zero,
      color: Color.alphaBlend(c.withValues(alpha: .07), t.colorScheme.surface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(tk.radius), side: BorderSide(color: c, width: 2)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null ? null : () => onTap!(v),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: c, width: 6))),
          padding: EdgeInsets.all(tk.cardPadding),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              KitIcon(icon: v.icon, color: v.color, size: 12),
              const SizedBox(width: 6),
              Expanded(child: Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
              KitBadge(color: v.color),
            ]),
            Text(v.contents, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
            const Spacer(),
            Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
              Text('${formatMoney(wholesale ? v.wholesale : v.price, currency: settings.currency, decimals: settings.decimalPlaces)} / kit',
                  style: TextStyle(color: t.colorScheme.onSurface, fontWeight: FontWeight.w800)),
              if (v.controlled) const _Tag('CD · NDA', danger: true) else if (v.rx) const _Tag('Rx only'),
              Text(v.canMake == null ? 'Services only' : out ? "Can't be made" : 'Can make ${formatQty(v.stock)}',
                  style: t.textTheme.bodySmall?.copyWith(color: out ? t.colorScheme.error : v.stock <= 3 ? context.tones.warn : null)),
            ]),
            if (v.warning.isNotEmpty || (v.stock <= 3 && short.isNotEmpty))
              Text([if (v.warning.isNotEmpty) '⚠ ${v.ack ? 'Warning to give' : 'Warning'}', if (v.stock <= 3 && short.isNotEmpty) short].join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall?.copyWith(color: context.tones.warn, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

/// A clinical pill on a medicine: prescription only, or controlled (NDA register) in the danger colour
class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.danger = false});
  final String text;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final (fg, bg) = statusTone(context, danger ? 'error' : 'info');
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: danger ? Border.all(color: fg) : null),
      child: Text(text.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: .6, color: fg)),
    );
  }
}

/// Removed at once, with Undo for a few seconds (2026-11-18: undo instead of confirm); the lines go back as they were.
void withUndo(BuildContext context, SaleController c, String message, VoidCallback action) {
  final before = c.lines;
  action();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 6), action: SnackBarAction(label: 'Undo', onPressed: () => c.restoreLines(before))));
}

/// Phones: the sale's count and total, tap to open it; Charge always in reach (2026-11-18).
class _SaleBar extends ConsumerWidget {
  const _SaleBar({required this.wholesale, required this.data, required this.open, required this.onCharge});
  final bool wholesale;
  final PharmacyData data;
  final VoidCallback open, onCharge;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(saleControllerProvider(wholesale));
    final t = totalsOf(s.lines, discount: s.discount, settings: data.settings);
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: ((tokensOf(context).tapTarget - 26) / 2).clamp(14, 24)), // at least the tap target high
          child: Row(
            children: [
              const Icon(Icons.shopping_cart_outlined),
              const SizedBox(width: 10),
              Expanded(child: Text(s.lines.isEmpty ? 'No items yet' : '${s.lines.length} item${s.lines.length == 1 ? '' : 's'}', maxLines: 1, overflow: TextOverflow.ellipsis)),
              // large text on a small phone: the total shrinks to fit rather than pushing Charge off the bar
              // (1.14.0: at most half the room, and only what it needs, so "No items yet" is not cut off; large text
              // still shrinks it to fit)
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatMoney(t.total, currency: data.settings.currency, decimals: data.settings.decimalPlaces),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(key: const Key('bar-charge'), onPressed: s.lines.isEmpty ? null : onCharge, child: const Text('Charge')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scan Prescription (Rx): the checked medicines go on the sale in the read unit and quantity; the patient and
/// prescriber fill the controlled-drugs register when it is asked (rxScanFor).
Future<void> _scanRx(BuildContext context, WidgetRef ref, {bool wholesale = false}) async {
  final r = await openVisionScanner(context, 'prescription');
  if (r is! VisionPrescription || !context.mounted) return;
  final d = await ref.read(pharmacyProvider.future);
  rxScanFor[wholesale] = (patient: r.patient, prescriber: r.prescriber);
  final done = await ref.read(saleControllerProvider(wholesale).notifier).stage([
    for (final it in r.items) (product: d.byId[it.productId], name: it.name, qty: it.qty, unit: it.unit),
  ]);
  if (context.mounted) say(context, 'Added ${done.added} medicine${done.added == 1 ? '' : 's'} from the prescription${done.missed.isEmpty ? '' : '; not added: ${done.missed.join(', ')}'}', error: done.missed.isNotEmpty);
}

/// A scanned prescription's patient and prescriber, per till (retail / wholesale), until the sale is charged
final rxScanFor = <bool, ({String patient, String prescriber})>{};

class _SalePanel extends ConsumerWidget {
  const _SalePanel({required this.wholesale, required this.data, required this.onCharge, required this.charging, required this.onError, this.advanced = false, this.clientStrip = false});
  /// the client strip is on screen (Standard and Advanced layouts on a wide screen): no second client picker here
  final bool clientStrip;
  /// Advanced UI: numbered lines (for the command bar) and "Process checkout"
  final bool advanced;
  final bool wholesale;
  final PharmacyData data;
  final VoidCallback onCharge;
  /// true while a sale is being charged (Charge is disabled meanwhile)
  final ValueListenable<bool> charging;
  final ValueChanged<String> onError;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final th = Theme.of(context);
    final narrow = windowClass(context) == WindowClass.compact; // the sale opens as a sheet on a phone
    final s = ref.watch(saleControllerProvider(wholesale));
    final c = ref.read(saleControllerProvider(wholesale).notifier);
    final can = ref.watch(permissionsProvider).value ?? const <String>{};
    final st = data.settings;
    String fmt(num n) => formatMoney(n, currency: st.currency, decimals: st.decimalPlaces);
    final t = totalsOf(s.lines, discount: s.discount, settings: st);
    final method = s.method ?? data.methods.first;
    // step 22: insurers' schemes; an insured sale's client pays the co-pay (due), the insurer the rest
    final schemes = schemeChoices(ref.watch(tableProvider('insurers')).value ?? const []);
    final ins = s.insured == null ? null : schemes.where((x) => x.key == s.insured!.key).firstOrNull;
    final due = dueOf(ins == null ? null : s.insured, t.total, st);
    final held = heldSales(data, wholesale);
    final customer = data.customers.where((x) => x.id == s.customerId).firstOrNull;
    // RxPOS 1.25: pay part one way and part another (cash and card, part on credit…); again to go back to one method
    Widget splitChip() => ChoiceChip(
          key: const Key('split-pay'),
          label: const Text('Split pay'),
          selected: method.id == splitMethod.id,
          tooltip: 'Pay part one way and part another (cash and card, part on credit…)',
          onSelected: (_) => method.id == splitMethod.id ? c.method(data.methods.first) : c.startSplit(),
        );
    void guard(void Function() f) {
      try {
        f();
      } on CartProblem catch (e) {
        onError(e.message);
      }
    }

    return Material(
      color: th.colorScheme.surfaceContainerLow.withValues(alpha: auroraOn(context) ? .6 : 1),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (s.proforma != null) Text('Selling proforma ${s.proforma!['number']}', style: TextStyle(color: th.colorScheme.tertiary)),
            Row(
              children: [
                Flexible(child: Text('Current sale', maxLines: 1, overflow: TextOverflow.ellipsis, style: th.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                SafetyBadge(productIds: [for (final l in s.lines) l.id], products: data.products, customerName: customer?.name ?? '', allergies: customer?.allergies ?? ''),
                const Spacer(),
                if (data.features['ai'] != false && (can.contains('pos.sell') || can.contains('prescriptions')))
                  IconButton(
                    key: const Key('scan-rx'),
                    tooltip: 'Scan Prescription (Rx)',
                    icon: const Icon(Icons.document_scanner_outlined),
                    onPressed: () => _scanRx(context, ref, wholesale: wholesale),
                  ),
                // a phone: the bin alone, so the title, the safety badge and Scan Rx keep their room
                if (s.lines.isNotEmpty)
                  narrow
                      ? IconButton(onPressed: () => withUndo(context, c, 'Sale cleared', c.clear), icon: const Icon(Icons.delete_outline), tooltip: 'Clear all')
                      : TextButton.icon(onPressed: () => withUndo(context, c, 'Sale cleared', c.clear), icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Clear all')),
              ],
            ),
            if (s.lines.isNotEmpty)
              Row(
                children: [
                  Checkbox(
                    key: const Key('tick-all'),
                    value: s.ticked.length == s.lines.length
                        ? true
                        : s.ticked.isEmpty
                        ? false
                        : null,
                    tristate: true,
                    onChanged: (_) => c.tickAll(s.ticked.length != s.lines.length),
                  ),
                  const Expanded(child: Text('Tick every line', overflow: TextOverflow.ellipsis)),
                  if (s.ticked.isNotEmpty)
                    TextButton.icon(
                      onPressed: c.removeTicked,
                      icon: const Icon(Icons.playlist_remove, size: 18),
                      label: Text('Remove ticked (${s.ticked.length})'),
                    ),
                ],
              ),
            if (held.isNotEmpty)
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final h in held)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InputChip(
                          key: Key('held-${h.id}'),
                          avatar: const Icon(Icons.pause_circle_outline, size: 16),
                          label: Text('${h.title} · ${fmt(h.total)}'),
                          onPressed: () => c.resume(h),
                          deleteButtonTooltipMessage: 'Discard this held sale',
                          onDeleted: () async {
                            if (await confirm(context, 'Discard held sale?', '${h.title} · ${fmt(h.total)} will be thrown away.', 'Discard')) {
                              await c.discard(h);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            if (st.clientCapture != 'off' && !clientStrip)
              Row(
                children: [
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: data.customers.any((x) => x.id == s.customerId) ? s.customerId : null,
                      hint: Text(st.clientCapture == 'required' ? '— choose a client —' : 'Walk-in (no client details)', maxLines: 1, overflow: TextOverflow.ellipsis),
                      items: [
                        for (final x in data.customers)
                          DropdownMenuItem(
                            value: x.id,
                            child: Text(x.id == walkIn ? 'Walk-in (no client details)' : '${x.name}${x.phone.isEmpty ? '' : ' · ${x.phone}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (id) => c.customer(id!, data.customers.firstWhere((x) => x.id == id).name),
                    ),
                  ),
                  if (can.contains('customers'))
                    IconButton(
                      tooltip: 'Add a new client',
                      icon: const Icon(Icons.person_add_alt),
                      onPressed: () async {
                        final rec = await askNewClient(context);
                        if (rec == null) return;
                        final saved = await ref.read(recordStoreProvider).update((d) => d.put('customers', rec));
                        c.customer(saved['id'] as String, saved['name'] as String);
                      },
                    ),
                ],
              ),
            if (customer != null && customer.allergies.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(8),
                color: th.colorScheme.errorContainer,
                child: Text('Allergies: ${customer.allergies}', style: TextStyle(color: th.colorScheme.onErrorContainer)),
              ),
            const Divider(),
            // the live clinical safety check: allergies, the same medicine twice, interactions
            ClinicalSafetyPill(
              productIds: [for (final l in s.lines) l.id],
              products: data.products,
              customerName: customer?.name ?? '',
              allergies: customer?.allergies ?? '',
            ),
            Expanded(
              child: s.lines.isEmpty
                  ? const Center(child: Text('Tap a medicine or scan a barcode to start a sale'))
                  : ListView.separated(
                      itemCount: s.lines.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: hued((_, i) {
                        final l = s.lines[i];
                        final p = data.byId[l.id];
                        final packs = p == null ? const <Pack>[] : packsOf(p);
                        final chosen = s.cursor == i;
                        List<Widget> qtyAndTotal() => [
                                Container(
                                  decoration: BoxDecoration(border: Border.all(color: th.colorScheme.outline), borderRadius: BorderRadius.circular(10)),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    IconButton(onPressed: () => guard(() => c.step(l.id, -1)), icon: const Icon(Icons.remove, size: 18), tooltip: 'Less', style: _stepperFor(context)),
                                    SizedBox(
                                      width: 30,
                                      child: Text(formatQty(l.count), textAlign: TextAlign.center, style: th.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                    ),
                                    IconButton(onPressed: () => guard(() => c.step(l.id, 1)), icon: const Icon(Icons.add, size: 18), tooltip: 'More', style: _stepperFor(context)),
                                  ]),
                                ),
                                SizedBox(
                                  width: 88,
                                  child: Text(
                                    fmt(l.total),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                ),
                        ];
                        return Dismissible(
                          key: ValueKey('line-${l.id}'),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            color: th.colorScheme.errorContainer,
                            padding: const EdgeInsets.only(right: 16),
                            child: const Icon(Icons.delete_outline),
                          ),
                          onDismissed: (_) => withUndo(context, c, 'Removed ${l.name}', () => c.remove(l.id)),
                          child: Container(
                            key: chosen ? const Key('line-chosen') : null,
                            // a kit line in its own colour, with a stripe (src/styles/kits.css .kit-line)
                            decoration: BoxDecoration(
                              color: chosen
                                  ? th.colorScheme.primaryContainer.withValues(alpha: 0.5)
                                  : l.kit != null
                                  ? Color.alphaBlend(kitColor(l.kit!.color).withValues(alpha: .07), th.colorScheme.surface)
                                  : null,
                              border: l.kit != null ? Border(left: BorderSide(color: kitColor(l.kit!.color), width: 4)) : null,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Checkbox(
                                  key: Key('tick-${l.id}'),
                                  value: s.ticked.contains(l.id),
                                  onChanged: (_) => c.tick(l.id),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (l.kit != null)
                                        Row(children: [
                                          KitIcon(icon: l.kit!.icon, color: l.kit!.color, size: 12),
                                          const SizedBox(width: 6),
                                          Flexible(child: Text(advanced ? '${i + 1}  ${l.name}' : l.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                                          KitBadge(color: l.kit!.color),
                                        ])
                                      else
                                      Text(advanced ? '${i + 1}  ${l.name}' : l.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                      // a kit: what it holds per kit (each can be swapped for this sale), how many can be made, its warning
                                      if (l.kit != null) ...[
                                        Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                          Text('Can make ${l.max >= 999999 ? 'any' : formatQty(l.max)} · per kit:', style: th.textTheme.bodySmall),
                                          for (final kc in l.kit!.components)
                                            InkWell(
                                              key: Key('kitpart-${l.id}-${kc['productId']}'),
                                              onTap: () {
                                                final rec = data.kits.where((k) => '${k['id']}' == l.id).firstOrNull;
                                                if (rec == null) return;
                                                final from = '${kc['swappedFrom'] ?? ''}'.isNotEmpty ? '${kc['swappedFrom']}' : '${kc['productId']}';
                                                kitSwapDialog(context, ref, data, rec, from, wholesale, (m, {bool error = false}) => error ? onError(m) : ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m))));
                                              },
                                              child: Text(
                                                '${formatQty((kc['qty'] as num?)?.toDouble() ?? 0)} × ${kc['name']}${'${kc['swappedFromName'] ?? ''}'.isNotEmpty ? ' (instead of ${kc['swappedFromName']})' : ''} ⇄',
                                                style: th.textTheme.bodySmall?.copyWith(decoration: TextDecoration.underline, fontWeight: '${kc['swappedFrom'] ?? ''}'.isNotEmpty ? FontWeight.w700 : null),
                                              ),
                                            ),
                                          for (final sv in l.kit!.services) Text('${sv['name']}', style: th.textTheme.bodySmall),
                                        ]),
                                        if (l.kit!.warning.isNotEmpty)
                                          l.kit!.ack
                                              ? Material(type: MaterialType.transparency, child: CheckboxListTile(
                                                  key: Key('kitack-${l.id}'),
                                                  dense: true,
                                                  contentPadding: EdgeInsets.zero,
                                                  controlAffinity: ListTileControlAffinity.leading,
                                                  value: l.acked,
                                                  onChanged: (v) => c.ackKit(l.id, v == true),
                                                  title: Text('⚠ ${l.kit!.warning}', style: TextStyle(fontSize: 12.5, color: l.acked ? null : context.tones.warn, fontWeight: FontWeight.w600)),
                                                  subtitle: const Text('Tick once the client was told'),
                                                ))
                                              : Text('⚠ ${l.kit!.warning}', style: TextStyle(fontSize: 12.5, color: context.tones.warn)),
                                      ],
                                      // safety in words and an icon, never colour alone
                                      if (l.controlled)
                                        const _Tag('CD · register', danger: true)
                                      else if (l.rx)
                                        const _Tag('Rx only'),
                                      if (l.allowExpired)
                                        Row(mainAxisSize: MainAxisSize.min, children: [
                                          Icon(Icons.warning_amber_rounded, size: 14, color: th.colorScheme.error, semanticLabel: 'Warning'),
                                          const SizedBox(width: 3),
                                          Flexible(child: Text('Expired stock · reason recorded: ${l.expiredReason}', style: TextStyle(color: th.colorScheme.error, fontSize: 12))),
                                        ]),
                                      if (l.directions != null)
                                        Text(
                                          ['dose', 'freq'].map((k) => '${l.directions![k] ?? ''}').where((x) => x.isNotEmpty).join(' ').ifBlank('Label ready'),
                                          style: th.textTheme.bodySmall,
                                        ),
                                      Wrap(
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          if (packs.isNotEmpty)
                                            DropdownButton<String>(
                                              value: l.pack?.name ?? '',
                                              isDense: true,
                                              items: [
                                                // a medicine not sold loose offers only its packs (Selling units)
                                                if (soldLoose(p!) || l.pack == null) DropdownMenuItem(value: '', child: Text(p.unit.isEmpty ? 'Unit' : p.unit)),
                                                for (final k in packs) DropdownMenuItem(value: k.name, child: Text('${k.name} (${formatQty(k.size)})')),
                                              ],
                                              onChanged: (v) =>
                                                  c.pack(l.id, packs.where((k) => k.name == v).firstOrNull).catchError((Object e) => onError('$e')),
                                            ),
                                          const SizedBox(width: 6),
                                          InkWell(
                                            onTap: can.contains('pos.price_edit')
                                                ? () async {
                                                    final v = await askNumber(
                                                      context,
                                                      'Price per ${l.pack?.name.toLowerCase() ?? 'unit'}',
                                                      l.pack?.price ?? l.price,
                                                    );
                                                    if (v != null) c.price(l.id, v);
                                                  }
                                                : null,
                                            child: Text('@ ${fmt(l.pack?.price ?? l.price)}', style: th.textTheme.bodySmall),
                                          ),
                                          if (l.price < l.cost) Text('  below cost', style: TextStyle(color: th.colorScheme.error, fontSize: 12)),
                                          if (p != null && shelfLabel(p).isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: _ShelfTag(shelfLabel(p))),
                                          if (l.kit == null)
                                          TextButton.icon(
                                            key: Key('directions-${l.id}'),
                                            style: _lineActionFor(context),
                                            onPressed: () async {
                                              final dir = await askDirections(context, l, st, patient: s.customerId == walkIn ? '' : s.customerName);
                                              if (dir != null) c.directions(l.id, dir.isEmpty ? null : dir);
                                            },
                                            icon: Icon(l.directions == null ? Icons.edit_note : Icons.check_circle, size: 16),
                                            label: Text(l.directions == null ? 'Directions' : 'Edit label'),
                                          ),
                                          if (p != null && data.features['drugInfo'] != false)
                                            TextButton.icon(
                                              style: _lineActionFor(context),
                                              onPressed: () => showDrugInfo(context, p, data),
                                              icon: const Icon(Icons.info_outline, size: 16),
                                              label: const Text('Drug info'),
                                            ),
                                        ],
                                      ),
                                      // on a phone the quantity and the line total go under the name, so the name keeps the width
                                      if (narrow) Row(children: [qtyAndTotal().first, const Spacer(), Text(fmt(l.total), style: const TextStyle(fontWeight: FontWeight.w700))]),
                                    ],
                                  ),
                                ),
                                if (!narrow) ...qtyAndTotal(),
                                IconButton(onPressed: () => withUndo(context, c, 'Removed ${l.name}', () => c.remove(l.id)), icon: const Icon(Icons.close, size: 18), tooltip: 'Remove ${l.name}', color: th.colorScheme.onSurfaceVariant),
                              ],
                            ),
                          ),
                        );
                      }),
                    ),
            ),
            () {
              final buttons = () {
              final training = ref.watch(tillTrainingProvider); // no hold or proforma while practising
              final hold = OutlinedButton.icon(
                onPressed: s.lines.isEmpty || training ? null : () => c.hold(),
                icon: const Icon(Icons.pause_circle_outline),
                label: const Text('Hold'),
              );
              final proforma = can.contains('proformas') && data.features['proformas'] != false
                  ? OutlinedButton.icon(
                      onPressed: s.lines.isEmpty || training
                          ? null
                          : () async {
                              final pf = await c.proformaNow();
                              if (context.mounted) say(context, 'Proforma ${pf['number']} saved (see Proformas)');
                            },
                      icon: const Icon(Icons.description_outlined),
                      label: const Text('Proforma'),
                    )
                  : null;
              final charge = ValueListenableBuilder<bool>(
                valueListenable: charging,
                builder: (_, busy, _) => FilledButton(
                  onPressed: s.lines.isEmpty || busy ? null : onCharge,
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16)),
                  child: Text('${busy ? 'Charging…' : advanced ? 'Process checkout' : 'Charge'} ${fmt(due)}   [F9]',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              );
              // on a phone: Hold and Proforma side by side, then Charge across the whole width
              if (narrow) {
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [Expanded(child: hold), if (proforma != null) ...[const SizedBox(width: 8), Expanded(child: proforma)]]),
                  const SizedBox(height: 8),
                  charge,
                ]);
              }
              return Row(children: [
                hold,
                if (proforma != null) ...[const SizedBox(width: 8), proforma],
                const SizedBox(width: 8),
                Expanded(child: charge),
              ]);
            }();
              final pay = <Widget>[
              const Divider(),
              Row(
                children: [
                  Expanded(child: Text('Subtotal ${fmt(t.subtotal)}')),
                  if (can.contains('pos.discount'))
                    TextButton(
                      onPressed: () async {
                        final v = await askNumber(context, 'Discount (amount)', s.discount);
                        if (v != null) c.discount(v);
                      },
                      child: Text(t.discount > 0 ? 'Discount − ${fmt(t.discount)}' : 'Discount'),
                    ),
                ],
              ),
              if (t.tax > 0) Text('Tax (${formatQty(st.taxRate)}%) ${fmt(t.tax)}'),
              Row(
                children: [
                  Text('Total', style: th.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8),
                  // large text: the amount shrinks to fit rather than running off the panel
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        // bigger, and bigger still while cash is typed (2026-11-18)
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 150),
                          style: (s.tendered != null ? th.textTheme.headlineLarge : th.textTheme.headlineMedium)!.copyWith(fontWeight: FontWeight.w900, color: th.colorScheme.tertiary),
                          child: Text(fmt(t.total), key: const Key('till-total')),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (schemes.isNotEmpty)
                Row(children: [
                  Expanded(
                    child: DropdownButton<String>(
                      key: const Key('insurance-scheme'),
                      isExpanded: true,
                      value: ins?.key ?? '',
                      items: [
                        const DropdownMenuItem(value: '', child: Text('Not insured')),
                        for (final x in schemes) DropdownMenuItem(value: x.key, child: Text('${x.insurer['name']} · ${x.scheme['name']}', overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (k) {
                        final x = schemes.where((y) => y.key == k).firstOrNull;
                        final member = s.insured?.memberNo.isNotEmpty == true ? s.insured!.memberNo : '${customer?.raw['insuranceNo'] ?? ''}';
                        c.insure(x == null ? null : Insured(insurer: x.insurer, scheme: x.scheme, memberNo: member));
                      },
                    ),
                  ),
                  if (ins != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('member-${ins.key}-${s.lines.isEmpty}'),
                        initialValue: s.insured?.memberNo ?? '',
                        decoration: const InputDecoration(labelText: 'Member no.', isDense: true),
                        onChanged: c.memberNo,
                      ),
                    ),
                  ],
                ]),
              if (ins != null) ...[
                Row(children: [Expanded(child: Text('${ins.insurer['name']} pays')), Text('− ${fmt(t.total - due)}')]),
                Row(children: [
                  Text('Client pays', style: th.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text(fmt(due), style: th.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
                ]),
              ],
              const SizedBox(height: 8),
              // on a phone the payment methods scroll sideways in one row, so the sale lines keep their room
              if (narrow)
                SingleChildScrollView(
                  key: const Key('pay-methods'),
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final m in data.methods)
                      Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: Text(m.name), selected: m.id == method.id, onSelected: (_) => c.method(m))),
                    if (data.methods.length > 1) splitChip(),
                  ]),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in data.methods) ChoiceChip(label: Text(m.name), selected: m.id == method.id, onSelected: (_) => c.method(m)),
                    if (data.methods.length > 1) splitChip(),
                  ],
                ),
              if (method.id == splitMethod.id) ...[
                const SizedBox(height: 8),
                // RxPOS 1.25: one sale paid several ways (part cash, part card, part on credit…)
                for (var n = 0; n < s.parts.length; n++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(children: [
                      DropdownButton<String>(
                        key: Key('split-method-$n'),
                        value: data.methods.any((m) => m.name == s.parts[n].method) ? s.parts[n].method : null,
                        isDense: true,
                        items: [for (final m in data.methods) DropdownMenuItem(value: m.name, child: Text(m.name))],
                        onChanged: (v) => c.setPart(n, method: v),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: ValueKey('split-amount-$n-${s.partsRev}'),
                          initialValue: s.parts[n].amount,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: 'Part ${n + 1} amount', isDense: true),
                          onChanged: (v) => c.setPart(n, amount: v.replaceAll(',', '')),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          final others = [for (var i = 0; i < s.parts.length; i++) if (i != n) double.tryParse(s.parts[i].amount) ?? 0].fold<double>(0, (a, x) => a + x);
                          c.setPart(n, amount: formatQty(due - others < 0 ? 0 : due - others), filled: true);
                        },
                        child: const Text('Rest'),
                      ),
                      if (s.parts.length > 2) IconButton(tooltip: 'Remove part ${n + 1}', icon: const Icon(Icons.close, size: 16), onPressed: () => c.removePart(n)),
                    ]),
                  ),
                Builder(builder: (_) {
                  final given = s.parts.fold<double>(0, (a, p) => a + (double.tryParse(p.amount) ?? 0));
                  final settled = settleSplit([for (final p in s.parts) splitPart(p.method, p.amount, data.methods, data.settings)], due,
                      decimals: data.settings.decimalPlaces, fmt: fmt);
                  return Row(children: [
                    TextButton.icon(
                      onPressed: () => c.addPart(data.methods.where((m) => !s.parts.any((p) => p.method == m.name)).firstOrNull?.name ?? data.methods.first.name,
                          formatQty(due - given < 0 ? 0 : due - given)),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add a part'),
                    ),
                    const Spacer(),
                    Flexible(
                      child: Text(
                        settled.ok
                            ? '${settled.change > 0 ? 'Change ${fmt(settled.change)}' : 'Paid in full'}${settled.credit > 0 ? ' · on credit ${fmt(settled.credit)}' : ''}'
                            : given < due ? 'Still due ${fmt(due - given)}' : settled.error ?? '',
                        key: const Key('split-status'),
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w700, color: settled.ok && settled.credit == 0 ? context.tones.ok : context.tones.warn),
                      ),
                    ),
                  ]);
                }),
              ],
              if (method.type == 'cash' || method.type == 'credit') ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: ValueKey('tendered-${method.id}-${s.lines.isEmpty}'),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: method.type == 'credit' ? 'Paid now (rest on credit)' : 'Amount tendered', isDense: true),
                        onChanged: (v) => c.tendered(double.tryParse(v.replaceAll(',', ''))),
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (method.type == 'cash')
                      // the change grows while cash is typed; short of the total it says what is still due
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 150),
                        style: th.textTheme.titleMedium!.copyWith(
                          fontWeight: FontWeight.w800,
                          fontSize: s.tendered != null ? 22 : 14,
                          color: s.tendered == null ? th.colorScheme.onSurface : s.tendered! < due ? context.tones.warn : context.tones.ok,
                        ),
                        child: Text(
                          s.tendered != null && s.tendered! < due ? 'Still due ${fmt(due - s.tendered!)}' : 'Change ${fmt((s.tendered ?? due) - due < 0 ? 0 : (s.tendered ?? due) - due)}',
                          key: const Key('till-change'),
                        ),
                      )
                    else
                      Text(
                        'On credit ${fmt((due - (s.tendered ?? 0)).clamp(0, double.infinity))}',
                        style: TextStyle(color: context.tones.warn, fontWeight: FontWeight.w700),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
                buttons,
              ];
              // on a phone, and with Split-Pane (the sale and payment always in full view), the payment area is not resized
              // a phone with large text or a short screen: the payment details fold behind one row so the sale's lines keep
              // their room; the total and Charge always stay in view (the method shown is the one Charge uses)
              // every phone (the owner's choice, 2026-11-20): folded by default, so the cart's lines get the room
              final tight = narrow;
              if (tight) {
                return _FoldablePay(
                  key: const Key('pay-fold'),
                  summary: Row(children: [
                    Text('Total', style: th.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    Flexible(flex: 0, child: Text(method.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: th.textTheme.bodySmall)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text(fmt(due), style: th.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900, color: th.colorScheme.tertiary))),
                      ),
                    ),
                  ]),
                  details: pay.sublist(0, pay.length - 1),
                  buttons: buttons,
                );
              }
              if (narrow || tokensOf(context).splitPane) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: pay);
              // the payment area's height is dragged on its handle, or it folds down to the total and Charge
              return ResizableSection(
                storeKey: 'pos-pay-h',
                label: 'payment area',
                compact: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Text('Total', style: th.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Text('${method.name} · ', style: th.textTheme.bodySmall),
                    Text(fmt(t.total), style: th.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900, color: th.colorScheme.tertiary)),
                  ]),
                  const SizedBox(height: 6),
                  buttons,
                ]),
                children: pay,
              );
            }(),
          ],
        ),
      ),
    );
  }
}

extension on String {
  String ifBlank(String other) => trim().isEmpty ? other : this;
}

/// A phone's payment area (folded by default): the total and Charge always shown; discount, method, amount tendered
/// and the rest behind "Payment options" (scrolls when open, so it never pushes Charge off the screen).
class _FoldablePay extends StatefulWidget {
  const _FoldablePay({super.key, required this.summary, required this.details, required this.buttons});
  final Widget summary, buttons;
  final List<Widget> details;
  @override
  State<_FoldablePay> createState() => _FoldablePayState();
}

class _FoldablePayState extends State<_FoldablePay> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      const Divider(height: 8),
      widget.summary,
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('pay-options'),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
          label: Text(_open ? 'Hide payment options' : 'Payment options (method, discount, amount tendered)'),
        ),
      ),
      if (_open)
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: h * .2),
          child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.details)),
        ),
      widget.buttons,
    ]);
  }
}

/// The small actions under a sale line (Directions, Drug info): compact, still easy to hit.
ButtonStyle _lineActionFor(BuildContext context) {
  final h = tokensOf(context).tapTarget > 48 ? tokensOf(context).tapTarget - 8 : 36.0;
  return TextButton.styleFrom(minimumSize: Size(0, h), padding: const EdgeInsets.symmetric(horizontal: 8), visualDensity: VisualDensity.compact);
}

/// The − / + of a sale line's quantity.
/// (compact at a desk; as big as the tap target on Target Tap)
ButtonStyle _stepperFor(BuildContext context) {
  final t = tokensOf(context);
  final size = t.tapTarget > 48 ? t.tapTarget : t.touch ? 40.0 : 36.0;
  return IconButton.styleFrom(minimumSize: Size(size, size), padding: EdgeInsets.zero, visualDensity: VisualDensity.compact);
}

/// Where a medicine is kept (its shelf), on the till's cards and sale lines, to find it fast when dispensing.
class _ShelfTag extends StatelessWidget {
  const _ShelfTag(this.shelf);
  final String shelf;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.shelves, size: 13, color: t.colorScheme.tertiary),
      const SizedBox(width: 3),
      Flexible(child: Text(shelf, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.tertiary, fontWeight: FontWeight.w700))),
    ]);
  }
}
