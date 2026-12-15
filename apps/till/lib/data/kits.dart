// Kits: sets of medicines (and services) sold as one item from the stock of their medicines.
import '../core/money.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart' show recordChange;
import 'sales.dart';
import 'stock.dart' show StockRefused;

/// The colours a kit can carry on the till, by number.
const kitColors = [0xFF2E7D6B, 0xFF3B6FB6, 0xFFB5651D, 0xFF8E44AD, 0xFFC0392B, 0xFF607D8B];

class KitRow {
  const KitRow({
    required this.id,
    required this.name,
    required this.barcode,
    required this.active,
    required this.vatRateBp,
    required this.fixedPrice,
    required this.fixedWholesale,
    required this.figures,
  });
  final String id;
  final String name;
  final String? barcode;
  final bool active;
  final int vatRateBp;
  final int? fixedPrice;
  final int? fixedWholesale;
  final KitFigures figures;

  KitInfo get info => figures.info;
  int get price => figures.retail;
  int get margin => price - info.cost;
}

class KitInput {
  const KitInput({
    this.id,
    required this.name,
    this.barcode,
    this.color = 0,
    this.warning = '',
    this.ack = false,
    this.fixedPrice,
    this.fixedWholesale,
    this.vatRateBp = 0,
    this.active = true,
    required this.parts,
  });
  final String? id;
  final String name;
  final String? barcode;
  final int color;
  final String warning;
  final bool ack;
  final int? fixedPrice;
  final int? fixedWholesale;
  final int vatRateBp;
  final bool active;
  final List<KitPart> parts; // medicines (productId, qty) and services (name, price)
}

/// Raised when a fixed price is below what the medicines cost, so the page can ask first.
class KitBelowCost implements Exception {
  KitBelowCost(this.cost);
  final int cost;
  @override
  String toString() => 'The price is below what the medicines cost (UGX ${shillings(cost)})';
}

class KitSalesLine {
  const KitSalesLine(this.kitId, this.name, this.units, this.takings, this.cost);
  final String kitId;
  final String name;
  final int units;
  final int takings; // without VAT, after returns
  final int cost;
  int get profit => takings - cost;
}

/// A ready-made kit the pharmacy can start from: names are matched to its own medicines.
class KitTemplate {
  const KitTemplate(this.name, this.items, {this.warning = ''});
  final String name;
  final List<(String, int)> items; // a word to look for in the medicine's name or generic name, and how many
  final String warning;
}

const kitTemplates = [
  KitTemplate('Malaria adult pack', [('artemether', 1), ('paracetamol', 1)],
      warning: 'Take with food and finish the whole course, even when you feel better.'),
  KitTemplate('Cold and flu pack', [('paracetamol', 1), ('cetirizine', 1), ('vitamin c', 1)]),
  KitTemplate('Diarrhoea pack', [('ors', 3), ('zinc', 1)], warning: 'Give ORS after every loose stool and zinc for 10 days.'),
  KitTemplate('Wound dressing pack', [('gauze', 1), ('plaster', 1), ('povidone', 1)]),
  KitTemplate('Antibiotic course', [('amoxicillin', 2), ('paracetamol', 1)],
      warning: 'Finish the whole course. Stop and come back if a rash appears.'),
  KitTemplate('Pain relief pack', [('ibuprofen', 1), ('diclofenac', 1)], warning: 'Take after food. Not for stomach ulcers.'),
];

class Kits {
  Kits(this.db);
  final AppDatabase db;

  List<KitRow> list(String today, {String query = '', bool withInactive = true}) {
    final q = query.trim();
    final rows = db.select('''
      SELECT p.id, p.name, p.barcode, p.active, p.vat_rate_bp, k.fixed_price, k.fixed_wholesale FROM product p JOIN kit k ON k.product_id = p.id
      WHERE p.is_kit = 1 AND k.deleted = 0 ${withInactive ? '' : 'AND p.active = 1'} ${q.isEmpty ? '' : 'AND (p.name LIKE ? OR p.barcode = ?)'}
      ORDER BY p.active DESC, p.name COLLATE NOCASE''', q.isEmpty ? const [] : ['%$q%', q]);
    final figs = kitFigures(db, rows.map((r) => r['id']! as String), today);
    return [
      for (final r in rows)
        KitRow(
          id: r['id']! as String,
          name: r['name']! as String,
          barcode: r['barcode'] as String?,
          active: r['active'] == 1,
          vatRateBp: r['vat_rate_bp']! as int,
          fixedPrice: r['fixed_price'] as int?,
          fixedWholesale: r['fixed_wholesale'] as int?,
          figures: figs[r['id']]!,
        ),
    ];
  }

  KitRow? byId(String id, String today) {
    for (final k in list(today)) {
      if (k.id == id) return k;
    }
    return null;
  }

  /// Adds or changes a kit. With [belowCostOk] false, a fixed price under the medicines' cost is refused with
  /// [KitBelowCost] so the page can ask first.
  String save(Session session, KitInput k, {bool belowCostOk = false, DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change kits');
    final name = k.name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.length < 2) throw StockRefused('Give the kit a name');
    final meds = [for (final p in k.parts) if (!p.isService) p];
    final services = [for (final p in k.parts) if (p.isService) p];
    if (meds.isEmpty) throw StockRefused('Put at least one medicine in the kit');
    final seen = <String>{};
    for (final m in meds) {
      if (m.qty < 1) throw StockRefused('Each medicine needs a quantity of at least 1');
      if (!seen.add(m.productId!)) throw StockRefused('${m.name} is on two lines: keep one');
    }
    for (final sv in services) {
      if (sv.name.trim().isEmpty) throw StockRefused('Give every service a name');
      if (sv.price < 0) throw StockRefused('Service prices cannot be less than zero');
    }
    if ((k.fixedPrice ?? 0) < 0 || (k.fixedWholesale ?? 0) < 0) throw StockRefused('Prices cannot be less than zero');
    if (k.fixedPrice != null && k.fixedWholesale != null && k.fixedWholesale! > k.fixedPrice!) {
      throw StockRefused('The wholesale price cannot be more than the retail price');
    }
    if (k.vatRateBp < 0 || k.vatRateBp > 10000) throw StockRefused('VAT must be between 0% and 100%');
    final barcode = (k.barcode ?? '').trim().isEmpty ? null : k.barcode!.trim();
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final clash = db.select('SELECT 1 FROM product WHERE name = ? COLLATE NOCASE AND is_kit = 1 AND id <> ?', [name, k.id ?? '']);
      if (clash.isNotEmpty) throw StockRefused('There is already a kit called $name');
      if (barcode != null) {
        final b = db.select('SELECT name FROM product WHERE barcode = ? AND id <> ?', [barcode, k.id ?? '']);
        if (b.isNotEmpty) throw StockRefused('That barcode is already on ${b.first['name']}');
      }
      var cost = 0, sum = 0;
      for (final m in meds) {
        final r = db.select('''
          SELECT p.name, p.retail_price, p.is_kit, COALESCE((SELECT b.cost FROM batch b WHERE b.product_id = p.id
            ORDER BY b.created_at DESC, b.id DESC LIMIT 1), p.cost) AS cost FROM product p WHERE p.id = ?''', [m.productId]);
        if (r.isEmpty) throw StockRefused('${m.name} is no longer on the list');
        if (r.first['is_kit'] == 1) throw StockRefused('A kit cannot hold another kit');
        cost += (r.first['cost']! as int) * m.qty;
        sum += (r.first['retail_price']! as int) * m.qty;
      }
      for (final sv in services) {
        sum += sv.price;
      }
      final price = k.fixedPrice ?? sum;
      if (k.fixedPrice != null && k.fixedPrice! < cost && !belowCostOk) throw KitBelowCost(cost);
      final id = k.id ?? newId();
      if (k.id == null) {
        db.execute(
            'INSERT INTO product (id, name, form, pack, unit, barcode, retail_price, wholesale_price, vat_rate_bp, active, is_kit, updated_at) '
            "VALUES (?, ?, 'Kit', '', 'kit', ?, ?, ?, ?, ?, 1, ?)",
            [id, name, barcode, price, k.fixedWholesale, k.vatRateBp, k.active ? 1 : 0, at]);
        db.execute('INSERT INTO kit (product_id, color, warning, ack, fixed_price, fixed_wholesale, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
            [id, k.color, k.warning.trim(), k.ack ? 1 : 0, k.fixedPrice, k.fixedWholesale, at]);
        audit(db, userId: session.userId, action: 'kit_add', summary: 'Kit added: $name at UGX ${shillings(price)}',
            entity: 'product', entityId: id, now: t);
      } else {
        final before = db.select('SELECT p.name, p.active, k.fixed_price FROM product p JOIN kit k ON k.product_id = p.id WHERE p.id = ?', [id]);
        if (before.isEmpty) throw StockRefused('That kit is no longer on the list');
        db.execute('UPDATE product SET name = ?, barcode = ?, retail_price = ?, wholesale_price = ?, vat_rate_bp = ?, active = ?, updated_at = ? '
            'WHERE id = ?', [name, barcode, price, k.fixedWholesale, k.vatRateBp, k.active ? 1 : 0, at, id]);
        db.execute('UPDATE kit SET color = ?, warning = ?, ack = ?, fixed_price = ?, fixed_wholesale = ?, updated_at = ? WHERE product_id = ?',
            [k.color, k.warning.trim(), k.ack ? 1 : 0, k.fixedPrice, k.fixedWholesale, at, id]);
        final old = before.first;
        final changes = <String>[
          if (old['name'] != name) 'renamed from ${old['name']}',
          if (old['fixed_price'] != k.fixedPrice) 'price ${k.fixedPrice == null ? 'now the sum of its parts' : 'UGX ${shillings(k.fixedPrice!)}'}',
          if ((old['active'] == 1) != k.active) k.active ? 'switched on' : 'switched off',
        ];
        audit(db, userId: session.userId, action: 'kit_change',
            summary: 'Kit $name changed${changes.isEmpty ? '' : ': ${changes.join(', ')}'}', entity: 'product', entityId: id, now: t);
      }
      db.execute('DELETE FROM kit_item WHERE kit_id = ?', [id]);
      var n = 0;
      for (final p in k.parts) {
        n++;
        db.execute('INSERT INTO kit_item (id, kit_id, line_no, product_id, name, qty, price) VALUES (?, ?, ?, ?, ?, ?, ?)',
            ['$id/$n', id, n, p.productId, p.isService ? p.name.trim() : p.name, p.isService ? 1 : p.qty, p.isService ? p.price : 0]);
      }
      recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
      return id;
    });
  }

  /// Switches a kit on or off (a kit is never deleted, so its sales keep their record).
  void setActive(Session session, String id, bool active, {DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change kits');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final r = db.select('SELECT name FROM product WHERE id = ? AND is_kit = 1', [id]);
      if (r.isEmpty) throw StockRefused('That kit is no longer on the list');
      db.execute('UPDATE product SET active = ?, updated_at = ? WHERE id = ?', [active ? 1 : 0, t.millisecondsSinceEpoch, id]);
      audit(db, userId: session.userId, action: 'kit_change', summary: 'Kit ${r.first['name']} ${active ? 'switched on' : 'switched off'}',
          entity: 'product', entityId: id, now: t);
      recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
    });
  }

  /// Deletes a kit, as in RxPOS: it is no longer sold or listed. Its past sales, and the stock its medicines used, stay.
  void delete(Session session, String id, {DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change kits');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final r = db.select('SELECT p.name FROM product p JOIN kit k ON k.product_id = p.id WHERE p.id = ? AND k.deleted = 0', [id]);
      if (r.isEmpty) throw StockRefused('That kit is no longer on the list');
      db.execute('UPDATE product SET active = 0, updated_at = ? WHERE id = ?', [t.millisecondsSinceEpoch, id]);
      db.execute('UPDATE kit SET deleted = 1 WHERE product_id = ?', [id]);
      audit(db, userId: session.userId, action: 'kit_delete', summary: 'Kit ${r.first['name']} deleted', entity: 'product', entityId: id, now: t);
      recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
    });
  }

  /// The earliest expiry among the batches in stock of the kit's medicines (YYYY-MM-DD), null when none has a date.
  String? earliestExpiry(String kitId) => db.select('''
      SELECT MIN(b.expiry) AS e FROM batch b JOIN kit_item i ON i.product_id = b.product_id
      WHERE i.kit_id = ? AND b.qty > 0 AND b.expiry IS NOT NULL AND length(b.expiry) > 0''', [kitId]).first['e'] as String?;

  /// Kits sold between two days: units, takings without VAT after returns, and the cost of the medicines that left.
  List<KitSalesLine> sales({required String from, required String to}) => [
        for (final r in db.select('''
          WITH sold AS (
            SELECT l.product_id, SUM(l.qty) AS n, SUM(l.total - l.vat) AS v FROM sale_line l JOIN sale s ON s.id = l.sale_id
            JOIN product p ON p.id = l.product_id WHERE p.is_kit = 1 AND s.day >= ?1 AND s.day <= ?2 GROUP BY l.product_id),
          back AS (
            SELECT l.product_id, SUM(rl.qty) AS n, SUM(rl.amount - rl.vat) AS v FROM return_line rl JOIN sale_return r ON r.id = rl.return_id
            JOIN sale_line l ON l.id = rl.sale_line_id JOIN product p ON p.id = l.product_id
            WHERE p.is_kit = 1 AND r.day >= ?1 AND r.day <= ?2 GROUP BY l.product_id),
          cost AS (
            SELECT l.product_id, SUM(-m.qty * b.cost) AS v FROM stock_movement m JOIN batch b ON b.id = m.batch_id
            JOIN sale_line l ON l.id = m.line_id JOIN product p ON p.id = l.product_id
            WHERE p.is_kit = 1 AND m.kind IN ('sale', 'sale_return') AND m.day >= ?1 AND m.day <= ?2 GROUP BY l.product_id)
          SELECT p.id, p.name, COALESCE(sold.n, 0) - COALESCE(back.n, 0) AS n, COALESCE(sold.v, 0) - COALESCE(back.v, 0) AS v,
            COALESCE(cost.v, 0) AS c
          FROM product p LEFT JOIN sold ON sold.product_id = p.id LEFT JOIN back ON back.product_id = p.id
          LEFT JOIN cost ON cost.product_id = p.id
          WHERE p.is_kit = 1 AND (sold.n IS NOT NULL OR back.n IS NOT NULL) ORDER BY v DESC, p.name''', [from, to]))
          KitSalesLine(r['id']! as String, r['name']! as String, r['n']! as int, r['v']! as int, r['c']! as int),
      ];

  /// Medicines that can stand in for [productId] in a kit for one sale: in stock, not a kit, not already in it. The
  /// same generic first, then medicines sharing a name word longer than 3 letters, most shared words first. At most 12.
  List<ProductHit> swapChoices(String productId, Set<String> notThese, String today) {
    final me = db.select('SELECT name, generic FROM product WHERE id = ?', [productId]);
    if (me.isEmpty) return const [];
    final generic = (me.first['generic']! as String).trim().toLowerCase();
    List<String> words(String s) => s.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length > 3).toList();
    final mine = words(me.first['name']! as String).toSet();
    final rows = db.select('''
      SELECT p.id, p.name, p.generic,
        COALESCE((SELECT SUM(b.qty) FROM batch b WHERE b.product_id = p.id AND (b.expiry IS NULL OR b.expiry >= ?)), 0) AS stock
      FROM product p WHERE p.active = 1 AND p.is_kit = 0 AND p.id <> ?''', [today, productId]);
    final scored = <(String, int, int)>[];
    for (final r in rows) {
      final id = r['id']! as String;
      if (notThese.contains(id) || (r['stock']! as int) <= 0) continue;
      final g = (r['generic']! as String).trim().toLowerCase();
      final same = generic.isNotEmpty && g == generic ? 1 : 0;
      final shared = words(r['name']! as String).where(mine.contains).length;
      if (same == 0 && shared == 0) continue;
      scored.add((id, same, shared));
    }
    scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : b.$3.compareTo(a.$3));
    final catalog = Catalog(db);
    return [for (final s in scored.take(12)) catalog.byId(s.$1, today)].whereType<ProductHit>().toList();
  }

  /// The ready-made kits whose medicines this pharmacy has, each with the medicines matched by name.
  List<(KitTemplate, List<KitPart>)> templates() {
    final out = <(KitTemplate, List<KitPart>)>[];
    for (final t in kitTemplates) {
      final parts = <KitPart>[];
      for (final (word, qty) in t.items) {
        final r = db.select('''
          SELECT id, name FROM product WHERE active = 1 AND is_kit = 0 AND (name LIKE ? OR generic LIKE ?)
          ORDER BY name COLLATE NOCASE LIMIT 1''', ['%$word%', '%$word%']);
        if (r.isNotEmpty) parts.add(KitPart(productId: r.first['id']! as String, name: r.first['name']! as String, qty: qty));
      }
      if (parts.isNotEmpty) out.add((t, parts));
    }
    return out;
  }
}
