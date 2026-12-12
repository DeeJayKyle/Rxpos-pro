// Medicine search, ported from src/search.js: every word typed must appear in the medicine's brand, generic name,
// form, category, strength or barcode, ignoring case, accents, punctuation and common spelling variants
// (amoxycillin / amoxicillin, sulphate / sulfate, paediatric / pediatric, "500 mg" / "500mg").
import 'dart:isolate';

import '../entities/product.dart';
import '../platform.dart' show offThreadWork;

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ù': 'u',
  'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

final _nonWord = RegExp(r'[^a-z0-9%.]+');
final _strength = RegExp(r'(\d)\s+(mg|mcg|g|ml|iu|%)\b');
final _doubled = RegExp(r'([a-z])\1+');
final _spaces = RegExp(r'\s+');
final _aeOe = RegExp('ae|oe');

/// Lower-case, accents and punctuation gone, strengths joined, spelling variants folded.
String fold(String? s) {
  var t = (s ?? '').toLowerCase();
  // accents only when there is a letter beyond plain ASCII (almost never): no per-letter work for the rest
  if (t.codeUnits.any((c) => c > 127)) t = t.split('').map((c) => _accents[c] ?? c).join();
  t = t.replaceAll(_nonWord, ' ').replaceAllMapped(_strength, (m) => '${m[1]}${m[2]}');
  t = t.replaceAll('ph', 'f').replaceAll(_aeOe, 'e').replaceAll('y', 'i').replaceAll('ck', 'k');
  t = t.replaceAllMapped(_doubled, (m) => m[1]!);
  return t.replaceAll(_spaces, ' ').trim();
}

String _searchText(Product p) {
  final ingredients = p.raw['ingredients'];
  // aliases: the names (and barcodes) of medicines merged into this one, so they are still found
  return [p.name, p.generic, if (ingredients is String) ingredients, p.strength, p.form, p.category, p.barcode, for (final a in (p.raw['aliases'] as List?) ?? const []) '$a']
      .where((x) => x.isNotEmpty)
      .join(' ');
}

// Speed: each medicine's folded search text and name, worked out once per medicine and kept with it, so a keystroke
// compares ~12,700 ready strings instead of folding them all again.
final _keys = Expando<String>('searchKey');
final _names = Expando<String>('searchName');

/// One searchable string per medicine (built once, reused for every keystroke).
String searchKey(Product p) => _keys[p] ??= fold(_searchText(p));

String _foldedName(Product p) => _names[p] ??= fold(p.name);

/// Work out the search strings of a whole medicine list ahead of the first search, off the screen's thread (the web
/// has no isolates: there they are worked out on first use).
Future<void> primeSearch(List<Product> list) async {
  final todo = [for (final p in list) if (_keys[p] == null) p];
  if (todo.isEmpty) return;
  final texts = [for (final p in todo) (_searchText(p), p.name)];
  List<(String, String)> run(List<(String, String)> xs) => [for (final x in xs) (fold(x.$1), fold(x.$2))];
  final out = !offThreadWork || todo.length < 500 ? run(texts) : await Isolate.run(() => run(texts));
  for (var i = 0; i < todo.length; i++) {
    _keys[todo[i]] ??= out[i].$1;
    _names[todo[i]] ??= out[i].$2;
  }
}

/// Medicines matching [query], best first: name starts with it, then a word starts with it, then anywhere; in stock
/// first within each. [stockOf] gives the stock at this branch.
List<Product> searchProducts(List<Product> list, String query, {required double Function(Product) stockOf, String Function(Product)? keyOf}) {
  final q = fold(query);
  if (q.isEmpty) return list;
  final words = q.split(' ');
  final key = keyOf ?? searchKey;
  final out = <(int, int, Product)>[];
  var i = 0;
  for (final p in list) {
    final k = key(p);
    if (!words.every(k.contains)) continue;
    final rank = _foldedName(p).startsWith(q) ? 0 : ' $k'.contains(' ${words.first}') ? 1 : 2;
    out.add((rank, i++, p));
  }
  out.sort((a, b) {
    final r = a.$1.compareTo(b.$1);
    if (r != 0) return r;
    final s = (stockOf(b.$3) > 0 ? 1 : 0) - (stockOf(a.$3) > 0 ? 1 : 0);
    return s != 0 ? s : a.$2.compareTo(b.$2);
  });
  return [for (final x in out) x.$3];
}
