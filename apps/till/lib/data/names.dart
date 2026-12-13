import '../core/clock.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart';

/// Tidy names and merge duplicates. Every change is a suggestion that a person ticks before anything is saved.
///
/// House style: "Amoxicillin 500 mg", "Amoxicillin 250 mg/5 ml", "Insulin 100 IU/ml". Strengths have a space before a
/// lower-case unit, short form words are written out, ALL-CAPS names are in normal capitals (short codes such as DS,
/// SR and ORS stay in capitals), stray marks and double spaces go, and the first letter is a capital.

const _forms = {
  'tab': 'tablets', 'tabs': 'tablets', 'tb': 'tablets', 'tbs': 'tablets', 'tablet': 'tablets', 'cap': 'capsules', 'caps': 'capsules',
  'capsule': 'capsules', 'syr': 'syrup', 'susp': 'suspension', 'inj': 'injection', 'oint': 'ointment', 'crm': 'cream', 'sol': 'solution',
  'soln': 'solution', 'supp': 'suppositories', 'pess': 'pessaries', 'sach': 'sachets', 'sachet': 'sachets', 'amp': 'ampoules',
};

const _keepCaps = {
  'DS', 'SR', 'ER', 'XR', 'XL', 'MR', 'CR', 'DT', 'EC', 'FC', 'IV', 'IM', 'ORS', 'ARV', 'TB', 'HIV', 'BP', 'AL', 'ACT', 'PCM', 'ASA', 'HCT',
  'HCTZ', 'MDI', 'ENT', 'LA', 'OD', 'BD', 'II', 'III', 'B1', 'B6', 'B12', 'D3', 'K2', 'Q10', 'IU', 'USP', 'ZN', 'C', 'E', 'A', 'B', 'D', 'K',
};

final _unitRe = RegExp(r'(\d)\s*(mg|mcg|µg|g|kg|ml|l|iu|%)(?![a-z])', caseSensitive: false);

/// One medicine name in the house style; the same name back when nothing needs changing.
String tidyMedicineName(String name) {
  var s = name.replaceAll(RegExp(r'[?!*_#~`"]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return s;
  final letters = s.replaceAll(RegExp(r'\d+(\.\d+)?\s*(mg|mcg|µg|g|kg|ml|iu|l)\b', caseSensitive: false), '').replaceAll(RegExp('[^A-Za-z]'), '');
  final allCaps = letters.length > 3 && letters == letters.toUpperCase();
  s = s.replaceAllMapped(_unitRe, (m) {
    final u = m[2]!.toLowerCase();
    return '${m[1]} ${u == 'iu' ? 'IU' : u == 'l' ? 'L' : u}';
  });
  s = s.replaceAllMapped(RegExp(r'(\d)\s*[xX×]\s*(\d)'), (m) => '${m[1]}x${m[2]}');
  s = s.replaceAllMapped(RegExp(r'(\d) (mg|mcg|g|ml|IU|%) ?/ ?(\d)'), (m) => '${m[1]} ${m[2]}/${m[3]}'); // "250 mg / 5 ml" → "250 mg/5 ml"
  final words = s.split(' ');
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    final m = RegExp(r'^([(]*)(.*?)([),.;:]*)$').firstMatch(w)!;
    final pre = m[1]!, bare = m[2]!, post = m[3]!;
    final low = bare.toLowerCase();
    var word = bare;
    if (_forms.containsKey(low) && i > 0) {
      word = _forms[low]!;
    } else if (RegExp(r'\d').hasMatch(bare) || ['mg', 'mcg', 'µg', 'g', 'kg', 'ml', 'L', 'IU', '%'].contains(bare)) {
      word = bare;
    } else if (allCaps) {
      final parts = bare.split(RegExp(r'(?=[-/+&])|(?<=[-/+&])'));
      word = [
        for (var p = 0; p < parts.length; p++)
          !RegExp(r'^[A-Za-z]+$').hasMatch(parts[p])
              ? parts[p]
              : _keepCaps.contains(parts[p].toUpperCase())
                  ? parts[p].toUpperCase()
                  : (i == 0 || p > 0) ? _title(parts[p]) : parts[p].toLowerCase(),
      ].join();
    }
    if (i == 0 && word.isNotEmpty && RegExp('^[a-z]').hasMatch(word)) word = word[0].toUpperCase() + word.substring(1);
    out.add('$pre$word$post');
  }
  return out.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _title(String w) => w.length <= 1 ? w : w[0].toUpperCase() + w.substring(1).toLowerCase();

List<num> _numbers(String s) => [for (final m in RegExp(r'\d+(\.\d+)?').allMatches(s)) num.parse(m[0]!)];
String _letterKey(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

/// Is [to] safe to offer as a new name for [from]? The same numbers in the same order, not much longer, and the
/// medicine's main word kept, so a tidy-up never turns one medicine or strength into another.
bool safeRename(String from, String to) {
  final a = from.trim(), b = to.trim();
  if (b.isEmpty || a == b || b.length > (a.length * 1.6).clamp(80, 400)) return false;
  if (_numbers(a).join(',') != _numbers(b).join(',')) return false;
  final main = RegExp('[a-z]{4,}').allMatches(a.toLowerCase()).map((m) => m[0]!).where((w) => !_forms.containsKey(w)).firstOrNull;
  return main == null || _letterKey(b).contains(main.substring(0, 4));
}

/// Why the house style changes [from], in plain words.
String renameReason(String from) {
  final why = <String>[];
  if (RegExp(r'\d(mg|ml|g|mcg|MG|ML|MCG|G)\b').hasMatch(from) || RegExp(r'\d\s+(MG|ML|MCG)\b').hasMatch(from)) why.add('strength written the same way');
  if (RegExp(r'\b(tabs?|caps?|syr|susp|inj|oint|crm|soln?|tbs?)\b', caseSensitive: false).hasMatch(from)) why.add('form written out');
  final letters = from.replaceAll(RegExp('[^A-Za-z]'), '');
  if (letters.length > 3 && letters == letters.toUpperCase()) why.add('normal capitals');
  if (RegExp(r'[?!*_#~`"]|\s{2,}|^\s|\s$').hasMatch(from)) why.add('stray marks or spaces');
  if (RegExp('^[a-z]').hasMatch(from)) why.add('capital first letter');
  return why.isEmpty ? 'house style' : why.join(', ');
}

class NameFix {
  const NameFix(this.id, this.from, this.to, this.why);
  final String id;
  final String from;
  final String to;
  final String why;
}

/// A medicine as Tidy names sees it.
class NameItem {
  const NameItem(this.id, this.name, this.form, this.barcode, this.stock, this.aliases);
  final String id;
  final String name;
  final String form;
  final String? barcode;
  final int stock;
  final List<String> aliases;
}

/// Medicines that look like one item: [keep] is the suggested one to keep.
class MergeGroup {
  const MergeGroup(this.items, this.keep);
  final List<NameItem> items;
  final String keep;
}

// ---- telling whether two names are the same item ----

const _formOf = <(String, String)>[
  (r'tab|tb\b', 'tablet'), ('cap', 'capsule'), ('syr|susp|elixir|mixture|liquid', 'liquid'), ('inj|amp|vial', 'injection'),
  ('cream|crm|oint|gel|lotion', 'topical'), ('drop', 'drops'), ('sachet|powder', 'sachet'), ('inhal|spray|puff', 'inhaler'),
  ('suppos|pessar', 'suppository'),
];

/// The kind of form, from the form field, else from the name ('' when unknown).
String formKind(String form, String name) {
  final f = form.toLowerCase();
  for (final (re, k) in _formOf) {
    if (RegExp(re).hasMatch(f)) return k;
  }
  final n = name.toLowerCase();
  for (final (re, k) in _formOf) {
    if (RegExp('\\b(${re.replaceAll(r'\b', '')})').hasMatch(n)) return k;
  }
  return '';
}

/// The strengths in a name, as "500mg", "5ml": never the same item when these differ.
String strengthsOf(String name) {
  final out = [
    for (final m in RegExp(r'(\d+(?:\.\d+)?)\s*(mg|mcg|µg|g|kg|ml|l|iu|%)?', caseSensitive: false).allMatches(name))
      '${num.parse(m[1]!)}${(m[2] ?? '').toLowerCase()}',
  ]..sort();
  return out.join(',');
}

const _noise = {
  'mg', 'mcg', 'g', 'kg', 'ml', 'l', 'iu', 'tab', 'tabs', 'tablet', 'tablets', 'cap', 'caps', 'capsule', 'capsules', 'syr', 'syrup', 'susp',
  'suspension', 'inj', 'injection', 'cream', 'crm', 'oint', 'ointment', 'gel', 'drops', 'sachet', 'sachets', 'x', 'and', 'of', 'the', 'bp', 'usp',
  'dispersible', 'film', 'coated',
};

/// The words of a name that say which medicine it is: no numbers, units or form words.
List<String> nameWords(String name) => [
      for (final w in name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').split(' '))
        if (w.length > 1 && !_noise.contains(w) && !RegExp(r'^\d').hasMatch(w)) w,
    ];

/// How alike two words are, 0 to 1 (1 minus the edit distance over the longer length).
double wordLike(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
    }
    prev = cur;
  }
  final longest = a.length > b.length ? a.length : b.length;
  return 1 - prev[b.length] / longest;
}

/// Are two medicines the same item? Same strengths, same form (when both are known) and the same words, allowing small
/// spelling slips.
bool sameItem(NameItem a, NameItem b) {
  if (a.id == b.id) return false;
  if (strengthsOf(a.name) != strengthsOf(b.name)) return false;
  final fa = formKind(a.form, a.name), fb = formKind(b.form, b.name);
  if (fa.isNotEmpty && fb.isNotEmpty && fa != fb) return false;
  final wa = nameWords(a.name), wb = nameWords(b.name);
  if (wa.isEmpty || wa.length != wb.length) return false;
  for (var i = 0; i < wa.length; i++) {
    if (wordLike(wa[i], wb[i]) < 0.8) return false;
  }
  return true;
}

/// Groups of medicines that look like one item. Compares within buckets of the same strengths and first letters, so a
/// list of thousands is checked quickly. The suggested one to keep has the most stock, then a barcode, then the shortest name.
List<MergeGroup> mergeGroups(List<NameItem> items) {
  final buckets = <String, List<NameItem>>{};
  for (final p in items) {
    final w = nameWords(p.name);
    if (w.isEmpty) continue;
    (buckets['${strengthsOf(p.name)}|${w.length}|${w.first.substring(0, w.first.length < 3 ? w.first.length : 3)}'] ??= []).add(p);
  }
  final out = <MergeGroup>[];
  for (final list in buckets.values) {
    if (list.length < 2) continue;
    final parent = {for (final p in list) p.id: p.id};
    String root(String x) {
      while (parent[x] != x) {
        x = parent[x]!;
      }
      return x;
    }

    for (var i = 0; i < list.length; i++) {
      for (var j = i + 1; j < list.length; j++) {
        if (sameItem(list[i], list[j])) parent[root(list[i].id)] = root(list[j].id);
      }
    }
    final groups = <String, List<NameItem>>{};
    for (final p in list) {
      (groups[root(p.id)] ??= []).add(p);
    }
    for (final g in groups.values) {
      if (g.length < 2) continue;
      final sorted = [...g]..sort((a, b) {
          final s = b.stock.compareTo(a.stock);
          if (s != 0) return s;
          final c = (b.barcode == null ? 0 : 1).compareTo(a.barcode == null ? 0 : 1);
          if (c != 0) return c;
          return a.name.length.compareTo(b.name.length);
        });
      g.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      out.add(MergeGroup(g, sorted.first.id));
    }
  }
  out.sort((a, b) => a.items.first.name.toLowerCase().compareTo(b.items.first.name.toLowerCase()));
  return out;
}

class MergeDone {
  const MergeDone(this.numbers, this.units);
  final List<String> numbers;
  final int units;
}

/// Reads medicines for Tidy names, renames them and merges duplicates.
class NameCheck {
  NameCheck(this.db);
  final AppDatabase db;

  List<NameItem> items() => [
        for (final r in db.select(
            'SELECT p.id, p.name, p.form, p.barcode, p.aliases, COALESCE(SUM(b.qty), 0) stock FROM product p '
            'LEFT JOIN batch b ON b.product_id = p.id '
            'WHERE p.active = 1 AND p.is_kit = 0 AND p.merged_into IS NULL GROUP BY p.id ORDER BY p.name COLLATE NOCASE'))
          NameItem(r['id']! as String, r['name']! as String, r['form']! as String, r['barcode'] as String?, r['stock']! as int,
              splitAliases(r['aliases']! as String)),
      ];

  /// Every medicine whose name the house style would change, leaving out names a person turned down before.
  List<NameFix> suggestions() {
    final dismissed = {for (final r in db.select('SELECT product_id, name FROM name_check_dismissed')) '${r['product_id']}|${r['name']}'};
    final taken = {for (final p in items()) p.name.toLowerCase(): p.id};
    final out = <NameFix>[];
    for (final p in items()) {
      if (dismissed.contains('${p.id}|${p.name}')) continue;
      final to = tidyMedicineName(p.name);
      if (to == p.name || !safeRename(p.name, to)) continue;
      final other = taken[to.toLowerCase()];
      if (other != null && other != p.id) continue; // the tidy name is another medicine: a merge, not a rename
      out.add(NameFix(p.id, p.name, to, renameReason(p.name)));
    }
    return out;
  }

  /// Not suggested again until the name changes.
  void dismiss(Iterable<NameFix> fixes) {
    for (final f in fixes) {
      db.execute('INSERT OR IGNORE INTO name_check_dismissed (product_id, name) VALUES (?, ?)', [f.id, f.from]);
    }
  }

  /// Renames each medicine; the old name stays as another name, so search still finds it. One audit line for the lot.
  int rename(Session session, List<NameFix> fixes, {DateTime? now}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change medicines');
    if (fixes.isEmpty) return 0;
    final t = now ?? DateTime.now();
    return db.transaction(() {
      var n = 0;
      for (final f in fixes) {
        final r = db.select('SELECT name, form, aliases FROM product WHERE id = ? AND merged_into IS NULL', [f.id]);
        if (r.isEmpty || r.first['name'] != f.from) continue; // changed since the list was made
        final to = f.to.trim();
        if (to.length < 2 || to.length > 120) throw StockRefused('Keep the name of ${f.from} between 2 and 120 characters');
        final clash = db.select('SELECT 1 FROM product WHERE id <> ? AND name = ? COLLATE NOCASE AND form = ? AND merged_into IS NULL',
            [f.id, to, r.first['form']]);
        if (clash.isNotEmpty) throw StockRefused('$to is already on the list. Merge the two instead');
        final aliases = tidyAliases([...splitAliases(r.first['aliases']! as String), if (f.from.toLowerCase() != to.toLowerCase()) f.from], to);
        if (aliases.length > 400) throw StockRefused('The other names of ${f.from} would be longer than 400 characters');
        db.execute('UPDATE product SET name = ?, aliases = ?, updated_at = ? WHERE id = ?', [to, aliases, t.millisecondsSinceEpoch, f.id]);
        recordChange(db, t, session.tillCode, 'product', f.id, productRecord(db, f.id));
        n++;
      }
      if (n > 0) {
        audit(db, userId: session.userId, action: 'names_tidied',
            summary: n == 1 ? 'Renamed ${fixes.first.from} to ${fixes.first.to}' : 'Renamed $n medicines in the house style', now: t);
      }
      return n;
    });
  }

  /// Merges [goneIds] into [keepId]: every batch moves across with transfer movements under one merge record each,
  /// the gone names become other names of the kept one, its missing details and packs are filled in, kits and open
  /// orders point at it, and the gone ones are switched off. Needs both stock_edit and count (correcting stock).
  MergeDone merge(Session session, String keepId, List<String> goneIds, {DateTime? now}) {
    if (!session.can('stock_edit') || !session.can('count')) throw StockRefused('Merging needs the right to change medicines and to correct stock');
    final gone = goneIds.where((g) => g != keepId).toSet().toList();
    if (gone.isEmpty) throw StockRefused('Pick at least one other medicine to merge');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final today = dayOf(t);
    return db.transaction(() {
      Map<String, Object?> rowOf(String id) {
        final r = db.select('SELECT * FROM product WHERE id = ?', [id]);
        if (r.isEmpty) throw StockRefused('A medicine in this merge is no longer on the list');
        return r.first;
      }

      final keep = rowOf(keepId);
      if (keep['is_kit'] == 1) throw StockRefused('A kit cannot be merged');
      if (keep['merged_into'] != null || keep['active'] != 1) throw StockRefused('${keep['name']} is switched off and cannot be kept');
      final numbers = <String>[];
      var units = 0;
      var aliases = splitAliases(keep['aliases']! as String);
      final fill = <String, Object?>{};
      for (final id in gone) {
        final g = rowOf(id);
        if (g['is_kit'] == 1) throw StockRefused('A kit cannot be merged');
        if (g['merged_into'] != null) throw StockRefused('${g['name']} was already merged');
        final mergeId = newId();
        final number = takeNumber(db, 'merge', session.tillCode, 'MRG');
        var moved = 0;
        final moves = <Map<String, Object?>>[];
        for (final b in db.select('SELECT id, batch_no, expiry, cost, qty FROM batch WHERE product_id = ? AND qty <> 0 ORDER BY created_at', [id])) {
          final qty = b['qty']! as int;
          final found = db.select('SELECT id FROM batch WHERE product_id = ? AND batch_no = ? AND expiry IS ? AND cost = ?',
              [keepId, b['batch_no'], b['expiry'], b['cost']]);
          final into = found.isEmpty ? newId() : found.first['id']! as String;
          if (found.isEmpty) {
            db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
                [into, keepId, b['batch_no'], b['expiry'], b['cost'], at]);
          }
          final out = newId(), inn = newId();
          db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'transfer_out', 'merge', ?, ?, ?)",
              [out, at, today, b['id'], id, -qty, mergeId, session.userId, 'Merged into ${keep['name']}']);
          db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'transfer_in', 'merge', ?, ?, ?)",
              [inn, at, today, into, keepId, qty, mergeId, session.userId, 'Merged from ${g['name']}']);
          moved += qty;
          moves.add({'out': out, 'in': inn, 'fromBatchId': b['id'], 'toBatchId': into, 'batchNo': b['batch_no'], 'expiry': b['expiry'],
            'cost': b['cost'], 'qty': qty});
        }
        units += moved;
        db.execute('INSERT INTO product_merge (id, number, at, day, user_id, kept_id, gone_id, gone_name, units) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [mergeId, number, at, today, session.userId, keepId, id, g['name'], moved]);
        numbers.add(number);

        aliases = [...aliases, g['name']! as String, ...splitAliases(g['aliases']! as String)];
        final gb = g['barcode'] as String?;
        if (gb != null && keep['barcode'] != null && gb != keep['barcode']) aliases.add(gb); // a second barcode is still found by search
        for (final f in ['generic', 'category', 'shelf']) {
          if ((keep[f] as String? ?? '').isEmpty && !fill.containsKey(f) && (g[f] as String? ?? '').isNotEmpty) fill[f] = g[f];
        }
        if ((keep['cost'] as int? ?? 0) == 0 && !fill.containsKey('cost') && (g['cost'] as int? ?? 0) > 0) fill['cost'] = g['cost'];
        if (keep['barcode'] == null && !fill.containsKey('barcode') && gb != null) fill['barcode'] = gb;
        for (final k in db.select('SELECT name, size, retail_price, wholesale_price FROM product_pack WHERE product_id = ?', [id])) {
          db.execute('INSERT OR IGNORE INTO product_pack (id, product_id, name, size, retail_price, wholesale_price) VALUES (?, ?, ?, ?, ?, ?)',
              [newId(), keepId, k['name'], k['size'], k['retail_price'], k['wholesale_price']]);
        }
        // Kits and open purchase orders now point at the kept medicine.
        db.execute('UPDATE kit_item SET product_id = ?, name = ? WHERE product_id = ?', [keepId, keep['name'], id]);
        for (final l in db.select(
            "SELECT l.id, l.order_id, l.qty FROM purchase_order_line l JOIN purchase_order o ON o.id = l.order_id WHERE l.product_id = ? AND o.status IN ('requested', 'draft')",
            [id])) {
          final both = db.select('SELECT id FROM purchase_order_line WHERE order_id = ? AND product_id = ?', [l['order_id'], keepId]);
          if (both.isEmpty) {
            db.execute('UPDATE purchase_order_line SET product_id = ? WHERE id = ?', [keepId, l['id']]);
          } else {
            db.execute('UPDATE purchase_order_line SET qty = MIN(qty + ?, 10000000) WHERE id = ?', [l['qty'], both.first['id']]);
            db.execute('DELETE FROM purchase_order_line WHERE id = ?', [l['id']]);
          }
        }
        db.execute('UPDATE product SET active = 0, merged_into = ?, barcode = NULL, favourite_rank = NULL, updated_at = ? WHERE id = ?', [keepId, at, id]);
        recordChange(db, t, session.tillCode, 'product_merge', mergeId, {
          'id': mergeId, 'number': number, 'at': at, 'day': today, 'userId': session.userId, 'keptId': keepId, 'goneId': id,
          'goneName': g['name'], 'units': moved, 'movements': moves,
        });
        recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
      }
      final tidy = tidyAliases(aliases, keep['name']! as String);
      if (tidy.length > 400) throw StockRefused('The other names of ${keep['name']} would be longer than 400 characters. Remove some first');
      final sets = ['aliases = ?', 'updated_at = ?', for (final f in fill.keys) '$f = ?'];
      db.execute('UPDATE product SET ${sets.join(', ')} WHERE id = ?', [tidy, at, ...fill.values, keepId]);
      recordChange(db, t, session.tillCode, 'product', keepId, productRecord(db, keepId));
      for (final k in db.select("SELECT DISTINCT kit_id FROM kit_item WHERE product_id = ?", [keepId])) {
        recordChange(db, t, session.tillCode, 'product', k['kit_id']! as String, productRecord(db, k['kit_id']! as String));
      }
      audit(db, userId: session.userId, action: 'medicines_merged',
          summary: 'Merged ${gone.length} ${gone.length == 1 ? 'medicine' : 'medicines'} into ${keep['name']} (${numbers.join(', ')}), $units units moved',
          entity: 'product', entityId: keepId, now: t);
      return MergeDone(numbers, units);
    });
  }
}
