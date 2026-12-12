// How a sale was paid (RxPOS 1.25 split tender, src/tenders.ts). Used by the React app, the cloud and this app.
//
// A sale paid one way keeps `payment` (the method's name) and `paid` (what was taken now; the rest is on credit or
// billed to an insurer). A sale paid several ways has `payment: 'Split'` and `payments`: [{method, type, amount,
// bankId}], one per tender. `type` is the method's type (cash, momo, credit, other); a credit part is what the client
// still owes. `paid` is the sum of the other parts. A cash part keeps only what stayed in the drawer (the change is
// already taken off; `tendered` keeps what was given). A return of part of a sale (returns.dart) is a sale record with
// negative amounts and `returnOf`: the same helpers give its tenders as negative amounts.
//
// These work on the stored sale record (Sale.raw), so they read every field the React tills write.

const splitPayment = 'Split';

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
num _out(double v) => v == v.roundToDouble() ? v.toInt() : v;
final _creditName = RegExp(r'^credit$', caseSensitive: false);
final _cashName = RegExp(r'^cash$', caseSensitive: false);

/// One tender of the money taken.
typedef Tender = ({String method, String type, double amount, Object? bankId});

List<Map<String, Object?>> _payments(Map<String, Object?>? s) =>
    [for (final p in (s?['payments'] as List?) ?? const []) if (p is Map) p.cast<String, Object?>()];

bool isSplit(Map<String, Object?>? s) => _payments(s).isNotEmpty;

/// A return of part of a sale (returns.dart).
bool isReturn(Map<String, Object?>? s) => '${s?['returnOf'] ?? ''}'.isNotEmpty;

/// The money taken, per tender. Credit parts are left out (owed, not paid). A one-method sale: its `paid` under its
/// method; a credit sale's "paid now" is taken in cash at the till.
List<Tender> tendersOf(Map<String, Object?>? s) {
  if (s == null) return const [];
  if (isSplit(s)) {
    return [
      for (final p in _payments(s))
        if (p['type'] != 'credit' && _n(p['amount']) != 0)
          (
            method: '${p['method'] ?? ''}'.isEmpty ? 'Other' : '${p['method']}',
            type: '${p['type'] ?? ''}'.isNotEmpty ? '${p['type']}' : (_cashName.hasMatch('${p['method'] ?? ''}') ? 'cash' : 'other'),
            amount: _n(p['amount']),
            bankId: p['bankId'] ?? s['bankId'],
          ),
    ];
  }
  final paid = _n(s['paid'] ?? s['total']);
  if (paid == 0) return const [];
  final method = '${s['payment'] ?? ''}'.isEmpty ? 'Cash' : '${s['payment']}';
  final credit = _creditName.hasMatch(method);
  return [(method: credit ? 'Cash' : method, type: credit || _cashName.hasMatch(method) ? 'cash' : 'other', amount: paid, bankId: s['bankId'])];
}

/// Cash taken into the drawer by this sale (negative for a return paid back in cash).
double cashOf(Map<String, Object?>? s) => tendersOf(s).where((t) => t.type == 'cash').fold(0, (a, t) => a + t.amount);

/// The money taken per method.
Map<String, double> byMethod(Iterable<Map<String, Object?>?> sales) {
  final m = <String, double>{};
  for (final s in sales) {
    for (final t in tendersOf(s)) {
      m[t.method] = (m[t.method] ?? 0) + t.amount;
    }
  }
  return m;
}

/// The sale's total shared out by method, for reports: a one-method sale all under its method; a split sale under each
/// part (credit included), and the insurer's share under its name.
List<(String, double)> totalByMethod(Map<String, Object?>? s) {
  if (!isSplit(s)) return [('${s?['payment'] ?? ''}'.isEmpty ? 'Cash' : '${s!['payment']}', _n(s?['total']))];
  final out = <String, double>{};
  for (final p in _payments(s)) {
    final k = '${p['method'] ?? ''}'.isEmpty ? 'Other' : '${p['method']}';
    out[k] = (out[k] ?? 0) + _n(p['amount']);
  }
  final rest = _n(s!['total']) - _payments(s).fold<double>(0, (a, p) => a + _n(p['amount']));
  if (rest.abs() > 0.005) {
    final ins = s['insurance'];
    final k = ins is Map && '${ins['insurer'] ?? ''}'.isNotEmpty ? '${ins['insurer']}' : 'Insurance';
    out[k] = (out[k] ?? 0) + rest;
  }
  return [for (final e in out.entries) (e.key, e.value)];
}

/// "Cash + Card" for a split sale, else its method.
String payLabel(Map<String, Object?>? s) =>
    isSplit(s) ? {for (final p in _payments(s)) '${p['method'] ?? ''}'}.join(' + ') : '${s?['payment'] ?? ''}';

/// Does this sale use this method (a split sale is found under each of its methods)?
bool paidWith(Map<String, Object?>? s, String method) =>
    isSplit(s) ? _payments(s).any((p) => p['method'] == method) : s?['payment'] == method;

/// The tenders of a split payment at the till, checked.
class Settled {
  const Settled({required this.ok, this.error, this.payments = const [], this.paid = 0, this.tendered = 0, this.change = 0, this.credit = 0});
  final bool ok;
  final String? error;
  final List<Map<String, Object?>> payments;
  final double paid, tendered, change, credit;

  Map<String, Object?> toJson() => {
        'ok': ok,
        if (error != null) 'error': error,
        'payments': payments,
        'paid': _out(paid),
        'tendered': _out(tendered),
        'change': _out(change),
        'credit': _out(credit),
      };
}

/// [parts]: [{method, type, amount, bankId?, ref?}] as typed (amount may be '' or text). [due]: what the client pays
/// now (after the insurer's share). Only cash can be over-paid (the change comes from it); every other part is taken
/// exactly. A credit part needs a registered client (the caller checks that). [fmt]: money text.
Settled settleSplit(List<Map<String, Object?>>? parts, num due, {int decimals = 0, String Function(num) fmt = _plain}) {
  var f = 1.0;
  for (var i = 0; i < (decimals < 0 ? 0 : decimals); i++) {
    f *= 10;
  }
  double r(Object? x) => (_n(x) * f).roundToDouble() / f;
  final list = [for (final p in parts ?? const <Map<String, Object?>>[]) {...p, 'amount': r(p['amount'])}]..removeWhere((p) => p['amount'] == 0.0);
  Settled fail(String error) => Settled(ok: false, error: error);
  if (list.any((p) => (p['amount']! as double) < 0)) return fail('A part of the payment is less than 0');
  if (list.length < 2) return fail('Enter at least two parts, or choose one payment method');
  double amt(Map<String, Object?> p) => p['amount']! as double;
  final given = r(list.fold<double>(0, (a, p) => a + amt(p)));
  final cashGiven = r(list.where((p) => p['type'] == 'cash').fold<double>(0, (a, p) => a + amt(p)));
  final target = r(due);
  if (given < target - 0.5 / f) return fail('${fmt(_out(r(target - given)))} still to pay');
  final change = r(given - target);
  if (change > 0 && change > cashGiven + 1e-9) return fail('Only cash can be more than what is due (the change comes from it)');
  // the change comes off the cash parts, last cash part first
  var left = change;
  final taken = <Map<String, Object?>>[];
  for (final p in list.reversed) {
    if (p['type'] != 'cash' || !(left > 0)) {
      taken.add(p);
      continue;
    }
    final off = left < amt(p) ? left : amt(p);
    left = r(left - off);
    taken.add({...p, 'amount': r(amt(p) - off)});
  }
  final payments = [
    for (final p in taken.reversed)
      if (amt(p) > 0)
        <String, Object?>{
          'method': p['method'],
          'type': '${p['type'] ?? ''}'.isEmpty ? 'other' : p['type'],
          'amount': _out(amt(p)),
          if (p['type'] != 'credit' && p['bankId'] != null) 'bankId': p['bankId'],
          if ('${p['ref'] ?? ''}'.isNotEmpty) 'ref': '${p['ref']}'.length > 60 ? '${p['ref']}'.substring(0, 60) : '${p['ref']}',
        },
  ];
  final credit = r(payments.where((p) => p['type'] == 'credit').fold<double>(0, (a, p) => a + _n(p['amount'])));
  final paid = r(target - credit);
  return Settled(ok: true, payments: payments, paid: paid, tendered: r(paid + change), change: change, credit: credit);
}

String _plain(num n) => '$n';
