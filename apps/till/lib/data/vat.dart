import 'database.dart';

/// VAT categories, as in RxPOS and URA EFRIS. A standard-rated medicine carries the pharmacy's standard rate; a
/// zero-rated one 0% but is still a taxable supply; an exempt one is not a taxable supply at all.
enum TaxCategory {
  standard('standard', 'Standard rate', 'S', '01'),
  zero('zero', 'Zero-rated', 'Z', '02'),
  exempt('exempt', 'Exempt', 'E', '03');

  const TaxCategory(this.code, this.label, this.letter, this.efris);
  final String code;
  final String label;
  final String letter; // printed beside a receipt line
  final String efris;

  static TaxCategory? of(Object? code) {
    for (final c in values) {
      if (c.code == code) return c;
    }
    return null;
  }
}

/// The pharmacy's VAT: its standard rate and the category of medicines not classified yet. Each medicine keeps the
/// rate it carries now in vat_rate_bp, worked out from these, so the till and the receipts read one number.
class Vat {
  Vat(this.db);
  final AppDatabase db;

  /// Uganda's rate until the pharmacy sets its own (or the RxPOS apps send theirs).
  static const usualStandardBp = 1800;

  int get standardBp => switch (db.setting('vat.standard_bp')) { final int v => v, final String v => int.tryParse(v) ?? usualStandardBp, _ => usualStandardBp };

  /// Medicines not classified yet: exempt in RxPos Pro (as a new medicine had no VAT before), the RxPOS apps' own
  /// choice once linked.
  TaxCategory get unclassified => TaxCategory.of(db.setting('vat.default_category')) ?? TaxCategory.exempt;

  TaxCategory effective(String? category) => TaxCategory.of(category) ?? unclassified;
  int rateBp(String? category) => effective(category) == TaxCategory.standard ? standardBp : 0;

  /// "Standard rate (18%)", "Zero-rated", "Exempt".
  String label(TaxCategory c) => c == TaxCategory.standard ? 'Standard rate (${pct(standardBp)})' : c.label;
  static String pct(int bp) => '${bp % 100 == 0 ? bp ~/ 100 : (bp / 100).toStringAsFixed(2)}%';

  /// Sets the standard rate and the unclassified category, and the rate every medicine carries. Not audited here:
  /// the settings page records the change.
  void set({int? standardBp, TaxCategory? unclassified}) {
    if (standardBp != null) {
      if (standardBp < 0 || standardBp > 10000) throw ArgumentError('VAT must be between 0% and 100%');
      db.setSetting('vat.standard_bp', standardBp);
    }
    if (unclassified != null) db.setSetting('vat.default_category', unclassified.code);
    refresh();
  }

  /// Brings every medicine's rate in line with its category (after the standard rate or the default changed here,
  /// at another till, or in the RxPOS apps). Only the worked-out rate changes, not when the medicine was edited.
  void refresh() {
    db.execute(
        'UPDATE product SET vat_rate_bp = CASE WHEN COALESCE(tax_category, ?) = \'standard\' THEN ? ELSE 0 END '
        'WHERE vat_rate_bp <> CASE WHEN COALESCE(tax_category, ?) = \'standard\' THEN ? ELSE 0 END',
        [unclassified.code, standardBp, unclassified.code, standardBp]);
  }

  /// The category a medicine had before categories, from its rate: VAT means standard-rated, none means exempt.
  static TaxCategory fromRate(int bp) => bp > 0 ? TaxCategory.standard : TaxCategory.exempt;
}
