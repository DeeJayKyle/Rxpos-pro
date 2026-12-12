// VAT per item (src/tax.ts, RxPOS 1.38): each medicine has a tax category, each sale line is taxed by its own
// category and the sale keeps a breakdown by category, so exempt medicines carry no VAT while sundries carry the
// standard rate. The categories follow URA EFRIS's: standard "01", zero-rated "02", exempt "03". A pharmacy that is not
// VAT-registered keeps its VAT rate at 0: nothing is charged, the categories are still kept.
//
// Money rules as in money.dart: each line rounds to the currency's precision, and the receipt discount is shared over
// the lines in proportion to their value (any remainder on the largest line) before tax.
import 'money.dart';

typedef TaxCategory = ({String id, String label, String short, String efris});

const taxCategories = <TaxCategory>[
  (id: 'standard', label: 'Standard rate', short: 'S', efris: '01'),
  (id: 'zero', label: 'Zero-rated (0%)', short: 'Z', efris: '02'),
  (id: 'exempt', label: 'Exempt', short: 'E', efris: '03'),
];

TaxCategory? taxCategory(Object? id) => taxCategories.where((c) => c.id == id).firstOrNull;
bool isTaxCategory(Object? id) => taxCategory(id) != null;

double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// The VAT rate (%) a category carries, given the pharmacy's standard rate.
double rateOf(Object? category, num standardRate) => category == 'standard' ? standardRate.toDouble() : 0;

/// A medicine's tax category: its own, else the pharmacy's default for medicines not yet classified ("standard" until
/// the pharmacy chooses otherwise, so no sale's total changes until someone classifies the medicines).
String categoryOf(Map<String, Object?>? product, [Map<String, Object?> settings = const {}]) => isTaxCategory(product?['taxCategory'])
    ? '${product!['taxCategory']}'
    : isTaxCategory(settings['defaultTaxCategory'])
        ? '${settings['defaultTaxCategory']}'
        : 'standard';

/// Category labels for a choice, with the rate a standard-rate item pays.
List<({String value, String label})> categoryOptions(num standardRate) => [
      for (final c in taxCategories) (value: c.id, label: c.id == 'standard' ? '${c.label} (${_num(standardRate)}%)' : c.label),
    ];

String _num(num n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';

/// The receipt discount shared over the line nets in proportion, to the unit; the remainder goes on the largest line.
List<double> shareDiscount(List<double> nets, num discount, [int decimals = 0]) {
  final total = nets.fold<double>(0, (a, n) => a + n);
  final d = [0.0, [discount.toDouble(), total].reduce((a, b) => a < b ? a : b)].reduce((a, b) => a > b ? a : b);
  if (d == 0 || total == 0) return [for (final _ in nets) 0.0];
  final shares = [for (final n in nets) round(d * n / total, decimals)];
  final rest = round(d - shares.fold<double>(0, (a, s) => a + s), decimals);
  if (rest != 0) {
    var big = 0;
    for (var k = 1; k < nets.length; k++) {
      if (nets[k] > nets[big]) big = k;
    }
    shares[big] = round(shares[big] + rest, decimals);
  }
  return shares;
}

/// One VAT row of a sale: {category, efris, rate, net, tax} (category null: a sale from before per-item VAT).
typedef VatRow = Map<String, Object?>;

/// VAT for a sale, line by line. [lines]: {price, qty, discount?, taxCategory}. Returns each line's category, taxable
/// value after its share of the discount and VAT; the sale's VAT (the sum of the lines'); and one breakdown row per
/// category present, in the order of [taxCategories]. VAT is added to the price: total = subtotal − discount + tax.
({List<({String taxCategory, double taxable, double tax})> lines, double tax, List<VatRow> breakdown}) saleTax(
  List<Map<String, Object?>>? lines, {
  num discount = 0,
  num standardRate = 0,
  int decimals = 0,
}) {
  final list = lines ?? const [];
  final nets = [for (final l in list) lineTotal(price: _n(l['price']), qty: _n(l['qty']), discount: _n(l['discount']), decimals: decimals)];
  final shares = shareDiscount(nets, discount, decimals);
  final out = [
    for (var k = 0; k < list.length; k++)
      () {
        final category = isTaxCategory(list[k]['taxCategory']) ? '${list[k]['taxCategory']}' : 'standard';
        final taxable = round(nets[k] - shares[k], decimals);
        final rate = rateOf(category, standardRate);
        return (taxCategory: category, taxable: taxable, tax: rate != 0 ? round(taxable * rate / 100, decimals) : 0.0);
      }(),
  ];
  final rows = <String, VatRow>{};
  for (final l in out) {
    final r = rows[l.taxCategory] ??= {'category': l.taxCategory, 'efris': taxCategory(l.taxCategory)!.efris, 'rate': rateOf(l.taxCategory, standardRate), 'net': 0.0, 'tax': 0.0};
    r['net'] = round(_n(r['net']) + l.taxable, decimals);
    r['tax'] = round(_n(r['tax']) + l.tax, decimals);
  }
  final breakdown = [for (final c in taxCategories) if (rows.containsKey(c.id)) rows[c.id]!];
  return (lines: out, tax: round(breakdown.fold<double>(0, (a, r) => a + _n(r['tax'])), decimals), breakdown: breakdown);
}

List<VatRow> _breakdown(Map<String, Object?>? sale) =>
    [for (final r in (sale?['taxBreakdown'] as List?) ?? const []) if (r is Map) r.cast<String, Object?>()];

/// A sale's VAT by category for receipts and reports. Sales made before per-item VAT show one "not classified" row.
List<VatRow> breakdownOf(Map<String, Object?>? sale) {
  final b = _breakdown(sale);
  if (b.isNotEmpty) return b;
  final net = _n(sale?['subtotal'] ?? sale?['total']) - _n(sale?['discount']);
  return [{'category': null, 'efris': '', 'rate': null, 'net': net, 'tax': _n(sale?['tax'])}];
}

/// Adds up breakdowns across sales ([sign] −1 for refunds): one row per category, older sales last.
List<VatRow> sumBreakdowns(Iterable<(Map<String, Object?>?, num)> entries) {
  final rows = <String, VatRow>{};
  for (final (sale, sign) in entries) {
    for (final r in breakdownOf(sale)) {
      final key = '${r['category'] ?? ''}';
      final t = rows[key] ??= {'category': r['category'], 'efris': r['efris'], 'rate': r['rate'], 'net': 0.0, 'tax': 0.0};
      t['net'] = _n(t['net']) + sign * _n(r['net']);
      t['tax'] = _n(t['tax']) + sign * _n(r['tax']);
    }
  }
  return [for (final c in taxCategories) if (rows.containsKey(c.id)) rows[c.id]!, if (rows.containsKey('')) rows['']!];
}

/// One row's words: "VAT 18% (standard)", "Zero-rated", "Exempt", "Not classified (before per-item VAT)".
String breakdownLabel(VatRow r) => r['category'] == 'standard'
    ? 'VAT ${_num(_n(r['rate']))}% (standard)'
    : r['category'] != null
        ? taxCategory(r['category'])!.label.replaceAll(RegExp(r' \(0%\)$'), '')
        : 'Not classified (before per-item VAT)';

/// A receipt shows VAT by category once the sale was made with per-item VAT by a VAT-registered pharmacy.
bool showsVat(Map<String, Object?>? sale) => _breakdown(sale).isNotEmpty && _n(sale?['taxRate']) > 0;

/// The letter printed beside a receipt line (S, Z, E), keyed to the VAT summary under the total.
String lineMark(Map<String, Object?>? sale, Map<String, Object?>? item) =>
    showsVat(sale) && isTaxCategory(item?['taxCategory']) ? taxCategory(item!['taxCategory'])!.short : '';

/// The receipt's VAT lines: (label, amount) per category, then the total VAT; older sales keep their one "Tax" line.
List<(String, String)> receiptVatRows(Map<String, Object?>? sale, String Function(num) fmt) {
  if (!showsVat(sale)) return _n(sale?['tax']) > 0 ? [('Tax', fmt(_n(sale!['tax'])))] : const [];
  return [
    for (final r in _breakdown(sale)) ('${taxCategory(r['category'])?.short ?? ''} ${breakdownLabel(r)} on ${fmt(_n(r['net']))}'.trim(), fmt(_n(r['tax']))),
    ('Total VAT', fmt(_n(sale!['tax']))),
  ];
}
