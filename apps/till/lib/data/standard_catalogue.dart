import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/services.dart' show rootBundle;

/// A medicine in the standard list: its name, generic name, form and unit, and the list's own prices, cost and barcode.
/// Row N of the list is the medicine `cat-N` at every till of a pharmacy that shares through the cloud, which lays the
/// list under the pharmacy's own medicines.
class CatalogueEntry {
  const CatalogueEntry(this.name, this.generic, this.form, this.unit,
      {this.number = 0, this.price = 0, this.wholesale = 0, this.listCost = 0, this.listBarcode = ''});
  final String name;
  final String generic;
  final String form; // one of productForms
  final String unit; // '' when the list does not say
  /// Its place in the list, from 1 (0 when not from the list).
  final int number;
  final int price;
  final int wholesale;
  final int listCost;
  final String listBarcode;

  /// Its id at every till: cat-N.
  String get id => 'cat-$number';
  /// The wholesale price as the cloud lays it: the list's, or the retail price.
  int get wholesalePrice => wholesale > 0 ? wholesale : price;
  /// The cost as the cloud lays it: the list's, or 80% of the wholesale price.
  int get cost => listCost > 0 ? listCost : (wholesalePrice * 0.8).round();
  /// The barcode as the cloud lays it: the list's, or 2 and the number in 11 digits.
  String get barcode => listBarcode.isNotEmpty ? listBarcode : '2${number.toString().padLeft(11, '0')}';
}

/// A standard medicine's id at every till (cat-1 … cat-9710).
final catalogueId = RegExp(r'^cat-(\d+)$');

/// The standard list of about 9,700 medicines sold in Uganda, to fill in a new medicine from a few letters of its name,
/// and to know a standard medicine the other tills sell by its id.
class StandardCatalogue {
  StandardCatalogue(this.entries);
  final List<CatalogueEntry> entries;

  static StandardCatalogue? _loaded;

  /// The list once it is loaded (null before).
  static StandardCatalogue? get loaded => _loaded;

  static StandardCatalogue _read(String text) {
    final j = jsonDecode(text) as Map<String, Object?>;
    final rows = (j['rows']! as List<Object?>).cast<List<Object?>>();
    int n(Object? v) => v is num ? v.round() : 0;
    return StandardCatalogue([
      for (var i = 0; i < rows.length; i++)
        CatalogueEntry(rows[i][0]! as String, rows[i][1]! as String, rows[i][2]! as String, rows[i][3]! as String,
            number: i + 1,
            price: rows[i].length > 4 ? n(rows[i][4]) : 0,
            wholesale: rows[i].length > 5 ? n(rows[i][5]) : 0,
            listCost: rows[i].length > 6 ? n(rows[i][6]) : 0,
            listBarcode: rows[i].length > 7 ? '${rows[i][7] ?? ''}' : ''),
    ]);
  }

  static Future<StandardCatalogue> load() async {
    if (_loaded case final c?) return c;
    String text;
    try {
      text = await rootBundle.loadString('assets/catalogue.json');
    } on Object {
      // Outside the app (tools and plain tests): the file beside the code.
      text = File('assets/catalogue.json').readAsStringSync();
    }
    return _loaded = _read(text);
  }

  /// The standard medicine with this id (cat-N), or null.
  CatalogueEntry? byId(String id) {
    final m = catalogueId.firstMatch(id);
    if (m == null) return null;
    final i = int.parse(m.group(1)!) - 1;
    return i >= 0 && i < entries.length ? entries[i] : null;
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
