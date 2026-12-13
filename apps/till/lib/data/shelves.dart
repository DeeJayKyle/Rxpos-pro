import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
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
  const ShelfItem(this.id, this.name, this.shelf, this.category, this.form, this.stock, this.unit);
  final String id;
  final String name;
  final String shelf;
  final String category;
  final String form;
  final int stock;
  final String unit;
}

/// Stock > Shelves: which medicine sits where, drawn as a map, and putting medicines on a shelf in bulk.
class Shelves {
  Shelves(this.db);
  final AppDatabase db;

  /// Medicines on the list (kits and merged ones left out). [inStockOnly] keeps to the pharmacy's own stock.
  List<ShelfItem> items({String query = '', String? shelf, bool unshelvedOnly = false, bool inStockOnly = false}) {
    final q = query.trim().toLowerCase();
    final key = shelf == null ? null : shelfKey(shelf);
    final out = <ShelfItem>[];
    for (final r in db.select('''
        SELECT p.id, p.name, p.shelf, p.category, p.form, p.unit, p.aliases,
          (SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = p.id) AS stock
        FROM product p WHERE p.is_kit = 0 AND p.merged_into IS NULL AND p.active = 1 ORDER BY p.name COLLATE NOCASE''')) {
      final item = ShelfItem(r['id']! as String, r['name']! as String, r['shelf']! as String, r['category']! as String,
          r['form']! as String, r['stock']! as int, r['unit']! as String);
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
