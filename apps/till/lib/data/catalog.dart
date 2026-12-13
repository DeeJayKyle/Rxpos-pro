import 'database.dart';

enum PriceList { retail, wholesale }

/// A medicine as the till shows it in search results and favourites.
class ProductHit {
  const ProductHit({
    required this.id,
    required this.name,
    required this.form,
    required this.pack,
    required this.unit,
    required this.retailPrice,
    required this.wholesalePrice,
    required this.vatRateBp,
    required this.stock,
    required this.nextExpiry,
    this.barcode,
  });

  final String id;
  final String name;
  final String form;
  final String pack;
  final String unit;
  final int retailPrice;
  final int? wholesalePrice;
  final int vatRateBp;
  final int stock; // sellable: batches that have not expired
  final String? nextExpiry; // the batch the next sale takes from
  final String? barcode;

  int price(PriceList list) => list == PriceList.wholesale ? (wholesalePrice ?? retailPrice) : retailPrice;
  String get detail => [form, pack].where((s) => s.isNotEmpty).join(' · ');
}

class Catalog {
  Catalog(this.db);
  final AppDatabase db;

  static const _columns = '''
    p.id, p.name, p.form, p.pack, p.unit, p.retail_price, p.wholesale_price, p.vat_rate_bp, p.barcode,
    COALESCE((SELECT SUM(b.qty) FROM batch b WHERE b.product_id = p.id
              AND (b.expiry IS NULL OR b.expiry >= ?1)), 0) AS stock,
    (SELECT MIN(b.expiry) FROM batch b WHERE b.product_id = p.id AND b.qty > 0
       AND (b.expiry IS NULL OR b.expiry >= ?1)) AS next_expiry''';

  ProductHit _hit(Map<String, Object?> r) => ProductHit(
        id: r['id']! as String,
        name: r['name']! as String,
        form: r['form']! as String,
        pack: r['pack']! as String,
        unit: r['unit']! as String,
        retailPrice: r['retail_price']! as int,
        wholesalePrice: r['wholesale_price'] as int?,
        vatRateBp: r['vat_rate_bp']! as int,
        stock: r['stock']! as int,
        nextExpiry: r['next_expiry'] as String?,
        barcode: r['barcode'] as String?,
      );

  /// The FTS5 query for what was typed: every word must start a word in the name, generic name or barcode.
  static String? matchExpression(String typed) {
    final words = typed.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return null;
    return words.map((w) => '"$w"*').join(' ');
  }

  /// Medicines matching [typed], those in stock first. An exact barcode comes back alone.
  List<ProductHit> search(String typed, String today, {int limit = 30}) {
    final t = typed.trim();
    if (t.isEmpty) return const [];
    if (RegExp(r'^\d{6,}$').hasMatch(t)) {
      final exact = db.select('SELECT $_columns FROM product p WHERE p.barcode = ?2 AND p.active = 1', [today, t]);
      if (exact.isNotEmpty) return [_hit(exact.first)];
    }
    final match = matchExpression(t);
    if (match == null) return const [];
    final rows = db.select('''
      SELECT $_columns FROM product_fts f JOIN product p ON p.rowid = f.rowid
      WHERE product_fts MATCH ?2 AND p.active = 1
      ORDER BY stock <= 0, f.rank, p.name LIMIT ?3''', [today, match, limit]);
    return [for (final r in rows) _hit(r)];
  }

  ProductHit? byId(String id, String today) {
    final rows = db.select('SELECT $_columns FROM product p WHERE p.id = ?2', [today, id]);
    return rows.isEmpty ? null : _hit(rows.first);
  }

  List<ProductHit> favourites(String today, {int limit = 8}) {
    final rows = db.select('''
      SELECT $_columns FROM product p WHERE p.favourite_rank IS NOT NULL AND p.active = 1
      ORDER BY p.favourite_rank LIMIT ?2''', [today, limit]);
    return [for (final r in rows) _hit(r)];
  }

  int get productCount => db.select('SELECT COUNT(*) AS n FROM product').first['n'] as int;
}
