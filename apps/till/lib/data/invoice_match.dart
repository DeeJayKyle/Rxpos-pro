// Matching a line read off a supplier invoice (printed or handwritten) to one of the pharmacy's medicines, and the
// supplier named on it to one of its suppliers. A port of RxPOS src/invoiceMatch.ts, src/search.ts fold and
// src/invoicedates.ts normDate, so an invoice is matched here as in the RxPOS apps.
//
// How a line is matched, most certain first:
//   1. learned: the same words on an earlier invoice were received as this medicine
//   2. a barcode written on the line
//   3. the words: every word of the name compared with the medicine's name, generic and other names, allowing for
//      spelling variants (fold), common invoice short forms (amox, pcm, cotrim…) and letters that are easily misread
//      in handwriting (l/i/1, o/0, u/v…); the strength must agree.
// A different strength is never matched by itself (10mg is not 100mg): it is only offered as a suggestion.

/// Words compared the way they sound: lower case, ph as f, ae and oe as e, y as i, ck as k, double letters single, and
/// a number joined to its unit ("500 mg" as "500mg"). As RxPOS search.ts fold (it keeps % and the decimal point).
String foldWords(String s) {
  var t = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9%.]+'), ' ');
  t = t.replaceAllMapped(RegExp(r'(\d)\s+(mg|mcg|g|ml|iu|%)\b'), (m) => '${m[1]}${m[2]}');
  t = t.replaceAll('ph', 'f').replaceAll('ae', 'e').replaceAll('oe', 'e').replaceAll('y', 'i').replaceAll('ck', 'k');
  t = t.replaceAllMapped(RegExp(r'([a-z])\1+'), (m) => m[1]!);
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}

const _formWords = {
  'tablet', 'tablets', 'tabs', 'tab', 'tb', 'tbs', 'capsule', 'capsules', 'caps', 'cap', 'syrup', 'syr', 'suspension', 'susp',
  'cream', 'crm', 'ointment', 'oint', 'injection', 'inj', 'drops', 'drop', 'the', 'and', 'with', 'for', 'pack', 'packs', 'pcs',
  'pc', 'box', 'boxes', 'bx', 'bottle', 'btl', 'btls', 'strip', 'strips', 'sachet', 'sachets', 'vial', 'vials', 'amp', 'amps',
  'ampoule', 'ampoules', 'tube', 'tubes', 'film', 'coated', 'fc', 'ec', 'sr', 'dt', 'oral', 'solution', 'soln', 'sol', 'ml',
  'mg', 'mcg', 'g', 'iu', 'each', 'per', 'of', 'no', 'qty', 'nos', 'tins', 'tin',
};

// words written short on invoices → the word they stand for
const _short = {
  'amox': 'amoxicilin', 'amoxil': 'amoxicilin', 'amoxi': 'amoxicilin', 'pcm': 'paracetamol', 'para': 'paracetamol',
  'panadol': 'paracetamol', 'cotrim': 'cotrimoxazole', 'septrin': 'cotrimoxazole', 'metro': 'metronidazole',
  'flagil': 'metronidazole', 'cipro': 'ciprofloxacin', 'ibu': 'ibuprofen', 'ibupro': 'ibuprofen', 'diclo': 'diclofenac',
  'omep': 'omeprazole', 'ome': 'omeprazole', 'hctz': 'hidrochlorothiazide', 'asa': 'aspirin', 'vit': 'vitamin',
  'multivit': 'multivitamin', 'ferrous': 'ferous', 'fefol': 'ferous', 'chlor': 'chlorfeniramine', 'cpm': 'chlorfeniramine',
  'azith': 'azithromicin', 'azithro': 'azithromicin', 'erythro': 'erithromicin', 'doxy': 'doxicicline', 'genta': 'gentamicin',
  'ceftri': 'ceftriaxone', 'metfor': 'metformin', 'amlo': 'amlodipine', 'nifed': 'nifedipine', 'predni': 'prednisolone',
  'salbu': 'salbutamol', 'albend': 'albendazole', 'mebend': 'mebendazole', 'fluco': 'fluconazole', 'clotri': 'clotrimazole',
  'hydrocort': 'hidrocortisone', 'ors': 'ors', 'zinc': 'zinc', 'coartem': 'artemether', 'al': 'artemether',
  'amoxiclav': 'amoxicilin', 'augmentin': 'amoxicilin',
};

// letters that look alike in handwriting (and to a reading model): a swap between them costs less than another letter
const _lookalike = [
  ['l', 'i'], ['l', '1'], ['i', '1'], ['o', '0'], ['o', 'a'], ['u', 'v'], ['u', 'n'], ['n', 'r'], ['e', 'c'], ['a', 'e'],
  ['s', '5'], ['z', '2'], ['b', '8'], ['g', '9'], ['t', 'f'], ['h', 'n'],
];
final _look = {for (final p in _lookalike) ...[p[0] + p[1], p[1] + p[0]]};
final _shortFolded = {for (final e in _short.entries) foldWords(e.key): foldWords(e.value)};

/// The words of a name worth comparing: folded, form and pack words, pack sizes (10x10) and strengths left out.
List<String> nameWords(String s) => foldWords(s)
    .replaceAll(RegExp(r'\b\d+\s*[x*]\s*\d+\b'), ' ')
    .split(RegExp(r'[\s.]+'))
    .where((w) => w.isNotEmpty && !_formWords.contains(w) && !RegExp(r'^x?\d').hasMatch(w))
    .map((w) => _shortFolded[w] ?? w)
    .toList();

String _num(num n) => n == n.roundToDouble() ? '${n.round()}' : '$n';

/// Strengths on a name in one unit: "500mg" → 500mg, "1g" → 1000mg, "125mg/5ml" → 125mg, "80/480" kept as written.
List<String> strengthsOf(String s) {
  final out = <String>[];
  for (final m in RegExp(r'(\d+(?:\.\d+)?)(mg|mcg|g|ml|iu|%)').allMatches(foldWords(s))) {
    final n = double.parse(m[1]!), u = m[2]!;
    if (u == 'ml') continue; // a volume (5ml, 100ml) is the pack, not the strength
    out.add(u == 'g' ? '${_num(n * 1000)}mg' : u == 'mcg' && n >= 1000 ? '${_num(n / 1000)}mg' : '${_num(n)}$u');
  }
  // "80/480" (artemether/lumefantrine), "400/80" (cotrimoxazole) written without units
  for (final m in RegExp(r'\b(\d+)\s*/\s*(\d+)\b(?!\s*ml)').allMatches(s.toLowerCase())) {
    out.add('${m[1]}/${m[2]}');
  }
  return out.toSet().toList();
}

/// Edit distance where a swap between look-alike letters costs half and two letters swapped round cost one.
double _distance(String a, String b) {
  if (a == b) return 0;
  final m = a.length, n = b.length;
  if ((m - n).abs() > 3) return (m > n ? m : n).toDouble();
  List<double>? prev2;
  var prev = [for (var j = 0; j <= n; j++) j.toDouble()];
  for (var i = 1; i <= m; i++) {
    final cur = [i.toDouble()];
    for (var j = 1; j <= n; j++) {
      final x = a[i - 1], y = b[j - 1];
      final sub = x == y ? 0.0 : _look.contains(x + y) ? 0.5 : 1.0;
      var d = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + sub].reduce((p, q) => p < q ? p : q);
      if (prev2 != null && i > 1 && j > 1 && x == b[j - 2] && a[i - 2] == y && prev2[j - 2] + 1 < d) d = prev2[j - 2] + 1;
      cur.add(d);
    }
    prev2 = prev;
    prev = cur;
  }
  return prev[n];
}

/// How alike two words are, 0 to 1: the same, one the start of the other (amox / amoxicillin), or a few letters misread.
double wordLike(String w, String h) {
  if (w == h) return 1;
  final short = w.length < h.length ? w.length : h.length;
  if (short >= 4 && (h.startsWith(w) || w.startsWith(h))) return 0.9;
  if (short < 4) return 0;
  if (w[0] != h[0] && !_look.contains(w[0] + h[0])) return 0; // the first letter is rarely misread
  final long = w.length > h.length ? w.length : h.length;
  final d = _distance(w, h), allowed = long <= 6 ? 1 : long <= 9 ? 2 : 3;
  return d <= allowed ? 1 - d / long / 1.5 : 0;
}

/// A medicine as the matching sees it.
class MatchItem {
  MatchItem({required this.id, required this.name, this.generic = '', this.others = const [], this.barcode = '', this.strength = '',
      this.stock = 0}) {
    own = nameWords(name);
    all = {...own, ...nameWords('$generic ${others.join(' ')}')}.toList();
    first = own.isNotEmpty ? own.first : (all.isNotEmpty ? all.first : '');
    str = strengthsOf('$name $strength');
  }
  final String id, name, generic, barcode, strength;
  final List<String> others; // other names it is known by (merged medicines, brand)
  final int stock;
  late final List<String> own, all, str;
  late final String first;
}

/// A medicine an invoice line could be: [sure] means safe to put on the line (still shown for checking).
class Ranked {
  const Ranked(this.item, this.score, this.why, this.sure);
  final MatchItem item;
  final double score;
  final String why;
  final bool sure;
  Ranked copyWith({String? why, bool? sure}) => Ranked(item, score, why ?? this.why, sure ?? this.sure);
}

/// The key a name read off an invoice is learned under: its words and strengths.
String learnedKey(String name) => '${nameWords(name).join(' ')}|${strengthsOf(name).join(',')}';

/// The medicines an invoice line could be, best first. [learned] maps [learnedKey]s to medicine ids; [alt] is the
/// other reading's name.
List<Ranked> rankProducts(String name, List<MatchItem> items, {Map<String, String> learned = const {}, String? alt, int limit = 5}) {
  final names = [name, ?alt].where((x) => x.trim().isNotEmpty).toList();
  if (names.isEmpty || items.isEmpty) return const [];
  final byId = {for (final p in items) p.id: p};
  final out = <String, Ranked>{};
  void add(MatchItem p, double score, String why, bool sure) {
    final was = out[p.id];
    if (was == null || score > was.score) out[p.id] = Ranked(p, score, why, sure);
  }

  for (final n in names) {
    // 1. learned from an earlier invoice
    final id = learned[learnedKey(n)];
    if (id != null && byId.containsKey(id)) add(byId[id]!, 3, 'received as this before', true);
    // 2. a barcode written on the line
    final code = RegExp(r'\b\d{8,14}\b').firstMatch(n)?[0];
    if (code != null) {
      for (final p in items) {
        if (p.barcode.isNotEmpty && p.barcode == code) add(p, 2.5, 'barcode', true);
      }
    }
    // 3. the words
    final want = nameWords(n), wantStr = strengthsOf(n);
    if (want.isEmpty) continue;
    for (final p in items) {
      if (p.all.isEmpty) continue;
      var sum = 0.0, exact = 0;
      for (final w in want) {
        var b = 0.0;
        for (final x in p.all) {
          final s = wordLike(w, x);
          if (s > b) b = s;
          if (b == 1) break;
        }
        sum += b;
        if (b == 1) exact++;
      }
      final hit = sum / want.length;
      if (hit < 0.5) continue;
      // the medicine's own words found on the line too (Amoxicillin 250 vs Amoxicillin + Clavulanate)
      final cover = p.own.isEmpty ? 0.0 : p.own.where((x) => want.any((w) => wordLike(w, x) >= 0.8)).length / p.own.length;
      final bool? strengthSame = wantStr.isNotEmpty && p.str.isNotEmpty ? wantStr.any(p.str.contains) : null;
      final score = hit + 0.25 * cover + (strengthSame == true ? 0.3 : strengthSame == false ? -0.8 : 0) +
          (wordLike(want.first, p.first) >= 0.8 ? 0.15 : 0) + (p.stock > 0 ? 0.03 : 0);
      final why = strengthSame == false ? 'strength differs (${p.str.join(', ')})' : exact == want.length ? 'same name' : 'name read alike';
      add(p, score, why, strengthSame != false && hit >= 0.75 && score >= 0.9);
    }
  }
  final list = out.values.where((x) => x.score >= 0.55).toList()..sort((a, b) => b.score.compareTo(a.score));
  final top = list.take(limit).toList();
  // two medicines almost equally likely (and neither learned): don't choose between them, only suggest
  if (top.length > 1 && top[0].sure && top[0].score < 2 && top[0].score - top[1].score < 0.08) {
    top[0] = top[0].copyWith(sure: false, why: '${top[0].why}; another medicine is as likely');
  }
  return top;
}

/// The best medicine for a name read off an invoice, only when it is safe to choose.
MatchItem? matchProduct(String name, List<MatchItem> items, {Map<String, String> learned = const {}, String? alt}) {
  final r = rankProducts(name, items, learned: learned, alt: alt);
  return r.isNotEmpty && r.first.sure ? r.first.item : null;
}

const _supplierNoise = {
  'ltd', 'limited', 'co', 'company', 'u', 'uganda', 'pharma', 'pharmaceuticals', 'pharmaceutical', 'pharmacy', 'pharmacie',
  'enterprises', 'enterprise', 'distributors', 'distributor', 'investments', 'smc', 'wholesale', 'wholesalers', 'the', 'and',
  'drug', 'drugs', 'shop',
};
final _noiseFolded = {for (final w in _supplierNoise) foldWords(w)};

/// The supplier named on the invoice → one of the pharmacy's suppliers ([suppliers]: id → name), or null.
String? matchSupplier(String name, Map<String, String> suppliers) {
  List<String> sw(String s) => foldWords(s).split(' ').where((w) => w.isNotEmpty && !_noiseFolded.contains(w)).toList();
  final want = sw(name);
  if (want.isEmpty) return null;
  String? best;
  var bestScore = 0.0;
  for (final e in suppliers.entries) {
    final have = sw(e.value);
    if (have.isEmpty) continue;
    var sum = 0.0;
    for (final w in want) {
      var b = 0.0;
      for (final h in have) {
        final s = w.length < 4 || h.length < 4 ? (w == h ? 1.0 : 0.0) : wordLike(w, h);
        if (s > b) b = s;
      }
      sum += b;
    }
    final score = sum / (want.length > have.length ? want.length : have.length);
    if (score >= 0.6 && score > bestScore) {
      best = e.key;
      bestScore = score;
    }
  }
  return best;
}

const _months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'sept': 9, 'oct': 10, 'nov': 11, 'dec': 12};

/// A date as written on an invoice → YYYY-MM-DD ('' when it can't be read). An expiry written as a month and year
/// (06/2028, Jun-28) is the 30th of that month, the 28th in February (the RxPOS owner's rule, 2026-11-20); with
/// [endOfMonth] false (an invoice date) it is the 1st.
String normDate(String? v, {bool endOfMonth = true}) {
  final s = (v ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty) return '';
  String two(Object n) => '$n'.padLeft(2, '0');
  String lastDay(int y, int m) => '$y-${two(m)}-${m == 2 ? 28 : 30}';
  int year4(String y) => y.length == 2 ? 2000 + int.parse(y) : int.parse(y);
  bool ok(String d) {
    final p = DateTime.tryParse(d);
    return p != null && '${p.year}-${two(p.month)}-${two(p.day)}' == d;
  }

  String checked(String d) => ok(d) ? d : '';
  var m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (m != null) return checked('${m[1]}-${two(m[2]!)}-${two(m[3]!)}');
  m = RegExp(r'^(\d{4})[/.-](\d{1,2})$').firstMatch(s);
  if (m != null) {
    final mo = int.parse(m[2]!);
    if (mo < 1 || mo > 12) return '';
    return endOfMonth ? lastDay(int.parse(m[1]!), mo) : '${m[1]}-${two(mo)}-01';
  }
  m = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})$').firstMatch(s);
  if (m != null) return checked('${year4(m[3]!)}-${two(m[2]!)}-${two(m[1]!)}');
  m = RegExp(r'^(\d{1,2})[/.-](\d{2,4})$').firstMatch(s);
  if (m != null) {
    final mo = int.parse(m[1]!);
    if (mo < 1 || mo > 12) return '';
    return endOfMonth ? lastDay(year4(m[2]!), mo) : '${year4(m[2]!)}-${two(mo)}-01';
  }
  m = RegExp(r'^(?:(\d{1,2})[ /.-]?)?([a-z]{3,9})[ /.,-]*(\d{2,4})$').firstMatch(s);
  if (m != null) {
    final word = m[2]!;
    final mo = _months[word.length >= 4 ? word.substring(0, 4) : word] ?? _months[word.substring(0, 3)];
    if (mo != null) {
      if (m[1] != null) return checked('${year4(m[3]!)}-${two(mo)}-${two(m[1]!)}');
      return endOfMonth ? lastDay(year4(m[3]!), mo) : '${year4(m[3]!)}-${two(mo)}-01';
    }
  }
  return '';
}

/// A line whose batch or expiry was missing or doubtful ([check] lists it): those of the medicine's last delivery
/// instead (an expiry that has passed is not used). [used] names what was taken, for the person to check.
({String batch, String expiry, List<String> used}) fillFromLast(
    {required String batch, required String expiry, List<String> check = const [], ({String batch, String expiry})? last, String? today}) {
  final used = <String>[];
  bool weak(String f, String v) => v.isEmpty || check.contains(f);
  if (last != null && weak('batch', batch) && last.batch.isNotEmpty) {
    batch = last.batch;
    used.add('batch');
  }
  if (last != null && weak('expiry', expiry) && last.expiry.isNotEmpty && (today == null || last.expiry.compareTo(today) >= 0)) {
    expiry = last.expiry;
    used.add('expiry');
  }
  return (batch: batch, expiry: expiry, used: used);
}
