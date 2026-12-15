import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'drug_class.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart';

/// Where a shelf code sits on the map: codes like A3, "B-12" or "c 4" are a row (the letters) and a column (the number).
/// Anything else (Fridge, Counter) is a named place and goes in a row of its own.
class ShelfSpot {
  const ShelfSpot(this.code, this.row, this.column);
  final String code; // as written on the medicines, tidied: "A3", "B12"
  final String row; // upper-case letters, empty for a named place
  final int column; // 0 for a named place
  bool get named => row.isEmpty;
}

final _gridCode = RegExp(r'^([A-Za-z]{1,2})[\s-]*(\d{1,2})$');

/// Reads a shelf code. Returns null for an empty one.
ShelfSpot? shelfSpot(String raw) {
  final code = raw.trim();
  if (code.isEmpty) return null;
  final m = _gridCode.firstMatch(code);
  if (m == null) return ShelfSpot(code, '', 0);
  final row = m.group(1)!.toUpperCase();
  final column = int.parse(m.group(2)!);
  return ShelfSpot('$row$column', row, column);
}

/// The same shelf written two ways ("a 3", "A-3", "A3") counts as one.
String shelfKey(String raw) => shelfSpot(raw)?.code.toUpperCase() ?? '';

class ShelfCell {
  const ShelfCell(this.spot, this.medicines, this.labels);
  final ShelfSpot spot;
  final int medicines;
  final Set<String> labels; // the ways it is written on medicines
}

class ShelfMap {
  const ShelfMap(this.rows, this.columns, this.cells, this.named, this.unshelved);
  final List<String> rows; // A, B, C...
  final int columns; // the highest column number used
  final Map<String, ShelfCell> cells; // keyed by code: A3
  final List<ShelfCell> named; // Fridge, Counter...
  final int unshelved;
  bool get isEmpty => cells.isEmpty && named.isEmpty;
}

class ShelfItem {
  const ShelfItem(this.id, this.name, this.shelf, this.category, this.form, this.stock, this.unit, {this.generic = ''});
  final String generic;
  final String id;
  final String name;
  final String shelf;
  final String category;
  final String form;
  final int stock;
  final String unit;
}

/// Stock > Kits & Labels > Shelves: which medicine sits where, drawn as a map, and putting medicines on a shelf in bulk.
class Shelves {
  Shelves(this.db);
  final AppDatabase db;

  /// Medicines on the list (kits and merged ones left out). [inStockOnly] keeps to the pharmacy's own stock.
  List<ShelfItem> items({String query = '', String? shelf, bool unshelvedOnly = false, bool inStockOnly = false}) {
    final q = query.trim().toLowerCase();
    final key = shelf == null ? null : shelfKey(shelf);
    final out = <ShelfItem>[];
    for (final r in db.select('''
        SELECT p.id, p.name, p.generic, p.shelf, p.category, p.form, p.unit, p.aliases,
          (SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = p.id) AS stock
        FROM product p WHERE p.is_kit = 0 AND p.merged_into IS NULL AND p.active = 1 ORDER BY p.name COLLATE NOCASE''')) {
      final item = ShelfItem(r['id']! as String, r['name']! as String, r['shelf']! as String, r['category']! as String,
          r['form']! as String, r['stock']! as int, r['unit']! as String, generic: r['generic']! as String);
      if (inStockOnly && item.stock <= 0) continue;
      if (unshelvedOnly && item.shelf.trim().isNotEmpty) continue;
      if (key != null && shelfKey(item.shelf) != key) continue;
      if (q.isNotEmpty &&
          !item.name.toLowerCase().contains(q) &&
          !(r['aliases']! as String).toLowerCase().contains(q) &&
          !item.category.toLowerCase().contains(q) &&
          !item.shelf.toLowerCase().contains(q)) {
        continue;
      }
      out.add(item);
    }
    return out;
  }

  /// The shelf map for the given medicines (all on the list unless [inStockOnly]).
  ShelfMap map({bool inStockOnly = false}) {
    final cells = <String, (ShelfSpot, int, Set<String>)>{};
    final named = <String, (ShelfSpot, int, Set<String>)>{};
    var unshelved = 0;
    for (final i in items(inStockOnly: inStockOnly)) {
      final spot = shelfSpot(i.shelf);
      if (spot == null) {
        unshelved++;
        continue;
      }
      final into = spot.named ? named : cells;
      final k = spot.code.toUpperCase();
      final had = into[k];
      into[k] = had == null ? (spot, 1, {i.shelf.trim()}) : (had.$1, had.$2 + 1, {...had.$3, i.shelf.trim()});
    }
    final rows = {for (final c in cells.values) c.$1.row}.toList()
      ..sort((a, b) => a.length != b.length ? a.length.compareTo(b.length) : a.compareTo(b));
    final columns = cells.values.fold(0, (m, c) => c.$1.column > m ? c.$1.column : m);
    final namedList = [for (final c in named.values) ShelfCell(c.$1, c.$2, c.$3)]
      ..sort((a, b) => a.spot.code.toLowerCase().compareTo(b.spot.code.toLowerCase()));
    return ShelfMap(rows, columns, {for (final e in cells.entries) e.value.$1.code: ShelfCell(e.value.$1, e.value.$2, e.value.$3)},
        namedList, unshelved);
  }

  /// Puts each medicine on [shelf] (empty takes them off their shelf). Returns how many changed. One audit line.
  int put(Session session, List<String> ids, String shelf, {DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    final to = shelf.trim();
    if (to.length > 30) throw StockRefused('Keep a shelf code to 30 characters');
    final spot = shelfSpot(to);
    final written = spot == null ? '' : (spot.named ? to : spot.code);
    if (ids.isEmpty) return 0;
    final t = now ?? DateTime.now();
    return db.transaction(() {
      var n = 0;
      String? first;
      for (final id in ids.toSet()) {
        final r = db.select('SELECT name, shelf FROM product WHERE id = ? AND merged_into IS NULL AND is_kit = 0', [id]);
        if (r.isEmpty || r.first['shelf'] == written) continue;
        db.execute('UPDATE product SET shelf = ?, updated_at = ? WHERE id = ?', [written, t.millisecondsSinceEpoch, id]);
        recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
        first ??= r.first['name']! as String;
        n++;
      }
      if (n > 0) {
        final where = written.isEmpty ? 'off their shelf' : 'on shelf $written';
        audit(db, userId: session.userId, action: 'shelves_changed',
            summary: n == 1 ? 'Put $first ${written.isEmpty ? 'off its shelf' : 'on shelf $written'}' : 'Put $n medicines $where', now: t);
      }
      return n;
    });
  }

  /// Every medicine with its shelf, as CSV, for printing or checking on paper.
  String csv({bool inStockOnly = false}) {
    String cell(String s) => s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    final lines = ['Shelf,Medicine,Category,Form,In stock,Unit'];
    final rows = items(inStockOnly: inStockOnly)
      ..sort((a, b) {
        final c = shelfKey(a.shelf).compareTo(shelfKey(b.shelf));
        return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    for (final i in rows) {
      lines.add([i.shelf, i.name, i.category, i.form, '${i.stock}', i.unit].map(cell).join(','));
    }
    return '${lines.join('\r\n')}\r\n';
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// A stock count by shelf: the batches to count, shelf by shelf in the order the shop is walked.

class CountBatch {
  const CountBatch(this.id, this.batchNo, this.expiry, this.qty);
  final String id;
  final String batchNo;
  final String? expiry;
  final int qty; // the system figure now
}

class CountMedicine {
  const CountMedicine(this.id, this.name, this.unit, this.batches);
  final String id;
  final String name;
  final String unit;
  final List<CountBatch> batches;
}

class CountShelf {
  const CountShelf(this.key, this.label, this.medicines, this.counted, {this.isShelf = true});
  final String key; // shelfKey; '' for medicines with no shelf (or the group, when counted by class, area or form)
  final bool isShelf; // false: a group of medicines by class, area or form (batch 59)
  final String label; // "A3", "Fridge", "No shelf"
  final List<CountMedicine> medicines;
  final int counted; // batches of this shelf already counted
  int get batches => medicines.fold(0, (a, m) => a + m.batches.length);
  bool get done => counted >= batches;
}

/// Every batch to count in [countId] (those with stock, and any already counted; for a count of a shelf, a formulation
/// or a spot check only its medicines), by shelf: grid shelves row by row
/// (A1, A2 … B1 …), then named places (Counter, Fridge) by name, then medicines with no shelf. Within a shelf, by name.
/// [by]: 'shelf' (the default), or 'drugClass', 'area' or 'form' to walk the count group by group instead (RxPOS's
/// medicine order in Stock Count), each group's medicines by name.
List<CountShelf> countByShelf(AppDatabase db, String countId, {String by = 'shelf'}) {
  final counted = {for (final r in db.select('SELECT batch_id FROM stock_count_line WHERE count_id = ?', [countId])) r['batch_id']! as String};
  final byShelf = <String, (String, Map<String, (String, String, List<CountBatch>)>)>{};
  for (final r in db.select('''
      SELECT b.id, b.batch_no, b.expiry, b.qty, p.id AS pid, p.name, p.unit, p.shelf, p.generic, p.category, p.form FROM batch b JOIN product p ON p.id = b.product_id
      WHERE p.is_kit = 0 AND p.merged_into IS NULL AND (b.qty <> 0 OR b.id IN (SELECT batch_id FROM stock_count_line WHERE count_id = ?1))
        AND (COALESCE((SELECT scope FROM stock_count WHERE id = ?1), 'all') = 'all'
          OR p.id IN (SELECT product_id FROM stock_count_item WHERE count_id = ?1)
          OR b.id IN (SELECT batch_id FROM stock_count_line WHERE count_id = ?1))
      ORDER BY p.name COLLATE NOCASE, b.expiry IS NULL, b.expiry, b.created_at''', [countId])) {
    final spot = by == 'shelf' ? shelfSpot(r['shelf']! as String) : null;
    final group = by == 'shelf'
        ? ''
        : groupOf((name: r['name']! as String, generic: r['generic']! as String, category: r['category']! as String,
            form: r['form']! as String, shelf: r['shelf']! as String), by);
    final key = by == 'shelf' ? spot?.code.toUpperCase() ?? '' : group;
    final shelf = byShelf.putIfAbsent(key, () => (by == 'shelf' ? spot?.code ?? 'No shelf' : group, {}));
    final pid = r['pid']! as String;
    shelf.$2.putIfAbsent(pid, () => (r['name']! as String, r['unit']! as String, [])).$3.add(
        CountBatch(r['id']! as String, r['batch_no']! as String, r['expiry'] as String?, r['qty']! as int));
  }
  int order(String a, String b) {
    if (by != 'shelf') return compareGroups(a, b, by);
    if (a.isEmpty || b.isEmpty) return a.isEmpty ? (b.isEmpty ? 0 : 1) : -1; // no shelf last
    final x = shelfSpot(a)!, y = shelfSpot(b)!;
    if (x.named != y.named) return x.named ? 1 : -1; // grid first
    if (x.named) return a.toLowerCase().compareTo(b.toLowerCase());
    if (x.row != y.row) return x.row.length != y.row.length ? x.row.length.compareTo(y.row.length) : x.row.compareTo(y.row);
    return x.column.compareTo(y.column);
  }

  final keys = byShelf.keys.toList()..sort(order);
  return [
    for (final k in keys)
      CountShelf(
        k,
        byShelf[k]!.$1,
        [for (final e in byShelf[k]!.$2.entries) CountMedicine(e.key, e.value.$1, e.value.$2, e.value.$3)],
        byShelf[k]!.$2.values.fold(0, (a, m) => a + m.$3.where((b) => counted.contains(b.id)).length),
        isShelf: by == 'shelf',
      ),
  ];
}
