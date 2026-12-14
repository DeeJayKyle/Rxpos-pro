import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show Session, newId;
import 'stock.dart';

const supplierReturnReasons = ['Expired', 'Short expiry', 'Damaged', 'Wrong item delivered', 'Recall', 'Other'];

/// One line of a return to supplier, as typed: a batch, how many go back and the credit for each.
class SupplierReturnLine {
  const SupplierReturnLine({required this.batchId, required this.qty, required this.unitCredit, required this.reason});
  final String batchId;
  final int qty;
  final int unitCredit;
  final String reason;
}

/// A batch that can go back: in stock, with the supplier of the delivery that brought it (when known).
class ReturnableBatch {
  const ReturnableBatch(this.batchId, this.productId, this.name, this.unit, this.batchNo, this.expiry, this.qty, this.cost, this.supplierId);
  final String batchId;
  final String productId;
  final String name;
  final String unit;
  final String batchNo;
  final String? expiry;
  final int qty;
  final int cost;
  final String? supplierId;

  bool expiredOn(String today) => expiry != null && expiry!.compareTo(today) < 0;
}

class SupplierReturnRow {
  const SupplierReturnRow(this.id, this.number, this.at, this.supplierId, this.supplier, this.settled, this.creditNoteNo, this.refundMethod,
      this.total, this.items, this.lineCount, this.user, this.note);
  final String id;
  final String number;
  final DateTime at;
  final String supplierId;
  final String supplier;
  final String settled; // credit | refund
  final String creditNoteNo;
  final String refundMethod;
  final int total;
  final List<String> items;
  final int lineCount;
  final String user;
  final String note;

  String get settledWords => settled == 'credit'
      ? (creditNoteNo.isEmpty ? 'Credit note' : 'Credit note $creditNoteNo')
      : 'Refund by ${methodWords(refundMethod)}';
  String get itemsShort => items.length <= 2 ? items.join(', ') : '${items.take(2).join(', ')} +${items.length - 2}';
}

class SupplierReturnDetailLine {
  const SupplierReturnDetailLine(this.name, this.batchNo, this.expiry, this.qty, this.unit, this.unitCredit, this.total, this.reason);
  final String name;
  final String batchNo;
  final String? expiry;
  final int qty;
  final String unit;
  final int unitCredit;
  final int total;
  final String reason;
}

/// Stock > Purchases > Returns to Supplier: stock sent back, settled by a credit note (owed less) or money back.
class SupplierReturns {
  SupplierReturns(this.db);
  final AppDatabase db;

  /// Batches in stock that match [query] (medicine name, generic or batch number), first to expire first.
  List<ReturnableBatch> batches({String query = '', String? productId, int limit = 40}) {
    final q = query.trim();
    return [
      for (final r in db.select('''
        SELECT b.id, b.product_id, p.name, p.unit, b.batch_no, b.expiry, b.qty, b.cost,
          (SELECT pu.supplier_id FROM purchase_line pl JOIN purchase pu ON pu.id = pl.purchase_id WHERE pl.batch_id = b.id
           ORDER BY pu.at DESC LIMIT 1) AS supplier_id
        FROM batch b JOIN product p ON p.id = b.product_id
        WHERE b.qty > 0 AND p.is_kit = 0 AND (?1 IS NULL OR b.product_id = ?1)
          AND (?2 = '' OR p.name LIKE ?3 OR p.generic LIKE ?3 OR b.batch_no LIKE ?3)
        ORDER BY p.name COLLATE NOCASE, b.expiry IS NULL, b.expiry LIMIT ?4''', [productId, q, '%$q%', limit]))
        ReturnableBatch(r['id']! as String, r['product_id']! as String, r['name']! as String, r['unit']! as String, r['batch_no']! as String,
            r['expiry'] as String?, r['qty']! as int, r['cost']! as int, r['supplier_id'] as String?),
    ];
  }

  ReturnableBatch? batch(String batchId) {
    final r = db.select('''
      SELECT b.id, b.product_id, p.name, p.unit, b.batch_no, b.expiry, b.qty, b.cost,
        (SELECT pu.supplier_id FROM purchase_line pl JOIN purchase pu ON pu.id = pl.purchase_id WHERE pl.batch_id = b.id
         ORDER BY pu.at DESC LIMIT 1) AS supplier_id
      FROM batch b JOIN product p ON p.id = b.product_id WHERE b.id = ?''', [batchId]);
    if (r.isEmpty) return null;
    final x = r.first;
    return ReturnableBatch(x['id']! as String, x['product_id']! as String, x['name']! as String, x['unit']! as String, x['batch_no']! as String,
        x['expiry'] as String?, x['qty']! as int, x['cost']! as int, x['supplier_id'] as String?);
  }

  /// The reason a line starts with: expired when the batch has, else damaged.
  static String defaultReason(ReturnableBatch b, String today) => b.expiredOn(today) ? 'Expired' : 'Damaged';

  /// Saves a return in one transaction: the record, its lines, a movement out of each batch, money back into the
  /// drawer when refunded in cash, the change record and the audit. Returns the number (W1-RT000001).
  String save(
    Session session, {
    required String? supplierId,
    required List<SupplierReturnLine> lines,
    required String settled,
    String creditNoteNo = '',
    String refundMethod = '',
    String note = '',
    DateTime? now,
  }) {
    if (!session.can('receive') && !session.can('count')) throw StockRefused('Your role may not return stock to suppliers');
    if (supplierId == null || supplierId.isEmpty) throw StockRefused('Choose the supplier the stock goes back to');
    if (lines.isEmpty) throw StockRefused('Add the medicines being returned');
    if (settled != 'credit' && settled != 'refund') throw StockRefused('Say how it is settled');
    if (settled == 'refund' && !const ['cash', 'bank', 'mobile_money'].contains(refundMethod)) throw StockRefused('Say how the money came back');
    final n = note.trim();
    if (n.length > 200) throw StockRefused('Keep the note to 200 characters');
    final cn = creditNoteNo.trim();
    if (cn.length > 60) throw StockRefused('Keep the credit note number to 60 characters');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);
    return db.transaction(() {
      final sup = db.select('SELECT name FROM supplier WHERE id = ?', [supplierId]);
      if (sup.isEmpty) throw StockRefused('Choose the supplier the stock goes back to');
      final supplierName = sup.first['name']! as String;
      // The same batch twice counts as one: never more than the batch holds.
      final perBatch = <String, int>{};
      for (final l in lines) {
        perBatch[l.batchId] = (perBatch[l.batchId] ?? 0) + l.qty;
      }
      var total = 0;
      final checked = <(SupplierReturnLine, ReturnableBatch)>[];
      for (final l in lines) {
        final b = batch(l.batchId);
        if (b == null) throw StockRefused('A medicine: choose the batch');
        if (l.qty < 1 || perBatch[l.batchId]! > b.qty) {
          throw StockRefused('${b.name}: return between 1 and ${b.qty} (in stock in batch ${b.batchNo.isEmpty ? 'with no number' : b.batchNo})');
        }
        if (l.unitCredit < 0) throw StockRefused('${b.name}: the credit cannot be below zero');
        if (!supplierReturnReasons.contains(l.reason)) throw StockRefused('${b.name}: choose the reason');
        total += l.qty * l.unitCredit;
        checked.add((l, b));
      }
      String? shiftId;
      if (settled == 'refund' && refundMethod == 'cash' && total > 0) {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw StockRefused('Open a shift to put the money in the drawer');
      }
      final id = newId();
      final number = takeNumber(db, 'supplier_return', session.tillCode, 'RT');
      db.execute(
          'INSERT INTO supplier_return (id, number, supplier_id, at, day, user_id, settled, credit_note_no, refund_method, shift_id, total, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, supplierId, at, day, session.userId, settled, cn, settled == 'refund' ? refundMethod : '', shiftId, total, n]);
      final docLines = <Map<String, Object?>>[];
      var no = 0;
      for (final (l, b) in checked) {
        no++;
        final lineId = '$id/$no';
        db.execute(
            'INSERT INTO supplier_return_line (id, return_id, line_no, product_id, batch_id, qty, unit_credit, total, reason) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [lineId, id, no, b.productId, b.batchId, l.qty, l.unitCredit, l.qty * l.unitCredit, l.reason]);
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, line_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'adjust', 'supplier_return', ?, ?, ?, ?)",
            [mid, at, day, b.batchId, b.productId, -l.qty, id, lineId, session.userId, 'Returned to $supplierName: ${l.reason}']);
        docLines.add({
          'id': lineId, 'lineNo': no, 'productId': b.productId, 'batchId': b.batchId, 'qty': l.qty, 'unitCredit': l.unitCredit,
          'total': l.qty * l.unitCredit, 'reason': l.reason, 'movementId': mid,
        });
      }
      String? cashId;
      if (shiftId != null) {
        cashId = newId();
        db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, ?, ?, ?, 'paid_in', ?, ?)",
            [cashId, shiftId, at, day, session.userId, total, 'Refund from $supplierName for return $number']);
        recordChange(db, t, session.tillCode, 'cash_movement', cashId, {
          'id': cashId, 'shiftId': shiftId, 'at': at, 'day': day, 'userId': session.userId, 'kind': 'paid_in', 'amount': total,
          'reason': 'Refund from $supplierName for return $number',
        });
      }
      recordChange(db, t, session.tillCode, 'supplier_return', id, {
        'id': id, 'number': number, 'supplierId': supplierId, 'at': at, 'day': day, 'userId': session.userId, 'settled': settled,
        'creditNoteNo': cn, 'refundMethod': settled == 'refund' ? refundMethod : '', 'shiftId': shiftId, 'total': total, 'note': n,
        'lines': docLines,
      });
      audit(db,
          userId: session.userId,
          action: 'supplier_return',
          summary: 'Returned to $supplierName ($number): ${counted(checked.length, 'line')}, '
              '${settled == 'credit' ? 'UGX ${shillings(total)} off what is owed' : 'UGX ${shillings(total)} refunded by ${methodWords(refundMethod)}'}',
          entity: 'supplier_return',
          entityId: id,
          now: t);
      return number;
    });
  }

  /// What a just-saved return did, in a sentence for the screen.
  String doneWords(String number) {
    final r = db.select('SELECT r.settled, r.total, r.refund_method, s.name FROM supplier_return r JOIN supplier s ON s.id = r.supplier_id WHERE r.number = ?',
        [number]).first;
    final total = shillings(r['total']! as int);
    return r['settled'] == 'credit'
        ? 'Return $number saved: stock taken out, UGX $total off what you owe ${r['name']}'
        : 'Return $number saved: stock taken out, UGX $total refunded by ${methodWords(r['refund_method']! as String)}';
  }

  /// Returns made, newest first.
  List<SupplierReturnRow> list({String query = '', String? supplierId, int limit = 200}) {
    final q = query.trim();
    return [
      for (final r in db.select('''
        SELECT r.*, s.name AS supplier, u.name AS user_name,
          (SELECT GROUP_CONCAT(p.name, '|') FROM supplier_return_line l JOIN product p ON p.id = l.product_id WHERE l.return_id = r.id) AS items,
          (SELECT COUNT(*) FROM supplier_return_line WHERE return_id = r.id) AS n
        FROM supplier_return r JOIN supplier s ON s.id = r.supplier_id JOIN app_user u ON u.id = r.user_id
        WHERE (?1 IS NULL OR r.supplier_id = ?1) AND (?2 = '' OR r.number LIKE ?3 OR s.name LIKE ?3 OR r.credit_note_no LIKE ?3
          OR EXISTS (SELECT 1 FROM supplier_return_line l JOIN product p ON p.id = l.product_id WHERE l.return_id = r.id AND p.name LIKE ?3))
        ORDER BY r.at DESC LIMIT ?4''', [supplierId, q, '%$q%', limit]))
        SupplierReturnRow(
          r['id']! as String,
          r['number']! as String,
          DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
          r['supplier_id']! as String,
          r['supplier']! as String,
          r['settled']! as String,
          r['credit_note_no']! as String,
          r['refund_method']! as String,
          r['total']! as int,
          ((r['items'] as String?) ?? '').split('|').where((s) => s.isNotEmpty).toList(),
          r['n']! as int,
          r['user_name']! as String,
          r['note']! as String,
        ),
    ];
  }

  List<SupplierReturnDetailLine> lines(String returnId) => [
        for (final r in db.select('''
          SELECT p.name, p.unit, b.batch_no, b.expiry, l.qty, l.unit_credit, l.total, l.reason
          FROM supplier_return_line l JOIN product p ON p.id = l.product_id JOIN batch b ON b.id = l.batch_id
          WHERE l.return_id = ? ORDER BY l.line_no''', [returnId]))
          SupplierReturnDetailLine(r['name']! as String, r['batch_no']! as String, r['expiry'] as String?, r['qty']! as int, r['unit']! as String,
              r['unit_credit']! as int, r['total']! as int, r['reason']! as String),
      ];

  /// The return note as CSV text: one row per line.
  String csv({String query = ''}) {
    String cell(Object? v) {
      final s = '$v';
      return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final out = StringBuffer('Date,Return,Supplier,Settled by,Medicine,Batch,Expiry,Qty,Credit each,Line total,Reason\n');
    for (final r in list(query: query, limit: 100000)) {
      for (final l in lines(r.id)) {
        out.writeln([dayOf(r.at), r.number, r.supplier, r.settledWords, l.name, l.batchNo, l.expiry ?? '', l.qty, l.unitCredit, l.total, l.reason]
            .map(cell)
            .join(','));
      }
    }
    return out.toString();
  }
}
