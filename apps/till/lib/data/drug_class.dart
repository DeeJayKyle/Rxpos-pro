import 'drug_class_rules.dart';

/// Drug classes for sorting and grouping medicines (RxPOS src/drugclass.ts, the same rules): the pharmacological class
/// ("Penicillins") and the therapeutic area ("Anti-infectives") of a medicine. Its own category wins when filled in;
/// otherwise the class is worked out from the generic name, then the name. Nothing is written to the records.
const therapeuticAreas = therapeuticAreasList;
const otherArea = 'Other';
const unclassified = 'Unclassified';

String _esc(String s) => RegExp.escape(s);

/// The class and area found in a text (lower case), or null.
(String, String)? classifyText(String text) {
  bool has(String stem) => stem.length <= 4 ? RegExp('(^|[^a-z])${_esc(stem)}').hasMatch(text) : text.contains(stem);
  for (final (stems, cls, area) in drugClassRules) {
    if (stems.any(has)) return (cls, area);
  }
  return null;
}

/// The area a typed category belongs to, or null when its words don't say.
String? areaOfCategory(String category) {
  final c = category.toLowerCase();
  for (final (words, area) in areaWords) {
    if (words.any((w) => RegExp('(^|[^a-z])${_esc(w)}').hasMatch(c))) return area;
  }
  for (final (_, cls, area) in drugClassRules) {
    if (cls.toLowerCase() == c) return area;
  }
  return null;
}

final _cache = <String, (String, String)>{};

/// (class, area) of a medicine: its own category when filled in, else worked out from its generic name and name.
(String, String) drugClassOf({String category = '', String generic = '', String name = ''}) {
  final cat = category.trim();
  return _cache.putIfAbsent('$cat|$generic|$name', () {
    final text = ' $generic $name '.toLowerCase().replaceAll(RegExp(r'[^a-z0-9/\- ]+'), ' ');
    final found = classifyText(text);
    if (cat.isNotEmpty) return (cat, areaOfCategory(cat) ?? found?.$2 ?? otherArea);
    return found ?? (unclassified, otherArea);
  });
}

/// How a list of medicines is sorted and grouped: (key, label).
const medicineOrders = [
  ('name', 'Name'),
  ('drugClass', 'Pharmacological class'),
  ('area', 'Therapeutic area'),
  ('form', 'Dosage form'),
  ('shelf', 'Shelf'),
];

/// What grouping needs of a medicine.
typedef Groupable = ({String name, String generic, String category, String form, String shelf});

/// The group a medicine falls in ('' for name: no groups).
String groupOf(Groupable p, String order) => switch (order) {
      'drugClass' => drugClassOf(category: p.category, generic: p.generic, name: p.name).$1,
      'area' => drugClassOf(category: p.category, generic: p.generic, name: p.name).$2,
      'form' => p.form.trim().isEmpty ? 'No form' : p.form.trim(),
      'shelf' => p.shelf.trim().isEmpty ? 'No shelf' : p.shelf.trim(),
      _ => '',
    };

/// Two group names in the order lists show them (areas in their set order, the "no group" groups last).
int compareGroups(String a, String b, String order) {
  final r = _rank(a, order) - _rank(b, order);
  return r != 0 ? r : a.toLowerCase().compareTo(b.toLowerCase());
}

int _rank(String g, String order) => order == 'area'
    ? (therapeuticAreas.contains(g) ? therapeuticAreas.indexOf(g) : therapeuticAreas.length)
    : (g == unclassified || g == 'No form' || g == 'No shelf' ? 1 : 0);

/// Medicines in groups for an order: [(group, medicines by name)]. Areas in their set order; the "no group" groups last.
List<(String, List<T>)> groupMedicines<T>(List<T> list, String order, Groupable Function(T) of) {
  final groups = <String, List<T>>{};
  for (final p in list) {
    groups.putIfAbsent(groupOf(of(p), order), () => []).add(p);
  }
  final keys = groups.keys.toList()
    ..sort((a, b) => compareGroups(a, b, order));
  return [
    for (final k in keys) (k, groups[k]!..sort((a, b) => of(a).name.toLowerCase().compareTo(of(b).name.toLowerCase()))),
  ];
}
