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

/// How a label is laid out: the price big to read across the shop, the name big, or a scannable barcode.
enum LabelLayout {
  price('Price large'),
  name('Name large'),
  barcode('With barcode');

  const LabelLayout(this.title);
  final String title;
}

class LabelOptions {
  const LabelOptions({this.size = LabelSize.medium, this.price = true, this.expiry = false, this.pharmacy = true, this.layout = LabelLayout.barcode});
  final LabelSize size;
  final bool price;
  final bool expiry;
  final bool pharmacy;
  final LabelLayout layout;

  LabelOptions copyWith({LabelSize? size, bool? price, bool? expiry, bool? pharmacy, LabelLayout? layout}) => LabelOptions(
      size: size ?? this.size, price: price ?? this.price, expiry: expiry ?? this.expiry, pharmacy: pharmacy ?? this.pharmacy,
      layout: layout ?? this.layout);

  /// The price always shows on a "price large" label.
  bool get showsPrice => price || layout == LabelLayout.price;
  bool get barcode => layout == LabelLayout.barcode;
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

  /// Medicines whose shelf price is out of date: their retail price changed since labels were last printed, or is not
  /// the price on the last label printed for them. Kept to active medicines, by name.
  List<String> priceChanged() {
    final printed = _printed();
    final since = switch (db.setting('labels.last_print')) { final int v => v, _ => 0 };
    final ids = <String>{
      for (final r in db.select('''
        SELECT DISTINCT entity_id FROM audit_log WHERE action = 'price_change' AND entity = 'product' AND at > ? AND summary LIKE 'Price of %'
        ''', [since]))
        r['entity_id']! as String,
      ...printed.keys,
    };
    if (ids.isEmpty) return const [];
    final marks = List.filled(ids.length, '?').join(', ');
    return [
      for (final r in db.select('SELECT id, retail_price FROM product WHERE active = 1 AND id IN ($marks) ORDER BY name COLLATE NOCASE', [...ids]))
        if (printed[r['id']] != r['retail_price']) r['id']! as String,
    ];
  }

  Map<String, int> _printed() => switch (db.setting('labels.printed')) {
        final Map<String, Object?> m => {for (final e in m.entries) if (e.value is int) e.key: e.value! as int},
        _ => {},
      };

  /// Remembers the price on each label just printed, and when, so [priceChanged] knows what is up to date.
  void markPrinted(Iterable<LabelItem> items, DateTime at) {
    db.setSetting('labels.printed', {..._printed(), for (final i in items) i.productId: i.price});
    db.setSetting('labels.last_print', at.millisecondsSinceEpoch);
  }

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

/// Type sizes on a label, in points, for its layout and size: the PDF and the on-screen preview both use these, so the
/// preview looks like what prints.
class LabelType {
  LabelType(LabelOptions o) : scale = o.size.heightMm / 30, layout = o.layout;
  final double scale;
  final LabelLayout layout;
  double get pharmacy => 5.5 * scale;
  double get name => (layout == LabelLayout.name ? 11 : layout == LabelLayout.price ? 7 : 8) * scale;
  double get price => (layout == LabelLayout.price ? 17 : 9) * scale;
  double get per => (layout == LabelLayout.price ? 6.5 : 5.5) * scale;
  double get small => 5.5 * scale;
  static const paddingMm = 1.6;
  static const barcodeShare = 0.34; // of the label's height

  /// "Exp 08/27" from "2027-08-31".
  static String expiry(String day) => 'Exp ${day.substring(5, 7)}/${day.substring(2, 4)}';
}
