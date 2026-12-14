import 'database.dart';

/// A medicine worth showing on the client's screen while no sale is open, and why.
class Featured {
  const Featured(this.name, this.detail, this.price, this.why);
  final String name;
  final String detail; // generic name and form
  final int price;
  final String why; // Sell first, Good value, Available now
}

/// The "shop window" on the client's screen (as in the RxPOS apps): medicines in stock to recommend, short expiry
/// first, then those with a good margin, then the rest by price. Prescription-only and controlled medicines are never
/// shown to clients, nor anything without a price or stock (or only stock past its expiry).
List<Featured> shopWindow(AppDatabase db, String today, {int warnDays = 90, int limit = 12}) {
  final soon = DateTime.parse(today).add(Duration(days: warnDays)).toIso8601String().substring(0, 10);
  final rows = db.select('''
    SELECT p.id, p.name, p.generic, p.form, p.retail_price AS price, p.cost, SUM(b.qty) AS stock, MIN(b.expiry) AS first_expiry
    FROM product p JOIN batch b ON b.product_id = p.id AND b.qty > 0 AND (b.expiry IS NULL OR b.expiry >= ?)
    WHERE p.active = 1 AND p.rx_only = 0 AND p.controlled = 0 AND p.is_kit = 0 AND p.retail_price > 0
    GROUP BY p.id HAVING stock > 0''', [today]);
  String detail(Map<String, Object?> r) => [
        if ('${r['generic'] ?? ''}'.isNotEmpty && '${r['generic']}'.toLowerCase() != '${r['name']}'.toLowerCase()) '${r['generic']}',
        if ('${r['form'] ?? ''}'.isNotEmpty) '${r['form']}',
      ].join(' · ');
  double margin(Map<String, Object?> r) {
    final price = r['price']! as int, cost = r['cost']! as int;
    return price > 0 && cost > 0 ? (price - cost) / price : 0;
  }

  final shortExpiry = rows.where((r) => r['first_expiry'] != null && (r['first_expiry']! as String).compareTo(soon) <= 0).toList()
    ..sort((a, b) => (a['first_expiry']! as String).compareTo(b['first_expiry']! as String));
  final goodValue = rows.where((r) => margin(r) >= 0.25).toList()..sort((a, b) => margin(b).compareTo(margin(a)));
  final byPrice = [...rows]..sort((a, b) => (b['price']! as int).compareTo(a['price']! as int));
  final lists = [
    for (final r in shortExpiry.take(10)) (r, 'Sell first'),
    for (final r in goodValue.take(10)) (r, 'Good value'),
    for (final r in byPrice.take(8)) (r, 'Available now'),
  ];
  // Mixed: one from each list in turn, each medicine once.
  final split = [
    [for (final x in lists) if (x.$2 == 'Sell first') x],
    [for (final x in lists) if (x.$2 == 'Good value') x],
    [for (final x in lists) if (x.$2 == 'Available now') x],
  ];
  final seen = <String>{};
  final out = <Featured>[];
  for (var i = 0; i < 10 && out.length < limit; i++) {
    for (final l in split) {
      if (i < l.length && out.length < limit && seen.add(l[i].$1['id']! as String)) {
        final r = l[i].$1;
        // To a client "Sell first" means nothing: it shows as on offer now.
        out.add(Featured(r['name']! as String, detail(r), r['price']! as int, l[i].$2 == 'Sell first' ? 'In stock now' : l[i].$2));
      }
    }
  }
  return out;
}
