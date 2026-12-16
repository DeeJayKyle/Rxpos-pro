import 'dart:convert';
import 'dart:math';

import '../core/clock.dart';
import '../core/money.dart';
import '../core/pricing.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'orders.dart';
import 'people.dart';
import 'sales.dart';
import 'shelves.dart' show shelfKey;
import 'vat.dart';

class StockRefused implements Exception {
  StockRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

const adjustReasons = ['Damaged', 'Expired', 'Found', 'Correction', 'Lost or stolen', 'Given as a sample', 'Returned to supplier'];
const productForms = ['Tablets', 'Capsules', 'Syrup', 'Suspension', 'Injection', 'Cream', 'Ointment', 'Drops', 'Inhaler',
  'Sachet', 'Device', 'Other'];

// ---------------------------------------------------------------------------------------------------------------------
// Medicines

/// The other names stored as one text, one per ';'.
List<String> splitAliases(String stored) => [for (final a in stored.split(';')) if (a.trim().isNotEmpty) a.trim()];

/// Other names cleaned up for saving: trimmed, single spaces, no repeats and not the medicine's own name.
String tidyAliases(Iterable<String> names, String name) {
  final seen = <String>{name.toLowerCase()};
  final out = <String>[];
  for (final raw in names.expand((n) => n.split(RegExp(r'[;,]')))) {
    final a = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (a.isEmpty || !seen.add(a.toLowerCase())) continue;
    out.add(a);
  }
  return out.join('; ');
}

class ProductRow {
  const ProductRow({
    required this.id,
    required this.name,
    required this.generic,
    required this.form,
    required this.pack,
    required this.unit,
    required this.barcode,
    required this.retailPrice,
    required this.wholesalePrice,
    required this.vatRateBp,
    required this.reorderLevel,
    required this.cost,
    required this.shelf,
    required this.category,
    required this.rxOnly,
    required this.controlled,
    required this.active,
    required this.stock,
    required this.value,
    required this.nextExpiry,
    this.loose = true,
    this.sellAs,
    this.aliases = const [],
    this.refillDays,
    this.taxCategory,
  });
  final String? taxCategory; // standard, zero or exempt; null: not classified, the pharmacy's default applies
  final bool loose;
  final int? sellAs;
  final List<String> aliases; // other names the medicine is known by
  final int? refillDays; // a repeat medicine, bought again about every this many days
  final String id;
  final String name;
  final String generic;
  final String form;
  final String pack;
  final String unit;
  final String? barcode;
  final int retailPrice;
  final int? wholesalePrice;
  final int vatRateBp;
  final int reorderLevel;
  final int cost;
  final String shelf;
  final String category;
  final bool rxOnly;
  final bool controlled;
  final bool active;
  final int stock; // every batch, expired included
  final int value; // stock at batch cost
  final String? nextExpiry;
  bool get low => active && stock <= reorderLevel;
  int? get marginPct => retailPrice == 0 || cost == 0 ? null : ((retailPrice - cost) * 100 / retailPrice).round();
}

class BatchRow {
  const BatchRow(this.id, this.batchNo, this.expiry, this.cost, this.qty);
  final String id;
  final String batchNo;
  final String? expiry;
  final int cost;
  final int qty;
}

/// Stock a new medicine starts with: what is on the shelf before its first delivery is recorded.
class OpeningStock {
  const OpeningStock({required this.qty, this.batchNo = '', required this.expiry, this.cost});
  final int qty;
  final String batchNo;
  final String? expiry; // YYYY-MM-DD; null only for things that do not expire
  final int? cost; // of one unit; the medicine's cost when null
}

/// What the administrator types for a new or changed medicine.
class ProductInput {
  const ProductInput({
    this.id,
    this.standardId,
    required this.name,
    this.generic = '',
    this.form = '',
    this.pack = '',
    this.unit = 'pc',
    this.barcode,
    required this.retailPrice,
    this.wholesalePrice,
    this.vatRateBp = 0,
    this.reorderLevel = 0,
    this.shelf = '',
    this.category = '',
    this.rxOnly = false,
    this.controlled = false,
    this.active = true,
    this.packs = const [],
    this.loose = true,
    this.sellAs,
    this.aliases = const [],
    this.refillDays,
    this.cost,
    this.opening,
    this.taxCategory,
  });
  /// standard, zero or exempt; '' for not classified (the pharmacy's default applies); null: worked out from
  /// [vatRateBp] (VAT means standard-rated, none exempt), for callers from before VAT categories.
  final String? taxCategory;
  final int? cost; // of one unit; null keeps what the last delivery set
  final OpeningStock? opening; // a new medicine only
  final List<String> aliases;
  final int? refillDays;
  final List<Pack> packs;
  final bool loose; // may be sold one unit at a time
  final int? sellAs; // pack size a new till line starts on
  final String? id;
  /// A new medicine taken from the standard list on a till that shares through the cloud: its id there (cat-N), so
  /// every till has one medicine, not two. Ignored when that id is taken here already.
  final String? standardId;
  final String name;
  final String generic;
  final String form;
  final String pack;
  final String unit;
  final String? barcode;
  final int retailPrice;
  final int? wholesalePrice;
  final int vatRateBp;
  final int reorderLevel;
  final String shelf;
  final String category;
  final bool rxOnly;
  final bool controlled;
  final bool active;

  factory ProductInput.from(ProductRow p) => ProductInput(
        id: p.id, name: p.name, generic: p.generic, form: p.form, pack: p.pack, unit: p.unit, barcode: p.barcode,
        retailPrice: p.retailPrice, wholesalePrice: p.wholesalePrice, vatRateBp: p.vatRateBp, reorderLevel: p.reorderLevel,
        shelf: p.shelf, category: p.category, rxOnly: p.rxOnly, controlled: p.controlled, active: p.active,
        loose: p.loose, sellAs: p.sellAs, aliases: p.aliases, refillDays: p.refillDays, cost: p.cost, taxCategory: p.taxCategory ?? '',
      );

  /// The same medicine with other names in place of these.
  ProductInput withAliases(List<String> names) => ProductInput(
        id: id, name: name, generic: generic, form: form, pack: pack, unit: unit, barcode: barcode, retailPrice: retailPrice,
        wholesalePrice: wholesalePrice, vatRateBp: vatRateBp, reorderLevel: reorderLevel, shelf: shelf, category: category,
        rxOnly: rxOnly, controlled: controlled, active: active, packs: packs, loose: loose, sellAs: sellAs, aliases: names,
        refillDays: refillDays, cost: cost, taxCategory: taxCategory,
      );
}

/// What Quick Edit changes on one medicine: null leaves a value as it is.
class QuickChange {
  const QuickChange({this.cost, this.retail, this.wholesale, this.clearWholesale = false, this.reorder, this.shelf, this.barcode});
  final int? cost;
  final int? retail;
  final int? wholesale;
  final bool clearWholesale; // no wholesale price any more
  final int? reorder;
  final String? shelf;
  final String? barcode; // empty: no barcode
  bool get isEmpty => cost == null && retail == null && wholesale == null && !clearWholesale && reorder == null && shelf == null && barcode == null;
}

class Medicines {
  Medicines(this.db);
  final AppDatabase db;

  static const _select = '''
    SELECT p.*, COALESCE(SUM(b.qty), 0) AS stock, COALESCE(SUM(CASE WHEN b.qty > 0 THEN b.qty * b.cost ELSE 0 END), 0) AS value,
      MIN(CASE WHEN b.qty > 0 THEN b.expiry END) AS next_expiry
    FROM product p LEFT JOIN batch b ON b.product_id = p.id''';

  ProductRow _row(Map<String, Object?> r) => ProductRow(
        id: r['id']! as String,
        name: r['name']! as String,
        generic: r['generic']! as String,
        form: r['form']! as String,
        pack: r['pack']! as String,
        unit: r['unit']! as String,
        barcode: r['barcode'] as String?,
        retailPrice: r['retail_price']! as int,
        wholesalePrice: r['wholesale_price'] as int?,
        vatRateBp: r['vat_rate_bp']! as int,
        reorderLevel: r['reorder_level']! as int,
        cost: r['cost']! as int,
        shelf: r['shelf']! as String,
        category: r['category']! as String,
        rxOnly: r['rx_only'] == 1,
        controlled: r['controlled'] == 1,
        active: r['active'] == 1,
        loose: r['loose'] != 0,
        sellAs: r['sell_as'] as int?,
        aliases: splitAliases(r['aliases'] as String? ?? ''),
        refillDays: r['refill_days'] as int?,
        taxCategory: r['tax_category'] as String?,
        stock: r['stock']! as int,
        value: r['value']! as int,
        nextExpiry: r['next_expiry'] as String?,
      );

  /// Medicines by name. [filter]: all, low (at or under the reorder level), out (none left), inactive.
  List<ProductRow> list({String query = '', String filter = 'all'}) {
    final q = query.trim();
    final where = <String>[];
    final args = <Object?>[];
    if (q.isNotEmpty) {
      where.add('(p.name LIKE ? OR p.generic LIKE ? OR p.aliases LIKE ? OR p.barcode = ?)');
      args.addAll(['%$q%', '%$q%', '%$q%', q]);
    }
    where.add(filter == 'inactive' ? 'p.active = 0' : 'p.active = 1');
    where.add('p.is_kit = 0'); // kits have their own page
    where.add('p.merged_into IS NULL'); // merged into another medicine: only its history remains
    final having = switch (filter) {
      'low' => ' HAVING COALESCE(SUM(b.qty), 0) <= p.reorder_level',
      'out' => ' HAVING COALESCE(SUM(b.qty), 0) <= 0',
      _ => '',
    };
    return [
      for (final r in db.select('$_select WHERE ${where.join(' AND ')} GROUP BY p.id$having ORDER BY p.name COLLATE NOCASE', args)) _row(r),
    ];
  }

  ProductRow? byId(String id) {
    final r = db.select('$_select WHERE p.id = ? GROUP BY p.id', [id]);
    return r.isEmpty ? null : _row(r.first);
  }

  List<BatchRow> batches(String productId, {bool withEmpty = false}) => [
        for (final r in db.select(
            'SELECT id, batch_no, expiry, cost, qty FROM batch WHERE product_id = ? ${withEmpty ? '' : 'AND qty <> 0'} '
            'ORDER BY expiry IS NULL, expiry, created_at', [productId]))
          BatchRow(r['id']! as String, r['batch_no']! as String, r['expiry'] as String?, r['cost']! as int, r['qty']! as int),
      ];

  /// The worth of everything in stock at cost, and at today's retail prices.
  (int cost, int retail, int lines) stockValue() {
    final r = db.select('SELECT COALESCE(SUM(b.qty * b.cost), 0) AS c, COALESCE(SUM(b.qty * p.retail_price), 0) AS r, '
        'COUNT(DISTINCT p.id) AS n FROM batch b JOIN product p ON p.id = b.product_id WHERE b.qty > 0 AND p.active = 1').first;
    return (r['c']! as int, r['r']! as int, r['n']! as int);
  }

  /// Saves a new or changed medicine. Price changes are written to the audit log; every change goes to the cloud.
  String save(Session session, ProductInput p, {DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    final name = p.name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.length < 2) throw StockRefused('Give the medicine a name');
    if (p.id != null) {
      final m = db.select('SELECT k.name FROM product p JOIN product k ON k.id = p.merged_into WHERE p.id = ?', [p.id]);
      if (m.isNotEmpty) throw StockRefused('This medicine was merged into ${m.first['name']}. Change that one instead');
    }
    if (name.length > 120) throw StockRefused('Keep the name to 120 characters');
    if (p.retailPrice < 0 || (p.wholesalePrice ?? 0) < 0) throw StockRefused('Prices cannot be less than zero');
    if (p.wholesalePrice != null && p.wholesalePrice! > p.retailPrice) throw StockRefused('The wholesale price cannot be more than the retail price');
    if (p.vatRateBp < 0 || p.vatRateBp > 10000) throw StockRefused('VAT must be between 0% and 100%');
    if (p.taxCategory != null && p.taxCategory!.isNotEmpty && TaxCategory.of(p.taxCategory) == null) throw StockRefused('Choose the VAT category');
    final taxCategory = p.taxCategory == null ? Vat.fromRate(p.vatRateBp).code : (p.taxCategory!.isEmpty ? null : p.taxCategory);
    final vatBp = Vat(db).rateBp(taxCategory);
    if (p.reorderLevel < 0) throw StockRefused('The reorder level cannot be less than zero');
    final unit = p.unit.trim().isEmpty ? 'pc' : p.unit.trim();
    final packs = [for (final k in p.packs) Pack(k.name.trim().replaceAll(RegExp(r'\s+'), ' '), k.size, retailPrice: k.retailPrice, wholesalePrice: k.wholesalePrice)]
      ..sort((a, b) => a.size.compareTo(b.size));
    for (final k in packs) {
      if (k.name.isEmpty) throw StockRefused('Give every pack a name, such as Strip or Box');
      if (k.size < 2) throw StockRefused('A ${k.name} must hold at least 2 ${unit}s');
      if ((k.retailPrice ?? 0) < 0 || (k.wholesalePrice ?? 0) < 0) throw StockRefused('Pack prices cannot be less than zero');
      if (k.retailPrice != null && k.wholesalePrice != null && k.wholesalePrice! > k.retailPrice!) {
        throw StockRefused('The wholesale price of a ${k.name} cannot be more than its retail price');
      }
    }
    for (var i = 1; i < packs.length; i++) {
      if (packs[i].size == packs[i - 1].size) throw StockRefused('Two packs hold ${packs[i].size}: keep one');
    }
    if (!p.loose && packs.isEmpty) throw StockRefused('A medicine not sold one at a time needs at least one pack');
    if (p.sellAs != null && !packs.any((k) => k.size == p.sellAs)) throw StockRefused('The till can only start on one of its packs');
    final barcode = (p.barcode ?? '').trim().isEmpty ? null : p.barcode!.trim();
    final aliases = tidyAliases(p.aliases, name);
    if (aliases.length > 400) throw StockRefused('Keep the other names to 400 characters');
    if (p.refillDays != null && (p.refillDays! < 1 || p.refillDays! > 365)) {
      throw StockRefused('A repeat medicine is bought again every 1 to 365 days');
    }
    if ((p.cost ?? 0) < 0) throw StockRefused('The cost cannot be less than zero');
    if (p.id == null && !session.can('price_set')) throw StockRefused('Your role may not set prices, so it cannot add a medicine');
    final t = now ?? DateTime.now();
    final o = p.id == null ? p.opening : null;
    if (o != null) {
      if (o.qty < 0) throw StockRefused('Opening stock cannot be less than zero');
      if (o.qty > 0) {
        if (o.expiry == null || DateTime.tryParse(o.expiry!) == null) throw StockRefused('Give the expiry date of the opening stock');
        if (o.expiry!.compareTo(dayOf(t)) <= 0) throw StockRefused('The opening stock has expired already (${o.expiry})');
        if (o.batchNo.trim().length > 40) throw StockRefused('Keep batch numbers to 40 characters');
      }
    }
    return db.transaction(() {
      // A standard medicine already laid on the list and never changed is the one being added: it takes it over.
      final std = p.standardId;
      final laid = p.id == null && std != null && RegExp(r'^cat-\d+$').hasMatch(std) &&
              db.select('SELECT 1 FROM product WHERE id = ? AND updated_at = 0', [std]).isNotEmpty
          ? std
          : null;
      final clash = db.select('SELECT id FROM product WHERE name = ? COLLATE NOCASE AND form = ? AND id <> ? AND active = 1',
          [name, p.form.trim(), p.id ?? laid ?? '']);
      if (clash.isNotEmpty) throw StockRefused('$name (${p.form.trim().isEmpty ? 'no form' : p.form.trim()}) is already on the list');
      if (barcode != null) {
        final b = db.select('SELECT name FROM product WHERE barcode = ? AND id <> ?', [barcode, p.id ?? laid ?? '']);
        if (b.isNotEmpty) throw StockRefused('That barcode is already on ${b.first['name']}');
      }
      final at = t.millisecondsSinceEpoch;
      final values = [name, p.generic.trim(), p.form.trim(), p.pack.trim(), unit, barcode, p.retailPrice, p.wholesalePrice,
        vatBp, p.reorderLevel, p.shelf.trim(), p.category.trim(), p.rxOnly ? 1 : 0, p.controlled ? 1 : 0, p.active ? 1 : 0,
        p.loose ? 1 : 0, p.sellAs, aliases, p.refillDays, at, taxCategory];
      String id;
      if (p.id == null && laid != null) {
        id = laid;
        db.execute(
            'UPDATE product SET name = ?, generic = ?, form = ?, pack = ?, unit = ?, barcode = ?, retail_price = ?, wholesale_price = ?, '
            'vat_rate_bp = ?, reorder_level = ?, shelf = ?, category = ?, rx_only = ?, controlled = ?, active = ?, loose = ?, sell_as = ?, '
            'aliases = ?, refill_days = ?, updated_at = ?, tax_category = ? WHERE id = ?',
            [...values, id]);
        audit(db, userId: session.userId, action: 'product_add', summary: 'Medicine added: $name at UGX ${shillings(p.retailPrice)}',
            entity: 'product', entityId: id, now: t);
      } else if (p.id == null) {
        id = std != null && RegExp(r'^cat-\d+$').hasMatch(std) && db.select('SELECT 1 FROM product WHERE id = ?', [std]).isEmpty
            ? std
            : newId();
        db.execute(
            'INSERT INTO product (name, generic, form, pack, unit, barcode, retail_price, wholesale_price, vat_rate_bp, reorder_level, '
            'shelf, category, rx_only, controlled, active, loose, sell_as, aliases, refill_days, updated_at, tax_category, id) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [...values, id]);
        audit(db, userId: session.userId, action: 'product_add', summary: 'Medicine added: $name at UGX ${shillings(p.retailPrice)}',
            entity: 'product', entityId: id, now: t);
      } else {
        id = p.id!;
        final before = db.select('SELECT name, retail_price, wholesale_price, active FROM product WHERE id = ?', [id]);
        if (before.isEmpty) throw StockRefused('That medicine is no longer on the list');
        final old = before.first;
        if (!session.can('price_set')) {
          String prices(List<Pack> l) => [for (final k in l) if (k.retailPrice != null || k.wholesalePrice != null) '${k.size}:${k.retailPrice}:${k.wholesalePrice}'].join(',');
          if (old['retail_price'] != p.retailPrice || old['wholesale_price'] != p.wholesalePrice ||
              prices(packsOf(db, [id])[id] ?? const <Pack>[]) != prices(packs)) {
            throw StockRefused('Your role may not change prices. Put the price back, or ask someone who may');
          }
        }
        db.execute(
            'UPDATE product SET name = ?, generic = ?, form = ?, pack = ?, unit = ?, barcode = ?, retail_price = ?, wholesale_price = ?, '
            'vat_rate_bp = ?, reorder_level = ?, shelf = ?, category = ?, rx_only = ?, controlled = ?, active = ?, loose = ?, sell_as = ?, '
            'aliases = ?, refill_days = ?, updated_at = ?, tax_category = ? WHERE id = ?',
            [...values, id]);
        if (old['retail_price'] != p.retailPrice) {
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Price of $name changed from UGX ${shillings(old['retail_price']! as int)} to UGX ${shillings(p.retailPrice)}',
              entity: 'product', entityId: id, now: t);
        }
        if (old['wholesale_price'] != p.wholesalePrice) {
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Wholesale price of $name changed to ${p.wholesalePrice == null ? 'none' : 'UGX ${shillings(p.wholesalePrice!)}'}',
              entity: 'product', entityId: id, now: t);
        }
        if ((old['active'] == 1) != p.active) {
          audit(db, userId: session.userId, action: p.active ? 'product_on' : 'product_off',
              summary: p.active ? '$name put back on the list' : '$name taken off the list', entity: 'product', entityId: id, now: t);
        }
        if (old['name'] != name) {
          audit(db, userId: session.userId, action: 'product_rename', summary: '${old['name']} renamed to $name',
              entity: 'product', entityId: id, now: t);
        }
      }
      final had = packsOf(db, [id])[id] ?? const <Pack>[];
      String show(List<Pack> l) => l.map((k) => '${k.name} of ${k.size}${k.retailPrice == null ? '' : ' at ${shillings(k.retailPrice!)}'}').join(', ');
      if (show(had) != show(packs)) {
        savePacks(db, id, packs);
        if (p.id != null) {
          audit(db, userId: session.userId, action: 'packs_change',
              summary: 'Packs of $name: ${packs.isEmpty ? 'none' : show(packs)}', entity: 'product', entityId: id, now: t);
        }
      }
      if (p.cost != null) {
        final was = db.select('SELECT cost FROM product WHERE id = ?', [id]).first['cost']! as int;
        if (was != p.cost) {
          db.execute('UPDATE product SET cost = ? WHERE id = ?', [p.cost, id]);
          if (p.id != null) {
            audit(db, userId: session.userId, action: 'cost_change',
                summary: 'Cost of $name changed from UGX ${shillings(was)} to UGX ${shillings(p.cost!)}', entity: 'product', entityId: id, now: t);
          }
        }
      }
      if (o != null && o.qty > 0) {
        final batchId = newId();
        final unitCost = o.cost ?? p.cost ?? 0;
        db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
            [batchId, id, o.batchNo.trim(), o.expiry, unitCost, t.millisecondsSinceEpoch]);
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'receive', 'opening_stock', ?, ?, 'Opening stock')",
            [mid, t.millisecondsSinceEpoch, dayOf(t), batchId, id, o.qty, id, session.userId]);
        audit(db, userId: session.userId, action: 'opening_stock',
            summary: 'Opening stock of $name: ${o.qty} at UGX ${shillings(unitCost)}, expires ${o.expiry}', entity: 'product', entityId: id, now: t);
        recordChange(db, t, session.tillCode, 'opening_stock', mid, {
          'id': mid, 'batchId': batchId, 'productId': id, 'batchNo': o.batchNo.trim(), 'expiry': o.expiry, 'cost': unitCost,
          'qty': o.qty, 'kind': 'receive', 'docType': 'opening_stock', 'docId': id, 'userId': session.userId,
          'at': t.millisecondsSinceEpoch, 'day': dayOf(t),
        });
      }
      recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
      return id;
    });
  }

  /// Changes many medicines at once: prices up or down by [pricePct] percent (rounded to [roundTo] shillings, wholesale
  /// and pack prices too), and/or the same [category], [reorderLevel] or [vatRateBp] for all. Each price change is
  /// written to the audit log like a single one. Returns how many medicines changed.
  int bulkChange(Session session, Iterable<String> ids,
      {int? pricePct, int? priceAmount, int roundTo = 1, String? category, int? reorderLevel, int? vatRateBp, TaxCategory? taxCategory,
      DateTime? now}) {
    // a rate from before VAT categories: VAT means standard-rated, none exempt
    final vatCat = taxCategory ?? (vatRateBp == null ? null : Vat.fromRate(vatRateBp));
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    if ((pricePct != null || priceAmount != null) && !session.can('price_set')) throw StockRefused('Your role may not change prices');
    if (pricePct != null && priceAmount != null) throw StockRefused('Change prices by a percent or to one amount, not both');
    if (priceAmount != null && (priceAmount < 1 || priceAmount > 100000000)) throw StockRefused('Type a price from UGX 1 upwards');
    if (pricePct != null && (pricePct < -90 || pricePct > 500 || pricePct == 0)) throw StockRefused('Change prices by -90% to +500%');
    if (reorderLevel != null && reorderLevel < 0) throw StockRefused('The reorder level cannot be less than zero');
    if (vatRateBp != null && (vatRateBp < 0 || vatRateBp > 10000)) throw StockRefused('VAT must be between 0% and 100%');
    final cat = category?.trim();
    if (cat != null && cat.length > 60) throw StockRefused('Keep the category to 60 characters');
    if (pricePct == null && priceAmount == null && cat == null && reorderLevel == null && vatCat == null) {
      throw StockRefused('Choose something to change');
    }
    final list = ids.toSet().toList();
    if (list.isEmpty) throw StockRefused('Tick the medicines to change');
    if (list.length > 2000) throw StockRefused('Change at most 2,000 medicines at once');
    final step = roundTo < 1 ? 1 : roundTo;
    int moved(int v) => ((v * (100 + pricePct!) / 100) / step).round() * step;
    final t = now ?? DateTime.now();
    var n = 0;
    db.transaction(() {
      for (final id in list) {
        final rows = db.select('SELECT name, retail_price, wholesale_price, vat_rate_bp, tax_category, reorder_level, category, is_kit FROM product '
            'WHERE id = ? AND merged_into IS NULL', [id]);
        if (rows.isEmpty) continue;
        final r = rows.first;
        final name = r['name']! as String;
        final retail = r['retail_price']! as int;
        final whole = r['wholesale_price'] as int?;
        if (priceAmount != null && r['is_kit'] == 1) continue; // a kit's price is its own (Kits)
        final newRetail = priceAmount ?? (pricePct == null ? retail : moved(retail));
        final newWhole = priceAmount != null
            ? whole?.clamp(0, newRetail)
            : pricePct == null || whole == null ? whole : moved(whole).clamp(0, newRetail);
        final newTax = vatCat?.code ?? r['tax_category'] as String?;
        final newVat = vatCat == null ? r['vat_rate_bp']! as int : Vat(db).rateBp(newTax);
        final newLevel = reorderLevel ?? r['reorder_level']! as int;
        final newCat = cat ?? r['category']! as String;
        final packsChange = pricePct != null && (packsOf(db, [id])[id] ?? const <Pack>[]).any((k) => k.retailPrice != null || k.wholesalePrice != null);
        if (newRetail == retail && newWhole == whole && newVat == r['vat_rate_bp'] && newTax == r['tax_category'] && newLevel == r['reorder_level'] &&
            newCat == r['category'] && !packsChange) {
          continue;
        }
        db.execute('UPDATE product SET retail_price = ?, wholesale_price = ?, vat_rate_bp = ?, tax_category = ?, reorder_level = ?, category = ?, '
            'updated_at = ? WHERE id = ?', [newRetail, newWhole, newVat, newTax, newLevel, newCat, t.millisecondsSinceEpoch, id]);
        if (packsChange) {
          final packs = [
            for (final k in packsOf(db, [id])[id]!)
              Pack(k.name, k.size,
                  retailPrice: k.retailPrice == null ? null : moved(k.retailPrice!),
                  wholesalePrice: k.wholesalePrice == null ? null : moved(k.wholesalePrice!)),
          ];
          savePacks(db, id, packs);
        }
        if (newRetail != retail) {
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Price of $name changed from UGX ${shillings(retail)} to UGX ${shillings(newRetail)} '
                  '(all at once, ${priceAmount != null ? 'one price for all' : '${pricePct! > 0 ? '+' : ''}$pricePct%'})',
              entity: 'product', entityId: id, now: t);
        }
        recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
        n++;
      }
      final what = [
        if (pricePct != null) 'prices ${pricePct > 0 ? '+' : ''}$pricePct%',
        if (priceAmount != null) 'price to UGX ${shillings(priceAmount)}',
        if (cat != null) 'category to ${cat.isEmpty ? 'none' : cat}',
        if (reorderLevel != null) 'reorder level to $reorderLevel',
        if (vatCat != null) 'VAT to ${Vat(db).label(vatCat)}',
      ];
      audit(db, userId: session.userId, action: 'bulk_change', summary: 'Changed $n medicines at once: ${what.join(', ')}', now: t);
    });
    return n;
  }

  /// Saves the changes typed into Quick Edit, many medicines at once. Each column needs its own right: cost needs
  /// price_set and cost_view, prices need price_set, reorder level, shelf and barcode need stock_edit. Every price and
  /// cost change is written to the audit log as a single one would be. Returns how many medicines changed.
  int quickSave(Session session, Map<String, QuickChange> changes, {DateTime? now}) {
    final list = {for (final e in changes.entries) if (!e.value.isEmpty) e.key: e.value};
    if (list.isEmpty) throw StockRefused('Nothing has been changed');
    if (list.length > 2000) throw StockRefused('Save at most 2,000 medicines at once');
    final anyCost = list.values.any((c) => c.cost != null);
    final anyPrice = list.values.any((c) => c.retail != null || c.wholesale != null || c.clearWholesale);
    final anyStock = list.values.any((c) => c.reorder != null || c.shelf != null || c.barcode != null);
    if (anyStock && !session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    if (anyPrice && !session.can('price_set')) throw StockRefused('Your role may not change prices');
    if (anyCost && !(session.can('price_set') && session.can('cost_view'))) throw StockRefused('Your role may not change cost prices');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    var n = 0;
    db.transaction(() {
      for (final e in list.entries) {
        final id = e.key;
        final c = e.value;
        final rows = db.select('SELECT name, cost, retail_price, wholesale_price, reorder_level, shelf, barcode FROM product '
            'WHERE id = ? AND merged_into IS NULL', [id]);
        if (rows.isEmpty) throw StockRefused('A medicine is no longer on the list: open Quick Edit again');
        final r = rows.first;
        final name = r['name']! as String;
        final oldCost = r['cost']! as int;
        final oldRetail = r['retail_price']! as int;
        final oldWhole = r['wholesale_price'] as int?;
        final oldLevel = r['reorder_level']! as int;
        final oldShelf = r['shelf']! as String;
        final oldCode = r['barcode'] as String?;
        final cost = c.cost ?? oldCost;
        final retail = c.retail ?? oldRetail;
        final whole = c.clearWholesale ? null : c.wholesale ?? oldWhole;
        final level = c.reorder ?? oldLevel;
        final shelf = c.shelf == null ? oldShelf : c.shelf!.trim();
        final code = c.barcode == null ? oldCode : (c.barcode!.trim().isEmpty ? null : c.barcode!.trim());
        if (cost < 0 || retail < 0 || (whole ?? 0) < 0) throw StockRefused('$name: prices cannot be less than zero');
        if (whole != null && whole > retail) throw StockRefused('$name: the wholesale price cannot be more than the retail price');
        if (level < 0) throw StockRefused('$name: the reorder level cannot be less than zero');
        if (shelf.length > 40) throw StockRefused('$name: keep the shelf to 40 characters');
        if (code != null && code != oldCode) {
          final b = db.select('SELECT name FROM product WHERE barcode = ? AND id <> ?', [code, id]);
          if (b.isNotEmpty) throw StockRefused('$name: that barcode is already on ${b.first['name']}');
        }
        if (cost == oldCost && retail == oldRetail && whole == oldWhole && level == oldLevel && shelf == oldShelf && code == oldCode) continue;
        db.execute('UPDATE product SET cost = ?, retail_price = ?, wholesale_price = ?, reorder_level = ?, shelf = ?, barcode = ?, updated_at = ? '
            'WHERE id = ?', [cost, retail, whole, level, shelf, code, at, id]);
        if (retail != oldRetail) {
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Price of $name changed from UGX ${shillings(oldRetail)} to UGX ${shillings(retail)} (Quick Edit)',
              entity: 'product', entityId: id, now: t);
        }
        if (whole != oldWhole) {
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Wholesale price of $name changed to ${whole == null ? 'none' : 'UGX ${shillings(whole)}'} (Quick Edit)',
              entity: 'product', entityId: id, now: t);
        }
        if (cost != oldCost) {
          audit(db, userId: session.userId, action: 'cost_change',
              summary: 'Cost of $name changed from UGX ${shillings(oldCost)} to UGX ${shillings(cost)} (Quick Edit)', entity: 'product', entityId: id, now: t);
        }
        recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
        n++;
      }
      if (n > 0) audit(db, userId: session.userId, action: 'quick_edit', summary: 'Quick Edit: $n medicine${n == 1 ? '' : 's'} changed', now: t);
    });
    return n;
  }

  /// Sells a medicine by a smaller unit from now on: one old [unit] holds [perOld] of the [newUnit] (a box of 100 tablets).
  /// Stock on every batch is multiplied by a movement of its own (movements are never changed), batch costs, the price,
  /// cost and wholesale price are divided, the reorder level and packs are multiplied, and the old unit becomes a pack at
  /// its old price, so the till still sells a whole box for what it did. Past sales keep the unit they were sold in.
  void changeUnit(Session session, String productId, {required String newUnit, required int perOld, String? packName, DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    final unit = newUnit.trim().toLowerCase();
    if (unit.isEmpty) throw StockRefused('Name the new unit, such as tablet');
    if (perOld < 2) throw StockRefused('Say how many of the new unit are in one of the old (2 or more)');
    if (perOld > 10000) throw StockRefused('Keep it to 10,000 or fewer in one');
    final t = now ?? DateTime.now();
    final rows = db.select('SELECT * FROM product WHERE id = ?', [productId]);
    if (rows.isEmpty) throw StockRefused('That medicine is no longer on the list');
    final p = rows.first;
    final oldUnit = p['unit']! as String;
    if (p['is_kit'] == 1) throw StockRefused('A kit has no unit of its own');
    if (unit == oldUnit.toLowerCase()) throw StockRefused('It is already sold by the $unit');
    if (StockControl(db).openCount() != null) throw StockRefused('Finish the open stock count first');
    if (db.select('SELECT 1 FROM purchase_order_line l JOIN purchase_order o ON o.id = l.order_id '
        "WHERE l.product_id = ? AND o.status IN ('requested', 'draft', 'sent')", [productId]).isNotEmpty) {
      throw StockRefused('An open purchase order has it: receive or cancel that first');
    }
    if (db.select('SELECT 1 FROM kit_item WHERE product_id = ?', [productId]).isNotEmpty) {
      throw StockRefused('A kit uses it: take it out of the kit first');
    }
    final name = p['name']! as String;
    final f = perOld;
    int down(int v) => (v / f).round();
    final oldPacks = packsOf(db, [productId])[productId] ?? const <Pack>[];
    final label = (packName ?? '').trim().isNotEmpty
        ? packName!.trim()
        : '${oldUnit.isEmpty ? 'Pack' : oldUnit[0].toUpperCase()}${oldUnit.length > 1 ? oldUnit.substring(1) : ''}';
    final packs = [
      Pack(label, f, retailPrice: p['retail_price']! as int, wholesalePrice: p['wholesale_price'] as int?),
      for (final k in oldPacks) Pack(k.name, k.size * f, retailPrice: k.retailPrice, wholesalePrice: k.wholesalePrice),
    ];
    final sellAs = p['sell_as'] as int?;
    final at = t.millisecondsSinceEpoch;
    final today = dayOf(t);
    db.transaction(() {
      final moves = <Map<String, Object?>>[];
      for (final b in db.select('SELECT id, qty, cost FROM batch WHERE product_id = ?', [productId])) {
        final qty = b['qty']! as int;
        db.execute('UPDATE batch SET cost = ? WHERE id = ?', [down(b['cost']! as int), b['id']]);
        if (qty == 0) continue;
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'adjust', 'unit_change', ?, ?, ?)",
            [mid, at, today, b['id'], productId, qty * (f - 1), productId, session.userId, 'Now by the $unit: 1 $oldUnit = $f']);
        moves.add({'id': mid, 'batchId': b['id'], 'qty': qty * (f - 1)});
      }
      final wholesale = p['wholesale_price'] as int?;
      db.execute(
          'UPDATE product SET unit = ?, retail_price = ?, wholesale_price = ?, cost = ?, reorder_level = ?, sell_as = ?, loose = 1, '
          'updated_at = ? WHERE id = ?',
          [unit, down(p['retail_price']! as int), wholesale == null ? null : down(wholesale), down(p['cost']! as int),
            (p['reorder_level']! as int) * f, sellAs == null ? f : sellAs * f, at, productId]);
      savePacks(db, productId, packs);
      audit(db, userId: session.userId, action: 'unit_change',
          summary: '$name now sold by the $unit: one $oldUnit is $f. Stock, prices and packs changed to match',
          entity: 'product', entityId: productId, now: t);
      recordChange(db, t, session.tillCode, 'unit_change', productId,
          {'productId': productId, 'oldUnit': oldUnit, 'unit': unit, 'per': f, 'at': at, 'userId': session.userId, 'movements': moves});
      recordChange(db, t, session.tillCode, 'product', productId, productRecord(db, productId));
    });
  }

  /// Every movement of one medicine, newest first, with the balance after each.
  List<StockCardLine> card(String productId, {int limit = 300}) {
    final rows = db.select('''
      SELECT m.at, CASE WHEN m.doc_type IN ('supplier_return', 'unit_change', 'opening_stock') THEN m.doc_type ELSE m.kind END AS kind, m.qty, m.doc_type, m.doc_id,
        m.note, b.batch_no, b.expiry, u.name AS user_name,
        COALESCE(s.number, r.number, pu.number, a.number, c.number, sr.number, '') AS doc_number,
        SUM(m.qty) OVER (ORDER BY m.at, m.rowid) AS balance
      FROM stock_movement m JOIN batch b ON b.id = m.batch_id JOIN app_user u ON u.id = m.user_id
      LEFT JOIN sale s ON m.doc_type = 'sale' AND s.id = m.doc_id
      LEFT JOIN sale_return r ON m.doc_type = 'return' AND r.id = m.doc_id
      LEFT JOIN purchase pu ON m.doc_type = 'purchase' AND pu.id = m.doc_id
      LEFT JOIN stock_adjust a ON m.doc_type = 'adjust' AND a.id = m.doc_id
      LEFT JOIN stock_count c ON m.doc_type = 'count' AND c.id = m.doc_id
      LEFT JOIN supplier_return sr ON m.doc_type = 'supplier_return' AND sr.id = m.doc_id
      WHERE m.product_id = ? ORDER BY m.at DESC, m.rowid DESC LIMIT ?''', [productId, limit]);
    return [
      for (final r in rows)
        StockCardLine(
          at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
          kind: r['kind']! as String,
          qty: r['qty']! as int,
          balance: r['balance']! as int,
          document: r['doc_number']! as String,
          batch: r['batch_no']! as String,
          expiry: r['expiry'] as String?,
          user: r['user_name']! as String,
          note: r['note']! as String,
        ),
    ];
  }
}

class StockCardLine {
  const StockCardLine({
    required this.at,
    required this.kind,
    required this.qty,
    required this.balance,
    required this.document,
    required this.batch,
    required this.expiry,
    required this.user,
    required this.note,
  });
  final DateTime at;
  final String kind;
  final int qty;
  final int balance;
  final String document;
  final String batch;
  final String? expiry;
  final String user;
  final String note;

  String get kindLabel => switch (kind) {
        'receive' => 'Received',
        'sale' => 'Sold',
        'sale_return' => 'Returned',
        'adjust' => 'Adjusted',
        'supplier_return' => 'Back to supplier',
        'unit_change' => 'Unit changed',
        'opening_stock' => 'Opening stock',
        'count' => 'Counted',
        'expire' => 'Expired',
        'transfer_out' => 'Sent out',
        'transfer_in' => 'Came in',
        'reverse' => 'Reversed',
        _ => kind,
      };
}

// ---------------------------------------------------------------------------------------------------------------------
// Suppliers and deliveries

class SupplierRow {
  const SupplierRow({required this.id, required this.name, required this.phone, required this.email, required this.address,
    required this.active, required this.owed, required this.lastDelivery, this.contact = '', this.tin = '', this.bought = 0});
  final String contact; // the person to ask for
  final String tin;
  final int bought; // every delivery from them, after corrections

  final String id;
  final String name;
  final String phone;
  final String email;
  final String address;
  final bool active;
  final int owed;
  final DateTime? lastDelivery;
}

/// One line of a delivery as typed: so many packs of a size, what the line cost, and the batch.
class ReceiveLine {
  const ReceiveLine({
    required this.productId,
    required this.packs,
    this.packSize = 1,
    required this.total,
    this.batchNo = '',
    required this.expiry,
    this.newPrice,
  });
  final String productId;
  final int packs;
  final int packSize;
  final int total;
  final String batchNo;
  final String? expiry; // YYYY-MM-DD
  final int? newPrice;
  int get qty => packs * packSize;
  int get unitCost => qty == 0 ? 0 : (total / qty).round();
}

class Delivery {
  const Delivery({
    required this.supplierId,
    this.invoiceNo = '',
    required this.invoiceDate,
    required this.lines,
    this.paid = 0,
    this.paidWith = '',
    this.note = '',
    this.orderId,
    this.invoiceTotal,
  });
  final int? invoiceTotal; // the total printed on the invoice, when typed: the lines must add up to it
  final String supplierId;
  final String? orderId; // the purchase order this delivery fills, which becomes Received
  final String invoiceNo;
  final String invoiceDate;
  final List<ReceiveLine> lines;
  final int paid;
  final String paidWith; // '', cash, bank, mobile_money
  final String note;
  int get total => lines.fold(0, (a, l) => a + l.total);
}

class PurchaseRow {
  const PurchaseRow(this.id, this.number, this.supplier, this.invoiceNo, this.invoiceDate, this.at, this.total, this.paid, this.lines, this.user);
  final String id;
  final String number;
  final String supplier;
  final String invoiceNo;
  final String invoiceDate;
  final DateTime at;
  final int total;
  final int paid;
  final int lines;
  final String user;
}

class Purchasing {
  Purchasing(this.db);
  final AppDatabase db;

  static const owedSql = '''
    (SELECT COALESCE(SUM(total - paid), 0) FROM purchase WHERE supplier_id = s.id)
    + (SELECT COALESCE(SUM(total_change), 0) FROM purchase_correction WHERE supplier_id = s.id)
    - (SELECT COALESCE(SUM(amount), 0) FROM supplier_payment WHERE supplier_id = s.id)
    - (SELECT COALESCE(SUM(total), 0) FROM supplier_return WHERE supplier_id = s.id AND settled = 'credit')''';

  List<SupplierRow> suppliers({String query = '', bool withInactive = false}) => [
        for (final r in db.select('''
          SELECT s.*, $owedSql AS owed, (SELECT MAX(at) FROM purchase WHERE supplier_id = s.id) AS last,
            (SELECT COALESCE(SUM(total), 0) FROM purchase WHERE supplier_id = s.id)
              + (SELECT COALESCE(SUM(total_change), 0) FROM purchase_correction WHERE supplier_id = s.id) AS bought
          FROM supplier s WHERE (? = '' OR s.name LIKE ?) AND (? OR s.active = 1) ORDER BY s.name COLLATE NOCASE''',
            [query.trim(), '%${query.trim()}%', withInactive ? 1 : 0]))
          SupplierRow(
            id: r['id']! as String,
            name: r['name']! as String,
            phone: r['phone']! as String,
            email: r['email']! as String,
            address: r['address']! as String,
            active: r['active'] == 1,
            owed: r['owed']! as int,
            lastDelivery: r['last'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['last']! as int),
            contact: r['contact']! as String,
            tin: r['tin']! as String,
            bought: r['bought']! as int,
          ),
      ];

  int owedTo(String supplierId) =>
      db.select('SELECT $owedSql AS owed FROM supplier s WHERE s.id = ?', [supplierId]).first['owed']! as int;

  /// Adds or changes a supplier. A name already used is refused, whatever its capitals.
  String saveSupplier(Session session,
      {String? id, required String name, String phone = '', String email = '', String address = '', bool active = true, String contact = '',
      String tin = '', DateTime? now}) {
    if (!session.can('receive') && !session.can('money')) throw StockRefused('Your role may not change suppliers');
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.length < 2) throw StockRefused('Give the supplier a name');
    final e = email.trim();
    if (e.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) throw StockRefused('That email address does not look right');
    final tax = tin.replaceAll(RegExp(r'\s'), '');
    if (tax.isNotEmpty && !RegExp(r'^[0-9]{10}$').hasMatch(tax)) throw StockRefused('A TIN is 10 digits');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final clash = db.select('SELECT id FROM supplier WHERE name = ? COLLATE NOCASE AND id <> ?', [n, id ?? '']);
      if (clash.isNotEmpty) throw StockRefused('$n is already a supplier');
      final sid = id ?? newId();
      db.execute(
          'INSERT INTO supplier (id, name, phone, email, address, active, contact, tin, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, email = excluded.email, '
          'address = excluded.address, active = excluded.active, contact = excluded.contact, tin = excluded.tin, '
          'updated_at = excluded.updated_at',
          [sid, n, phone.trim(), e, address.trim(), active ? 1 : 0, contact.trim(), tax, t.millisecondsSinceEpoch]);
      if (id == null) audit(db, userId: session.userId, action: 'supplier_add', summary: 'Supplier added: $n', entity: 'supplier', entityId: sid, now: t);
      recordChange(db, t, session.tillCode, 'supplier', sid, rowOf(db, 'supplier', sid));
      return sid;
    });
  }

  /// Things worth a second look before a delivery is saved. None of them stops it.
  List<String> warnings(Delivery d, {required DateTime now}) {
    final out = <String>[];
    final rules = Settings.read(db);
    final today = dayOf(now);
    final soon = dayOf(now.add(const Duration(days: 180)));
    final invDay = DateTime.tryParse(d.invoiceDate);
    if (invDay != null && now.difference(invDay).inDays > 3) out.add('The invoice date is more than 3 days ago');
    if (d.invoiceNo.trim().isNotEmpty &&
        db.select('SELECT 1 FROM purchase WHERE supplier_id = ? AND invoice_no = ? COLLATE NOCASE', [d.supplierId, d.invoiceNo.trim()]).isNotEmpty) {
      out.add('Invoice ${d.invoiceNo.trim()} from this supplier was already received');
    }
    for (final l in d.lines) {
      final p = db.select('SELECT name, cost, retail_price FROM product WHERE id = ?', [l.productId]);
      if (p.isEmpty) continue;
      final name = p.first['name']! as String;
      final last = p.first['cost']! as int;
      final price = l.newPrice ?? p.first['retail_price']! as int;
      if (last > 0 && l.unitCost >= last * 2) out.add('$name costs ${l.unitCost} a unit, twice the last cost or more (was $last)');
      if (last > 0 && l.unitCost * 2 <= last && l.unitCost > 0) out.add('$name costs ${l.unitCost} a unit, half the last cost or less (was $last)');
      if (l.unitCost > price) out.add('$name will sell below its cost (cost ${l.unitCost}, price $price)');
      // The cost of one pack typed as the line total: the units come out far too cheap.
      final onePack = last * l.packSize;
      if (l.packs >= 2 && last > 0 && (l.total - onePack).abs() * 5 <= onePack) {
        out.add('$name: UGX ${shillings(l.total)} looks like the cost of one ${l.packSize > 1 ? 'pack' : 'unit'}, not of all ${l.packs}. '
            'Type what the whole line cost');
      }
      final keep = marginOf(price, l.unitCost);
      if (keep != null && l.unitCost <= price && keep < rules.targetMarginPct) {
        out.add('$name keeps $keep% at UGX ${shillings(price)}; to keep ${rules.targetMarginPct}% sell at '
            'UGX ${shillings(priceForMargin(l.unitCost, rules.targetMarginPct, roundTo: rules.priceRoundTo))}');
      }
      if (l.expiry != null && l.expiry!.compareTo(soon) < 0 && l.expiry!.compareTo(today) >= 0) out.add('$name expires in under 6 months (${l.expiry})');
      final most = db.select('SELECT COALESCE(MAX(qty), 0) AS m FROM purchase_line WHERE product_id = ?', [l.productId]).first['m']! as int;
      if (most > 0 && l.qty >= most * 5 && l.qty >= 20) out.add('$name: ${l.qty} units is five times the most ever received');
    }
    return out;
  }

  /// Saves a delivery: stock goes up batch by batch, costs and any new prices are set, and the unpaid part is owed to the
  /// supplier. Cash paid on the spot leaves the drawer of the open shift. All of it is one transaction.
  (String id, String number) receive(Session session, Delivery d, {DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not receive deliveries');
    final t = now ?? DateTime.now();
    final today = dayOf(t);
    if (d.lines.isEmpty) throw StockRefused('Add at least one medicine');
    if (DateTime.tryParse(d.invoiceDate) == null) throw StockRefused('Enter the invoice date');
    if (d.invoiceDate.compareTo(today) > 0) throw StockRefused('The invoice date cannot be in the future');
    for (final l in d.lines) {
      if (l.packs <= 0) throw StockRefused('Every line needs a quantity');
      if (l.packSize < 1) throw StockRefused('A pack holds at least one unit');
      if (l.total < 0) throw StockRefused('A line cannot cost less than zero');
      if (l.expiry == null || DateTime.tryParse(l.expiry!) == null) throw StockRefused('Every line needs its expiry date');
      if (l.expiry!.compareTo(today) <= 0) throw StockRefused('A line has expired already (${l.expiry})');
      if (l.newPrice != null && l.newPrice! < 0) throw StockRefused('A price cannot be less than zero');
      if (l.batchNo.length > 40) throw StockRefused('Keep batch numbers to 40 characters');
    }
    final total = d.total;
    if (d.invoiceTotal != null && d.invoiceTotal != total) {
      throw StockRefused('The lines add up to UGX ${shillings(total)} but the invoice says UGX ${shillings(d.invoiceTotal!)}. '
          'Check each line against the invoice');
    }
    if (d.paid < 0 || d.paid > total) throw StockRefused('Paid now must be between 0 and the delivery total');
    if (d.paid > 0 && !const ['cash', 'bank', 'mobile_money'].contains(d.paidWith)) throw StockRefused('Say how it was paid');
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final sup = db.select('SELECT name FROM supplier WHERE id = ?', [d.supplierId]);
      if (sup.isEmpty) throw StockRefused('Pick the supplier');
      final supplier = sup.first['name']! as String;
      String? shiftId;
      if (d.paid > 0 && d.paidWith == 'cash') {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw StockRefused('Open a shift to pay from the drawer');
      }
      final id = newId();
      final number = takeNumber(db, 'purchase', session.tillCode, 'GRN');
      db.execute(
          'INSERT INTO purchase (id, number, supplier_id, invoice_no, invoice_date, at, day, user_id, total, paid, paid_with, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, d.supplierId, d.invoiceNo.trim(), d.invoiceDate, at, today, session.userId, total, d.paid,
            d.paid > 0 ? d.paidWith : '', shiftId, d.note.trim()]);
      final lines = <Map<String, Object?>>[];
      final changed = <String>{};
      for (var i = 0; i < d.lines.length; i++) {
        final l = d.lines[i];
        final p = db.select('SELECT name, retail_price FROM product WHERE id = ?', [l.productId]);
        if (p.isEmpty) throw StockRefused('A medicine on the delivery is no longer on the list');
        final batchNo = l.batchNo.trim();
        // The same batch number and expiry of one medicine is one batch.
        final found = batchNo.isEmpty
            ? const <Map<String, Object?>>[]
            : db.select('SELECT id FROM batch WHERE product_id = ? AND batch_no = ? AND expiry = ?', [l.productId, batchNo, l.expiry]);
        final batchId = found.isEmpty ? newId() : found.first['id']! as String;
        if (found.isEmpty) {
          db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
              [batchId, l.productId, batchNo, l.expiry, l.unitCost, at]);
        } else {
          db.execute('UPDATE batch SET cost = ? WHERE id = ?', [l.unitCost, batchId]);
        }
        final lineId = newId();
        db.execute(
            'INSERT INTO purchase_line (id, purchase_id, line_no, product_id, batch_id, packs, pack_size, qty, total, unit_cost, new_price) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [lineId, id, i + 1, l.productId, batchId, l.packs, l.packSize, l.qty, l.total, l.unitCost, l.newPrice]);
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, line_id, user_id) '
            "VALUES (?, ?, ?, ?, ?, ?, 'receive', 'purchase', ?, ?, ?)",
            [mid, at, today, batchId, l.productId, l.qty, id, lineId, session.userId]);
        final oldPrice = p.first['retail_price']! as int;
        final name = p.first['name']! as String;
        if (l.newPrice != null && l.newPrice != oldPrice) {
          db.execute('UPDATE product SET retail_price = ?, cost = ?, updated_at = ? WHERE id = ?', [l.newPrice, l.unitCost, at, l.productId]);
          audit(db, userId: session.userId, action: 'price_change',
              summary: 'Price of $name changed from UGX ${shillings(oldPrice)} to UGX ${shillings(l.newPrice!)} on $number',
              entity: 'product', entityId: l.productId, now: t);
        } else {
          db.execute('UPDATE product SET cost = ?, updated_at = ? WHERE id = ?', [l.unitCost, at, l.productId]);
        }
        changed.add(l.productId);
        lines.add({'id': lineId, 'lineNo': i + 1, 'productId': l.productId, 'batchId': batchId, 'batchNo': batchNo, 'expiry': l.expiry,
          'packs': l.packs, 'packSize': l.packSize, 'qty': l.qty, 'total': l.total, 'unitCost': l.unitCost, 'newPrice': l.newPrice,
          'movementId': mid});
      }
      if (d.orderId != null) PurchaseOrders(db).markReceived(session, d.orderId!, id, t);
      if (shiftId != null) _drawerOut(session, shiftId, t, d.paid, 'Supplier paid: $supplier, $number');
      recordChange(db, t, session.tillCode, 'purchase', id, {
        'id': id, 'number': number, 'supplierId': d.supplierId, 'invoiceNo': d.invoiceNo.trim(), 'invoiceDate': d.invoiceDate,
        'at': at, 'day': today, 'userId': session.userId, 'total': total, 'paid': d.paid, 'paidWith': d.paidWith, 'shiftId': shiftId,
        'note': d.note.trim(), 'orderId': d.orderId, 'lines': lines,
      });
      for (final pid in changed) {
        recordChange(db, t, session.tillCode, 'product', pid, productRecord(db, pid));
      }
      audit(db, userId: session.userId, action: 'receive',
          summary: 'Delivery $number from $supplier: ${d.lines.length} line${d.lines.length == 1 ? '' : 's'}, UGX ${shillings(total)}'
              '${d.paid < total ? ', UGX ${shillings(total - d.paid)} owed' : ''}',
          entity: 'purchase', entityId: id, now: t);
      return (id, number);
    });
  }

  /// Cash out of the drawer for a payment made from it, checked against what should be there.
  void _drawerOut(Session session, String shiftId, DateTime t, int amount, String reason) {
    final cash = _expectedCash(shiftId);
    if (amount > cash) throw StockRefused('Only UGX ${shillings(cash)} should be in the drawer');
    final id = newId();
    db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, ?, ?, ?, 'paid_out', ?, ?)",
        [id, shiftId, t.millisecondsSinceEpoch, dayOf(t), session.userId, amount, reason]);
    recordChange(db, t, session.tillCode, 'cash_movement', id, {
      'id': id, 'shiftId': shiftId, 'at': t.millisecondsSinceEpoch, 'day': dayOf(t), 'userId': session.userId, 'kind': 'paid_out',
      'amount': amount, 'reason': reason,
    });
  }

  int _expectedCash(String shiftId) => expectedCashIn(db, shiftId);

  List<PurchaseRow> deliveries({String? supplierId, String query = '', int limit = 200}) => [
        for (final r in db.select('''
          SELECT p.id, p.number, s.name AS supplier, p.invoice_no, p.invoice_date, p.at, p.total, p.paid, u.name AS user_name,
            (SELECT COUNT(*) FROM purchase_line WHERE purchase_id = p.id) AS n
          FROM purchase p JOIN supplier s ON s.id = p.supplier_id JOIN app_user u ON u.id = p.user_id
          WHERE (? IS NULL OR p.supplier_id = ?) AND (? = '' OR p.number LIKE ? OR p.invoice_no LIKE ? OR s.name LIKE ?)
          ORDER BY p.at DESC LIMIT ?''', [supplierId, supplierId, query, '%$query%', '%$query%', '%$query%', limit]))
          PurchaseRow(r['id']! as String, r['number']! as String, r['supplier']! as String, r['invoice_no']! as String,
              r['invoice_date']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['total']! as int, r['paid']! as int,
              r['n']! as int, r['user_name']! as String),
      ];

  /// Payments made to a supplier, newest first: on delivery and afterwards.
  List<(String number, DateTime at, int amount, String method)> payments(String supplierId) => [
        for (final r in db.select('''
          SELECT number, at, amount, method FROM supplier_payment WHERE supplier_id = ?1
          UNION ALL SELECT number, at, paid, paid_with FROM purchase WHERE supplier_id = ?1 AND paid > 0
          ORDER BY at DESC''', [supplierId]))
          (r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['amount']! as int, r['method']! as String),
      ];

  /// Pays a supplier against what is owed. Cash comes out of the drawer of the open shift.
  String pay(Session session, {required String supplierId, required int amount, required String method, String reference = '',
      String note = '', DateTime? now}) {
    if (!session.can('money')) throw StockRefused('Your role may not pay suppliers');
    if (amount <= 0) throw StockRefused('Enter an amount');
    if (!const ['cash', 'bank', 'mobile_money'].contains(method)) throw StockRefused('Say how it was paid');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final sup = db.select('SELECT name FROM supplier WHERE id = ?', [supplierId]);
      if (sup.isEmpty) throw StockRefused('Pick the supplier');
      final owed = owedTo(supplierId);
      if (amount > owed) throw StockRefused('Only UGX ${shillings(owed)} is owed to ${sup.first['name']}');
      String? shiftId;
      if (method == 'cash') {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw StockRefused('Open a shift to pay from the drawer');
      }
      final id = newId();
      final number = takeNumber(db, 'supplier_payment', session.tillCode, 'SP');
      final at = t.millisecondsSinceEpoch;
      db.execute(
          'INSERT INTO supplier_payment (id, number, supplier_id, amount, method, reference, at, day, user_id, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, supplierId, amount, method, reference.trim(), at, dayOf(t), session.userId, shiftId, note.trim()]);
      if (shiftId != null) _drawerOut(session, shiftId, t, amount, 'Supplier paid: ${sup.first['name']}, $number');
      recordChange(db, t, session.tillCode, 'supplier_payment', id, {
        'id': id, 'number': number, 'supplierId': supplierId, 'amount': amount, 'method': method, 'reference': reference.trim(),
        'at': at, 'day': dayOf(t), 'userId': session.userId, 'shiftId': shiftId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'supplier_pay',
          summary: 'Paid ${sup.first['name']} UGX ${shillings(amount)} by ${methodWords(method)} ($number)',
          entity: 'supplier', entityId: supplierId, now: t);
      return number;
    });
  }
}

String methodWords(String method) => switch (method) {
      'cash' => 'cash',
      'bank' => 'bank',
      'mobile_money' => 'mobile money',
      'card' => 'card',
      'credit' => 'on credit',
      'insurance' => 'billed to insurers',
      _ => method,
    };

/// What should be in the drawer of [shiftId] now: float, cash sales, less cash refunds, plus paid in, less paid out.
int expectedCashIn(AppDatabase db, String shiftId) {
  final r = db.select('''
    SELECT s.opening_float
      + (SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale x ON x.id = p.sale_id WHERE x.shift_id = s.id AND p.method = 'cash')
      - (SELECT COALESCE(SUM(p.amount), 0) FROM refund_payment p JOIN sale_return r ON r.id = p.return_id
           WHERE r.shift_id = s.id AND p.method = 'cash')
      + (SELECT COALESCE(SUM(amount), 0) FROM cash_movement WHERE shift_id = s.id AND kind = 'paid_in')
      - (SELECT COALESCE(SUM(amount), 0) FROM cash_movement WHERE shift_id = s.id AND kind = 'paid_out') AS expected
    FROM shift s WHERE s.id = ?''', [shiftId]);
  return r.first['expected']! as int;
}

// ---------------------------------------------------------------------------------------------------------------------
// Adjustments, expiry and counts

class AdjustLine {
  const AdjustLine(this.batchId, this.qty);
  final String batchId;
  final int qty; // positive: put back; negative: taken off
}

class StockControl {
  StockControl(this.db);
  final AppDatabase db;

  /// The biggest single loss at cost among [lines] when it passes the pharmacy's loss limit and [session] may not
  /// approve it themselves: then a manager's PIN is needed. Null when none is needed.
  int? adjustNeedsApproval(Session session, String reason, List<AdjustLine> lines) {
    if (reason == 'Expired') return null;
    var worst = 0;
    for (final l in lines) {
      if (l.qty >= 0) continue;
      final b = db.select('SELECT cost FROM batch WHERE id = ?', [l.batchId]);
      if (b.isEmpty) continue;
      final loss = -l.qty * (b.first['cost']! as int);
      if (loss > worst) worst = loss;
    }
    return _overLimit(session, worst);
  }

  /// As [adjustNeedsApproval], for the lines of a count about to be posted.
  int? countNeedsApproval(Session session, String countId) {
    var worst = 0;
    for (final l in lines(countId)) {
      final loss = -l.diff * l.cost;
      if (loss > worst) worst = loss;
    }
    return _overLimit(session, worst);
  }

  /// The worst loss when uncounted batches of the counted medicines are set to nought as well.
  int? _zeroLoss(Session session, String countId) {
    var worst = 0;
    for (final l in lines(countId)) {
      final loss = -l.diff * l.cost;
      if (loss > worst) worst = loss;
    }
    for (final b in db.select('''
      SELECT b.qty * b.cost AS v FROM batch b WHERE b.qty > 0 AND b.product_id IN (SELECT product_id FROM stock_count_line WHERE count_id = ?)
      AND b.id NOT IN (SELECT batch_id FROM stock_count_line WHERE count_id = ?)''', [countId, countId])) {
      final v = b['v']! as int;
      if (v > worst) worst = v;
    }
    return _overLimit(session, worst);
  }

  int? _overLimit(Session session, int worst) {
    final limit = Settings.read(db).stockLossLimit;
    if (limit <= 0 || worst <= limit || session.can('approve')) return null;
    return worst;
  }

  /// People who may approve a large loss with their PIN, other than [exceptUserId].
  List<Person> approvers(String exceptUserId) => [
        for (final p in People(db).all(activeOnly: true))
          if (p.id != exceptUserId && permissionsOf(db, p.role).contains('approve')) p,
      ];

  /// Checks the manager's PIN for a loss over the limit. Done before the change itself, so wrong tries count.
  String _approved(Session session, int loss, String? approverId, String? approverPin, DateTime t) {
    if (approverId == null || approverPin == null || approverPin.isEmpty) {
      throw StockRefused('A loss of UGX ${shillings(loss)} at cost is over the limit of '
          'UGX ${shillings(Settings.read(db).stockLossLimit)}: a manager must approve it with their PIN');
    }
    if (!approvers(session.userId).any((p) => p.id == approverId)) throw StockRefused('That person may not approve stock losses');
    final check = People(db).check(approverId, approverPin, now: t);
    if (check is! PinOk) {
      final name = People(db).byId(approverId)?.name ?? '';
      throw StockRefused(check is PinLocked ? '$name is locked out after wrong PINs' : 'That PIN is not right for $name');
    }
    return approverId;
  }

  String _byWhom(String? approver) => approver == null ? '' : ', approved by ${People(db).byId(approver)?.name ?? ''}';

  /// Takes stock off or puts it back by hand, with a reason. A batch never goes below zero. A line losing more than
  /// the loss limit at cost needs [approverId] and [approverPin] when [session] may not approve.
  String adjust(Session session, {required String reason, required List<AdjustLine> lines, String note = '', DateTime? now,
      String? approverId, String? approverPin}) {
    if (!session.can('stock_adjust')) throw StockRefused('Your role may not correct stock by hand');
    if (!adjustReasons.contains(reason)) throw StockRefused('Pick a reason');
    final n = note.trim();
    if ((reason == 'Correction' || reason == 'Lost or stolen') && n.isEmpty) throw StockRefused('Say what happened');
    if (n.length > 200) throw StockRefused('Keep the note to 200 characters');
    final real = lines.where((l) => l.qty != 0).toList();
    if (real.isEmpty) throw StockRefused('Enter how many to take off or put back');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final kind = reason == 'Expired' ? 'expire' : 'adjust';
    final loss = adjustNeedsApproval(session, reason, real);
    final approver = loss == null ? null : _approved(session, loss, approverId, approverPin, t);
    return db.transaction(() {
      final id = newId();
      final number = takeNumber(db, 'adjust', session.tillCode, 'ADJ');
      db.execute('INSERT INTO stock_adjust (id, number, at, day, user_id, reason, note, approver_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, at, dayOf(t), session.userId, reason, n, approver]);
      final moves = <Map<String, Object?>>[];
      var value = 0;
      for (final l in real) {
        final b = db.select('SELECT b.product_id, b.qty, b.cost, p.name FROM batch b JOIN product p ON p.id = b.product_id WHERE b.id = ?', [l.batchId]);
        if (b.isEmpty) throw StockRefused('A batch is no longer there');
        final have = b.first['qty']! as int;
        if (have + l.qty < 0) throw StockRefused('Only $have of ${b.first['name']} in that batch');
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, ?, 'adjust', ?, ?, ?)",
            [mid, at, dayOf(t), l.batchId, b.first['product_id'], l.qty, kind, id, session.userId, reason]);
        value += l.qty * (b.first['cost']! as int);
        moves.add({'id': mid, 'batchId': l.batchId, 'productId': b.first['product_id'], 'qty': l.qty, 'kind': kind});
      }
      recordChange(db, t, session.tillCode, 'stock_adjust', id, {
        'id': id, 'number': number, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'reason': reason, 'note': n, 'movements': moves,
        'approverId': ?approver,
      });
      audit(db, userId: session.userId, action: 'stock_adjust',
          summary: 'Stock adjusted ($reason) on $number: ${real.length} batches, ${value < 0 ? 'UGX ${shillings(-value)} off' : 'UGX ${shillings(value)} back'} at cost${_byWhom(approver)}',
          entity: 'stock_adjust', entityId: id, now: t);
      return number;
    });
  }

  /// Adjustments made, newest first, with how many batches and their worth at cost (negative: taken off).
  List<(String number, DateTime at, String reason, String note, String user, int batches, int value)> adjustments({int limit = 100}) => [
        for (final r in db.select('''
          SELECT a.number, a.at, a.reason, a.note, u.name AS user_name, COUNT(m.id) AS n, COALESCE(SUM(m.qty * b.cost), 0) AS v
          FROM stock_adjust a JOIN app_user u ON u.id = a.user_id
          LEFT JOIN stock_movement m ON m.doc_type = 'adjust' AND m.doc_id = a.id LEFT JOIN batch b ON b.id = m.batch_id
          GROUP BY a.id ORDER BY a.at DESC LIMIT ?''', [limit]))
          (r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['reason']! as String, r['note']! as String,
            r['user_name']! as String, r['n']! as int, r['v']! as int),
      ];

  /// Batches that expire on or before [until] and still have stock, soonest first.
  List<ExpiryRow> expiring(String until) => [
        for (final r in db.select('''
          SELECT b.id, b.batch_no, b.expiry, b.qty, b.cost, p.id AS product_id, p.name, p.unit, p.shelf
          FROM batch b JOIN product p ON p.id = b.product_id
          WHERE b.qty > 0 AND b.expiry IS NOT NULL AND b.expiry <= ? ORDER BY b.expiry, p.name''', [until]))
          ExpiryRow(r['id']! as String, r['product_id']! as String, r['name']! as String, r['unit']! as String, r['batch_no']! as String,
              r['expiry']! as String, r['qty']! as int, r['cost']! as int, r['shelf']! as String),
      ];

  /// Takes every expired batch off the shelf in one adjustment. Returns its number, or null when nothing has expired.
  String? writeOffExpired(Session session, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final yesterday = dayOf(t.subtract(const Duration(days: 1)));
    final rows = expiring(yesterday);
    if (rows.isEmpty) return null;
    return adjust(session, reason: 'Expired', lines: [for (final r in rows) AdjustLine(r.batchId, -r.qty)], now: t);
  }

  // --- counts

  List<CountRow> counts({int limit = 50}) => [
        for (final r in db.select('''
          SELECT c.*, u.name AS user_name, (SELECT COUNT(*) FROM stock_count_line WHERE count_id = c.id) AS n
          FROM stock_count c JOIN app_user u ON u.id = c.started_by ORDER BY c.started_at DESC LIMIT ?''', [limit]))
          CountRow(r['id']! as String, r['number']! as String, r['name']! as String, r['blind'] == 1, r['status']! as String,
              DateTime.fromMillisecondsSinceEpoch(r['started_at']! as int), r['user_name']! as String, r['n']! as int,
              r['summary']! as String, scope: r['scope']! as String, scopeLabel: r['scope_label']! as String),
      ];

  CountRow? openCount() {
    final c = counts(limit: 200).where((c) => c.status == 'open');
    return c.isEmpty ? null : c.first;
  }

  String startCount(Session session, {required String name, bool blind = true, DateTime? now, CountScope scope = const CountScope.all()}) {
    if (!session.can('count') && !session.can('stock_edit')) throw StockRefused('Your role may not start a stock count');
    final n = name.trim().isEmpty ? 'Stock count' : name.trim();
    final t = now ?? DateTime.now();
    return db.transaction(() {
      if (openCount() != null) throw StockRefused('Finish the open count first');
      final id = newId();
      final number = takeNumber(db, 'count', session.tillCode, 'SC');
      final ids = scope.kind == 'all' || scope.kind == 'empty' ? const <String>[] : countScopeIds(scope, today: dayOf(t));
      if (scope.kind != 'all' && scope.kind != 'empty' && ids.isEmpty) throw StockRefused('Nothing to count in that choice');
      final label = scope.label(db);
      db.execute('INSERT INTO stock_count (id, number, name, blind, started_at, started_by, scope, scope_label) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, n, blind ? 1 : 0, t.millisecondsSinceEpoch, session.userId, scope.kind, label]);
      for (final pid in ids) {
        db.execute('INSERT OR IGNORE INTO stock_count_item (count_id, product_id) VALUES (?, ?)', [id, pid]);
      }
      audit(db, userId: session.userId, action: 'count_start',
          summary: 'Stock count $number started: $n ($label${ids.isEmpty ? '' : ', ${ids.length} items'})', entity: 'stock_count', entityId: id, now: t);
      return id;
    });
  }

  /// The medicines in stock that [scope] covers, as RxPOS picks them.
  List<String> countScopeIds(CountScope scope, {required String today}) {
    final stocked = db.select('''
      SELECT p.id, p.shelf, p.form,
        COALESCE((SELECT SUM(CASE WHEN b.qty > 0 THEN b.qty * COALESCE(NULLIF(b.cost, 0), p.cost) ELSE 0 END) FROM batch b WHERE b.product_id = p.id), 0) AS value
      FROM product p WHERE p.is_kit = 0 AND p.merged_into IS NULL AND p.active = 1
        AND COALESCE((SELECT SUM(qty) FROM batch WHERE product_id = p.id), 0) > 0
      ORDER BY p.name COLLATE NOCASE''');
    final size = scope.size < 1 ? 1 : scope.size;
    switch (scope.kind) {
      case 'shelf':
        final want = (scope.pick ?? '').trim().toUpperCase();
        return [for (final r in stocked) if (shelfKey(r['shelf']! as String) == want) r['id']! as String];
      case 'form':
        return [for (final r in stocked) if ((r['form']! as String).trim().toLowerCase() == (scope.pick ?? '').trim().toLowerCase()) r['id']! as String];
      case 'expiring':
        final until = dayOf(DateTime.parse(today).add(Duration(days: Settings.read(db).expiryWarnDays)));
        final soon = {for (final r in db.select("SELECT DISTINCT product_id FROM batch WHERE qty > 0 AND expiry IS NOT NULL AND expiry <> '' AND expiry <= ?", [until])) r['product_id']! as String};
        return [for (final r in stocked) if (soon.contains(r['id'])) r['id']! as String];
      case 'value':
        final byValue = stocked.toList()..sort((a, b) => (b['value']! as num).compareTo(a['value']! as num));
        return [for (final r in byValue.take(size)) r['id']! as String];
      case 'random':
        final all = [for (final r in stocked) r['id']! as String]..shuffle(scope.random ?? Random());
        return all.take(size).toList();
      default:
        return [for (final r in stocked) r['id']! as String];
    }
  }

  /// The shelves and formulations of the medicines in stock, for choosing a count's scope.
  ({List<String> shelves, List<String> forms}) countChoices() {
    final shelves = <String>{}, forms = <String>{};
    for (final r in db.select('''
      SELECT p.shelf, p.form FROM product p WHERE p.is_kit = 0 AND p.merged_into IS NULL AND p.active = 1
        AND COALESCE((SELECT SUM(qty) FROM batch WHERE product_id = p.id), 0) > 0''')) {
      final code = shelfKey(r['shelf']! as String);
      if (code.isNotEmpty) shelves.add(code);
      final f = (r['form']! as String).trim();
      if (f.isNotEmpty) forms.add(f);
    }
    return (shelves: shelves.toList()..sort(), forms: forms.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
  }

  /// Saves what was counted for one batch, with the system figure at this moment. Counting again replaces it.
  void enter(Session session, String countId, String batchId, int counted, {DateTime? now}) {
    if (!session.can('count') && !session.can('stock_edit')) throw StockRefused('Your role may not count stock');
    if (counted < 0) throw StockRefused('A count cannot be less than zero');
    if (counted > 10000000) throw StockRefused('That count is too large');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final b = db.select('SELECT product_id, qty FROM batch WHERE id = ?', [batchId]);
      if (b.isEmpty) throw StockRefused('That batch is no longer there');
      db.execute(
          'INSERT INTO stock_count_line (count_id, batch_id, product_id, system_qty, counted, at, user_id) VALUES (?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (count_id, batch_id) DO UPDATE SET system_qty = excluded.system_qty, counted = excluded.counted, at = excluded.at, '
          'user_id = excluded.user_id',
          [countId, batchId, b.first['product_id'], b.first['qty'], counted, t.millisecondsSinceEpoch, session.userId]);
    });
  }

  /// A batch found on the shelf that the system did not have: it is made with no stock, then counted.
  String foundBatch(Session session, String countId, {required String productId, required String batchNo, required String expiry,
      required int counted, DateTime? now}) {
    if (DateTime.tryParse(expiry) == null) throw StockRefused('Enter the expiry date of the batch found');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final p = db.select('SELECT cost FROM product WHERE id = ?', [productId]);
      if (p.isEmpty) throw StockRefused('That medicine is no longer on the list');
      final id = newId();
      db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
          [id, productId, batchNo.trim(), expiry, p.first['cost'], t.millisecondsSinceEpoch]);
      enter(session, countId, id, counted, now: t);
      return id;
    });
  }

  void clearLine(String countId, String batchId) =>
      db.execute('DELETE FROM stock_count_line WHERE count_id = ? AND batch_id = ?', [countId, batchId]);

  /// The counted lines, each with the batch's stock now and what really moved on it after it was counted, so its
  /// difference is worked out from the ledger as it stands (see [CountLine.diff]).
  List<CountLine> lines(String countId) => [
        for (final r in db.select('''
          SELECT l.*, p.name, p.unit, b.batch_no, b.expiry, b.cost, b.qty AS now_qty,
            (SELECT COALESCE(SUM(m.qty), 0) FROM stock_movement m WHERE m.batch_id = l.batch_id AND m.at > l.at AND $_realMove) AS moved_after
          FROM stock_count_line l
          JOIN product p ON p.id = l.product_id JOIN batch b ON b.id = l.batch_id WHERE l.count_id = ? ORDER BY p.name, b.expiry''', [countId]))
          CountLine(r['batch_id']! as String, r['product_id']! as String, r['name']! as String, r['unit']! as String,
              r['batch_no']! as String, r['expiry'] as String?, r['system_qty']! as int, r['counted']! as int, r['cost']! as int,
              nowQty: r['now_qty']! as int, movedAfter: r['moved_after']! as int, at: r['at']! as int),
      ];

  /// Movements that are stock really coming or going (sales, deliveries, returns, transfers, write-offs), as RxPOS's
  /// src/stockcount.ts counts them: counts, and RxPOS's inventory edits, only set stock to what someone counted.
  static const _realMove = "m.kind <> 'count' AND NOT (m.doc_type = 'rxpos' AND m.note LIKE 'Inventory edit%')";

  /// Posts the count once. Each counted batch moves by what was counted, plus what really moved on it since it was
  /// counted, minus its stock now (RxPOS's countDiff, src/stockcount.ts). So a sale made at another till before the
  /// count but synced after it is not taken off twice, and two counts of the same batch do not both book their
  /// difference.
  /// With [zeroUncounted], batches of the counted medicines that nobody counted are set to nought too.
  Map<String, int> post(Session session, String countId, {bool zeroUncounted = false, DateTime? now, String? approverId, String? approverPin}) {
    if (!session.can('stock_adjust')) throw StockRefused('Your role may not post a count');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final loss = zeroUncounted ? _zeroLoss(session, countId) : countNeedsApproval(session, countId);
    final approver = loss == null ? null : _approved(session, loss, approverId, approverPin, t);
    return db.transaction(() {
      final c = db.select('SELECT number, status FROM stock_count WHERE id = ?', [countId]);
      if (c.isEmpty || c.first['status'] != 'open') throw StockRefused('That count is already finished');
      if (zeroUncounted) {
        for (final b in db.select('''
          SELECT b.id FROM batch b WHERE b.qty <> 0 AND b.product_id IN (SELECT product_id FROM stock_count_line WHERE count_id = ?)
          AND b.id NOT IN (SELECT batch_id FROM stock_count_line WHERE count_id = ?)''', [countId, countId])) {
          enter(session, countId, b['id']! as String, 0, now: t);
        }
      }
      var up = 0, down = 0, value = 0, changed = 0;
      final moves = <Map<String, Object?>>[];
      for (final l in lines(countId)) {
        final diff = l.diff;
        if (diff == 0) continue;
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id) '
            "VALUES (?, ?, ?, ?, ?, ?, 'count', 'count', ?, ?)",
            [mid, at, dayOf(t), l.batchId, l.productId, diff, countId, session.userId]);
        changed++;
        if (diff > 0) {
          up += diff;
        } else {
          down -= diff;
        }
        value += diff * l.cost;
        moves.add({'id': mid, 'batchId': l.batchId, 'productId': l.productId, 'qty': diff, 'systemQty': l.systemQty, 'counted': l.counted,
          'countedAt': l.at});
      }
      final summary = {'lines': lines(countId).length, 'changed': changed, 'unitsUp': up, 'unitsDown': down, 'value': value};
      db.execute("UPDATE stock_count SET status = 'posted', ended_at = ?, ended_by = ?, summary = ?, approver_id = ? WHERE id = ?",
          [at, session.userId, jsonEncode(summary), approver, countId]);
      recordChange(db, t, session.tillCode, 'stock_count', countId, {
        'id': countId, 'number': c.first['number'], 'postedAt': at, 'postedBy': session.userId, 'summary': summary, 'movements': moves,
      });
      audit(db, userId: session.userId, action: 'count_post',
          summary: 'Stock count ${c.first['number']} posted: $changed batches changed, '
              '${value < 0 ? 'UGX ${shillings(-value)} less' : 'UGX ${shillings(value)} more'} at cost${_byWhom(approver)}',
          entity: 'stock_count', entityId: countId, now: t);
      return summary;
    });
  }

  void cancelCount(Session session, String countId, {DateTime? now}) {
    if (!session.can('count') && !session.can('stock_edit')) throw StockRefused('Your role may not cancel a count');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final c = db.select('SELECT number, status FROM stock_count WHERE id = ?', [countId]);
      if (c.isEmpty || c.first['status'] != 'open') throw StockRefused('That count is already finished');
      db.execute("UPDATE stock_count SET status = 'cancelled', ended_at = ?, ended_by = ? WHERE id = ?", [t.millisecondsSinceEpoch, session.userId, countId]);
      audit(db, userId: session.userId, action: 'count_cancel', summary: 'Stock count ${c.first['number']} cancelled',
          entity: 'stock_count', entityId: countId, now: t);
    });
  }

  // --- reorder

  /// What to order: medicines whose stock will not last the lead time plus the cover wanted, or that are at or under
  /// their reorder level. [days] of sales give the rate of sale.
  /// With [wholePacks], an order is rounded up to the pack the medicine was last bought in (or its biggest pack).
  List<ReorderRow> reorder({required String today, int days = 30, int leadDays = 3, int coverDays = 14, bool wholePacks = false}) {
    final from = dayOf(DateTime.parse(today).subtract(Duration(days: days)));
    final rows = db.select('''
      SELECT p.id, p.name, p.unit, p.reorder_level, p.cost,
        (SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = p.id AND (expiry IS NULL OR expiry >= ?)) AS stock,
        (SELECT COALESCE(SUM(-m.qty), 0) FROM stock_movement m WHERE m.product_id = p.id AND m.kind IN ('sale', 'sale_return')
           AND m.day >= ? AND m.day <= ?) AS sold,
        (SELECT s.id FROM purchase_line l JOIN purchase pu ON pu.id = l.purchase_id JOIN supplier s ON s.id = pu.supplier_id
           WHERE l.product_id = p.id ORDER BY pu.at DESC LIMIT 1) AS supplier_id,
        (SELECT s.name FROM purchase_line l JOIN purchase pu ON pu.id = l.purchase_id JOIN supplier s ON s.id = pu.supplier_id
           WHERE l.product_id = p.id ORDER BY pu.at DESC LIMIT 1) AS supplier,
        (SELECT COALESCE(SUM(l.qty), 0) FROM purchase_order_line l JOIN purchase_order o ON o.id = l.order_id
           WHERE l.product_id = p.id AND o.status IN ('requested', 'draft', 'sent')) AS on_order,
        (SELECT COALESCE(SUM(qty), 0) FROM missed_sale WHERE product_id = p.id AND day >= ? AND day <= ?) AS missed,
        COALESCE((SELECT l.pack_size FROM purchase_line l JOIN purchase pu ON pu.id = l.purchase_id
           WHERE l.product_id = p.id AND l.pack_size > 1 ORDER BY pu.at DESC LIMIT 1),
          (SELECT MAX(size) FROM product_pack WHERE product_id = p.id), 1) AS pack_size
      FROM product p WHERE p.active = 1 AND p.is_kit = 0''', [today, from, today, from, today]);
    final out = <ReorderRow>[];
    for (final r in rows) {
      final stock = r['stock']! as int;
      final sold = r['sold']! as int;
      final level = r['reorder_level']! as int;
      // Clients turned away count as demand too.
      final missed = r['missed']! as int;
      final perDay = (sold + missed) / days;
      final target = (perDay * (leadDays + coverDays)).ceil();
      final daysLeft = perDay > 0 ? stock / perDay : double.infinity;
      final listed = (perDay > 0 && daysLeft <= leadDays + coverDays) || (level > 0 && stock <= level) || (missed > 0 && stock <= 0);
      if (!listed) continue;
      // Enough for the lead time and cover; and when the reorder level is what listed it, enough to lift the stock
      // well clear of that level (to twice it), so a slow seller does not come straight back onto tomorrow's list.
      var qty = perDay > 0 ? target - stock : 0;
      if (level > 0 && stock <= level) qty = max(qty, 2 * level - stock);
      if (qty < 1) qty = 1;
      // Units already on open purchase orders are on their way; order only the rest.
      final onOrder = r['on_order']! as int;
      qty = qty > onOrder ? qty - onOrder : 0;
      final pack = r['pack_size']! as int;
      if (wholePacks && pack > 1 && qty > 0) qty = (qty + pack - 1) ~/ pack * pack;
      out.add(ReorderRow(r['id']! as String, r['name']! as String, r['unit']! as String, stock, sold, perDay,
          daysLeft.isFinite ? daysLeft.floor() : null, qty, r['cost']! as int, r['supplier'] as String?,
          supplierId: r['supplier_id'] as String?, onOrder: onOrder, missed: missed, packSize: pack));
    }
    out.sort((a, b) => (a.daysLeft ?? 99999).compareTo(b.daysLeft ?? 99999));
    return out;
  }
}

class ExpiryRow {
  const ExpiryRow(this.batchId, this.productId, this.name, this.unit, this.batchNo, this.expiry, this.qty, this.cost, this.shelf);
  final String batchId;
  final String productId;
  final String name;
  final String unit;
  final String batchNo;
  final String expiry;
  final int qty;
  final int cost;
  final String shelf;
  int get value => qty * cost;
}

/// What a stock count covers (RxPOS's "New stock count"): all, shelf (pick: the shelf), form (pick: the formulation),
/// expiring, value (the [size] highest), random (a spot check of [size]) or empty (scan as you go).
class CountScope {
  const CountScope(this.kind, {this.pick, this.size = 20, this.random});
  const CountScope.all() : this('all');
  final String kind;
  final String? pick;
  final int size;
  final Random? random; // tests pass a seeded one

  static const kinds = ['all', 'shelf', 'form', 'expiring', 'value', 'random', 'empty'];

  String label(AppDatabase db) => switch (kind) {
        'shelf' => 'Shelf ${pick ?? ''}',
        'form' => pick ?? 'One formulation',
        'expiring' => 'Expiring within ${Settings.read(db).expiryWarnDays} days',
        'value' => 'Top $size by value',
        'random' => 'Spot check of $size',
        'empty' => 'Scan as you go',
        _ => 'All medicines in stock',
      };
}

class CountRow {
  const CountRow(this.id, this.number, this.name, this.blind, this.status, this.startedAt, this.startedBy, this.lines, this.summary,
      {this.scope = 'all', this.scopeLabel = ''});
  final String scope;
  final String scopeLabel;
  final String id;
  final String number;
  final String name;
  final bool blind;
  final String status;
  final DateTime startedAt;
  final String startedBy;
  final int lines;
  final String summary;
}

class CountLine {
  const CountLine(this.batchId, this.productId, this.name, this.unit, this.batchNo, this.expiry, this.systemQty, this.counted, this.cost,
      {int? nowQty, this.movedAfter = 0, this.at})
      : nowQty = nowQty ?? systemQty;
  final String batchId;
  final String productId;
  final String name;
  final String unit;
  final String batchNo;
  final String? expiry;
  /// The batch's figure on this till when it was counted.
  final int systemQty;
  final int counted;
  final int cost;

  /// The batch's stock now.
  final int nowQty;

  /// Stock that really came or went on the batch after it was counted (a sale here after the count, say).
  final int movedAfter;

  /// When it was counted (ms).
  final int? at;

  /// What the system says the shelf held when it was counted, with everything known now: a sale made at another till
  /// before the count that synced after it is in this figure, so it is not taken off again.
  int get expected => nowQty - movedAfter;

  /// What posting the count books: what was counted against [expected].
  int get diff => counted - expected;
}

class ReorderRow {
  const ReorderRow(this.productId, this.name, this.unit, this.stock, this.sold, this.perDay, this.daysLeft, this.qty, this.cost, this.supplier,
      {this.supplierId, this.onOrder = 0, this.missed = 0, this.packSize = 1});
  final int packSize; // the pack it was last bought in; 1 when bought loose
  final String productId;
  final String name;
  final String unit;
  final int stock;
  final int sold;
  final double perDay;
  final int? daysLeft;
  final int qty;
  final int cost;
  final String? supplier;
  final String? supplierId; // who it was last bought from
  final int onOrder; // units on open purchase orders already
  final int missed; // times clients asked when there was none, in the same window
}
