// Packs (strip, box, bottle…), ported from src/packs.js. Stock is always counted in the medicine's smallest unit.
import '../entities/product.dart';
import '../entities/settings.dart';

/// A medicine's real packs (named, more than one unit).
List<Pack> packsOf(Product p) => p.packs.where((k) => k.name.isNotEmpty && k.size > 1).toList();

/// "The pack": the medicine's largest pack (a box of 100 rather than a strip of 10).
Pack? mainPack(Product p) {
  Pack? best;
  for (final k in packsOf(p)) {
    if (best == null || k.size > best.size) best = k;
  }
  return best;
}

bool receiveInPacks(PharmacySettings s) => s.receiveUnit == 'pack';

bool sellInPacks(PharmacySettings s, {required bool wholesale}) =>
    (wholesale ? s.sellUnitWholesale : s.sellUnitRetail) == 'pack';

/// Price of one pack: its own retail or wholesale price if set, else the unit price × units in the pack.
double packPrice(Pack k, double unitPrice, {required bool wholesale}) {
  final own = wholesale ? k.wholesale : k.price;
  return own > 0 ? own : unitPrice * k.size;
}

// ---------- Selling units set per medicine (RxPOS 1.22, src/packs.ts) ----------
// The admin sets, per medicine (Medicine list → Selling units), which units the till may sell it by: a single tablet
// (the stock unit), a pair, a half strip, a strip, a box… each a pack of a number of stock units with its own retail and
// wholesale price. Two more fields on the medicine:
//   sellAs  the unit the till starts a line on: '' = one stock unit, a pack's name, absent = the Settings default
//   loose   false = never sold as single stock units; absent/true = may be

/// May the till sell single stock units of [p]?
bool soldLoose(Product p) => p.raw['loose'] != false;

/// The pack a new till line starts on (null = a single stock unit), and only one the stock ([stock]) can fill.
Pack? startPack(Product p, PharmacySettings settings, {required bool wholesale, required double stock}) {
  final list = packsOf(p);
  bool fits(Pack? k) => k != null && k.size <= stock;
  Pack? k;
  final sellAs = p.raw['sellAs'];
  if (sellAs != null) {
    k = '$sellAs'.isEmpty ? null : list.where((x) => x.name == '$sellAs').firstOrNull;
  } else {
    k = sellInPacks(settings, wholesale: wholesale) ? mainPack(p) : null;
  }
  if (k != null && !fits(k)) k = null;
  // not sold loose: the smallest pack the stock can fill
  if (k == null && !soldLoose(p)) k = (list.where(fits).toList()..sort((a, b) => a.size.compareTo(b.size))).firstOrNull;
  return k;
}

/// Ready-made selling units for the editor, sized from the medicine's strip (size null when it has none yet).
List<({String name, int? size, String note})> unitPresets(Product p) {
  final strip = packsOf(p).where((k) => RegExp(r'^strip$', caseSensitive: false).hasMatch(k.name)).firstOrNull?.size;
  final s = (strip ?? 0).round();
  return [
    (name: 'Pair', size: 2, note: ''),
    (name: 'Half strip', size: s > 0 && s % 2 == 0 ? s ~/ 2 : null, note: s > 0 && s % 2 == 1 ? 'A strip of $s has no whole half' : ''),
    (name: 'Strip', size: s > 0 ? s : 10, note: ''),
    (name: 'Box', size: s > 0 ? s * 10 : 100, note: ''),
  ];
}

// ---------- Changing the unit of issue (stock unit) ----------
// Choosing "Tablet" instead of "Box" in the medicine form would only rename the unit: 5 boxes would read as 5 tablets
// at the box price. The change is made with a factor (1 old unit = factor new units): every batch's stock is multiplied
// by a "Unit change" movement, prices and cost are divided, the reorder level and pack sizes multiplied, the old unit
// is kept as a pack (its price as before), and the change is recorded on the medicine (unitChanges) so that sales and
// movements from before it are counted in the new unit in reports and refunds.
const unitChangeType = 'Unit change';

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
num _out(double v) => v == v.roundToDouble() ? v.toInt() : v;

/// Multiply a quantity recorded at [date] into the medicine's unit of today (1 when it never changed after [date]).
double unitScaleAt(Product? p, Object? date) {
  var f = 1.0;
  for (final c in (p?.raw['unitChanges'] as List?) ?? const []) {
    if (c is Map && '${date ?? ''}'.compareTo('${c['at'] ?? ''}') < 0 && _n(c['factor']) > 0) f *= _n(c['factor']);
  }
  return f;
}

/// Has the unit changed since [date] (a sale from before it can't be edited line by line)?
bool unitChangedSince(Product? p, Object? date) => unitScaleAt(p, date) != 1;

class UnitChangeProblem implements Exception {
  UnitChangeProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The medicine after the change, the movements that rescale its stock and the batches with their cost divided. Pure.
/// [rec]: the stored medicine · [to]: the new unit's name · [factor]: whole number ≥ 2 · [lots]: every batch with stock,
/// any branch (batchId null = stock from before batches) · [batches]: the medicine's batch records · [at]: ISO time.
({Map<String, Object?> product, List<Map<String, Object?>> moves, List<Map<String, Object?>> batches}) unitChange(
  Map<String, Object?> rec, {
  required String to,
  required num factor,
  List<({String? branchId, String? batchId, double qty})> lots = const [],
  List<Map<String, Object?>> batches = const [],
  required String at,
  String by = '',
  int decimals = 0,
}) {
  final f = factor.toDouble();
  if (f != f.roundToDouble() || f < 2) throw UnitChangeProblem('The factor is a whole number, 2 or more (1 old unit = how many new ones)');
  final name = to.trim();
  final from = '${rec['unit'] ?? ''}'.isEmpty ? 'Unit' : '${rec['unit']}';
  if (name.isEmpty) throw UnitChangeProblem('Name the new unit');
  if (name.toLowerCase() == from.toLowerCase()) throw UnitChangeProblem('It is already counted in ${from}s');
  final k10 = _pow10(decimals < 0 ? 0 : decimals);
  double r(double x) => (x * k10).roundToDouble() / k10;
  Object? money(Object? x) => _n(x) > 0 ? _out(r(_n(x) / f)) : x;
  double cost4(Object? x) => (_n(x) / f * 10000).roundToDouble() / 10000;
  final packs = <Map<String, Object?>>[
    for (final k in (rec['packs'] as List?) ?? const [])
      if (k is Map && '${k['name'] ?? ''}'.isNotEmpty && _n(k['size']) > 1) {...k.cast<String, Object?>(), 'size': _out(_n(k['size']) * f)},
  ];
  if (!packs.any((k) => '${k['name']}'.toLowerCase() == from.toLowerCase())) {
    packs.add({'name': from, 'size': _out(f), 'price': _n(rec['price']) > 0 ? rec['price'] : null, if (_n(rec['wholesale']) > 0) 'wholesale': rec['wholesale']});
  }
  packs.sort((a, b) => _n(a['size']).compareTo(_n(b['size'])));
  final hasSellAs = rec.containsKey('sellAs') && rec['sellAs'] != null;
  final sellAs = rec['sellAs'] == '' ? from : rec['sellAs'];
  final product = <String, Object?>{
    ...rec,
    'unit': name,
    'price': money(rec['price']),
    'wholesale': money(rec['wholesale']),
    'cost': _n(rec['cost']) > 0 ? _out(cost4(rec['cost'])) : rec['cost'],
    'reorder': _n(rec['reorder']) > 0 ? _out(_n(rec['reorder']) * f) : rec['reorder'],
    'packs': packs,
    if (hasSellAs) 'sellAs': sellAs,
    'unitChanges': [...(rec['unitChanges'] as List?) ?? const [], {'at': at, 'from': from, 'to': name, 'factor': _out(f), 'by': by}],
  };
  final moves = [
    for (final l in lots)
      if (l.qty != 0)
        <String, Object?>{'productId': rec['id'], 'batchId': l.batchId, 'branchId': l.branchId, 'qty': _out(l.qty * (f - 1)), 'type': unitChangeType, 'note': '1 $from = ${_out(f)} $name'},
  ];
  final out = [
    for (final b in batches)
      if (b['productId'] == rec['id'] && _n(b['cost']) > 0) {...b, 'cost': _out(cost4(b['cost']))},
  ];
  return (product: product, moves: moves, batches: out);
}

double _pow10(int d) {
  var k = 1.0;
  for (var i = 0; i < d; i++) {
    k *= 10;
  }
  return k;
}
