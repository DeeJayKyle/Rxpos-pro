import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'database.dart';

/// The sections of a drug label, in the order they show, with the openFDA fields each is read from.
const drugInfoSections = <(String, String, List<String>)>[
  ('uses', 'Uses', ['indications_and_usage', 'purpose']),
  ('dosage', 'Dosage and administration', ['dosage_and_administration', 'directions']),
  ('contraindications', 'Contraindications', ['contraindications', 'do_not_use']),
  ('boxed', 'Boxed warning', ['boxed_warning']),
  ('warnings', 'Warnings and precautions', ['warnings_and_cautions', 'warnings', 'precautions', 'stop_use', 'ask_doctor']),
  ('side_effects', 'Side effects', ['adverse_reactions']),
  ('interactions', 'Interactions', ['drug_interactions', 'ask_doctor_or_pharmacist']),
  ('pregnancy', 'Pregnancy and breastfeeding', ['pregnancy', 'pregnancy_or_breast_feeding', 'nursing_mothers', 'lactation']),
  ('children', 'Children and older people', ['pediatric_use', 'geriatric_use']),
  ('overdose', 'Overdose', ['overdosage']),
  ('how_it_works', 'How it works', ['mechanism_of_action', 'clinical_pharmacology']),
  ('forms', 'Forms and strengths', ['dosage_forms_and_strengths', 'how_supplied']),
  ('storage', 'Storage', ['storage_and_handling']),
  ('description', 'Description', ['description', 'active_ingredient']),
];

/// The sections the till shows in its small window.
const drugInfoCompact = {'uses', 'dosage', 'contraindications', 'warnings', 'side_effects', 'interactions'};

/// A drug label as looked up, kept as plain text per section.
class DrugLabel {
  const DrugLabel({required this.title, required this.sections, required this.fetchedAt});
  final String title; // what the label is for: "Amoxicillin"
  final Map<String, String> sections; // key of [drugInfoSections] -> text
  final DateTime fetchedAt;

  Map<String, Object?> toJson() => {'title': title, 'sections': sections};

  static DrugLabel fromJson(Map<String, Object?> j, DateTime fetchedAt) => DrugLabel(
      title: j['title'] as String? ?? '',
      sections: {for (final e in ((j['sections'] as Map<Object?, Object?>?) ?? const {}).entries) e.key! as String: e.value! as String},
      fetchedAt: fetchedAt);

  /// Reads one openFDA label result.
  static DrugLabel? fromFda(Map<String, Object?> result, DateTime now) {
    String join(Object? v) => v is List ? v.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).join('\n\n') : (v?.toString().trim() ?? '');
    final sections = <String, String>{};
    for (final (key, _, fields) in drugInfoSections) {
      final text = [for (final f in fields) join(result[f])].where((t) => t.isNotEmpty).join('\n\n');
      if (text.isNotEmpty) sections[key] = _tidy(text);
    }
    if (sections.isEmpty) return null;
    final fda = (result['openfda'] as Map<Object?, Object?>?) ?? const {};
    String first(String k) => fda[k] is List && (fda[k]! as List).isNotEmpty ? (fda[k]! as List).first.toString() : '';
    final generic = first('generic_name');
    final brand = first('brand_name');
    final title = generic.isNotEmpty ? _title(generic) : (brand.isNotEmpty ? _title(brand) : 'Drug label');
    return DrugLabel(title: title, sections: sections, fetchedAt: now);
  }

  /// Labels repeat their own heading at the start ("1 INDICATIONS AND USAGE ..."): drop it, and keep the text short enough.
  static String _tidy(String t) {
    var s = t.replaceFirst(RegExp(r'^\s*(\d+(\.\d+)*\s+)?[A-Z][A-Z &/,-]{3,}?(\s*\(\s*\d+(\.\d+)*\s*\))?(?=\s+[A-Z][a-z])\s*'), '');
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    return s.length > 6000 ? '${s.substring(0, 6000).trimRight()}…' : s;
  }

  static String _title(String s) => s.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase()).join(' ');
}

enum DrugInfoState { found, notFound, offline, failed }

class DrugInfoResult {
  const DrugInfoResult(this.state, {this.label, this.stale = false, this.term = ''});
  final DrugInfoState state;
  final DrugLabel? label; // set when found, or when a saved copy is shown because the refresh failed
  final bool stale; // the saved copy is older than 30 days and could not be refreshed
  final String term;
}

/// Fetches one address: the body, or null when the service says it has nothing. Throws when it cannot be reached.
typedef DrugInfoFetch = Future<String?> Function(Uri uri);

/// The openFDA label service over HTTPS, 8 seconds a try and one more try.
Future<String?> fetchOpenFda(Uri uri) async {
  Object? last;
  for (var attempt = 0; attempt < 2; attempt++) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
      if (res.statusCode == 404) return null;
      if (res.statusCode == 200) return body;
      last = HttpException('openFDA answered ${res.statusCode}');
    } on SocketException catch (e) {
      throw DrugInfoOffline(e.message);
    } catch (e) {
      last = e;
    } finally {
      client.close(force: true);
    }
  }
  throw last ?? const HttpException('openFDA could not be reached');
}

class DrugInfoOffline implements Exception {
  const DrugInfoOffline(this.message);
  final String message;
}

/// Looks drugs up on openFDA and keeps what it found on this till: found labels for 30 days, "not found" for a day.
class DrugInfo {
  DrugInfo(this.db, {DrugInfoFetch? fetch}) : fetch = fetch ?? fetchOpenFda;
  final AppDatabase db;
  final DrugInfoFetch fetch;
  static final _running = <String, Future<DrugInfoResult>>{};

  static const keepFound = Duration(days: 30);
  static const keepNotFound = Duration(days: 1);

  /// The words to try, best first: the generic name, then the name without its strength and form, then as typed.
  static List<String> terms({String generic = '', String name = '', String typed = ''}) {
    String clean(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'\d+(\.\d+)?\s*(mg|mcg|g|ml|iu|%)(/\s*\d+(\.\d+)?\s*(mg|mcg|g|ml))?'), ' ')
        .replaceAll(RegExp(r'\b(tablets?|capsules?|syrup|suspension|injection|cream|ointment|gel|drops|inhaler|sachet|powder)\b'), ' ')
        .replaceAll(RegExp(r'[^a-z /-]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final out = <String>[];
    for (final t in [clean(generic), clean(name), clean(typed)]) {
      if (t.length >= 3 && !out.contains(t)) out.add(t);
    }
    return out;
  }

  static Uri uriFor(String term) {
    final q = '"${term.replaceAll('"', '')}"';
    return Uri.https('api.fda.gov', '/drug/label.json',
        {'search': 'openfda.generic_name:$q openfda.substance_name:$q openfda.brand_name:$q', 'limit': '1'});
  }

  /// What is saved for [term], whatever its age.
  (DrugInfoResult, DateTime)? saved(String term) {
    final r = db.select('SELECT found, body, fetched_at FROM drug_info_cache WHERE term = ?', [term]);
    if (r.isEmpty) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(r.first['fetched_at']! as int);
    if (r.first['found'] == 0) return (DrugInfoResult(DrugInfoState.notFound, term: term), at);
    final label = DrugLabel.fromJson((jsonDecode(r.first['body']! as String) as Map).cast<String, Object?>(), at);
    return (DrugInfoResult(DrugInfoState.found, label: label, term: term), at);
  }

  /// Looks up each of [terms] in turn until one is found. A lookup already on its way for the same words is shared.
  Future<DrugInfoResult> look(List<String> terms, {required DateTime now, bool refresh = false}) {
    if (terms.isEmpty) return Future.value(const DrugInfoResult(DrugInfoState.notFound));
    final key = terms.join('|');
    // The block body matters: returning the removed future from whenComplete would make the lookup wait on itself.
    return _running[key] ??= _look(terms, now, refresh).whenComplete(() {
      _running.remove(key);
    });
  }

  Future<DrugInfoResult> _look(List<String> terms, DateTime now, bool refresh) async {
    DrugInfoResult? old; // a found copy, too old, kept in case the internet fails
    var offline = false;
    var failed = false;
    for (final term in terms) {
      final s = saved(term);
      if (s != null && !refresh) {
        final (result, at) = s;
        final age = now.difference(at);
        if (result.state == DrugInfoState.found && age < keepFound) return result;
        if (result.state == DrugInfoState.notFound && age < keepNotFound) continue;
        if (result.state == DrugInfoState.found) old ??= result;
      } else if (s != null && s.$1.state == DrugInfoState.found) {
        old ??= s.$1;
      }
      try {
        final body = await fetch(uriFor(term));
        final results = body == null ? const [] : ((jsonDecode(body) as Map)['results'] as List<Object?>? ?? const []);
        final label = results.isEmpty ? null : DrugLabel.fromFda((results.first! as Map).cast<String, Object?>(), now);
        if (label == null) {
          db.execute('INSERT OR REPLACE INTO drug_info_cache (term, found, body, fetched_at) VALUES (?, 0, \'\', ?)', [term, now.millisecondsSinceEpoch]);
          continue;
        }
        db.execute('INSERT OR REPLACE INTO drug_info_cache (term, found, body, fetched_at) VALUES (?, 1, ?, ?)',
            [term, jsonEncode(label.toJson()), now.millisecondsSinceEpoch]);
        return DrugInfoResult(DrugInfoState.found, label: label, term: term);
      } on DrugInfoOffline {
        offline = true;
        break;
      } catch (_) {
        failed = true;
        break;
      }
    }
    if (old != null && (offline || failed)) return DrugInfoResult(DrugInfoState.found, label: old.label, stale: true, term: old.term);
    if (offline) return DrugInfoResult(DrugInfoState.offline, term: terms.first);
    if (failed) return DrugInfoResult(DrugInfoState.failed, term: terms.first);
    return DrugInfoResult(DrugInfoState.notFound, term: terms.first);
  }
}

/// Other places to read about a medicine, opened in the browser.
List<(String, Uri)> drugInfoLinks(String term) {
  final q = Uri.encodeQueryComponent(term);
  return [
    ('Medscape', Uri.parse('https://search.medscape.com/search/?q=$q')),
    ('Drugs.com', Uri.parse('https://www.drugs.com/search.php?searchterm=$q')),
    ('BNF', Uri.parse('https://bnf.nice.org.uk/search/?q=$q')),
    ('DailyMed', Uri.parse('https://dailymed.nlm.nih.gov/dailymed/search.cfm?query=$q')),
    ('MedlinePlus', Uri.parse('https://vsearch.nlm.nih.gov/vivisimo/cgi-bin/query-meta?v%3Aproject=medlineplus&query=$q')),
    ('WHO Essential Medicines', Uri.parse('https://list.essentialmeds.org/?query=$q')),
  ];
}
