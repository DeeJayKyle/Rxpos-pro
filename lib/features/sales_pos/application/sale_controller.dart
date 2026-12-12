import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/device_settings.dart';

import '../../../core/data/pharmacy_providers.dart';
import '../../../core/data/record_store.dart';
import '../../../core/entities/draft.dart';
import '../../../core/entities/product.dart';
import '../../../core/entities/sale.dart';
import '../../../core/entities/settings.dart';
import '../../../core/rules/dates.dart';
import '../../../core/rules/ids.dart';
import '../../../core/rules/insurance.dart';
import '../../../core/rules/money.dart' as money;
import '../../../core/rules/packs.dart';
import '../../../core/rules/tenders.dart' show settleSplit;
import '../../auth/application/session_controller.dart';
import '../../people/domain/balances.dart';
import '../../proformas/domain/proformas.dart';
import '../domain/cart.dart';

part 'sale_controller.g.dart';

/// The sale being rung up on one till (retail or wholesale).
/// Training mode (2026-11-18): practise on the real till. A training sale is never saved: no sale, stock movement, cash,
/// audit or sync; hold and proforma are off while it is on.
class TillTraining extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool on) => state = on;
}

final tillTrainingProvider = NotifierProvider<TillTraining, bool>(TillTraining.new);

class SaleState {
  const SaleState({
    this.lines = const [],
    this.customerId = walkIn,
    this.customerName = 'Walk-in Customer',
    this.discount = 0,
    this.method,
    this.tendered,
    this.cursor = -1,
    this.proforma,
    this.ticked = const {},
    this.insured,
    this.parts = const [],
    this.partsRev = 0,
  });
  /// bumped when the till fills a part's amount itself (Rest, a part added or removed), so its field shows it
  final int partsRev;
  /// RxPOS 1.25 split pay: the parts as typed while [method] is [splitMethod]
  final List<({String method, String amount})> parts;
  /// step 22: billed to an insurer (null = not insured)
  final Insured? insured;
  final List<CartLine> lines;
  final String customerId, customerName;
  final double discount;
  final PaymentMethod? method;
  final double? tendered;

  /// the line the keyboard acts on (+ / − / Delete)
  final int cursor;

  /// the proforma being sold (marked converted when the sale completes)
  final Map<String, Object?>? proforma;

  /// lines ticked for "Remove ticked"
  final Set<String> ticked;

  SaleState copyWith({
    List<CartLine>? lines,
    String? customerId,
    String? customerName,
    double? discount,
    PaymentMethod? method,
    double? tendered,
    bool clearTendered = false,
    int? cursor,
    Set<String>? ticked,
    Insured? insured,
    bool clearInsured = false,
    List<({String method, String amount})>? parts,
    int? partsRev,
  }) {
    final l = lines ?? this.lines;
    return SaleState(
      lines: l,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      discount: discount ?? this.discount,
      method: method ?? this.method,
      tendered: clearTendered ? null : (tendered ?? this.tendered),
      cursor: cursor ?? this.cursor,
      proforma: proforma,
      insured: clearInsured ? null : (insured ?? this.insured),
      parts: parts ?? this.parts,
      partsRev: partsRev ?? this.partsRev,
      ticked: {
        for (final id in ticked ?? this.ticked)
          if (l.any((x) => x.id == id)) id,
      },
    );
  }

  Map<String, Object?> toSnapshot() => {
    'id': uid(),
    'at': DateTime.now().toUtc().toIso8601String(),
    'cart': [for (final l in lines) l.toJson()],
    'customerId': customerId,
    'customerName': customerName,
    'discount': discount,
    'payment': method?.name ?? '',
    'methodId': method?.id ?? '',
    'tendered': tendered,
    if (insured != null) 'insKey': insured!.key,
    if (insured != null) 'memberNo': insured!.memberNo,
    if (method?.id == splitMethod.id) 'parts': [for (final p in parts) {'method': p.method, 'amount': p.amount}],
  };
}

/// Units of a medicine that may still be sold without the expired-stock override (stock less expired batches).
double sellableOf(PharmacyData d, String id, {DateTime? now}) {
  final expired = d.stock
      .batchesOf(id)
      .where((b) => b.qty > 0 && b.expiry.isNotEmpty && daysUntil(b.expiry, now: now) < 0)
      .fold<double>(0, (a, b) => a + b.qty);
  final left = d.stockOf(id) - expired;
  return left < 0 ? 0 : left;
}

/// Line [n] of [lines] as the command bar numbers them (from 1); null when there is none, or [n] is not a number
/// that can be read (too long).
CartLine? lineNumbered(List<CartLine> lines, String n) {
  final i = (int.tryParse(n.trim()) ?? 0) - 1;
  return i >= 0 && i < lines.length ? lines[i] : null;
}

/// [l] with [pct]% off its unit and its pack price, both rounded as money (half up) to the pharmacy's [decimals].
CartLine discounted(CartLine l, double pct, int decimals) {
  final f = 1 - pct / 100;
  double r(double v) => money.round(v, decimals);
  final k = l.pack;
  return l.copyWith(price: r(l.price * f), pack: k == null ? null : LinePack(name: k.name, size: k.size, price: r(k.price * f)));
}

@Riverpod(keepAlive: true)
class SaleController extends _$SaleController {
  @override
  SaleState build(bool wholesale) {
    // the sale in progress is kept on the device, so a restart or a crash loses nothing (like the React till)
    Timer? t;
    listenSelf((_, next) {
      if (!_restored) return;
      t?.cancel();
      t = Timer(const Duration(milliseconds: 250), () => _keep(next));
    });
    ref.onDispose(() => t?.cancel());
    Future.microtask(_restore);
    return const SaleState();
  }

  bool _restored = false;
  String get _key => 'pos-sale-${wholesale ? 'wholesale' : 'retail'}';

  Future<void> _keep(SaleState s) async {
    try {
      await ref.read(deviceValueProvider(_key).notifier).set(s.lines.isEmpty ? null : jsonEncode(s.toSnapshot()));
    } catch (_) {
      /* the provider was disposed (tests) */
    }
  }

  Future<void> _restore() async {
    try {
      final raw = await ref.read(deviceValueProvider(_key).future);
      if (raw != null && state.lines.isEmpty) {
        final snap = (jsonDecode(raw) as Map).cast<String, Object?>();
        final d = await _data;
        final lines = _linesOf(snap, d);
        if (lines.isNotEmpty) {
          final parts = [
            for (final p in ((snap['parts'] as List?) ?? const []).whereType<Map>())
              if (d.methods.any((m) => m.name == '${p['method']}')) (method: '${p['method']}', amount: '${p['amount'] ?? ''}'),
          ];
          final m = snap['methodId'] == splitMethod.id && parts.length >= 2 ? splitMethod : d.methods.where((x) => x.id == snap['methodId']).firstOrNull;
          state = SaleState(
            parts: m == splitMethod ? parts : const [],
            lines: lines,
            customerId: '${snap['customerId'] ?? walkIn}',
            customerName: '${snap['customerName'] ?? 'Walk-in Customer'}',
            discount: ((snap['discount'] as num?) ?? 0).toDouble(),
            method: m,
            tendered: (snap['tendered'] as num?)?.toDouble(),
            insured: await _insuredOf(snap),
          );
        }
      }
    } catch (_) {
      /* nothing kept, or it could not be read: start with an empty sale */
    }
    _restored = true;
  }

  static List<CartLine> _linesOf(Map<String, Object?> snap, PharmacyData d) => [
    for (final j in ((snap['cart'] as List?) ?? const []).cast<Map>())
      () {
        final l = CartLine.fromJson(j.cast<String, Object?>());
        if (l.kit != null) {
          // a kit: what its medicines (after this sale's swaps) make now
          final rec = d.kits.where((k) => '${k['id']}' == l.id).firstOrNull;
          return rec == null ? l : l.copyWith(max: kitMost(d.kitNow(rec, swaps: l.kit!.swaps), const []));
        }
        return l.copyWith(max: d.stockOf(l.id));
      }(),
  ];

  Future<PharmacyData> get _data => ref.read(pharmacyProvider.future);

  /// Add a medicine. Throws [OnlyExpiredLeft] when only expired stock is left; call again with the pharmacist's
  /// [expiredReason] to sell it anyway (recorded in the audit log).
  Future<void> add(Product p, {String? expiredReason}) async {
    final d = await _data;
    final lines = addToCart(
      state.lines,
      p,
      stock: d.stockOf(p.id),
      wholesale: wholesale,
      settings: d.settings,
      sellable: sellableOf(d, p.id),
      expiredReason: expiredReason,
    );
    state = state.copyWith(lines: lines, cursor: lines.indexWhere((l) => l.id == p.id));
  }

  /// 1.10 one more of a kit (src/pages/POS.jsx addKit). Throws [KitShort] when the stock can't make it (with the
  /// part to swap), [CartProblem] otherwise.
  Future<void> addKit(Map<String, Object?> rec) async {
    final d = await _data;
    final line = state.lines.where((l) => l.id == '${rec['id']}').firstOrNull;
    final v = d.kitNow(rec, swaps: line?.kit?.swaps ?? const {});
    final lines = addKitToCart(state.lines, v, wholesale: wholesale, names: {for (final p in d.products) p.id: p.name});
    state = state.copyWith(lines: lines, cursor: lines.indexWhere((l) => l.id == v.id));
  }

  /// Swap one of a kit's medicines ([from], the kit's own) for [to] on this sale only; [to] == [from] puts it back
  Future<void> swapKitPart(Map<String, Object?> rec, String from, String to) async {
    final d = await _data;
    final lines = swapKitPartIn(state.lines, rec, from, to, now: (sw) => d.kitNow(rec, swaps: sw), wholesale: wholesale,
        names: {for (final p in d.products) p.id: p.name});
    state = state.copyWith(lines: lines, cursor: lines.indexWhere((l) => l.id == '${rec['id']}'));
  }

  /// The kit's warning was given to the client (ticked on the line, recommendation 5)
  void ackKit(String id, bool on) => _replace(id, (l) => l.copyWith(acked: on));

  /// Medicines staged from the AI omnibar or a scanned prescription (src/pages/POS.jsx stageLines): each added as at
  /// the till, then put in the asked unit (a strip or box when the medicine has that pack) and quantity. FEFO batches
  /// are chosen at checkout as for any line. Returns how many were added and the names that couldn't be (not found,
  /// out of stock, only expired stock left).
  Future<({int added, List<String> missed})> stage(List<({Product? product, String name, int qty, String unit})> items) async {
    var added = 0;
    final missed = <String>[];
    for (final it in items) {
      final p = it.product;
      if (p == null) {
        missed.add(it.name);
        continue;
      }
      try {
        await add(p);
      } catch (_) {
        missed.add(p.name);
        continue;
      }
      final k = it.unit == 'tablet' ? null : packsOf(p).where((x) => x.name.toLowerCase().contains(it.unit)).firstOrNull;
      if (k != null) await pack(p.id, k);
      if (it.qty > 1) count(p.id, it.qty.toDouble());
      added++;
    }
    return (added: added, missed: missed);
  }

  /// The Advanced UI command bar (Ctrl+K), like the React till: "+qty 2", "-qty 2 3", "qty 2 5", "void 2",
  /// "disc 2 10" (10% off line 2), "disc 10" (10% off the sale), "hold", "pay". Lines are numbered from 1.
  /// Returns what went wrong (null when done) and whether to charge now.
  Future<({String? error, bool pay})> command(String text, {required bool canEditPrice}) async {
    final t = text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final lines = state.lines;
    CartLine? rowOf(String n) => lineNumbered(lines, n);

    ({String? error, bool pay}) err(String e) => (error: e, pay: false);
    const ok = (error: null, pay: false);
    try {
      RegExpMatch? m;
      if ((m = RegExp(r'^([+-])\s?qty (\d+)(?: (\d+))?$').firstMatch(t)) != null) {
        final l = rowOf(m![2]!);
        if (l == null) return err('There is no line ${m[2]}');
        final n = int.tryParse(m[3] ?? '1');
        if (n == null) return err('${m[3]} is not a quantity');
        final by = n * (m[1] == '+' ? 1 : -1);
        if (l.count + by <= 0) {
          remove(l.id);
          return err('Line ${m[2]} removed');
        }
        count(l.id, l.count + by);
        cursor(lines.indexOf(l));
        return ok;
      }
      if ((m = RegExp(r'^qty (\d+) (\d+)$').firstMatch(t)) != null) {
        final l = rowOf(m![1]!);
        if (l == null) return err('There is no line ${m[1]}');
        final q = int.tryParse(m[2]!);
        if (q == null) return err('${m[2]} is not a quantity');
        count(l.id, q.toDouble());
        cursor(lines.indexOf(l));
        return ok;
      }
      if ((m = RegExp(r'^void (\d+)$').firstMatch(t)) != null) {
        final l = rowOf(m![1]!);
        if (l == null) return err('There is no line ${m[1]}');
        remove(l.id);
        return ok;
      }
      final st = (await _data).settings;
      double round(double v) => money.round(v, st.decimalPlaces);
      if ((m = RegExp(r'^disc (\d+) (\d+(?:\.\d+)?)%?$').firstMatch(t)) != null) {
        final l = rowOf(m![1]!);
        final pct = double.parse(m[2]!);
        if (l == null) return err('There is no line ${m[1]}');
        if (!canEditPrice) return err('You are not allowed to change prices');
        if (!(pct > 0 && pct < 100)) return err('A discount is between 1 and 99%');
        _replace(l.id, (x) => discounted(x, pct, st.decimalPlaces));
        cursor(lines.indexOf(l));
        return ok;
      }
      if ((m = RegExp(r'^disc (\d+(?:\.\d+)?)%?$').firstMatch(t)) != null) {
        final pct = double.parse(m![1]!);
        if (!(pct > 0 && pct < 100)) return err('A discount is between 1 and 99%');
        discount(round(totalsOf(lines, discount: 0, settings: st).subtotal * pct / 100));
        return ok;
      }
      if (t == 'hold') {
        await hold();
        return ok;
      }
      if (t == 'pay' || t == 'checkout' || t == 'charge') return (error: null, pay: true);
    } on CartProblem catch (e) {
      return err(e.message);
    }
    return err('Not a command. Try +qty 2, -qty 2, qty 2 5, void 2, disc 2 10, disc 10, hold or pay');
  }

  /// Tick or untick a line; tick every line; remove the ticked ones.
  void tick(String id) => state = state.copyWith(ticked: state.ticked.contains(id) ? ({...state.ticked}..remove(id)) : {...state.ticked, id});
  void tickAll(bool on) => state = state.copyWith(ticked: on ? {for (final l in state.lines) l.id} : {});
  void removeTicked() => state = state.copyWith(lines: state.lines.where((l) => !state.ticked.contains(l.id)).toList(), ticked: {}, cursor: -1);

  /// Dosage directions for a line's label (empty clears them).
  void directions(String id, Map<String, Object?>? dir) => _replace(id, (x) => dir == null ? x.copyWith(clearDirections: true) : x.copyWith(directions: dir));

  /// Throw a held sale away (recorded in the audit log).
  Future<void> discard(Draft h) async {
    final session = await ref.read(sessionControllerProvider.future);
    final d = await _data;
    await ref.read(recordStoreProvider).update((x) {
      x.del('drafts', h.id);
      x.audit(session?.userName ?? '', 'Draft discarded', '${h.title} · ${h.count.round()} item${h.count.round() == 1 ? '' : 's'}', d.branch);
    });
  }

  /// A scanned or typed barcode: true when it matched a medicine.
  Future<bool> addBarcode(String code) async {
    final p = (await _data).byBarcode[code.trim()];
    if (p == null) return false;
    await add(p);
    return true;
  }

  /// Step 21: sell this line from the scanned pack's batch first.
  void preferBatch(String id, String batchId) => _replace(id, (l) => l.copyWith(preferBatch: batchId));

  void _replace(String id, CartLine Function(CartLine) f) => state = state.copyWith(lines: [for (final l in state.lines) l.id == id ? f(l) : l]);

  void step(String id, int by) {
    final l = state.lines.firstWhere((x) => x.id == id);
    if (l.count + by < 1) return remove(id);
    _replace(id, (x) => setCount(x, x.count + by));
  }

  void count(String id, double n) => _replace(id, (x) => setCount(x, n));

  Future<void> pack(String id, Pack? k) async {
    final p = (await _data).byId[id];
    if (p != null) _replace(id, (x) => choosePack(x, p, k, wholesale: wholesale));
  }

  /// A new price for a line (only staff who may change prices: pos.price_edit).
  void price(String id, double perUnitOrPack) => _replace(
    id,
    (x) => x.pack == null
        ? x.copyWith(price: perUnitOrPack)
        : x.copyWith(
            price: perUnitOrPack / x.pack!.size,
            pack: LinePack(name: x.pack!.name, size: x.pack!.size, price: perUnitOrPack),
          ),
  );

  void remove(String id) => state = state.copyWith(lines: state.lines.where((l) => l.id != id).toList(), cursor: -1);
  /// the sale's lines now (for Undo)
  List<CartLine> get lines => state.lines;
  /// Undo: put back the lines as they were before a remove or a clear
  void restoreLines(List<CartLine> lines) => state = state.copyWith(lines: lines, cursor: -1);
  void clear() => state = SaleState(method: _nextMethod);

  /// The method the next sale starts with: the same one, but a split payment starts again from one method.
  PaymentMethod? get _nextMethod => state.method?.id == splitMethod.id ? null : state.method;
  void customer(String id, String name) => state = state.copyWith(customerId: id, customerName: name);
  void discount(double v) => state = state.copyWith(discount: v < 0 ? 0 : v);
  void method(PaymentMethod m) => state = state.copyWith(method: m, clearTendered: true);
  /// Split pay (RxPOS 1.25): two parts to start with, cash and another method; again to go back to one method.
  Future<void> startSplit() async {
    final d = await _data;
    final ms = d.methods;
    final cash = ms.where((m) => m.type == 'cash').firstOrNull?.name ?? (ms.isEmpty ? 'Cash' : ms.first.name);
    final other = ms.where((m) => m.name != cash && m.type != 'momo').firstOrNull?.name ?? ms.where((m) => m.name != cash).firstOrNull?.name ?? cash;
    state = state.copyWith(method: splitMethod, clearTendered: true, parts: state.parts.isNotEmpty ? state.parts : [(method: cash, amount: ''), (method: other, amount: '')]);
  }

  /// [filled]: the till wrote the amount (Rest), not the cashier typing it
  void setPart(int n, {String? method, String? amount, bool filled = false}) {
    final list = [...state.parts];
    if (n < 0 || n >= list.length) return;
    list[n] = (method: method ?? list[n].method, amount: amount ?? list[n].amount);
    state = state.copyWith(parts: list, partsRev: filled ? state.partsRev + 1 : null);
  }

  void addPart(String method, String amount) =>
      state = state.copyWith(parts: [...state.parts, (method: method, amount: amount)], partsRev: state.partsRev + 1);

  void removePart(int n) {
    if (state.parts.length <= 2) return;
    state = state.copyWith(parts: [...state.parts]..removeAt(n), partsRev: state.partsRev + 1);
  }

  void tendered(double? v) => state = v == null ? state.copyWith(clearTendered: true) : state.copyWith(tendered: v);
  void cursor(int i) => state = state.copyWith(cursor: i);

  /// step 22: bill an insurer's scheme for this sale (null = not insured); the member number defaults to the client's
  void insure(Insured? x) => state = x == null ? state.copyWith(clearInsured: true) : state.copyWith(insured: x);
  void memberNo(String v) => state.insured == null ? null : state = state.copyWith(insured: state.insured!.withMember(v));

  /// Put the sale on hold (a draft, on every device) and start a new one.
  Future<void> hold() async {
    if (ref.read(tillTrainingProvider)) throw CartProblem('Training mode: sales are not held. Turn training off to hold a real sale.');
    if (state.lines.isEmpty) return;
    final session = await ref.read(sessionControllerProvider.future);
    final data = await _data;
    final t = totalsOf(state.lines, discount: state.discount, settings: data.settings);
    await ref
        .read(recordStoreProvider)
        .update(
          (d) => d.put('drafts', {
            'id': uid(),
            'kind': 'sale',
            'branchId': data.branch,
            'mode': wholesale ? 'wholesale' : 'retail',
            'userId': session?.userId ?? '',
            'userName': session?.userName ?? '',
            'order': DateTime.now().millisecondsSinceEpoch,
            'startedAt': d.now,
            'title': state.customerId == walkIn ? 'Walk-in · ${state.lines.length} item${state.lines.length == 1 ? '' : 's'}' : state.customerName,
            'count': state.lines.length,
            'total': t.total,
            'data': state.toSnapshot(),
          }),
        );
    clear();
  }

  /// Carry on with a held sale (it leaves the held list; the current sale, if any, is held first).
  Future<void> resume(Draft h) async {
    if (state.lines.isNotEmpty) await hold();
    final data = h.data ?? const {};
    final d = await _data;
    final lines = _linesOf(data, d);
    await ref.read(recordStoreProvider).update((x) => x.del('drafts', h.id));
    final c = d.customers.where((x) => x.id == data['customerId']).firstOrNull;
    state = SaleState(
      lines: lines,
      customerId: c?.id ?? walkIn,
      customerName: c?.name ?? 'Walk-in Customer',
      discount: ((data['discount'] as num?) ?? 0).toDouble(),
      method: state.method,
      insured: await _insuredOf(data),
    );
  }

  /// step 22: the insurer and scheme a kept or held sale was billed to (insKey "insurer|scheme", as the React till keeps it)
  Future<Insured?> _insuredOf(Map<String, Object?> snap) async {
    final key = '${snap['insKey'] ?? ''}';
    if (key.isEmpty) return null;
    final c = schemeChoices(await ref.read(recordStoreProvider).rows('insurers')).where((x) => x.key == key).firstOrNull;
    return c == null ? null : Insured(insurer: c.insurer, scheme: c.scheme, memberNo: '${snap['memberNo'] ?? ''}');
  }

  /// Complete the sale. Returns the saved sale; on any problem nothing is saved and the sale stays as it is.
  /// Step 8: would this credit sale take the client over their credit limit? (what they owe as on the Debtors page)
  Future<({double limit, double owed, double adds})?> creditCheck() async {
    final d = await _data;
    final method = state.method ?? d.methods.first;
    final split = method.id == splitMethod.id
        ? settleSplit([for (final p in state.parts) splitPart(p.method, p.amount, d.methods, d.settings)],
            dueOf(state.insured, totalsOf(state.lines, discount: state.discount, settings: d.settings).total, d.settings), decimals: d.settings.decimalPlaces)
        : null;
    if ((split == null && method.type != 'credit') || (split != null && !(split.ok && split.credit > 0)) || state.customerId == walkIn) return null;
    final c = d.customers.where((x) => x.id == state.customerId).firstOrNull;
    final limit = (c?.raw['creditLimit'] as num?)?.toDouble() ?? 0;
    if (!(limit > 0)) return null;
    final store = ref.read(recordStoreProvider);
    final owed = customerBalance(state.customerId, (await store.rows('sales')).map(Sale.fromRecord), await store.rows('payments'), win: await store.balanceWindow());
    final total = totalsOf(state.lines, discount: state.discount, settings: d.settings).total;
    return overLimit(limit: limit, owed: owed, total: dueOf(state.insured, total, d.settings), tendered: split != null ? split.paid : state.tendered);
  }

  /// A practice sale: the receipt's record only. Nothing is written anywhere; the till is cleared.
  Future<Map<String, Object?>> practice({required String method, required double paid, double? tendered, List<Map<String, Object?>>? payments}) async {
    final d = await _data;
    final session = await ref.read(sessionControllerProvider.future);
    final t = totalsOf(state.lines, discount: state.discount, settings: d.settings);
    _practiceCount++;
    final rec = <String, Object?>{
      'id': 'training-$_practiceCount', 'number': 'TRAINING-$_practiceCount', 'date': DateTime.now().toIso8601String(), 'training': true,
      'items': [for (final l in state.lines) {'id': l.id, 'name': l.name, 'qty': l.qty, 'price': l.price}],
      'subtotal': t.subtotal, 'discount': t.discount, 'tax': t.tax, 'total': t.total, 'paid': paid, 'tendered': tendered ?? paid,
      'payment': method, if (payments != null) 'payments': payments, 'customerId': state.customerId, 'customerName': state.customerName, 'cashier': session?.userName ?? '', 'status': 'completed',
    };
    clear();
    return rec;
  }

  static int _practiceCount = 0;

  Future<Map<String, Object?>> complete({ControlledEntry? controlled, String? momoRef, Map<String, Object?>? momo, bool rxChecked = false, Map<String, Object?>? creditOver}) async {
    if (ref.read(tillTrainingProvider)) throw CartProblem('Training mode is on: this sale would not be real.'); // never saved while training
    // the sale as it is now: a line scanned while the sale is being saved is not part of it, and stays on the till
    final s = state;
    final d = await _data;
    final session = await ref.read(sessionControllerProvider.future);
    final method = s.method ?? d.methods.first;
    final sale = await completeSale(
      ref.read(recordStoreProvider),
      cart: s.lines,
      c: Checkout(
        method: method,
        tendered: s.tendered,
        customerId: s.customerId,
        customerName: s.customerName,
        discount: s.discount,
        controlled: controlled,
        momoRef: momoRef,
        momo: momo,
        rxChecked: rxChecked,
        creditOver: creditOver,
        insured: s.insured,
        parts: method.id == splitMethod.id ? [for (final p in s.parts) splitPart(p.method, p.amount, d.methods, d.settings)] : const [],
      ),
      settings: d.settings,
      stock: d.stock,
      wholesale: wholesale,
      cashier: session?.userName ?? '',
      branchId: d.branch,
      proformaId: s.proforma?['id']?.toString(),
      also: s.proforma == null ? null : (x, sale) => x.put('proformas', {...s.proforma!, 'status': 'Converted', 'saleNumber': sale['number']}),
    );
    // clear only what was sold (by line, so a sold medicine is never left on to be sold twice)
    final sold = {for (final l in s.lines) l.id};
    final left = [for (final l in state.lines) if (!sold.contains(l.id)) l];
    state = SaleState(method: _nextMethod, lines: left);
    return sale;
  }

  /// Save the sale as a proforma (quotation) and start a new one.
  Future<Map<String, Object?>> proformaNow() async {
    if (ref.read(tillTrainingProvider)) throw CartProblem('Training mode: proformas are not saved. Turn training off to make a real one.');
    final d = await _data;
    final session = await ref.read(sessionControllerProvider.future);
    final pf = await saveProforma(
      ref.read(recordStoreProvider),
      cart: state.lines,
      discount: state.discount,
      settings: d.settings,
      wholesale: wholesale,
      customerId: state.customerId,
      customerName: state.customerName,
      by: session?.userName ?? '',
      branchId: d.branch,
    );
    clear();
    return pf;
  }

  /// Load a proforma into this till to sell it (prices as quoted, quantities up to what is in stock).
  Future<void> loadProforma(Map<String, Object?> pf) async {
    final d = await _data;
    final kitRecs = {for (final k in d.kits) '${k['id']}': k};
    final lines = <CartLine>[
      // a kit on the quotation: its medicines as they are now (with the quotation's swaps), at the quoted price
      for (final i in ((pf['items'] as List?) ?? const []).cast<Map>())
        if (kitRecs['${i['id']}'] != null)
          () {
            final swaps = i['swaps'] is Map ? {for (final e in (i['swaps'] as Map).entries) '${e.key}': '${e.value}'} : const <String, String>{};
            final v = d.kitNow(kitRecs['${i['id']}']!, swaps: swaps);
            final most = kitMost(v, const []);
            return kitCartLine(v, wholesale: wholesale, most: most, swaps: swaps, names: {for (final p in d.products) p.id: p.name})
                .copyWith(price: ((i['price'] as num?) ?? v.price).toDouble(), qty: [((i['qty'] as num?) ?? 1).toDouble(), most].reduce((a, b) => a < b ? a : b));
          }(),
      for (final i in ((pf['items'] as List?) ?? const []).cast<Map>())
        if (kitRecs['${i['id']}'] == null && d.stockOf('${i['id']}') > 0)
          CartLine(
            id: '${i['id']}',
            name: '${i['name']}',
            price: ((i['price'] as num?) ?? 0).toDouble(),
            cost: ((i['cost'] as num?) ?? 0).toDouble(),
            qty: [((i['qty'] as num?) ?? 1).toDouble(), d.stockOf('${i['id']}')].reduce((a, b) => a < b ? a : b),
            max: d.stockOf('${i['id']}'),
            rx: d.byId['${i['id']}']?.rx ?? false,
            controlled: d.byId['${i['id']}']?.controlled ?? false,
          ),
    ];
    state = SaleState(
      lines: lines,
      customerId: '${pf['customerId'] ?? walkIn}',
      customerName: '${pf['customerName'] ?? 'Walk-in Customer'}',
      discount: ((pf['discount'] as num?) ?? 0).toDouble(),
      method: state.method,
      proforma: pf['id'] == null ? null : pf, // medicines from a scanned prescription are not a proforma
    );
  }
}
