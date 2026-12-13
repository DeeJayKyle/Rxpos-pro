/// The live safety check of a sale: the client's recorded allergies, the same medicine or class twice, and a short list
/// of well-established, clinically important interactions. Offline, writes nothing, and only prompts: the pharmacist
/// decides. A major finding asks for a reason before payment. Same rules as RxPOS.
library;

enum SafetyLevel { ok, caution, major }

class SafetyItem {
  const SafetyItem(this.id, this.name, this.generic);
  final String id;
  final String name;
  final String generic;
}

class SafetyFinding {
  const SafetyFinding(this.level, this.kind, this.text);
  final SafetyLevel level; // caution or major
  final String kind; // allergy, duplicate, interaction
  final String text;
}

class SafetyResult {
  const SafetyResult(this.findings, {this.allergiesKnown = true});
  final List<SafetyFinding> findings;
  final bool allergiesKnown; // false for a walk-in: only interactions and duplicates were checked
  SafetyLevel get level => findings.any((f) => f.level == SafetyLevel.major)
      ? SafetyLevel.major
      : findings.isEmpty
          ? SafetyLevel.ok
          : SafetyLevel.caution;
  bool get major => level == SafetyLevel.major;
}

String _textOf(SafetyItem p) => ' ${p.generic.toLowerCase()} ${p.name.toLowerCase()} '.replaceAll(RegExp(r'[^a-z0-9/\- ]+'), ' ');
bool _hasAny(String text, List<String> stems) => stems.any(text.contains);

const _groups = <String, List<String>>{
  'warfarin': ['warfarin', 'acenocoumarol'],
  'nsaid': ['diclofenac', 'ibuprofen', 'naproxen', 'piroxicam', 'meloxicam', 'indomethacin', 'ketoprofen', 'aceclofenac', 'celecoxib',
    'etoricoxib', 'mefenamic', 'nimesulide', 'ketorolac', 'aspirin', 'acetylsalicylic'],
  'inrRaisers': ['metronidazole', 'fluconazole', 'cotrimoxazole', 'co-trimoxazole', 'sulfamethoxazole', 'ciprofloxacin', 'erythromycin',
    'clarithromycin', 'miconazole'],
  'methotrexate': ['methotrexate'],
  'trimethoprim': ['cotrimoxazole', 'co-trimoxazole', 'trimethoprim', 'septrin'],
  'pde5': ['sildenafil', 'tadalafil', 'vardenafil'],
  'nitrate': ['glyceryl trinitrate', 'nitroglycerin', 'isosorbide'],
  'rifampicin': ['rifampicin', 'rifampin', 'rifabutin'],
  'hormonalContraceptive': ['levonorgestrel', 'ethinylestradiol', 'ethinyl estradiol', 'norethisterone', 'desogestrel', 'etonogestrel',
    'microgynon', 'postinor'],
  'arvRifampicin': ['nevirapine', 'dolutegravir', 'lopinavir', 'atazanavir'],
  'tramadol': ['tramadol'],
  'serotonergic': ['fluoxetine', 'sertraline', 'paroxetine', 'citalopram', 'escitalopram', 'amitriptyline', 'clomipramine'],
  'aceArb': ['enalapril', 'lisinopril', 'captopril', 'ramipril', 'perindopril', 'losartan', 'valsartan', 'telmisartan', 'candesartan'],
  'potassium': ['spironolactone', 'amiloride', 'potassium chloride', 'triamterene'],
  'simvastatin': ['simvastatin', 'lovastatin'],
  'strongCyp3a4': ['clarithromycin', 'erythromycin', 'ketoconazole', 'itraconazole'],
  'chelatable': ['ciprofloxacin', 'levofloxacin', 'norfloxacin', 'ofloxacin', 'doxycycline', 'tetracycline'],
  'polyvalent': ['antacid', 'aluminium hydroxide', 'magnesium hydroxide', 'magnesium trisilicate', 'ferrous', 'iron', 'zinc', 'calcium carbonate'],
  'theophylline': ['theophylline', 'aminophylline'],
  'theophyllineRaisers': ['ciprofloxacin', 'erythromycin', 'clarithromycin'],
  'lithium': ['lithium'],
  'opioid': ['morphine', 'pethidine', 'codeine', 'tramadol', 'fentanyl', 'methadone', 'dihydrocodeine'],
  'benzodiazepine': ['diazepam', 'lorazepam', 'alprazolam', 'clonazepam', 'midazolam', 'bromazepam', 'nitrazepam'],
};

const _interactions = <(String, String, SafetyLevel, String)>[
  ('warfarin', 'nsaid', SafetyLevel.major, 'bleeding risk (anticoagulant with an NSAID or aspirin)'),
  ('warfarin', 'inrRaisers', SafetyLevel.major, 'raises the INR: bleeding risk (anticoagulant with an antibiotic / antifungal)'),
  ('methotrexate', 'trimethoprim', SafetyLevel.major, 'bone-marrow toxicity (methotrexate with trimethoprim / co-trimoxazole)'),
  ('methotrexate', 'nsaid', SafetyLevel.caution, 'raises methotrexate levels (methotrexate with an NSAID)'),
  ('pde5', 'nitrate', SafetyLevel.major, 'severe low blood pressure (sildenafil-type with a nitrate)'),
  ('rifampicin', 'hormonalContraceptive', SafetyLevel.major, 'the contraceptive may fail (rifampicin): advise another method'),
  ('rifampicin', 'arvRifampicin', SafetyLevel.caution, 'rifampicin lowers this ARV: the dose may need changing'),
  ('tramadol', 'serotonergic', SafetyLevel.major, 'serotonin syndrome and seizure risk (tramadol with an antidepressant)'),
  ('aceArb', 'potassium', SafetyLevel.caution, 'high potassium risk (ACE inhibitor / ARB with a potassium-sparing drug)'),
  ('simvastatin', 'strongCyp3a4', SafetyLevel.major, 'muscle damage risk (simvastatin with clarithromycin / azole)'),
  ('chelatable', 'polyvalent', SafetyLevel.caution,
    'absorption blocked: take the antibiotic 2 hours before or 6 hours after antacids, iron or zinc'),
  ('theophylline', 'theophyllineRaisers', SafetyLevel.caution, 'theophylline toxicity (with ciprofloxacin / a macrolide)'),
  ('lithium', 'nsaid', SafetyLevel.major, 'lithium toxicity (lithium with an NSAID)'),
  ('opioid', 'benzodiazepine', SafetyLevel.major, 'breathing can slow dangerously (opioid with a benzodiazepine)'),
];

const _allergyClasses = <(List<String>, List<String>, SafetyLevel, String)>[
  (['penicillin', 'amoxil', 'amoxicillin', 'ampicillin', 'augmentin', 'cloxacillin'],
    ['penicillin', 'amoxicillin', 'ampicillin', 'cloxacillin', 'flucloxacillin', 'piperacillin', 'benzathine', 'phenoxymethyl', 'augmentin',
      'co-amoxiclav'], SafetyLevel.major, 'penicillin allergy'),
  (['penicillin', 'amoxil', 'amoxicillin'], ['cef', 'ceph'], SafetyLevel.caution, 'penicillin allergy: possible cross-reaction with cephalosporins'),
  (['sulfa', 'sulpha', 'sulfonamide', 'sulphonamide', 'septrin', 'cotrimoxazole', 'co-trimoxazole', 'fansidar'],
    ['cotrimoxazole', 'co-trimoxazole', 'sulfamethoxazole', 'sulfadoxine', 'septrin', 'sulfasalazine', 'fansidar'], SafetyLevel.major, 'sulfa allergy'),
  (['nsaid', 'aspirin', 'ibuprofen', 'diclofenac', 'brufen'], [], SafetyLevel.major, 'NSAID / aspirin allergy'), // stems: the NSAID group
  (['quinine'], ['quinine'], SafetyLevel.major, 'quinine allergy'),
  (['chloroquine'], ['chloroquine', 'hydroxychloroquine'], SafetyLevel.major, 'chloroquine allergy'),
];

const _allergyStop = {'allergy', 'allergic', 'allergies', 'none', 'nil', 'known', 'drug', 'drugs', 'with', 'reaction', 'rash', 'to', 'and',
  'the', 'tablets', 'tablet', 'syrup'};

/// The classes that should not be doubled up, worked out from the generic name or the name.
const _classes = <(List<String>, String)>[
  (['amoxicillin', 'ampicillin', 'cloxacillin', 'flucloxacillin', 'penicillin', 'benzathine', 'piperacillin', 'phenoxymethyl'], 'Penicillins'),
  (['diclofenac', 'ibuprofen', 'naproxen', 'piroxicam', 'meloxicam', 'indomethacin', 'ketoprofen', 'aceclofenac', 'celecoxib', 'etoricoxib',
    'mefenamic', 'nimesulide', 'ketorolac'], 'NSAIDs'),
  (['tramadol', 'morphine', 'pethidine', 'codeine', 'fentanyl', 'dihydrocodeine'], 'Opioid analgesics'),
  (['warfarin', 'heparin', 'enoxaparin', 'rivaroxaban', 'apixaban', 'clopidogrel'], 'Anticoagulants & antiplatelets'),
  (['diazepam', 'lorazepam', 'alprazolam', 'clonazepam', 'midazolam', 'bromazepam'], 'Benzodiazepines'),
];

String? _classOf(String text) {
  for (final (stems, cls) in _classes) {
    if (_hasAny(text, stems)) return cls;
  }
  return null;
}

/// The findings for the medicines in a sale. [allergies] is the client's note; null for a walk-in.
SafetyResult safetyCheck(List<SafetyItem> medicines, {String? customerName, String? allergies}) {
  final items = <(SafetyItem, String, String, String?)>[]; // item, text, generic, class
  final seen = <String>{};
  for (final m in medicines) {
    if (!seen.add(m.id)) continue;
    final text = _textOf(m);
    items.add((m, text, m.generic.toLowerCase().trim(), _classOf(text)));
  }
  final findings = <SafetyFinding>[];
  void add(SafetyLevel level, String kind, String text) {
    if (!findings.any((f) => f.text == text)) findings.add(SafetyFinding(level, kind, text));
  }

  final note = (allergies ?? '').toLowerCase().trim();
  final who = (customerName ?? '').trim().isEmpty ? 'this client' : customerName!.trim();
  if (note.isNotEmpty && !RegExp(r'^(none|nil|nkda|no known)').hasMatch(note)) {
    for (final (it, text, generic, _) in items) {
      var caught = false;
      for (final (words, stems, level, label) in _allergyClasses) {
        final s = stems.isEmpty ? _groups['nsaid']! : stems;
        if (_hasAny(note, words) && _hasAny(text, s)) {
          add(level, 'allergy', '${it.name}: $label recorded for $who');
          caught = true;
        }
      }
      if (caught) continue;
      // a medicine named in the note itself ("metronidazole - rash"), when no class rule already caught it
      for (final w in note.split(RegExp(r'[^a-z0-9-]+')).where((x) => x.length >= 5 && !_allergyStop.contains(x))) {
        if (text.contains(' $w') || generic == w) add(SafetyLevel.major, 'allergy', '${it.name}: "$w" allergy recorded for $who');
      }
    }
  }
  for (var i = 0; i < items.length; i++) {
    for (var j = i + 1; j < items.length; j++) {
      final a = items[i], b = items[j];
      if (a.$3.isNotEmpty && a.$3 == b.$3) {
        add(SafetyLevel.caution, 'duplicate', 'Same medicine twice: ${a.$1.name} and ${b.$1.name} (${a.$3})');
      } else if (a.$4 != null && a.$4 == b.$4) {
        add(SafetyLevel.caution, 'duplicate', 'Two ${a.$4}: ${a.$1.name} and ${b.$1.name}');
      }
    }
  }
  for (final (ga, gb, level, why) in _interactions) {
    final aa = items.where((x) => _hasAny(x.$2, _groups[ga]!));
    final bb = items.where((x) => _hasAny(x.$2, _groups[gb]!));
    for (final a in aa) {
      for (final b in bb) {
        if (a.$1.id != b.$1.id) add(level, 'interaction', '${a.$1.name} + ${b.$1.name}: $why');
      }
    }
  }
  // Major first, each kind keeping the order it was found in.
  return SafetyResult([
    ...findings.where((f) => f.level == SafetyLevel.major),
    ...findings.where((f) => f.level != SafetyLevel.major),
  ], allergiesKnown: allergies != null);
}
