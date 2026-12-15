import '../core/allocate.dart';
import '../core/gs1.dart';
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
    if (r['is_kit'] == 1) ...{
      'kit': {for (final k in db.select('SELECT * FROM kit WHERE product_id = ?', [id]).first.entries) k.key: k.value},
      'kitItems': [
        for (final i in db.select('SELECT * FROM kit_item WHERE kit_id = ? ORDER BY line_no', [id])) {for (final k in i.entries) k.key: k.value},
      ],
    },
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

/// One thing in a kit: a medicine with how many go in one kit, or a service with its price.
class KitPart {
  const KitPart({this.productId, required this.name, this.qty = 1, this.price = 0, this.swappedFrom = '', this.originalId});
  final String? productId; // null: a service
  final String name;
  final int qty; // in one kit
  final int price; // a service's price
  final String swappedFrom; // for this sale only: the kit's own medicine this one stands in for
  final String? originalId;
  bool get isService => productId == null;

  Map<String, Object?> toJson() => {
        'productId': productId, 'name': name, 'qty': qty, 'price': price,
        if (swappedFrom.isNotEmpty) 'swappedFrom': swappedFrom,
        if (originalId != null) 'originalId': originalId,
      };
  factory KitPart.fromJson(Map<String, Object?> j) => KitPart(
      productId: j['productId'] as String?,
      name: j['name']! as String,
      qty: (j['qty'] as int?) ?? 1,
      price: (j['price'] as int?) ?? 0,
      swappedFrom: (j['swappedFrom'] as String?) ?? '',
      originalId: j['originalId'] as String?);
}

/// What makes a medicine a kit: its parts and the warning to give with it.
class KitInfo {
  const KitInfo({required this.parts, this.warning = '', this.ack = false, this.color = 0, this.canMake, this.cost = 0, this.runsOutFirst});
  final List<KitPart> parts;
  final String warning;
  final bool ack; // the cashier ticks that the client was told
  final int color;
  final int? canMake; // null: no limit (services only)
  final int cost; // the medicines at their latest cost
  final String? runsOutFirst; // the medicine whose stock makes the fewest kits; not kept with a sale

  List<KitPart> get medicines => [for (final p in parts) if (!p.isService) p];
  List<KitPart> get services => [for (final p in parts) if (p.isService) p];
  bool get swapped => parts.any((p) => p.swappedFrom.isNotEmpty);

  /// "2 × Amoxil 500 mg · 1 × Paracetamol 500 mg · Dressing".
  String get contents => [for (final p in parts) p.isService ? p.name : '${p.qty} × ${p.name}'].join(' · ');

  KitInfo withParts(List<KitPart> next) =>
      KitInfo(parts: next, warning: warning, ack: ack, color: color, canMake: canMake, cost: cost, runsOutFirst: runsOutFirst);

  Map<String, Object?> toJson() => {
        'parts': [for (final p in parts) p.toJson()],
        'warning': warning, 'ack': ack, 'color': color, 'canMake': canMake, 'cost': cost,
      };
  static KitInfo? fromJson(Object? o) {
    if (o is! Map) return null;
    final j = o.cast<String, Object?>();
    return KitInfo(
      parts: [for (final p in (j['parts'] as List<Object?>? ?? const [])) KitPart.fromJson((p! as Map<Object?, Object?>).cast<String, Object?>())],
      warning: (j['warning'] as String?) ?? '',
      ack: (j['ack'] as bool?) ?? false,
      color: (j['color'] as int?) ?? 0,
      canMake: j['canMake'] as int?,
      cost: (j['cost'] as int?) ?? 0,
    );
  }
}

/// A kit's figures worked out from its medicines today.
class KitFigures {
  const KitFigures(this.info, this.retail, this.wholesale, this.nextExpiry);
  final KitInfo info;
  final int retail;
  final int wholesale;
  final String? nextExpiry;
}

/// The figures of each kit in [kitIds]: what it holds, what it costs, how many the stock can make and its price.
Map<String, KitFigures> kitFigures(AppDatabase db, Iterable<String> kitIds, String today) {
  final ids = kitIds.toSet().toList();
  final out = <String, KitFigures>{};
  if (ids.isEmpty) return out;
  final marks = List.filled(ids.length, '?').join(', ');
  final kits = {for (final r in db.select('SELECT * FROM kit WHERE product_id IN ($marks)', ids)) r['product_id']! as String: r};
  final items = <String, List<Map<String, Object?>>>{};
  for (final r in db.select('''
      SELECT i.kit_id, i.product_id, COALESCE(p.name, i.name) AS name, i.qty, i.price, p.retail_price, p.wholesale_price,
        COALESCE((SELECT SUM(b.qty) FROM batch b WHERE b.product_id = i.product_id
                  AND (b.expiry IS NULL OR b.expiry >= ?)), 0) AS stock,
        (SELECT MIN(b.expiry) FROM batch b WHERE b.product_id = i.product_id AND b.qty > 0
           AND (b.expiry IS NULL OR b.expiry >= ?)) AS next_expiry,
        COALESCE((SELECT b.cost FROM batch b WHERE b.product_id = i.product_id ORDER BY b.created_at DESC, b.id DESC LIMIT 1), 0) AS cost
      FROM kit_item i LEFT JOIN product p ON p.id = i.product_id
      WHERE i.kit_id IN ($marks) ORDER BY i.kit_id, i.line_no''', [today, today, ...ids])) {
    (items[r['kit_id']! as String] ??= []).add({for (final k in r.keys) k: r[k]});
  }
  for (final id in ids) {
    final k = kits[id];
    if (k == null) continue;
    final rows = items[id] ?? const [];
    int? canMake;
    String? first;
    var retail = 0, wholesale = 0, cost = 0;
    String? next;
    final parts = <KitPart>[];
    for (final r in rows) {
      final pid = r['product_id'] as String?;
      final qty = r['qty']! as int;
      if (pid == null) {
        final price = r['price']! as int;
        retail += price;
        wholesale += price;
        parts.add(KitPart(name: r['name']! as String, price: price));
        continue;
      }
      final can = (r['stock']! as int) ~/ qty;
      if (canMake == null || can < canMake) {
        canMake = can < 0 ? 0 : can;
        first = r['name']! as String;
      }
      final rp = r['retail_price']! as int;
      retail += rp * qty;
      wholesale += ((r['wholesale_price'] as int?) ?? rp) * qty;
      cost += (r['cost']! as int) * qty;
      final e = r['next_expiry'] as String?;
      if (e != null && (next == null || e.compareTo(next) < 0)) next = e;
      parts.add(KitPart(productId: pid, name: r['name']! as String, qty: qty));
    }
    final fixed = k['fixed_price'] as int?;
    final fixedW = k['fixed_wholesale'] as int?;
    out[id] = KitFigures(
      KitInfo(parts: parts, warning: k['warning']! as String, ack: k['ack'] == 1, color: k['color']! as int, canMake: canMake, cost: cost,
          runsOutFirst: rows.where((r) => r['product_id'] != null).length > 1 ? first : null),
      fixed ?? retail,
      fixedW ?? fixed ?? wholesale,
      next,
    );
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
    this.kit,
  });

  final KitInfo? kit; // set for a kit; stock is then how many can be made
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
      loose: loose, sellAs: sellAs, kit: kit);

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
    p.id, p.name, p.form, p.pack, p.unit, p.retail_price, p.wholesale_price, p.vat_rate_bp, p.barcode, p.loose, p.sell_as, p.is_kit,
    COALESCE((SELECT SUM(b.qty) FROM batch b WHERE b.product_id = p.id
              AND (b.expiry IS NULL OR b.expiry >= ?1)), 0) AS stock,
    (SELECT MIN(b.expiry) FROM batch b WHERE b.product_id = p.id AND b.qty > 0
       AND (b.expiry IS NULL OR b.expiry >= ?1)) AS next_expiry''';

  ProductHit _hit(Map<String, Object?> r) {
    if (r['is_kit'] == 1) _kitIds.add(r['id']! as String);
    return ProductHit(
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
  }

  final _kitIds = <String>{};

  List<ProductHit> _withPacks(List<ProductHit> hits, String today) {
    final packs = packsOf(db, hits.map((h) => h.id));
    final kits = _kitIds.isEmpty ? const <String, KitFigures>{} : kitFigures(db, hits.map((h) => h.id).where(_kitIds.contains), today);
    _kitIds.clear();
    return [
      for (final h in hits)
        if (kits[h.id] case final k?)
          ProductHit(id: h.id, name: h.name, form: 'Kit', pack: k.info.contents, unit: h.unit == 'pc' ? 'kit' : h.unit,
              retailPrice: k.retail, wholesalePrice: k.wholesale, vatRateBp: h.vatRateBp,
              stock: k.info.canMake ?? 999999, nextExpiry: k.nextExpiry, barcode: h.barcode, kit: k.info)
        else
          packs[h.id] == null ? h : h.withPacks(packs[h.id]!),
    ];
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
    // A pack's GS1 2D code: its product number finds the medicine, whichever length of it the medicine carries.
    if (parseGs1(t) case final g?) {
      final forms = gtinForms(g.gtin);
      final exact = db.select('SELECT $_columns FROM product p WHERE p.barcode IN (${List.filled(forms.length, '?').join(', ')}) AND p.active = 1',
          [today, ...forms]);
      return exact.isEmpty ? const [] : _withPacks([_hit(exact.first)], today);
    }
    // A barcode (six digits or more) finds its medicine or nothing: the till never guesses from a scan.
    if (isBarcode(t)) {
      final exact = db.select('SELECT $_columns FROM product p WHERE p.barcode = ?2 AND p.active = 1', [today, t]);
      return exact.isEmpty ? const [] : _withPacks([_hit(exact.first)], today);
    }
    final match = matchExpression(t);
    if (match == null) return const [];
    final rows = db.select('''
      SELECT $_columns FROM product_fts f JOIN product p ON p.rowid = f.rowid
      WHERE product_fts MATCH ?2 AND p.active = 1
      ORDER BY stock <= 0 AND p.is_kit = 0, f.rank, p.name LIMIT ?3''', [today, match, limit]);
    final hits = [for (final r in rows) _hit(r)];
    // Few found: look again, forgiving spelling and matching strength, form and category too.
    if (hits.length < 5) {
      final have = {for (final h in hits) h.id};
      final more = [for (final id in _loose(t)) if (!have.contains(id)) id].take(limit - hits.length).toList();
      if (more.isNotEmpty) {
        final extra = db.select('''
          SELECT $_columns FROM product p WHERE p.active = 1 AND p.id IN (${List.filled(more.length, '?').join(', ')})
          ORDER BY stock <= 0 AND p.is_kit = 0, p.name''', [today, ...more]);
        hits.addAll([for (final r in extra) _hit(r)]);
      }
    }
    return _withPacks(hits, today);
  }

  static bool isBarcode(String typed) => RegExp(r'^\d{6,}$').hasMatch(typed.trim());

  /// The medicines whose name, generic name, form, category or other names hold every typed word, spelling forgiven.
  List<String> _loose(String typed) {
    final words = fold(typed).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    return [
      for (final r in db.select('SELECT id, name, generic, form, category, aliases FROM product WHERE active = 1 ORDER BY name'))
        if (_holdsAll(fold('${r['name']} ${r['generic']} ${r['form']} ${r['category']} ${r['aliases'] ?? ''}'), words)) r['id']! as String,
    ];
  }

  static bool _holdsAll(String hay, List<String> words) => words.every(hay.contains);

  /// A word as it sounds, so spellings meet: lower case, ph as f, ae and oe as e, y as i, ck as k, double letters
  /// single, and a number joined to its unit ("500 mg" as "500mg").
  static String fold(String s) {
    var t = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9.]+'), ' ');
    t = t.replaceAllMapped(RegExp(r'(\d) (mg|g|ml|mcg|iu|l|%)\b'), (m) => '${m[1]}${m[2]}');
    t = t.replaceAll('ph', 'f').replaceAll('ae', 'e').replaceAll('oe', 'e').replaceAll('y', 'i').replaceAll('ck', 'k');
    t = t.replaceAllMapped(RegExp(r'([a-z])\1+'), (m) => m[1]!);
    return t.replaceAll(RegExp(r' +'), ' ').trim();
  }

  ProductHit? byId(String id, String today) {
    final rows = db.select('SELECT $_columns FROM product p WHERE p.id = ?2', [today, id]);
    return rows.isEmpty ? null : _withPacks([_hit(rows.first)], today).first;
  }

  List<ProductHit> favourites(String today, {int limit = 8}) {
    final rows = db.select('''
      SELECT $_columns FROM product p WHERE p.favourite_rank IS NOT NULL AND p.active = 1
      ORDER BY p.favourite_rank LIMIT ?2''', [today, limit]);
    return _withPacks([for (final r in rows) _hit(r)], today);
  }

  /// The strength written in a medicine's name, made comparable: "Amoxicillin 500 mg" and "AMOXIL 500mg" both give
  /// "500mg"; "Coartem 20/120 mg" gives "20/120mg". Null when the name gives none.
  static String? strengthOf(String name) {
    final m = RegExp(r'(\d+(?:[.,]\d+)?(?:\s*/\s*\d+(?:[.,]\d+)?)?)\s*(mg|mcg|µg|g|ml|iu|%)(\s*/\s*\d*\s*ml)?', caseSensitive: false)
        .firstMatch(name);
    return m == null ? null : m[0]!.toLowerCase().replaceAll(RegExp(r'\s+'), '').replaceAll(',', '.');
  }

  /// The cheapest medicine that is the same thing as [productId] at a lower price: the same generic, form, unit, pack
  /// and strength, active and with at least [units] in stock. Null when there is none, or the medicine has no generic
  /// name or strength to be sure by.
  ProductHit? cheaperSame(String productId, int units, String today) {
    final me = db.select('SELECT generic, form, unit, pack, name, retail_price FROM product WHERE id = ?', [productId]);
    if (me.isEmpty) return null;
    final m = me.first;
    final generic = (m['generic']! as String).trim();
    final strength = strengthOf(m['name']! as String);
    if (generic.isEmpty || strength == null) return null;
    final rows = db.select('''
      SELECT $_columns FROM product p
      WHERE lower(trim(p.generic)) = lower(?2) AND p.form = ?3 AND p.unit = ?4 AND lower(p.pack) = lower(?5) AND p.id <> ?6
        AND p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL AND p.retail_price < ?7
      ORDER BY p.retail_price, p.name''', [today, generic, m['form'], m['unit'], m['pack'], productId, m['retail_price']]);
    for (final r in rows) {
      if (strengthOf(r['name']! as String) != strength || (r['stock']! as int) < units) continue;
      return _withPacks([_hit(r)], today).first;
    }
    return null;
  }

  int get productCount => db.select('SELECT COUNT(*) AS n FROM product').first['n'] as int;

  /// For each (medicine, units) in [wants], in order, the batches a sale would take them from, as (expiry, units),
  /// first to expire first, just as the sale itself picks them. A medicine on two lines: the second takes after the
  /// first. Units past the stock are left out. An entry with no units (a kit) gets an empty list.
  List<List<(String?, int)>> takesFrom(List<(String, int)> wants, String today, {bool allowExpired = false}) {
    final left = <String, List<BatchStock>>{};
    final out = <List<(String?, int)>>[];
    for (final (pid, units) in wants) {
      if (units <= 0) {
        out.add(const []);
        continue;
      }
      final batches = left[pid] ??= [
        for (final r in db.select('SELECT id, expiry, qty FROM batch WHERE product_id = ? ORDER BY created_at, id', [pid]))
          BatchStock(id: r['id']! as String, expiry: r['expiry'] as String?, qty: r['qty']! as int),
      ];
      final have = batches.fold(0, (a, b) => a + (b.qty > 0 && (allowExpired || !isExpired(b.expiry, today)) ? b.qty : 0));
      final take = units < have ? units : have;
      if (take <= 0) {
        out.add(const []);
        continue;
      }
      final r = allocate(batches: batches, want: take, today: today, allowNegative: false, allowExpired: allowExpired);
      final taken = <String?, int>{};
      for (final a in r.allocations) {
        final i = batches.indexWhere((b) => b.id == a.batchId);
        final b = batches[i];
        batches[i] = BatchStock(id: b.id, expiry: b.expiry, qty: b.qty - a.qty);
        taken[b.expiry] = (taken[b.expiry] ?? 0) + a.qty;
      }
      out.add([for (final e in taken.entries) (e.key, e.value)]);
    }
    return out;
  }
}
