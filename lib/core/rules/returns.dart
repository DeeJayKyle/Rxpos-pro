// Returning part of a sale (src/returns.ts, RxPOS 1.25). A whole sale is still refunded as before (its status becomes
// "refunded"). A return of SOME lines, or of part of a line, is a record of its own in `sales`, a credit note:
// `returnOf` (the sale's id), `returnOfNumber`, the lines given back with NEGATIVE quantities, and negative money
// (subtotal, discount, tax, total, paid, the insurer's share and, for a split sale, each tender). The sale itself is
// never changed, so a closed day stays closed, and every sum of sales nets the return on the day it is made.
//
// Rules:
//  - quantities are in the medicine's stock unit; a line sold in packs is returned in whole packs, a kit in whole kits;
//  - stock goes back to the batches the line was taken from, the last batch first, never more than each gave;
//  - money is the returned share of the sale, worked out on everything returned so far, so that returning the rest
//    later brings the sale back to exactly zero: the insurer's share comes off what it is billed, the client's share
//    first cancels what they still owe on the sale, and only the rest is paid back, the way the sale was paid.
import 'money.dart';
import 'tax.dart';
import 'tenders.dart';

typedef Rec = Map<String, Object?>;

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
const _eps = 1e-9;
List<Rec> _items(Rec? s) => [for (final i in (s?['items'] as List?) ?? const []) if (i is Map) i.cast<String, Object?>()];
List<Rec> _list(Object? v) => [for (final i in (v as List?) ?? const []) if (i is Map) i.cast<String, Object?>()];
Object? _out(double v) => v == v.roundToDouble() && v.abs() < 1e15 ? v.toInt() : v;

/// The money a sale's loyalty points and voucher took off (src/loyalty.ts rewardOf).
double rewardOf(Rec? sale) {
  final r = sale?['rewards'];
  return r is Map ? _n(r['pointsValue']) + _n(r['voucherValue']) : 0;
}

/// The returns made of this sale, from a list of sale records.
List<Rec> returnsOf(Rec? sale, Iterable<Rec?>? sales) => [
      for (final s in sales ?? const <Rec?>[])
        if (s != null && '${s['returnOf'] ?? ''}'.isNotEmpty && s['returnOf'] == sale?['id'] && s['deleted'] != true) s,
    ];

/// What has been given back of each line so far: line index → quantity (positive).
Map<int, double> returnedByLine(Iterable<Rec>? returns) {
  final m = <int, double>{};
  for (final r in returns ?? const <Rec>[]) {
    for (final i in _items(r)) {
      final line = i['line'];
      if (line is int || (line is double && line == line.roundToDouble())) {
        final k = (line as num).toInt();
        m[k] = (m[k] ?? 0) - _n(i['qty']);
      }
    }
  }
  return m;
}

/// The step a line is returned in: its pack size (whole packs), else 1.
double lineStep(Rec? item) {
  final p = item?['pack'];
  return p is Map && _n(p['size']) > 1 ? _n(p['size']) : 1;
}

typedef Returnable = ({int line, Rec item, double sold, double returned, double left, double step});

/// The lines that can still be returned (left > 0 only).
List<Returnable> returnable(Rec? sale, Iterable<Rec>? returns) {
  final done = returnedByLine(returns);
  final items = _items(sale);
  return [
    for (var line = 0; line < items.length; line++)
      if (_n(items[line]['qty']) - (done[line] ?? 0) > _eps)
        (
          line: line,
          item: items[line],
          sold: _n(items[line]['qty']),
          returned: done[line] ?? 0,
          left: _n(items[line]['qty']) - (done[line] ?? 0),
          step: lineStep(items[line]),
        ),
  ];
}

/// Has everything been returned (by returns, or the whole sale refunded)?
bool fullyReturned(Rec? sale, List<Rec>? returns) =>
    sale?['status'] == 'refunded' || ((returns ?? const []).isNotEmpty && returnable(sale, returns).isEmpty);

// The batches a line took stock from, less what earlier returns already put back.
List<Rec> _sources(Object? allocs, String productId, Map<String, double> back) {
  final list = _list(allocs);
  return [
    for (final a in list.isNotEmpty ? list : [<String, Object?>{'batchId': null, 'qty': 0}])
      () {
        final key = '$productId|${a['batchId'] ?? ''}';
        final left = _n(a['qty']);
        final have = back[key] ?? 0;
        final b = left < have ? left : have;
        back[key] = have - b;
        return <String, Object?>{'key': key, 'productId': productId, 'batchId': a['batchId'], 'batch': a['batch'], 'expiry': a['expiry'], 'left': left - b};
      }(),
  ];
}

// Take [qty] from the sources, the last batch first: negative allocations for the return line.
List<Rec> _giveBack(List<Rec> list, double qty) {
  final out = <Rec>[];
  var need = qty;
  for (final s in list.reversed) {
    if (need <= _eps) break;
    final left = _n(s['left']);
    final q = need < left ? need : left;
    if (q > _eps) {
      out.add({
        'batchId': s['batchId'],
        if ('${s['batch'] ?? ''}'.isNotEmpty) 'batch': s['batch'],
        if ('${s['expiry'] ?? ''}'.isNotEmpty) 'expiry': s['expiry'],
        'qty': _out(-q),
      });
      need -= q;
    }
  }
  // a line with no batch record (stock from before batches): back as plain stock
  if (need > _eps) out.add({'batchId': list.isEmpty ? null : list.last['batchId'], 'qty': _out(-need)});
  return out;
}

// What earlier returns put back per product|batch, for one line (and, for a kit, per component).
Map<String, double> _backByBatch(Iterable<Rec>? returns, int line) {
  final m = <String, double>{};
  void add(String pid, Object? allocs) {
    for (final a in _list(allocs)) {
      final k = '$pid|${a['batchId'] ?? ''}';
      m[k] = (m[k] ?? 0) - _n(a['qty']);
    }
  }

  for (final r in returns ?? const <Rec>[]) {
    for (final i in _items(r)) {
      if (i['line'] != line && !(i['line'] is num && (i['line'] as num).toInt() == line && i['line'] == (i['line'] as num).roundToDouble())) continue;
      final kit = i['kit'];
      if (kit is Map && kit['components'] is List) {
        for (final c in _list(kit['components'])) {
          add('${c['id']}', c['alloc']);
        }
      } else {
        add('${i['id']}', i['alloc']);
      }
    }
  }
  return m;
}

/// A planned return: amounts POSITIVE (what this return is worth); [returnRecord] makes the stored, negative record.
class ReturnPlan {
  const ReturnPlan.fail(String this.error)
      : ok = false,
        full = false,
        items = const [],
        subtotal = 0,
        discount = 0,
        tax = 0,
        total = 0,
        insurer = 0,
        unpaid = 0,
        back = 0,
        tenders = const [],
        taxRate = null,
        taxBreakdown = null;
  const ReturnPlan({
    required this.full,
    required this.items,
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
    required this.insurer,
    required this.unpaid,
    required this.back,
    required this.tenders,
    this.taxRate,
    this.taxBreakdown,
  })  : ok = true,
        error = null;
  final bool ok, full;
  final String? error;
  final List<Rec> items;
  final double subtotal, discount, tax, total, insurer, unpaid, back;
  final List<Tender> tenders;
  final double? taxRate;
  final List<Rec>? taxBreakdown;

  Map<String, Object?> toJson() => ok
      ? {
          'ok': true,
          'full': full,
          'items': items,
          'subtotal': _out(subtotal),
          'discount': _out(discount),
          'tax': _out(tax),
          'total': _out(total),
          'insurer': _out(insurer),
          'unpaid': _out(unpaid),
          'back': _out(back),
          'tenders': [
            for (final t in tenders) {'method': t.method, 'type': t.type, 'amount': _out(t.amount), if (t.bankId != null) 'bankId': t.bankId},
          ],
          if (taxBreakdown != null) 'taxRate': _out(taxRate ?? 0),
          if (taxBreakdown != null) 'taxBreakdown': taxBreakdown,
        }
      : {'ok': false, 'error': error};
}

typedef _Cum = ({double sub, double disc, double tax, double total, double ins, double unpaid, double back, List<double> by, ({double tax, Map<String, ({double net, double tax})> rows})? vat});

/// Plan a return. [sale]: the sale · [returns]: its earlier returns · [picks]: (line, qty), qty in stock units, a
/// multiple of the line's step · [decimals]: money decimals. `full`: after it nothing is left to return.
ReturnPlan planReturn(Rec? sale, List<Rec>? returns, List<({int line, num qty})>? picks, [int decimals = 0]) {
  double r(num x) => round(x, decimals);
  final items = _items(sale);
  final open = {for (final x in returnable(sale, returns)) x.line: x};
  final want = <int, double>{};
  for (final p in picks ?? const <({int line, num qty})>[]) {
    final q = p.qty.toDouble();
    if (q == 0) continue;
    final x = open[p.line];
    if (x == null) return const ReturnPlan.fail('That line has nothing left to return');
    if (q < 0) return const ReturnPlan.fail('A quantity to return is less than 0');
    if (q > x.left + _eps) return ReturnPlan.fail('${x.item['name']}: only ${_jsNum(x.left)} left to return');
    if ((q / x.step - (q / x.step).roundToDouble()).abs() > 1e-6) {
      final pack = x.item['pack'];
      final name = pack is Map && '${pack['name'] ?? ''}'.isNotEmpty ? '${pack['name']}' : 'pack';
      return ReturnPlan.fail('${x.item['name']} was sold by the ${name.toLowerCase()} of ${_jsNum(x.step)}: return whole ones');
    }
    want[p.line] = (want[p.line] ?? 0) + q;
  }
  if (want.isEmpty) return const ReturnPlan.fail('Choose what is returned');
  if (sale!['status'] == 'refunded') return const ReturnPlan.fail('This sale was already refunded');

  // the share of the sale returned so far (before) and with this return (after), by line value
  final done = returnedByLine(returns);
  double lineNet(Rec i) => _n(i['price']) * _n(i['qty']) - _n(i['discount']);
  double value(double Function(int) qtyOf) {
    var a = 0.0;
    for (var n = 0; n < items.length; n++) {
      final q = _n(items[n]['qty']);
      if (q != 0) a += lineNet(items[n]) * [1.0, qtyOf(n) / q].reduce((x, y) => x < y ? x : y);
    }
    return a;
  }

  double qBefore(int n) => done[n] ?? 0;
  double qAfter(int n) => (done[n] ?? 0) + (want[n] ?? 0);
  final before = value(qBefore), after = value(qAfter);
  var full = true;
  for (var n = 0; n < items.length; n++) {
    if (!((done[n] ?? 0) + (want[n] ?? 0) >= _n(items[n]['qty']) - _eps)) full = false;
  }
  // loyalty points and a voucher came off like a discount: a return gives back its share net of them
  final subtotal = _n(sale['subtotal']), discount = _n(sale['discount']) + rewardOf(sale), tax = _n(sale['tax']), total = _n(sale['total']);
  final insMap = sale['insurance'];
  final share = insMap is Map ? [0.0, _n(insMap['share'])].reduce((a, b) => a > b ? a : b) : 0.0;
  final paid = _n(sale['paid'] ?? sale['total']);
  final owedOnSale = [0.0, total - paid - share].reduce((a, b) => a > b ? a : b);
  final tenders = tendersOf(sale);
  // VAT per item: a sale made with it gives back each returned line's own VAT, by category
  final breakdown = _list(sale['taxBreakdown']);
  final perItem = breakdown.isNotEmpty;
  final vatLines = perItem ? saleTax(items, discount: discount, standardRate: _n(sale['taxRate']), decimals: decimals).lines : null;
  ({double tax, Map<String, ({double net, double tax})> rows}) vatAt(double Function(int) qtyOf, bool all) {
    if (all) return (tax: tax, rows: {for (final x in breakdown) '${x['category']}': (net: _n(x['net']), tax: _n(x['tax']))});
    final rows = <String, ({double net, double tax})>{};
    for (var n = 0; n < items.length; n++) {
      final q = _n(items[n]['qty']);
      final f = q != 0 ? [1.0, qtyOf(n) / q].reduce((a, b) => a < b ? a : b) : 0.0;
      final l = vatLines![n];
      final row = rows[l.taxCategory] ?? (net: 0.0, tax: 0.0);
      rows[l.taxCategory] = (net: r(row.net + r(l.taxable * f)), tax: r(row.tax + r(l.tax * f)));
    }
    return (tax: r(rows.values.fold<double>(0, (a, x) => a + x.tax)), rows: rows);
  }

  // cumulative figures at a returned line value v (all of the sale when everything is back)
  _Cum cum(double v, bool all, double Function(int) qtyOf) {
    if (all) {
      return (sub: subtotal, disc: discount, tax: tax, total: total, ins: share, unpaid: owedOnSale, back: paid, by: [for (final t in tenders) t.amount], vat: perItem ? vatAt(qtyOf, true) : null);
    }
    final f = subtotal > 0 ? v / subtotal : 0.0;
    final vat = perItem ? vatAt(qtyOf, false) : null;
    final sub = r(v), disc = r(discount * f), tx = vat != null ? vat.tax : r(tax * f), tot = r(sub - disc + tx);
    final ins = total > 0 ? [share, r(share * (tot / total))].reduce((a, b) => a < b ? a : b) : 0.0;
    final client = [0.0, tot - ins].reduce((a, b) => a > b ? a : b);
    final unpaid = owedOnSale < client ? owedOnSale : client, back = r(client - unpaid);
    // paid back the way it was paid, in proportion; the last tender takes the rounding
    final by = [for (final t in tenders) paid != 0 ? r(t.amount * back / paid) : 0.0];
    if (by.isNotEmpty) by[by.length - 1] = r(back - by.sublist(0, by.length - 1).fold<double>(0, (a, x) => a + x));
    return (sub: sub, disc: disc, tax: tx, total: tot, ins: ins, unpaid: unpaid, back: back, by: by, vat: vat);
  }

  final a = cum(before, false, qBefore), b = cum(after, full, qAfter);

  // the lines, with the batches their stock goes back to
  final out = <Rec>[];
  for (final e in want.entries) {
    final line = e.key, q = e.value;
    final item = items[line];
    final back = _backByBatch(returns, line);
    final sold = _n(item['qty']);
    final base = <String, Object?>{...item, 'line': line, 'qty': _out(-q)};
    if (perItem) base['tax'] = _out(-r(vatLines![line].tax * (sold != 0 ? q / sold : 0)));
    base.remove('alloc');
    final pack = item['pack'];
    if (pack is Map) base['pack'] = {...pack.cast<String, Object?>(), 'count': _out(-(q / _n(pack['size'])))};
    final kit = item['kit'];
    if (kit is Map && kit['components'] is List) {
      base['kit'] = {
        ...kit.cast<String, Object?>(),
        'components': [
          for (final c in _list(kit['components']))
            () {
              final per = _n(c['per']) != 0 ? _n(c['per']) : (sold != 0 ? _n(c['qty']) / sold : 0.0);
              final cq = per * q;
              return {...c, 'qty': _out(-cq), 'alloc': _giveBack(_sources(c['alloc'], '${c['id']}', back), cq)};
            }(),
        ],
      };
      base['alloc'] = <Rec>[];
    } else {
      base['alloc'] = _giveBack(_sources(item['alloc'], '${item['id']}', back), q);
    }
    out.add(base);
  }
  out.sort((x, y) => (x['line']! as int).compareTo(y['line']! as int));
  final back = <Tender>[
    for (var i = 0; i < tenders.length; i++)
      if (r(b.by[i] - a.by[i]) != 0) (method: tenders[i].method, type: tenders[i].type, amount: r(b.by[i] - a.by[i]), bankId: tenders[i].bankId),
  ];
  List<Rec>? vat;
  if (perItem) {
    vat = [
      for (final c in taxCategories)
        if (b.vat!.rows.containsKey(c.id))
          () {
            final bb = b.vat!.rows[c.id]!, aa = a.vat!.rows[c.id] ?? (net: 0.0, tax: 0.0);
            final x = breakdown.where((y) => y['category'] == c.id).firstOrNull;
            return <String, Object?>{'category': c.id, 'efris': c.efris, 'rate': x != null ? x['rate'] : 0, 'net': _out(r(bb.net - aa.net)), 'tax': _out(r(bb.tax - aa.tax))};
          }(),
    ]..removeWhere((x) => x['net'] == 0 && x['tax'] == 0);
  }
  return ReturnPlan(
    full: full,
    items: out,
    subtotal: r(b.sub - a.sub),
    discount: r(b.disc - a.disc),
    tax: r(b.tax - a.tax),
    total: r(b.total - a.total),
    insurer: r(b.ins - a.ins),
    unpaid: r(b.unpaid - a.unpaid),
    back: r(b.back - a.back),
    tenders: back,
    taxRate: perItem ? _n(sale['taxRate']) : null,
    taxBreakdown: vat,
  );
}

/// The stored return (a credit note) from a plan: negative quantities and money. The caller adds id, number, date,
/// cashier (who made the return) and branchId.
Rec returnRecord(Rec sale, ReturnPlan plan, {String reason = '', String? approvedBy}) {
  Object? neg(double x) => x != 0 ? _out(-x) : 0;
  final split = isSplit(sale) || plan.tenders.length > 1;
  final ins = sale['insurance'];
  return {
    'returnOf': sale['id'],
    'returnOfNumber': sale['number'],
    'type': '${sale['type'] ?? ''}'.isEmpty ? 'retail' : sale['type'],
    if (sale.containsKey('customerId')) 'customerId': sale['customerId'],
    if (sale.containsKey('customerName')) 'customerName': sale['customerName'],
    'items': plan.items,
    'subtotal': neg(plan.subtotal),
    'discount': neg(plan.discount),
    'tax': neg(plan.tax),
    'total': neg(plan.total),
    if (plan.taxBreakdown != null) 'taxRate': _out(plan.taxRate ?? 0),
    if (plan.taxBreakdown != null) 'taxBreakdown': [for (final x in plan.taxBreakdown!) {...x, 'net': neg(_n(x['net'])), 'tax': neg(_n(x['tax']))}],
    'paid': neg(plan.back),
    'tendered': neg(plan.back),
    'payment': split ? splitPayment : sale['payment'],
    if (split)
      'payments': [
        for (final t in plan.tenders) {'method': t.method, 'type': t.type, 'amount': neg(t.amount), if (t.bankId != null) 'bankId': t.bankId},
        if (plan.unpaid != 0) {'method': 'Credit', 'type': 'credit', 'amount': neg(plan.unpaid)},
      ],
    if ((plan.tenders.isNotEmpty ? plan.tenders.first.bankId : null) ?? sale['bankId'] case final Object bank) 'bankId': bank,
    if (ins is Map) 'insurance': {...ins.cast<String, Object?>(), 'share': neg(plan.insurer)},
    'status': 'completed',
    if (reason.isNotEmpty) 'refundReason': reason.length > 240 ? reason.substring(0, 240) : reason,
    if (approvedBy != null && approvedBy.isNotEmpty) 'refundApprovedBy': approvedBy,
  };
}

/// The cloud's check of a return: against the sale it returns and that sale's other returns. Nothing is refused (as
/// for every sale check): an owner looks at what is listed. → [{kind, detail, amount}]
List<Rec> returnFindings(Rec ret, Rec? sale, [List<Rec> others = const []]) {
  final out = <Rec>[];
  String money(Object? n) => _commas(_n(n).roundToDouble());
  final amount = _n(ret['total']).abs();
  if (sale == null) return [{'kind': 'return', 'detail': 'A return of ${'${ret['returnOfNumber'] ?? ''}'.isEmpty ? 'a sale' : ret['returnOfNumber']} the cloud doesn\'t have', 'amount': _out(amount)}];
  if (sale['status'] == 'refunded') out.add({'kind': 'return', 'detail': '${sale['number']} was refunded in full and also has this return', 'amount': _out(amount)});
  final items = _items(ret);
  if (items.any((i) => !(_n(i['qty']) < 0)) || _n(ret['total']) > 0 || _n(ret['paid']) > 0) {
    out.add({'kind': 'return', 'detail': 'A return with a quantity or amount that is not negative', 'amount': _out(amount)});
  }
  final all = [...others.where((o) => o['id'] != ret['id']), ret];
  final sold = _items(sale);
  for (final e in returnedByLine(all).entries) {
    final i = e.key >= 0 && e.key < sold.length ? sold[e.key] : null;
    if (i == null) {
      out.add({'kind': 'return', 'detail': 'A returned line that ${sale['number']} doesn\'t have', 'amount': _out(amount)});
      continue;
    }
    if (e.value > _n(i['qty']) + 1e-6) {
      out.add({'kind': 'return', 'detail': '${i['name']}: ${_jsNum((e.value * 100).roundToDouble() / 100)} returned of ${sale['number']}, but ${_jsNum(_n(i['qty']))} were sold', 'amount': _out(amount)});
    }
  }
  for (final i in items) {
    final line = i['line'];
    final s = line is num && line.toInt() >= 0 && line.toInt() < sold.length ? sold[line.toInt()] : null;
    if (s != null && ('${s['id']}' != '${i['id']}' || (_n(s['price']) - _n(i['price'])).abs() > 0.005)) {
      out.add({'kind': 'return', 'detail': '${'${i['name'] ?? ''}'.isEmpty ? i['id'] : i['name']}: returned at ${money(i['price'])}, sold at ${money(s['price'])} as ${s['name']}', 'amount': _out(amount)});
    }
  }
  final back = all.fold<double>(0, (a, o) => a - _n(o['paid']));
  final took = _n(sale['paid'] ?? sale['total']);
  if (back > took + 1) out.add({'kind': 'return', 'detail': '${money(back)} paid back on returns of ${sale['number']}, which took ${money(took)}', 'amount': _out(back - took)});
  return out;
}

String _jsNum(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';

String _commas(double v) {
  final neg = v < 0;
  final s = v.abs().toInt().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '${neg ? '-' : ''}$b';
}
