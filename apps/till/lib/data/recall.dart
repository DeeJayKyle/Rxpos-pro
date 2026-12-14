import 'database.dart';
import 'money.dart' show csvCell;

/// One movement of a recalled batch: where it came from, or who it went to.
class RecallLine {
  const RecallLine({required this.at, required this.kind, required this.document, required this.qty, required this.who, required this.phone});
  final DateTime at;
  final String kind; // receive, sale, sale_return, ...
  final String document;
  final int qty; // positive in, negative out
  final String who; // the supplier, or the client or patient a sale went to
  final String phone;

  String get kindLabel => switch (kind) {
        'receive' => 'Received',
        'sale' => 'Sold',
        'sale_return' => 'Brought back',
        'adjust' => 'Adjusted',
        'count' => 'Counted',
        'transfer_out' => 'Sent to a branch',
        'transfer_in' => 'From a branch',
        'expire' => 'Expired',
        'reverse' => 'Reversed',
        _ => kind,
      };
}

/// A batch to recall: how much is left on the shelf and every place it went.
class BatchRecall {
  const BatchRecall({required this.batchId, required this.medicine, required this.unit, required this.batchNo, required this.expiry,
      required this.left, required this.lines});
  final String batchId;
  final String medicine;
  final String unit;
  final String batchNo;
  final String? expiry;
  final int left;
  final List<RecallLine> lines;

  int get received => lines.where((l) => l.kind == 'receive' || l.kind == 'transfer_in').fold(0, (a, l) => a + l.qty);
  int get sold => -lines.where((l) => l.kind == 'sale').fold(0, (a, l) => a + l.qty);
  int get broughtBack => lines.where((l) => l.kind == 'sale_return').fold(0, (a, l) => a + l.qty);

  /// The clients and patients who have some of it: one row each, with what they still hold.
  List<(String who, String phone, int qty)> get holders {
    final m = <String, (String, String, int)>{};
    for (final l in lines.where((l) => l.kind == 'sale' || l.kind == 'sale_return')) {
      final key = '${l.who}|${l.phone}';
      final was = m[key];
      m[key] = (l.who, l.phone, (was?.$3 ?? 0) - l.qty);
    }
    return [for (final v in m.values) if (v.$3 > 0) v];
  }

  String csv() {
    final out = StringBuffer()..writeln(['When', 'What', 'Document', 'In', 'Out', 'Who', 'Phone'].map(csvCell).join(','));
    for (final l in lines) {
      out.writeln([l.at.toIso8601String().substring(0, 16).replaceFirst('T', ' '), l.kindLabel, l.document, l.qty > 0 ? l.qty : '',
        l.qty < 0 ? -l.qty : '', l.who, l.phone].map(csvCell).join(','));
    }
    return out.toString();
  }
}

class Recalls {
  Recalls(this.db);
  final AppDatabase db;

  /// Batches whose number holds [text], newest first.
  List<(String batchId, String medicine, String batchNo, String? expiry, int qty)> find(String text) {
    final t = text.trim();
    if (t.isEmpty) return const [];
    return [
      for (final r in db.select('''
        SELECT b.id, p.name, b.batch_no, b.expiry, b.qty FROM batch b JOIN product p ON p.id = b.product_id
        WHERE b.batch_no LIKE ? ORDER BY b.created_at DESC LIMIT 50''', ['%$t%']))
        (r['id']! as String, r['name']! as String, r['batch_no']! as String, r['expiry'] as String?, r['qty']! as int),
    ];
  }

  BatchRecall? of(String batchId) {
    final b = db.select('SELECT b.*, p.name, p.unit FROM batch b JOIN product p ON p.id = b.product_id WHERE b.id = ?', [batchId]);
    if (b.isEmpty) return null;
    final lines = [
      for (final r in db.select('''
        SELECT m.at, m.kind, m.qty,
          COALESCE(s.number, rt.number, pu.number, a.number, c.number, '') AS doc,
          CASE WHEN m.kind = 'receive' THEN COALESCE(sp.name, '')
               ELSE COALESCE(NULLIF(cu.name, ''), NULLIF(x.patient, ''), CASE WHEN s.id IS NOT NULL THEN 'Walk-in' ELSE '' END) END AS who,
          COALESCE(NULLIF(cu.phone, ''), NULLIF(x.patient_id, ''), '') AS phone
        FROM stock_movement m
        LEFT JOIN sale_return rt ON m.doc_type = 'return' AND rt.id = m.doc_id
        LEFT JOIN sale s ON (m.doc_type = 'sale' AND s.id = m.doc_id) OR (rt.sale_id = s.id)
        LEFT JOIN customer cu ON cu.id = s.customer_id
        LEFT JOIN prescription x ON x.sale_id = s.id
        LEFT JOIN purchase pu ON m.doc_type = 'purchase' AND pu.id = m.doc_id
        LEFT JOIN supplier sp ON sp.id = pu.supplier_id
        LEFT JOIN stock_adjust a ON m.doc_type = 'adjust' AND a.id = m.doc_id
        LEFT JOIN stock_count c ON m.doc_type = 'count' AND c.id = m.doc_id
        WHERE m.batch_id = ? ORDER BY m.at, m.rowid''', [batchId]))
        RecallLine(
          at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
          kind: r['kind']! as String,
          document: r['doc']! as String,
          qty: r['qty']! as int,
          who: r['who']! as String,
          phone: r['phone']! as String,
        ),
    ];
    final row = b.first;
    return BatchRecall(
      batchId: batchId,
      medicine: row['name']! as String,
      unit: row['unit']! as String,
      batchNo: row['batch_no']! as String,
      expiry: row['expiry'] as String?,
      left: row['qty']! as int,
      lines: lines,
    );
  }
}
