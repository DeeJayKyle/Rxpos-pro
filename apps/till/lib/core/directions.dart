/// How a client is to take a medicine: written at the till for one line, printed on the receipt and on a label.
class Directions {
  const Directions({this.dose = '', this.often = '', this.days, this.patient = '', this.warnings = const [], this.note = ''});

  final String dose; // 1 tablet, 5 ml
  final String often; // 3 times a day
  final int? days;
  final String patient;
  final List<String> warnings; // keys of [directionWarnings], in their order
  final String note;

  bool get isEmpty => dose.trim().isEmpty && often.trim().isEmpty && days == null && warnings.isEmpty && note.trim().isEmpty;

  /// "Take 1 tablet 3 times a day for 5 days."
  String get line {
    final parts = [
      if (dose.trim().isNotEmpty) dose.trim(),
      if (often.trim().isNotEmpty) often.trim(),
      if (days != null) 'for $days ${days == 1 ? 'day' : 'days'}',
    ];
    return parts.isEmpty ? '' : 'Take ${parts.join(' ')}.';
  }

  /// The warnings as they print, in a fixed order.
  List<String> get warningTexts => [
        for (final w in directionWarnings)
          if (warnings.contains(w.$1)) w.$2,
      ];

  /// Every line that goes on the receipt or label, the patient left out.
  List<String> get lines => [if (line.isNotEmpty) line, ...warningTexts, if (note.trim().isNotEmpty) note.trim()];

  /// The directions cleaned up and checked; returns the first problem when they cannot be kept.
  (Directions?, String?) tidy() {
    String one(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
    final d = Directions(
      dose: one(dose),
      often: one(often),
      days: days,
      patient: one(patient),
      warnings: [for (final w in directionWarnings) if (warnings.contains(w.$1)) w.$1],
      note: one(note),
    );
    if (d.dose.length > 60) return (null, 'Keep the dose to 60 characters');
    if (d.often.length > 60) return (null, 'Keep how often to 60 characters');
    if (d.patient.length > 80) return (null, 'Keep the patient name to 80 characters');
    if (d.note.length > 200) return (null, 'Keep the note to 200 characters');
    if (d.days != null && (d.days! < 1 || d.days! > 365)) return (null, 'Days must be from 1 to 365');
    return (d.isEmpty ? null : d, null);
  }

  Map<String, Object?> toJson() => {
        if (dose.isNotEmpty) 'dose': dose,
        if (often.isNotEmpty) 'often': often,
        'days': ?days,
        if (patient.isNotEmpty) 'patient': patient,
        if (warnings.isNotEmpty) 'warnings': warnings,
        if (note.isNotEmpty) 'note': note,
      };

  factory Directions.fromJson(Map<String, Object?> j) => Directions(
        dose: j['dose'] as String? ?? '',
        often: j['often'] as String? ?? '',
        days: j['days'] as int?,
        patient: j['patient'] as String? ?? '',
        warnings: [for (final w in (j['warnings'] as List<Object?>? ?? const [])) w! as String],
        note: j['note'] as String? ?? '',
      );

  @override
  bool operator ==(Object other) => other is Directions && other._key == _key;

  @override
  int get hashCode => _key.hashCode;

  /// The same directions whatever order the warnings were ticked in.
  String get _key => '${dose.trim()}|${often.trim()}|$days|${patient.trim()}|${([...warnings]..sort()).join(';')}|${note.trim()}';
}

/// The warnings a label can carry: a key that is stored, and the words that print.
const directionWarnings = [
  ('after_meals', 'Take after meals'),
  ('before_meals', 'Take before meals'),
  ('drowsy', 'May cause drowsiness. Do not drive'),
  ('full_course', 'Complete the full course'),
  ('shake', 'Shake well before use'),
  ('fridge', 'Keep in a fridge (2 to 8 °C)'),
  ('no_alcohol', 'Avoid alcohol'),
  ('external', 'For external use only'),
];

const doseSuggestions = ['1 tablet', '2 tablets', '½ tablet', '1 capsule', '2 capsules', '2.5 ml', '5 ml', '10 ml', '1 sachet',
  '2 puffs', '1 drop', '2 drops', 'Apply thinly'];

const oftenSuggestions = ['once a day', 'twice a day', '3 times a day', '4 times a day', 'every 8 hours', 'every 12 hours',
  'at night', 'in the morning', 'when needed', 'once, now'];
