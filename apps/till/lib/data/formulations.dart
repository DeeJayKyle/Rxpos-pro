import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'catalog.dart' show productRecord;
import 'sales.dart' show Session;
import 'stock.dart';

/// Stock > Medicines > Formulations, as in RxPOS: the forms a medicine can take (Tablets, Syrup...), each with a short
/// description and how many medicines have it. The standard forms are always there; the pharmacy's own are kept in
/// the setting `stock.formulations` (name to description), and any form a medicine already has is listed too.
class Formulation {
  const Formulation(this.name, this.description, this.medicines, {required this.standard});
  final String name;
  final String description;
  final int medicines;
  final bool standard; // one of productForms: it cannot be removed
}

class Formulations {
  Formulations(this.db);
  final AppDatabase db;

  Map<String, String> _own() => switch (db.setting('stock.formulations')) {
        final Map<String, Object?> m => {for (final e in m.entries) e.key: e.value is String ? e.value! as String : ''},
        _ => {},
      };

  /// Every formulation by name, with its medicine count.
  List<Formulation> list() {
    final own = _own();
    final counts = {
      for (final r in db.select("SELECT form, COUNT(*) AS n FROM product WHERE merged_into IS NULL AND is_kit = 0 AND form <> '' GROUP BY form"))
        r['form']! as String: r['n']! as int,
    };
    final names = <String>{...productForms, ...own.keys, ...counts.keys}.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [for (final n in names) Formulation(n, own[n] ?? '', counts[n] ?? 0, standard: productForms.contains(n))];
  }

  /// The names a medicine's form may be picked from.
  List<String> names() => [for (final f in list()) f.name];

  /// Adds a formulation, or changes one ([was] its old name). A new name is given to every medicine that had the old one.
  void save(Session session, {String? was, required String name, String description = ''}) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change formulations');
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.length < 2) throw StockRefused('Give the formulation a name');
    if (n.length > 40) throw StockRefused('Keep the name to 40 characters');
    final about = description.trim();
    if (about.length > 200) throw StockRefused('Keep the description to 200 characters');
    final all = list();
    if (was != null && productForms.contains(was) && was != n) throw StockRefused('$was is a standard formulation: its name stays');
    if (all.any((f) => f.name.toLowerCase() == n.toLowerCase() && f.name != was)) throw StockRefused('$n is already on the list');
    final t = DateTime.now();
    db.transaction(() {
      final own = _own();
      if (was != null) own.remove(was);
      own[n] = about;
      db.setSetting('stock.formulations', own);
      if (was != null && was != n) {
        final ids = [for (final r in db.select('SELECT id FROM product WHERE form = ?', [was])) r['id']! as String];
        db.execute('UPDATE product SET form = ?, updated_at = ? WHERE form = ?', [n, t.millisecondsSinceEpoch, was]);
        for (final id in ids) {
          recordChange(db, t, session.tillCode, 'product', id, productRecord(db, id));
        }
        audit(db, userId: session.userId, action: 'formulation_rename',
            summary: 'Formulation $was renamed to $n (${ids.length} medicine${ids.length == 1 ? '' : 's'})', now: t);
      } else if (was == null) {
        audit(db, userId: session.userId, action: 'formulation_add', summary: 'Formulation added: $n', now: t);
      }
    });
  }

  /// Takes a formulation off the list. One that medicines still have, or a standard one, stays.
  void remove(Session session, String name) {
    if (!session.can('stock_edit')) throw StockRefused('Your role may not change formulations');
    if (productForms.contains(name)) throw StockRefused('$name is a standard formulation');
    final used = db.select('SELECT COUNT(*) AS n FROM product WHERE form = ? AND merged_into IS NULL', [name]).first['n']! as int;
    if (used > 0) throw StockRefused('$used medicine${used == 1 ? ' has' : 's have'} this formulation: give them another first');
    final own = _own()..remove(name);
    db.setSetting('stock.formulations', own);
    audit(db, userId: session.userId, action: 'formulation_remove', summary: 'Formulation removed: $name');
  }
}
