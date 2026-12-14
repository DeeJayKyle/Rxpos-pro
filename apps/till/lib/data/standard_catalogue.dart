import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// A medicine in the standard list: its name, generic name, form and unit. No prices: each pharmacy sets its own.
class CatalogueEntry {
  const CatalogueEntry(this.name, this.generic, this.form, this.unit);
  final String name;
  final String generic;
  final String form; // one of productForms
  final String unit; // '' when the list does not say
}

/// The standard list of about 9,700 medicines sold in Uganda (the RxPOS apps' catalogue, names only), to fill in a new
/// medicine from a few letters of its name.
class StandardCatalogue {
  StandardCatalogue(this.entries);
  final List<CatalogueEntry> entries;

  static StandardCatalogue? _loaded;

  static Future<StandardCatalogue> load() async {
    if (_loaded case final c?) return c;
    final j = jsonDecode(await rootBundle.loadString('assets/catalogue.json')) as Map<String, Object?>;
    return _loaded = StandardCatalogue([
      for (final r in (j['rows']! as List<Object?>).cast<List<Object?>>())
        CatalogueEntry(r[0]! as String, r[1]! as String, r[2]! as String, r[3]! as String),
    ]);
  }

  /// Up to [limit] medicines whose name or generic name has every word typed, names that start with it first.
  /// Leaves out the names in [have] (what the pharmacy already has, in lower case).
  List<CatalogueEntry> search(String typed, {int limit = 6, Set<String> have = const {}}) {
    final words = typed.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || typed.trim().length < 3) return const [];
    final first = <CatalogueEntry>[], rest = <CatalogueEntry>[];
    final start = typed.trim().toLowerCase();
    for (final e in entries) {
      final n = e.name.toLowerCase();
      if (have.contains(n)) continue;
      final both = '$n ${e.generic.toLowerCase()}';
      if (!words.every(both.contains)) continue;
      (n.startsWith(start) ? first : rest).add(e);
      if (first.length >= limit) break;
    }
    return [...first, ...rest].take(limit).toList();
  }
}
