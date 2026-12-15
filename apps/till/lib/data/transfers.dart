import '../core/clock.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart';

class OtherBranch {
  const OtherBranch(this.id, this.name);
  final String id;
  final String name;
}

class TransferLine {
  const TransferLine(this.id, this.productId, this.name, this.unit, this.batchNo, this.expiry, this.cost, this.qty, this.arrived);
  final String id;
  final String productId;
  final String name;
  final String unit;
  final String batchNo;
  final String? expiry;
  final int cost;
  final int qty;
  final int? arrived; // null until received
}

enum TransferState { inTransit, received, short }

class TransferRow {
  const TransferRow({
    required this.id,
    required this.number,
    required this.fromBranch,
    required this.fromName,
    required this.toBranch,
    required this.toName,
    required this.at,
    required this.userName,
    required this.note,
    required this.units,
    required this.value,
    required this.state,
    this.receivedAt,
    this.receivedBy,
  });
  final String id;
  final String number;
  final String fromBranch;
  final String fromName;
  final String toBranch;
  final String toName;
  final DateTime at;
  final String userName;
  final String note;
  final int units;
  final int value; // at cost
  final TransferState state;
  final DateTime? receivedAt;
  final String? receivedBy;
}

/// What to send: a medicine and how many units. Batches are taken by expiry, never expired ones.
class SendLine {
  const SendLine(this.productId, this.qty);
  final String productId;
  final int qty;
}

/// Stock sent between the pharmacy's branches. Sending takes the stock off at once; the other branch's till receives
/// it once, line by line, into the same batches.
class Transfers {
  Transfers(this.db);
  final AppDatabase db;

  String get _here => db.select('SELECT id FROM branch LIMIT 1').first['id']! as String;

  List<OtherBranch> branches() => [
        for (final r in db.select('SELECT id, name FROM other_branch WHERE active = 1 AND id <> ? ORDER BY name', [_here]))
          OtherBranch(r['id']! as String, r['name']! as String),
      ];

  /// Sellable units of [productId] here: batches in stock that have not expired.
  int sellable(String productId, String today) => (db.select(
          'SELECT COALESCE(SUM(qty), 0) n FROM batch WHERE product_id = ? AND qty > 0 AND (expiry IS NULL OR expiry >= ?)',
          [productId, today]).first['n']! as int);

  /// Sends [lines] to [toBranch]. Returns the transfer's number.
  String send(Session session, {required String toBranch, required List<SendLine> lines, String note = '', DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not send stock to another branch');
    final t = now ?? DateTime.now();
    final today = dayOf(t);
    final to = db.select('SELECT id, name FROM other_branch WHERE id = ? AND active = 1', [toBranch]);
    if (to.isEmpty || toBranch == session.branchId) throw StockRefused('Pick the branch to send to');
    final n = note.trim();
    if (n.length > 200) throw StockRefused('Keep the note to 200 characters');
    final wanted = <String, int>{};
    for (final l in lines) {
      if (l.qty <= 0) continue;
      wanted[l.productId] = (wanted[l.productId] ?? 0) + l.qty;
    }
    if (wanted.isEmpty) throw StockRefused('Add at least one medicine to send');
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final id = newId();
      final number = takeNumber(db, 'stock_transfer', session.tillCode, 'TR');
      db.execute('INSERT INTO stock_transfer (id, number, from_branch, from_name, to_branch, to_name, at, day, user_name, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, session.branchId, session.branch, toBranch, to.first['name'], at, today, session.userName, n]);
      final saved = <Map<String, Object?>>[];
      var lineNo = 0, units = 0;
      for (final e in wanted.entries) {
        final p = db.select('SELECT name, unit, is_kit FROM product WHERE id = ?', [e.key]);
        if (p.isEmpty) throw StockRefused('A medicine in this transfer is no longer on the list');
        if (p.first['is_kit'] == 1) throw StockRefused('Send the medicines in a kit, not the kit');
        final name = p.first['name']! as String;
        final have = sellable(e.key, today);
        if (e.value > have) throw StockRefused('Only $have of $name can be sent: the rest has expired or is not in stock');
        var left = e.value;
        for (final b in db.select('SELECT id, batch_no, expiry, cost, qty FROM batch WHERE product_id = ? AND qty > 0 '
            'AND (expiry IS NULL OR expiry >= ?) ORDER BY expiry IS NULL, expiry, created_at', [e.key, today])) {
          if (left == 0) break;
          final take = left < (b['qty']! as int) ? left : b['qty']! as int;
          left -= take;
          final lineId = newId();
          db.execute('INSERT INTO stock_transfer_line (id, transfer_id, line_no, product_id, name, unit, batch_no, expiry, cost, qty) '
              'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
              [lineId, id, ++lineNo, e.key, name, p.first['unit'], b['batch_no'], b['expiry'], b['cost'], take]);
          db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'transfer_out', 'transfer', ?, ?, ?)",
              [newId(), at, today, b['id'], e.key, -take, id, session.userId, 'Sent to ${to.first['name']} on $number']);
          saved.add({'id': lineId, 'lineNo': lineNo, 'productId': e.key, 'name': name, 'unit': p.first['unit'], 'batchNo': b['batch_no'],
            'expiry': b['expiry'], 'cost': b['cost'], 'qty': take});
          units += take;
        }
      }
      recordChange(db, t, session.tillCode, 'stock_transfer', id, {
        'id': id, 'number': number, 'fromBranch': session.branchId, 'fromName': session.branch, 'toBranch': toBranch,
        'toName': to.first['name'], 'at': at, 'day': today, 'userName': session.userName, 'note': n, 'lines': saved,
      });
      audit(db, userId: session.userId, action: 'transfer_sent', entity: 'stock_transfer', entityId: id,
          summary: 'Sent $units units to ${to.first['name']} on $number', now: t);
      return number;
    });
  }

  /// Takes in a transfer that another branch's till sent here, as the shared cloud hands it over. Returns false when
  /// it is already here. Nothing moves in stock until it is received.
  bool accept(Map<String, Object?> record) {
    final id = record['id']! as String;
    if (db.select('SELECT 1 FROM stock_transfer WHERE id = ?', [id]).isNotEmpty) return false;
    if (record['toBranch'] != _here) throw StockRefused('That transfer is for another branch');
    final lines = (record['lines']! as List).cast<Map<String, Object?>>();
    if (lines.isEmpty) throw StockRefused('That transfer has no lines');
    return db.transaction(() {
      db.execute('INSERT INTO stock_transfer (id, number, from_branch, from_name, to_branch, to_name, at, day, user_name, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [
        id, record['number'], record['fromBranch'], record['fromName'], record['toBranch'], record['toName'], record['at'],
        record['day'], record['userName'], record['note'] ?? '',
      ]);
      for (final l in lines) {
        db.execute('INSERT INTO stock_transfer_line (id, transfer_id, line_no, product_id, name, unit, batch_no, expiry, cost, qty) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [l['id'], id, l['lineNo'], l['productId'], l['name'], l['unit'], l['batchNo'] ?? '', l['expiry'], l['cost'], l['qty']]);
      }
      return true;
    });
  }

  List<TransferLine> lines(String transferId) => [
        for (final r in db.select('''
          SELECT l.*, rl.qty AS arrived FROM stock_transfer_line l
          LEFT JOIN transfer_receipt r ON r.transfer_id = l.transfer_id
          LEFT JOIN transfer_receipt_line rl ON rl.receipt_id = r.id AND rl.line_id = l.id
          WHERE l.transfer_id = ? ORDER BY l.line_no''', [transferId]))
          TransferLine(r['id']! as String, r['product_id']! as String, r['name']! as String, r['unit']! as String, r['batch_no']! as String,
              r['expiry'] as String?, r['cost']! as int, r['qty']! as int, r['arrived'] as int?),
      ];

  List<TransferRow> _list(String where, List<Object?> args) => [
        for (final r in db.select('''
          SELECT t.*, r.at AS received_at, r.user_name AS received_by, r.short,
            (SELECT SUM(qty) FROM stock_transfer_line WHERE transfer_id = t.id) AS units,
            (SELECT SUM(qty * cost) FROM stock_transfer_line WHERE transfer_id = t.id) AS value
          FROM stock_transfer t LEFT JOIN transfer_receipt r ON r.transfer_id = t.id
          WHERE $where ORDER BY t.at DESC LIMIT 200''', args))
          TransferRow(
            id: r['id']! as String,
            number: r['number']! as String,
            fromBranch: r['from_branch']! as String,
            fromName: r['from_name']! as String,
            toBranch: r['to_branch']! as String,
            toName: r['to_name']! as String,
            at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            userName: r['user_name']! as String,
            note: r['note']! as String,
            units: r['units']! as int,
            value: r['value']! as int,
            state: r['received_at'] == null ? TransferState.inTransit : (r['short'] == 1 ? TransferState.short : TransferState.received),
            receivedAt: r['received_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['received_at']! as int),
            receivedBy: r['received_by'] as String?,
          ),
      ];

  List<TransferRow> incoming() => _list('t.to_branch = ?', [_here]);
  List<TransferRow> sent() => _list('t.from_branch = ?', [_here]);
  int inTransitHere() => db.select('SELECT COUNT(*) n FROM stock_transfer t WHERE t.to_branch = ? '
      'AND NOT EXISTS (SELECT 1 FROM transfer_receipt WHERE transfer_id = t.id)', [_here]).first['n']! as int;

  /// Receives a transfer sent here: [arrived] is what came for each line (0 up to what was sent; a line left out
  /// counts as all of it). Stock goes into the same batch here, or a new one with the same number, expiry and cost.
  /// Received once only. Returns true when everything sent arrived.
  bool receive(Session session, String transferId, {Map<String, int> arrived = const {}, String note = '', DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not receive stock');
    final t = now ?? DateTime.now();
    final today = dayOf(t);
    final head = db.select('SELECT * FROM stock_transfer WHERE id = ?', [transferId]);
    if (head.isEmpty) throw StockRefused('That transfer is not on this till');
    if (head.first['to_branch'] != session.branchId) throw StockRefused('That transfer was sent to another branch');
    if (db.select('SELECT 1 FROM transfer_receipt WHERE transfer_id = ?', [transferId]).isNotEmpty) {
      throw StockRefused('${head.first['number']} was already received. Nothing more was added');
    }
    // Received at another app's till of this branch already (the transfer as the shared cloud holds it): not twice.
    final inRxpos = db.select("SELECT json_extract(rec, '\$.status') AS st, json_extract(rec, '\$.receivedBy') AS who FROM rxpos_record "
        "WHERE t = 'transfers' AND id = ? AND deleted = 0", [transferId]).firstOrNull;
    if (inRxpos != null && inRxpos['st'] != null && inRxpos['st'] != 'In transit') {
      throw StockRefused('${head.first['number']} was already received at another till${inRxpos['who'] == null ? '' : ' by ${inRxpos['who']}'}. '
          'Nothing more was added');
    }
    final n = note.trim();
    if (n.length > 200) throw StockRefused('Keep the note to 200 characters');
    final sentLines = lines(transferId);
    for (final l in sentLines) {
      final a = arrived[l.id] ?? l.qty;
      if (a < 0 || a > l.qty) throw StockRefused('${l.name}: between 0 and ${l.qty} can arrive');
    }
    final at = t.millisecondsSinceEpoch;
    final number = head.first['number']! as String;
    final from = head.first['from_name']! as String;
    return db.transaction(() {
      final receiptId = newId();
      var short = false, units = 0, missing = 0;
      final saved = <Map<String, Object?>>[];
      final pending = <(String lineId, int qty, String? batchId)>[];
      for (final l in sentLines) {
        final a = arrived[l.id] ?? l.qty;
        if (a < l.qty) {
          short = true;
          missing += l.qty - a;
        }
        String? batchId;
        if (a > 0) {
          if (db.select('SELECT 1 FROM product WHERE id = ?', [l.productId]).isEmpty) {
            throw StockRefused('${l.name} is not on this till\'s list yet. Let the medicine list update first');
          }
          final found = db.select(
              'SELECT id FROM batch WHERE product_id = ? AND batch_no = ? AND expiry IS ? AND cost = ? ORDER BY created_at LIMIT 1',
              [l.productId, l.batchNo, l.expiry, l.cost]);
          batchId = found.isEmpty ? newId() : found.first['id']! as String;
          if (found.isEmpty) {
            db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
                [batchId, l.productId, l.batchNo, l.expiry, l.cost, at]);
          }
          db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'transfer_in', 'transfer', ?, ?, ?)",
              [newId(), at, today, batchId, l.productId, a, transferId, session.userId, 'From $from on $number']);
          units += a;
        }
        pending.add((l.id, a, batchId));
      }
      db.execute('INSERT INTO transfer_receipt (id, transfer_id, at, day, user_name, short, note) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [receiptId, transferId, at, today, session.userName, short ? 1 : 0, n]);
      for (final (lineId, qty, batchId) in pending) {
        db.execute('INSERT INTO transfer_receipt_line (id, receipt_id, line_id, qty, batch_id) VALUES (?, ?, ?, ?, ?)',
            [newId(), receiptId, lineId, qty, batchId]);
        saved.add({'lineId': lineId, 'qty': qty});
      }
      recordChange(db, t, session.tillCode, 'transfer_receipt', receiptId, {
        'id': receiptId, 'transferId': transferId, 'number': number, 'at': at, 'day': today, 'userName': session.userName,
        'short': short, 'note': n, 'lines': saved,
      });
      audit(db, userId: session.userId, action: 'transfer_received', entity: 'stock_transfer', entityId: transferId,
          summary: short ? 'Received $number from $from: $units units, $missing short' : 'Received $number from $from: $units units', now: t);
      return !short;
    });
  }

  /// Takes in the receipt the other branch wrote for a transfer sent from here, so the sender sees it arrived.
  bool acceptReceipt(Map<String, Object?> record) {
    final id = record['id']! as String;
    final transferId = record['transferId']! as String;
    if (db.select('SELECT 1 FROM transfer_receipt WHERE id = ? OR transfer_id = ?', [id, transferId]).isNotEmpty) return false;
    if (db.select('SELECT 1 FROM stock_transfer WHERE id = ?', [transferId]).isEmpty) return false;
    return db.transaction(() {
      db.execute('INSERT INTO transfer_receipt (id, transfer_id, at, day, user_name, short, note) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [id, transferId, record['at'], record['day'], record['userName'], record['short'] == true ? 1 : 0, record['note'] ?? '']);
      for (final l in (record['lines']! as List).cast<Map<String, Object?>>()) {
        db.execute('INSERT INTO transfer_receipt_line (id, receipt_id, line_id, qty, batch_id) VALUES (?, ?, ?, ?, NULL)',
            [newId(), id, l['lineId'], l['qty']]);
      }
      return true;
    });
  }
}
