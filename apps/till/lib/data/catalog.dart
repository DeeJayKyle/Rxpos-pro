import 'database.dart';

enum PriceList { retail, wholesale }

/// A named number of units sold together (a strip of 10, a box of 100), with its own price when one is set.
class Pack {
  const Pack(this.name, this.size, {this.retailPrice, this.wholesalePrice});
  final String name;
  final int size;
  final int? retailPrice; // null: the unit price times the size
  final int? wholesalePrice;

  /// The pack's price on [list]: its own price, else the unit price on that list times the size.
  int price(PriceList list, int unitRetail, int? unitWholesale) => list == PriceList.wholesale
      ? (wholesalePrice ?? retailPrice ?? (unitWholesale ?? unitRetail) * size)
      : (retailPrice ?? unitRetail * size);

  Map<String, Object?> toJson() => {'name': name, 'size': size, 'retailPrice': retailPrice, 'wholesalePrice': wholesalePrice};
  factory Pack.fromJson(Map<String, Object?> j) => Pack(j['name']! as String, j['size']! as int,
      retailPrice: j['retailPrice'] as int?, wholesalePrice: j['wholesalePrice'] as int?);
}

/// Replaces a medicine's packs.
void savePacks(AppDatabase db, String productId, List<Pack> packs) {
  db.execute('DELETE FROM product_pack WHERE product_id = ?', [productId]);
  for (final k in packs) {
    db.execute('INSERT INTO product_pack (id, product_id, name, size, retail_price, wholesale_price) VALUES (?, ?, ?, ?, ?, ?)',
        ['$productId/${k.size}', productId, k.name, k.size, k.retailPrice, k.wholesalePrice]);
  }
}

/// A medicine as it goes to the other tills: its row with its packs.
Map<String, Object?> productRecord(AppDatabase db, String id) {
  final r = db.select('SELECT * FROM product WHERE id = ?', [id]).first;
  return {
    for (final k in r.keys) k: r[k],
    'packs': [for (final k in packsOf(db, [id])[id] ?? const <Pack>[]) k.toJson()],
  };
}

/// The packs of each of [productIds], smallest first.
Map<String, List<Pack>> packsOf(AppDatabase db, Iterable<String> productIds) {
  final ids = productIds.toSet().toList();
  final out = <String, List<Pack>>{};
  if (ids.isEmpty) return out;
  for (var i = 0; i < ids.length; i += 500) {
    final chunk = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
    for (final r in db.select(
        'SELECT product_id, name, size, retail_price, wholesale_price FROM product_pack '
        'WHERE product_id IN (${List.filled(chunk.length, '?').join(', ')}) ORDER BY size', chunk)) {
      (out[r['product_id']! as String] ??= []).add(Pack(r['name']! as String, r['size']! as int,
          retailPrice: r['retail_price'] as int?, wholesalePrice: r['wholesale_price'] as int?));
    }
  }
  return out;
}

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
    this.packs = const [],
    this.loose = true,
    this.sellAs,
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
  final List<Pack> packs; // smallest first
  final bool loose; // may be sold one unit at a time
  final int? sellAs; // pack size a new line starts on

  ProductHit withPacks(List<Pack> p) => ProductHit(id: id, name: name, form: form, pack: pack, unit: unit, retailPrice: retailPrice,
      wholesalePrice: wholesalePrice, vatRateBp: vatRateBp, stock: stock, nextExpiry: nextExpiry, barcode: barcode, packs: p,
      loose: loose, sellAs: sellAs);

  /// The pack a new till line starts on (null: single units): the medicine's own choice when the stock can fill it,
  /// else, for a medicine not sold loose, the smallest pack the stock can fill.
  Pack? startPack({bool preferPacks = false}) {
    bool fits(Pack k) => k.size <= stock;
    if (sellAs != null) {
      for (final k in packs) {
        if (k.size == sellAs && fits(k)) return k;
      }
    }
    if (preferPacks && packs.isNotEmpty && fits(packs.last)) return packs.last;
    if (!loose) {
      for (final k in packs) {
        if (fits(k)) return k;
      }
      return packs.isEmpty ? null : packs.first;
    }
    return null;
  }

  int price(PriceList list) => list == PriceList.wholesale ? (wholesalePrice ?? retailPrice) : retailPrice;
  String get detail => [form, pack].where((s) => s.isNotEmpty).join(' · ');
}

class Catalog {
  Catalog(this.db);
  final AppDatabase db;

  static const _columns = '''
    p.id, p.name, p.form, p.pack, p.unit, p.retail_price, p.wholesale_price, p.vat_rate_bp, p.barcode, p.loose, p.sell_as,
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
        loose: r['loose'] != 0,
        sellAs: r['sell_as'] as int?,
      );

  List<ProductHit> _withPacks(List<ProductHit> hits) {
    final packs = packsOf(db, hits.map((h) => h.id));
    return [for (final h in hits) packs[h.id] == null ? h : h.withPacks(packs[h.id]!)];
  }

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
      if (exact.isNotEmpty) return _withPacks([_hit(exact.first)]);
    }
    final match = matchExpression(t);
    if (match == null) return const [];
    final rows = db.select('''
      SELECT $_columns FROM product_fts f JOIN product p ON p.rowid = f.rowid
      WHERE product_fts MATCH ?2 AND p.active = 1
      ORDER BY stock <= 0, f.rank, p.name LIMIT ?3''', [today, match, limit]);
    return _withPacks([for (final r in rows) _hit(r)]);
  }

  ProductHit? byId(String id, String today) {
    final rows = db.select('SELECT $_columns FROM product p WHERE p.id = ?2', [today, id]);
    return rows.isEmpty ? null : _withPacks([_hit(rows.first)]).first;
  }

  List<ProductHit> favourites(String today, {int limit = 8}) {
    final rows = db.select('''
      SELECT $_columns FROM product p WHERE p.favourite_rank IS NOT NULL AND p.active = 1
      ORDER BY p.favourite_rank LIMIT ?2''', [today, limit]);
    return _withPacks([for (final r in rows) _hit(r)]);
  }

  int get productCount => db.select('SELECT COUNT(*) AS n FROM product').first['n'] as int;
}
