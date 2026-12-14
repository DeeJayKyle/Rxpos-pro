import '../core/allocate.dart';
import '../core/money.dart';
import '../state/cart.dart';
import 'database.dart';

/// What the till must ask before a sale is charged: prescription-only medicines (was the prescription checked?),
/// controlled medicines (the register details) and expired stock (sell it, and why?).
class TillChecks {
  TillChecks(this.db);
  final AppDatabase db;

  List<String> _ids(Cart cart) => {
        for (final l in cart.lines)
          if (l.kit == null) l.productId else ...[for (final p in l.kit!.parts) if (p.productId != null) p.productId!],
      }.toList();

  List<String> _names(Cart cart, String where) {
    final ids = _ids(cart);
    if (ids.isEmpty) return const [];
    return [
      for (final r in db.select('SELECT name FROM product WHERE id IN (${List.filled(ids.length, '?').join(', ')}) AND $where ORDER BY name', ids))
        r['name']! as String,
    ];
  }

  /// Prescription-only medicines in the sale that are not controlled (those have the register form instead).
  List<String> rxOnly(Cart cart) => _names(cart, 'rx_only = 1 AND controlled = 0');

  /// Controlled medicines in the sale, kits included.
  List<String> controlled(Cart cart) => _names(cart, 'controlled = 1');

  /// For each medicine that can only be sold in full by taking expired stock: its name and how much of it would be
  /// expired. Only when the pharmacy lets expired stock be sold; kits never take it.
  List<(String name, String amount)> expiredNeeded(Cart cart, String today, Settings settings) {
    if (!settings.allowExpiredSales) return const [];
    final want = <String, (String, String, int)>{};
    for (final l in cart.lines) {
      if (l.kit != null) continue;
      final w = want[l.productId];
      want[l.productId] = (l.name, l.baseUnit, (w?.$3 ?? 0) + l.units);
    }
    final out = <(String, String)>[];
    for (final MapEntry(key: id, value: (name, unit, need)) in want.entries) {
      var inDate = 0, expired = 0;
      for (final r in db.select('SELECT expiry, qty FROM batch WHERE product_id = ? AND qty > 0', [id])) {
        if (isExpired(r['expiry'] as String?, today)) {
          expired += r['qty']! as int;
        } else {
          inDate += r['qty']! as int;
        }
      }
      if (need > inDate && expired > 0) {
        final fromExpired = need - inDate < expired ? need - inDate : expired;
        out.add((name.replaceAll(RegExp(r' \(.*\)$'), ''), units(fromExpired, unit)));
      }
    }
    return out;
  }
}

/// The ID or phone a client has on file, to fill the register form.
String clientPhone(AppDatabase db, String? customerId) {
  if (customerId == null) return '';
  final r = db.select('SELECT phone FROM customer WHERE id = ?', [customerId]);
  return r.isEmpty ? '' : (r.first['phone'] as String? ?? '');
}
