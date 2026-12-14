import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart';

/// Reads CSV text: comma or semicolon (whichever the first lines use more), quoted fields, "" inside quotes,
/// and Windows or Unix line ends. Blank rows are dropped.
List<List<String>> parseCsv(String text) {
  var t = text;
  if (t.startsWith('﻿')) t = t.substring(1);
  final sample = t.split('\n').take(5).join('\n');
  final sep = ';'.allMatches(sample).length > ','.allMatches(sample).length ? ';' : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < t.length; i++) {
    final ch = t[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < t.length && t[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < t.length && t[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  row.add(cell.toString());
  if (row.any((c) => c.trim().isNotEmpty)) rows.add(row);
  return [for (final r in rows) [for (final c in r) c.trim()]];
}

/// What a spreadsheet column can fill, with the words its heading is recognised by.
enum ImportField {
  name('Name', ['name', 'medicine', 'product', 'item', 'description', 'drug']),
  generic('Generic name', ['generic', 'inn', 'active ingredient', 'molecule']),
  form('Form', ['form', 'formulation', 'dosage form', 'type']),
  strength('Strength', ['strength', 'dose']),
  category('Category', ['category', 'class', 'group']),
  unit('Unit', ['unit', 'uom', 'unit of issue']),
  barcode('Barcode', ['barcode', 'ean', 'upc', 'gtin', 'code']),
  cost('Cost', ['cost', 'buying', 'purchase price', 'cost price', 'buy']),
  price('Price', ['price', 'selling', 'retail', 'sell', 'sp', 'mrp']),
  wholesale('Wholesale price', ['wholesale', 'trade']),
  reorder('Reorder level', ['reorder', 'minimum', 'min stock', 'reorder level']),
  shelf('Shelf', ['shelf', 'location', 'bin']),
  stock('Stock', ['stock', 'quantity', 'qty', 'balance', 'on hand', 'count']),
  batch('Batch', ['batch', 'lot']),
  expiry('Expiry', ['expiry', 'expiry date', 'exp', 'expires', 'best before']);

  const ImportField(this.label, this.words);
  final String label;
  final List<String> words;
}

/// The header row: the first with at least two cells that are words rather than numbers.
int headerRow(List<List<String>> rows) {
  for (var i = 0; i < rows.length && i < 20; i++) {
    final words = rows[i].where((c) => c.isNotEmpty && double.tryParse(c.replaceAll(',', '')) == null).length;
    if (words >= 2) return i;
  }
  return 0;
}

/// Matches headings to fields: an exact word first, then a heading that contains one. Each column fills one field.
Map<ImportField, int> autoMap(List<String> headings) {
  final out = <ImportField, int>{};
  final used = <int>{};
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final h = [for (final x in headings) norm(x)];
  for (final exact in [true, false]) {
    for (final f in ImportField.values) {
      if (out.containsKey(f)) continue;
      for (var i = 0; i < h.length; i++) {
        if (used.contains(i) || h[i].isEmpty) continue;
        final hit = f.words.any((w) => exact ? h[i] == w : (' ${h[i]} ').contains(' $w '));
        if (hit) {
          out[f] = i;
          used.add(i);
          break;
        }
      }
    }
  }
  return out;
}

/// A date as typed in a sheet: 2027-03-31, 31/03/2027, 31-03-2027, or 03/2027 (the last day of that month).
String? parseExpiry(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(t);
  final dmy = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})$').firstMatch(t);
  final my = RegExp(r'^(\d{1,2})[/.-](\d{2,4})$').firstMatch(t);
  final ym = RegExp(r'^(\d{4})[/.-](\d{1,2})$').firstMatch(t); // 2027-08: the end of that month
  int year(String y) => y.length == 2 ? 2000 + int.parse(y) : int.parse(y);
  DateTime? d;
  if (iso != null) {
    d = DateTime(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  } else if (dmy != null) {
    d = DateTime(year(dmy[3]!), int.parse(dmy[2]!), int.parse(dmy[1]!));
  } else if (my != null) {
    d = DateTime(year(my[2]!), int.parse(my[1]!) + 1, 0);
  } else if (ym != null && int.parse(ym[2]!) >= 1 && int.parse(ym[2]!) <= 12) {
    d = DateTime(int.parse(ym[1]!), int.parse(ym[2]!) + 1, 0);
  }
  if (d == null || d.year < 2000 || d.year > 2100) return null;
  // a day that does not exist (31/02) rolls over: refuse it
  if (dmy != null && d.day != int.parse(dmy[1]!)) return null;
  if (iso != null && d.day != int.parse(iso[3]!)) return null;
  return dayOf(d);
}

/// One row of the sheet, read and checked.
class ImportRow {
  ImportRow(this.line, this.cells);
  final int line; // 1-based row number in the file
  final Map<ImportField, String> cells;
  final problems = <String>[];
  String get name => _name;
  late String _name;
  int? price;
  int? cost;
  int? wholesale;
  int? reorder;
  int stock = 0;
  String? expiry;
  bool expired = false;
  String? matchId; // the medicine on the list it matches, if any
  String? matchName;
  bool get ok => problems.isEmpty;
  String cell(ImportField f) => cells[f] ?? '';
}

enum ImportMode { update, skip }

/// What one import would do, worked out before anything is saved.
class ImportPlan {
  ImportPlan(this.rows);
  final List<ImportRow> rows;
  Iterable<ImportRow> get good => rows.where((r) => r.ok);
  int get newOnes => good.where((r) => r.matchId == null).length;
  int get existing => good.where((r) => r.matchId != null).length;
  int get withStock => good.where((r) => r.stock > 0 && !r.expired).length;
  int get expiredRows => good.where((r) => r.expired && r.stock > 0).length;
  int get bad => rows.length - good.length;
}

class ImportDone {
  const ImportDone({required this.added, required this.updated, required this.skipped, required this.stockRows, this.adjustNumber});
  final int added;
  final int updated;
  final int skipped;
  final int stockRows;
  final String? adjustNumber;
}

class MedicineImport {
  MedicineImport(this.db);
  final AppDatabase db;

  static const template = 'Name,Generic name,Form,Strength,Unit,Barcode,Cost,Price,Wholesale price,Reorder level,Shelf,Category,Stock,Batch,Expiry\n'
      'Paracetamol 500 mg,paracetamol,Tablets,500 mg,strip,6001234500011,700,1000,800,10,A1,Pain,60,B2611,03/2027\n'
      'Amoxicillin 250 mg/5 ml,amoxicillin,Suspension,250 mg/5 ml,bottle,,4500,6500,5500,5,B2,Antibiotics,12,AX19,2027-06-30\n';

  static int? _amount(String s) {
    final t = s.replaceAll(RegExp(r'ugx|ush|shs|/=|\s|,', caseSensitive: false), '');
    if (t.isEmpty) return null;
    final v = double.tryParse(t);
    return v == null || v < 0 ? -1 : v.round();
  }

  /// Reads [rows] (header first) with [map] and checks each row against the list as it is now.
  ImportPlan plan(List<List<String>> rows, Map<ImportField, int> map, {required String today}) {
    if (!map.containsKey(ImportField.name)) return ImportPlan(const []);
    final h = headerRow(rows);
    final out = <ImportRow>[];
    final seen = <String>{};
    for (var i = h + 1; i < rows.length; i++) {
      final r = rows[i];
      final cells = {for (final e in map.entries) if (e.value < r.length && r[e.value].isNotEmpty) e.key: r[e.value]};
      final row = ImportRow(i + 1, cells);
      var name = row.cell(ImportField.name).replaceAll(RegExp(r'\s+'), ' ');
      final strength = row.cell(ImportField.strength);
      if (strength.isNotEmpty && !name.toLowerCase().contains(strength.toLowerCase())) name = '$name $strength';
      row._name = name;
      if (name.length < 2) {
        if (cells.isEmpty) continue;
        row.problems.add('No name');
      } else if (name.length > 120) {
        row.problems.add('Name longer than 120 characters');
      }
      final key = '${name.toLowerCase()}|${row.cell(ImportField.form).toLowerCase()}';
      if (name.length >= 2 && !seen.add(key)) row.problems.add('Same name as an earlier row');
      for (final (f, set) in <(ImportField, void Function(int?))>[
        (ImportField.price, (v) => row.price = v),
        (ImportField.cost, (v) => row.cost = v),
        (ImportField.wholesale, (v) => row.wholesale = v),
        (ImportField.reorder, (v) => row.reorder = v),
      ]) {
        final v = _amount(row.cell(f));
        if (v == -1) {
          row.problems.add('${f.label} is not a number');
        } else {
          set(v);
        }
      }
      final st = _amount(row.cell(ImportField.stock));
      if (st == -1) {
        row.problems.add('Stock is not a whole number');
      } else {
        row.stock = st ?? 0;
      }
      if (row.stock > 10000000) row.problems.add('Stock is too large');
      final ex = row.cell(ImportField.expiry);
      if (ex.isNotEmpty) {
        row.expiry = parseExpiry(ex);
        if (row.expiry == null) row.problems.add('Expiry "$ex" is not a date');
      }
      row.expired = row.expiry != null && row.expiry!.compareTo(today) < 0;
      if (row.price != null && row.wholesale != null && row.wholesale! > row.price!) row.problems.add('Wholesale price above the price');
      final barcode = row.cell(ImportField.barcode);
      var m = barcode.isEmpty ? const <Map<String, Object?>>[] : db.select('SELECT id, name FROM product WHERE barcode = ?', [barcode]);
      if (m.isEmpty) m = db.select('SELECT id, name FROM product WHERE name = ? COLLATE NOCASE AND is_kit = 0', [name]);
      if (m.isNotEmpty) {
        row.matchId = m.first['id']! as String;
        row.matchName = m.first['name']! as String;
      } else if (row.price == null && row.problems.isEmpty) {
        row.problems.add('A new medicine needs a price');
      }
      out.add(row);
    }
    return ImportPlan(out);
  }

  /// Saves the plan in one go: new medicines added, matched ones updated or left, and stock put up as one
  /// "Opening stock (import)" adjustment. Rows with problems are left out; expired stock only with [withExpired].
  ImportDone apply(Session session, ImportPlan plan, {required ImportMode mode, bool withExpired = false, DateTime? now}) {
    if (!session.can('stock_edit') || !session.can('price_set')) throw StockRefused('Your role may not import medicines and prices');
    if (plan.good.isEmpty) throw StockRefused('There is nothing to import');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final today = dayOf(t);
    final meds = Medicines(db);
    return db.transaction(() {
      var added = 0, updated = 0, skipped = 0;
      final stock = <(String productId, ImportRow row)>[];
      for (final r in plan.good) {
        String id;
        try {
          if (r.matchId != null) {
            if (mode == ImportMode.skip) {
              skipped++;
              continue;
            }
            final old = meds.byId(r.matchId!);
            if (old == null) throw StockRefused('Row ${r.line}: ${r.matchName} is no longer on the list');
            final base = ProductInput.from(old);
            String pick(ImportField f, String was) => r.cell(f).isEmpty ? was : r.cell(f);
            id = meds.save(
                session,
                ProductInput(
                  id: old.id, name: old.name, generic: pick(ImportField.generic, base.generic), form: pick(ImportField.form, base.form),
                  pack: base.pack, unit: pick(ImportField.unit, base.unit), barcode: pick(ImportField.barcode, base.barcode ?? ''),
                  retailPrice: r.price ?? base.retailPrice, wholesalePrice: r.wholesale ?? base.wholesalePrice, vatRateBp: base.vatRateBp,
                  reorderLevel: r.reorder ?? base.reorderLevel, shelf: pick(ImportField.shelf, base.shelf),
                  category: pick(ImportField.category, base.category), rxOnly: base.rxOnly, controlled: base.controlled, active: base.active,
                  packs: packsOfInput(old.id), loose: base.loose, sellAs: base.sellAs, aliases: base.aliases,
                ),
                now: t);
            updated++;
          } else {
            final form = r.cell(ImportField.form);
            id = meds.save(
                session,
                ProductInput(
                  name: r.name, generic: r.cell(ImportField.generic), form: form, unit: r.cell(ImportField.unit).isEmpty ? 'pc' : r.cell(ImportField.unit),
                  barcode: r.cell(ImportField.barcode), retailPrice: r.price!, wholesalePrice: r.wholesale, reorderLevel: r.reorder ?? 0,
                  shelf: r.cell(ImportField.shelf), category: r.cell(ImportField.category),
                ),
                now: t);
            added++;
          }
        } on StockRefused catch (e) {
          throw StockRefused('Row ${r.line} (${r.name}): ${e.message}');
        }
        if (r.cost != null) db.execute('UPDATE product SET cost = ?, updated_at = ? WHERE id = ?', [r.cost, at, id]);
        if (r.stock > 0 && (!r.expired || withExpired)) stock.add((id, r));
      }
      String? number;
      if (stock.isNotEmpty) {
        final adjId = newId();
        number = takeNumber(db, 'adjust', session.tillCode, 'ADJ');
        db.execute('INSERT INTO stock_adjust (id, number, at, day, user_id, reason, note) VALUES (?, ?, ?, ?, ?, ?, ?)',
            [adjId, number, at, today, session.userId, 'Opening stock (import)', '${stock.length} rows from a spreadsheet']);
        final moves = <Map<String, Object?>>[];
        var value = 0;
        for (final (pid, r) in stock) {
          final batchNo = r.cell(ImportField.batch).isEmpty ? 'IMPORT' : r.cell(ImportField.batch);
          final cost = (db.select('SELECT cost FROM product WHERE id = ?', [pid]).first['cost'] as int?) ?? 0;
          final found = db.select('SELECT id FROM batch WHERE product_id = ? AND batch_no = ? AND expiry IS ?', [pid, batchNo, r.expiry]);
          final bid = found.isEmpty ? newId() : found.first['id']! as String;
          if (found.isEmpty) {
            db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
                [bid, pid, batchNo, r.expiry, cost, at]);
          }
          final mid = newId();
          db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'adjust', 'adjust', ?, ?, 'Opening stock (import)')",
              [mid, at, today, bid, pid, r.stock, adjId, session.userId]);
          value += r.stock * cost;
          moves.add({'id': mid, 'batchId': bid, 'batchNo': batchNo, 'expiry': r.expiry, 'productId': pid, 'qty': r.stock, 'kind': 'adjust',
            'cost': cost});
        }
        recordChange(db, t, session.tillCode, 'stock_adjust', adjId, {
          'id': adjId, 'number': number, 'at': at, 'day': today, 'userId': session.userId, 'reason': 'Opening stock (import)',
          'note': '${stock.length} rows from a spreadsheet', 'movements': moves,
        });
        audit(db, userId: session.userId, action: 'stock_import',
            summary: 'Opening stock imported on $number: ${stock.length} batches, UGX ${shillings(value)} at cost',
            entity: 'stock_adjust', entityId: adjId, now: t);
      }
      for (final (pid, _) in stock) {
        recordChange(db, t, session.tillCode, 'product', pid, productRecord(db, pid));
      }
      audit(db, userId: session.userId, action: 'medicines_import',
          summary: 'Medicines imported: $added added, $updated updated, $skipped left as they were', now: t);
      return ImportDone(added: added, updated: updated, skipped: skipped, stockRows: stock.length, adjustNumber: number);
    });
  }

  List<Pack> packsOfInput(String id) => packsOf(db, [id])[id] ?? const [];
}
