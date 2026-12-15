import 'audit.dart';
import 'database.dart';

/// RxPOS's "Restore default settings": receipt, stock, message, alert and payment-method settings go back to their
/// defaults, on every till. Kept: the pharmacy's details (address, phone, TIN, bank and mobile money on A4 papers, the
/// logo), VAT registration, this till's own printer, cloud, RxPOS link and backups, the menu, looks and staff roles.
/// Sales, stock and records are not touched.
bool restorableSetting(String key) {
  const exact = {
    'receipt.footer', 'receipt.show_cashier', 'receipt.qr', 'receipt.batches', 'a4.terms',
    'till.print_receipt', 'till.open_drawer', 'till.quick_cash', 'till.client_capture', 'till.client_required',
  };
  const prefixes = [
    'display.', 'lock.', 'loyalty.', 'order.', 'pay.', 'price.', 'refund.', 'remind.', 'reports.', 'sell.', 'shift.',
    'staff.', 'stock.', 'storage.',
  ];
  const kept = {'order.levels_at', 'stock.formulations', 'stock.delivery_drafts'};
  if (kept.contains(key)) return false;
  return exact.contains(key) || prefixes.any(key.startsWith);
}

/// Sets each restorable setting back to its default (an empty value, which every reader takes as its default) and
/// says how many changed. Shared settings reach the other tills like any change.
int restoreDefaultSettings(AppDatabase db, {required String? userId, required DateTime now}) {
  var n = 0;
  db.transaction(() {
    for (final r in db.select("SELECT key, value FROM setting WHERE value <> 'null' ORDER BY key")) {
      final key = r['key']! as String;
      if (!restorableSetting(key)) continue;
      db.setSetting(key, null);
      n++;
    }
    audit(db, userId: userId, action: 'settings_change', summary: 'Settings restored to defaults ($n changed)', now: now);
  });
  return n;
}
