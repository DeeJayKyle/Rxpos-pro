import 'dart:math';

import 'audit.dart';
import 'catalog.dart' show productRecord;
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show Session;
import 'stock.dart' show StockRefused;

enum LabelSize {
  small('38 × 25 mm', 38, 25),
  medium('50 × 30 mm', 50, 30),
  large('60 × 40 mm', 60, 40),
  sheet('A4 sheet, 21 a page', 70, 42.3);

  const LabelSize(this.title, this.widthMm, this.heightMm);
  final String title;
  final double widthMm;
  final double heightMm;
}

class LabelOptions {
  const LabelOptions({this.size = LabelSize.medium, this.price = true, this.expiry = false, this.pharmacy = true});
  final LabelSize size;
  final bool price;
  final bool expiry;
  final bool pharmacy;
}

/// One medicine to label, and how many copies.
class LabelItem {
  const LabelItem({required this.productId, required this.name, required this.unit, required this.price, required this.barcode,
    required this.expiry, this.copies = 1});
  final String productId;
  final String name;
  final String unit;
  final int price;
  final String? barcode;
  final String? expiry; // the batch that sells next, YYYY-MM-DD
  final int copies;
  LabelItem withCopies(int n) =>
      LabelItem(productId: productId, name: name, unit: unit, price: price, barcode: barcode, expiry: expiry, copies: n);
}

/// The check digit that ends an EAN-13 barcode, from its first 12 digits.
int ean13Check(String twelve) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = twelve.codeUnitAt(i) - 48;
    sum += i.isEven ? d : d * 3;
  }
  return (10 - sum % 10) % 10;
}

bool isEan13(String code) => RegExp(r'^\d{13}$').hasMatch(code) && ean13Check(code.substring(0, 12)) == code.codeUnitAt(12) - 48;

/// Shelf labels: name, price, the next expiry and a barcode. A medicine with no barcode gets one made for it, in the
/// 20 to 29 range kept for a shop's own codes, so it can be scanned at the till.
class ShelfLabels {
  ShelfLabels(this.db, {Random? random}) : _random = random ?? Random.secure();
  final AppDatabase db;
  final Random _random;

  LabelItem? item(String productId, {required String today, int copies = 1}) {
    final r = db.select('''
      SELECT p.id, p.name, p.unit, p.retail_price, p.barcode,
        (SELECT MIN(expiry) FROM batch WHERE product_id = p.id AND qty > 0 AND (expiry IS NULL OR expiry >= ?)) AS expiry
      FROM product p WHERE p.id = ?''', [today, productId]);
    if (r.isEmpty) return null;
    final x = r.first;
    return LabelItem(productId: x['id']! as String, name: x['name']! as String, unit: x['unit']! as String,
        price: x['retail_price']! as int, barcode: x['barcode'] as String?, expiry: x['expiry'] as String?, copies: copies);
  }

  /// Medicines with stock that has not expired, by name, at most [limit].
  List<String> inStock({required String today, int limit = 60}) => [
        for (final r in db.select('''
          SELECT p.id FROM product p WHERE p.active = 1 AND EXISTS (
            SELECT 1 FROM batch b WHERE b.product_id = p.id AND b.qty > 0 AND (b.expiry IS NULL OR b.expiry >= ?))
          ORDER BY p.name COLLATE NOCASE LIMIT ?''', [today, limit]))
          r['id']! as String,
      ];

  /// Makes and saves a barcode for each medicine in [productIds] that has none. Returns how many were made.
  int makeBarcodes(Session session, Iterable<String> productIds, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final missing = [
      for (final id in productIds.toSet())
        if (db.select("SELECT 1 FROM product WHERE id = ? AND (barcode IS NULL OR barcode = '')", [id]).isNotEmpty) id,
    ];
    if (missing.isEmpty) return 0;
    if (!session.can('stock_edit')) throw StockRefused('Only someone who may change medicines can give them barcodes');
    return db.transaction(() {
      for (final id in missing) {
        String code;
        do {
          final twelve = '2${_random.nextInt(10)}${List.generate(10, (_) => _random.nextInt(10)).join()}';
          code = '$twelve${ean13Check(twelve)}';
        } while (db.select('SELECT 1 FROM product WHERE barcode = ?', [code]).isNotEmpty);
        db.execute('UPDATE product SET barcode = ?, updated_at = ? WHERE id = ?', [code, t.millisecondsSinceEpoch, id]);
        final name = db.select('SELECT name FROM product WHERE id = ?', [id]).first['name']! as String;
        audit(db, userId: session.userId, action: 'barcode_made', summary: 'Barcode $code made for $name', entity: 'product', entityId: id, now: t);
        recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
      }
      return missing.length;
    });
  }
}
