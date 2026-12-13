import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart';

/// A delivery line as it stands now: the line as received, or as the latest correction left it.
class DeliveryLineNow {
  const DeliveryLineNow({
    required this.key,
    required this.productId,
    required this.name,
    required this.batchId,
    required this.batchNo,
    required this.expiry,
    required this.packs,
    required this.packSize,
    required this.total,
    required this.held,
    required this.corrected,
  });
  final String key; // the delivery line's id, or the correction line's id for a line a correction added
  final String productId;
  final String name;
  final String? batchId;
  final String batchNo;
  final String? expiry;
  final int packs;
  final int packSize;
  final int total;
  final int held; // units the batch still holds
  final bool corrected;
  int get qty => packs * packSize;
  bool get removed => qty == 0;
  int get unitCost => qty == 0 ? 0 : (total / qty).round();
}

class CorrectionRow {
  const CorrectionRow(this.number, this.at, this.user, this.reason, this.totalChange);
  final String number;
  final DateTime at;
  final String user;
  final String reason;
  final int totalChange;
}

class DeliveryDetail {
  const DeliveryDetail({
    required this.id,
    required this.number,
    required this.supplierId,
    required this.supplier,
    required this.invoiceNo,
    required this.invoiceDate,
    required this.at,
    required this.receivedTotal,
    required this.paid,
    required this.lines,
    required this.corrections,
  });
  final String id;
  final String number;
  final String supplierId;
  final String supplier;
  final String invoiceNo;
  final String invoiceDate;
  final DateTime at;
  final int receivedTotal;
  final int paid; // paid on the day
  final List<DeliveryLineNow> lines;
  final List<CorrectionRow> corrections;
  int get total => lines.fold(0, (a, l) => a + l.total);
}

/// One change to a delivery line, or a new line when [key] is null. Leave a field null to keep what the line has.
class LineFix {
  const LineFix({this.key, this.productId, this.packs, this.packSize, this.total, this.batchNo, this.expiry, this.remove = false});
  const LineFix.remove(String this.key)
      : productId = null,
        packs = null,
        packSize = null,
        total = null,
        batchNo = null,
        expiry = null,
        remove = true;
  final String? key;
  final String? productId;
  final int? packs;
  final int? packSize;
  final int? total;
  final String? batchNo;
  final String? expiry;
  final bool remove;
}

/// The last price each supplier charged for one medicine, cheapest first.
class SupplierPrices {
  const SupplierPrices(this.productId, this.name, this.prices);
  final String productId;
  final String name;
  final List<(String supplier, int unitCost, DateTime at)> prices;

  /// How much dearer the dearest is than the cheapest, in whole percent.
  int get gapPct => prices.first.$2 == 0 ? 0 : (((prices.last.$2 - prices.first.$2) * 100) / prices.first.$2).round();
}

/// Past deliveries: what each holds now, corrections to them, and what each supplier charges.
class Deliveries {
  Deliveries(this.db);
  final AppDatabase db;

  DeliveryDetail? detail(String purchaseId) {
    final p = db.select('''
      SELECT p.*, s.name AS supplier FROM purchase p JOIN supplier s ON s.id = p.supplier_id WHERE p.id = ?''', [purchaseId]);
    if (p.isEmpty) return null;
    final h = p.first;
    final lines = <DeliveryLineNow>[];
    DeliveryLineNow lineOf(Map<String, Object?> r, String key, bool corrected) => DeliveryLineNow(
          key: key,
          productId: r['product_id']! as String,
          name: r['name']! as String,
          batchId: r['batch_id'] as String?,
          batchNo: (r['batch_no'] as String?) ?? '',
          expiry: r['expiry'] as String?,
          packs: r['packs']! as int,
          packSize: r['pack_size']! as int,
          total: r['total']! as int,
          held: (r['held'] as int?) ?? 0,
          corrected: corrected,
        );
    final latest = _latest(purchaseId);
    for (final r in db.select('''
      SELECT l.id, l.product_id, pr.name, l.batch_id, b.batch_no, b.expiry, l.packs, l.pack_size, l.total, b.qty AS held
      FROM purchase_line l JOIN product pr ON pr.id = l.product_id JOIN batch b ON b.id = l.batch_id
      WHERE l.purchase_id = ? ORDER BY l.line_no''', [purchaseId])) {
      final c = latest[r['id']];
      lines.add(c == null ? lineOf(r, r['id']! as String, false) : lineOf(c, r['id']! as String, true));
    }
    for (final e in latest.entries) {
      if (!lines.any((l) => l.key == e.key)) lines.add(lineOf(e.value, e.key, true));
    }
    final corrections = [
      for (final r in db.select('''
        SELECT c.number, c.at, u.name AS user, c.reason, c.total_change FROM purchase_correction c JOIN app_user u ON u.id = c.user_id
        WHERE c.purchase_id = ? ORDER BY c.at, c.number''', [purchaseId]))
        CorrectionRow(r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['user']! as String, r['reason']! as String,
            r['total_change']! as int),
    ];
    return DeliveryDetail(
      id: purchaseId,
      number: h['number']! as String,
      supplierId: h['supplier_id']! as String,
      supplier: h['supplier']! as String,
      invoiceNo: h['invoice_no']! as String,
      invoiceDate: h['invoice_date']! as String,
      at: DateTime.fromMillisecondsSinceEpoch(h['at']! as int),
      receivedTotal: h['total']! as int,
      paid: h['paid']! as int,
      lines: lines,
      corrections: corrections,
    );
  }

  /// The latest correction line for each line key of a delivery, in the order the keys first appeared.
  Map<String, Map<String, Object?>> _latest(String purchaseId) {
    final out = <String, Map<String, Object?>>{};
    for (final r in db.select('''
      SELECT cl.line_key, cl.product_id, pr.name, cl.batch_id, b.batch_no, b.expiry, cl.packs, cl.pack_size, cl.total, b.qty AS held
      FROM purchase_correction_line cl JOIN purchase_correction c ON c.id = cl.correction_id
      JOIN product pr ON pr.id = cl.product_id LEFT JOIN batch b ON b.id = cl.batch_id
      WHERE c.purchase_id = ? ORDER BY c.at, c.number, cl.rowid''', [purchaseId])) {
      out[r['line_key']! as String] = r;
    }
    return out;
  }

  /// Corrects a past delivery: wrong quantities, costs, medicines, batch numbers or expiry dates, lines taken off and
  /// lines forgotten. Stock moves by the difference only; units already sold are never taken back, so a cut larger
  /// than what the batch still holds is refused. The delivery itself never changes: the correction is its own record.
  (String id, String number) correct(Session session, String purchaseId, List<LineFix> fixes, {required String reason, DateTime? now}) {
    if (!session.can('receive') || !session.can('stock_edit')) throw StockRefused('Correcting a delivery needs the right to receive deliveries and change medicines');
    final why = reason.trim();
    if (why.length < 3) throw StockRefused('Say why the delivery is being corrected');
    if (why.length > 200) throw StockRefused('Keep the reason to 200 characters');
    if (fixes.isEmpty) throw StockRefused('Nothing was changed');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final today = dayOf(t);
    return db.transaction(() {
      final d = detail(purchaseId);
      if (d == null) throw StockRefused('That delivery is not on this till');
      final byKey = {for (final l in d.lines) l.key: l};
      final id = newId();
      final number = takeNumber(db, 'purchase_correction', session.tillCode, 'DC');
      final rows = <Map<String, Object?>>[];
      final costChanged = <String>{};
      var change = 0;
      final seen = <String>{};
      // the correction's header goes in first, so its lines and movements can point at it; total_change is checked below
      final pending = <(String key, String what, String productId, String? batchId, int packs, int packSize, int total)>[];
      final moves = <(String batchId, String productId, int qty, String note)>[];

      String batchFor(String productId, String batchNo, String? expiry, int unitCost) {
        final found = batchNo.isEmpty
            ? const <Map<String, Object?>>[]
            : db.select('SELECT id FROM batch WHERE product_id = ? AND batch_no = ? AND expiry IS ?', [productId, batchNo, expiry]);
        if (found.isNotEmpty) return found.first['id']! as String;
        final b = newId();
        db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
            [b, productId, batchNo, expiry, unitCost, at]);
        return b;
      }

      void checkProduct(String productId) {
        final p = db.select('SELECT is_kit, merged_into FROM product WHERE id = ?', [productId]);
        if (p.isEmpty) throw StockRefused('A medicine in the correction is no longer on the list');
        if (p.first['is_kit'] == 1) throw StockRefused('A kit cannot be on a delivery');
        if (p.first['merged_into'] != null) throw StockRefused('A medicine in the correction was merged into another. Pick that one');
      }

      for (final f in fixes) {
        if (f.key == null) {
          // a line that was left off the delivery
          final productId = f.productId;
          if (productId == null) throw StockRefused('Pick the medicine for the added line');
          checkProduct(productId);
          final packs = f.packs ?? 0, size = f.packSize ?? 1, total = f.total ?? -1;
          if (packs <= 0) throw StockRefused('Every added line needs a quantity');
          if (size < 1) throw StockRefused('A pack holds at least one unit');
          if (total < 0) throw StockRefused('Every added line needs its cost');
          final expiry = f.expiry;
          if (expiry == null || DateTime.tryParse(expiry) == null) throw StockRefused('Every added line needs its expiry date');
          final batchNo = (f.batchNo ?? '').trim();
          if (batchNo.length > 40) throw StockRefused('Keep batch numbers to 40 characters');
          final qty = packs * size;
          final b = batchFor(productId, batchNo, expiry, (total / qty).round());
          moves.add((b, productId, qty, 'Added to ${d.number}'));
          pending.add((newId(), 'added', productId, b, packs, size, total));
          change += total;
          costChanged.add(productId);
          continue;
        }
        final now0 = byKey[f.key];
        if (now0 == null) throw StockRefused('A line in the correction is not on ${d.number}');
        if (!seen.add(f.key!)) throw StockRefused('A line is corrected twice in one go');
        if (now0.removed) throw StockRefused('${now0.name} was already taken off ${d.number}');
        final held = now0.batchId == null ? 0 : (db.select('SELECT qty FROM batch WHERE id = ?', [now0.batchId]).first['qty']! as int);
        if (f.remove) {
          if (held < now0.qty) {
            throw StockRefused('Only ${held < 0 ? 0 : held} of the ${now0.qty} units of ${now0.name} on ${d.number} are still in stock, so the line cannot be taken off. '
                'Correct the quantity to what was really delivered instead');
          }
          moves.add((now0.batchId!, now0.productId, -now0.qty, 'Taken off ${d.number}'));
          pending.add((f.key!, 'removed', now0.productId, null, 0, now0.packSize, 0));
          change -= now0.total;
          costChanged.add(now0.productId);
          continue;
        }
        final productId = f.productId ?? now0.productId;
        if (productId != now0.productId) checkProduct(productId);
        final packs = f.packs ?? now0.packs, size = f.packSize ?? now0.packSize, total = f.total ?? now0.total;
        if (packs <= 0) throw StockRefused('To take ${now0.name} off, remove the line');
        if (size < 1) throw StockRefused('A pack holds at least one unit');
        if (total < 0) throw StockRefused('A line cannot cost less than zero');
        final batchNo = (f.batchNo ?? now0.batchNo).trim();
        final expiry = f.expiry ?? now0.expiry;
        if (expiry == null || DateTime.tryParse(expiry) == null) throw StockRefused('Every line needs its expiry date');
        if (batchNo.length > 40) throw StockRefused('Keep batch numbers to 40 characters');
        final qty = packs * size;
        final unitCost = (total / qty).round();
        final sameBatch = productId == now0.productId && batchNo == now0.batchNo && expiry == now0.expiry;
        if (sameBatch && qty == now0.qty && total == now0.total && size == now0.packSize) continue; // nothing changed
        String batchId;
        if (sameBatch) {
          batchId = now0.batchId!;
          final diff = qty - now0.qty;
          if (diff < 0 && held < -diff) {
            throw StockRefused('Only ${held < 0 ? 0 : held} units of ${now0.name} are left in that batch, so the quantity can go down by at most that much');
          }
          if (diff != 0) moves.add((batchId, productId, diff, 'Quantity corrected on ${d.number}'));
          if (total != now0.total) db.execute('UPDATE batch SET cost = ? WHERE id = ?', [unitCost, batchId]);
        } else {
          // the wrong medicine or batch: what this line put in comes out, and the right one goes in
          if (held < now0.qty) {
            throw StockRefused('Only ${held < 0 ? 0 : held} of the ${now0.qty} units of ${now0.name} on ${d.number} are still in stock. '
                'Count the stock first, then correct the medicine or batch');
          }
          batchId = batchFor(productId, batchNo, expiry, unitCost);
          if (batchId == now0.batchId) throw StockRefused('That is the same batch');
          moves.add((now0.batchId!, now0.productId, -now0.qty, productId == now0.productId ? 'Batch corrected on ${d.number}' : 'Medicine corrected on ${d.number}'));
          moves.add((batchId, productId, qty, productId == now0.productId ? 'Batch corrected on ${d.number}' : 'Medicine corrected on ${d.number}'));
          costChanged.add(now0.productId);
        }
        pending.add((f.key!, 'changed', productId, batchId, packs, size, total));
        change += total - now0.total;
        costChanged.add(productId);
      }
      if (pending.isEmpty) throw StockRefused('Nothing was changed');
      final newTotal = d.total + change;
      if (newTotal < d.paid) throw StockRefused('UGX ${shillings(d.paid)} was paid on the day, more than the corrected total of UGX ${shillings(newTotal)}');
      final owed = Purchasing(db).owedTo(d.supplierId);
      if (owed + change < 0) {
        throw StockRefused('${d.supplier} has already been paid more than the corrected total. Record a return to the supplier instead');
      }
      db.execute(
          'INSERT INTO purchase_correction (id, number, purchase_id, supplier_id, at, day, user_id, reason, total_change) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, purchaseId, d.supplierId, at, today, session.userId, why, change]);
      for (final (key, what, productId, batchId, packs, size, total) in pending) {
        final lineId = what == 'added' ? key : newId();
        final qty = packs * size;
        db.execute(
            'INSERT INTO purchase_correction_line (id, correction_id, line_key, what, product_id, batch_id, packs, pack_size, qty, total, unit_cost) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [lineId, id, key, what, productId, batchId, packs, size, qty, total, qty == 0 ? 0 : (total / qty).round()]);
        rows.add({'id': lineId, 'lineKey': key, 'what': what, 'productId': productId, 'batchId': batchId, 'packs': packs, 'packSize': size,
          'qty': qty, 'total': total});
      }
      final movements = <Map<String, Object?>>[];
      for (final (batchId, productId, qty, note) in moves) {
        final mid = newId();
        db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'receive', 'purchase_correction', ?, ?, ?)",
            [mid, at, today, batchId, productId, qty, id, session.userId, note]);
        final b = db.select('SELECT batch_no, expiry, cost FROM batch WHERE id = ?', [batchId]).first;
        movements.add({'id': mid, 'batchId': batchId, 'batchNo': b['batch_no'], 'expiry': b['expiry'], 'cost': b['cost'], 'productId': productId,
          'qty': qty, 'note': note});
      }
      // A medicine's cost follows the correction only when no later delivery set it since.
      for (final pid in costChanged) {
        final later = db.select('''
          SELECT 1 FROM purchase_line l JOIN purchase p ON p.id = l.purchase_id WHERE l.product_id = ? AND p.at > ?
          UNION ALL SELECT 1 FROM purchase_correction_line cl JOIN purchase_correction c ON c.id = cl.correction_id
            WHERE cl.product_id = ? AND c.purchase_id <> ? AND c.at > ? LIMIT 1''', [pid, d.at.millisecondsSinceEpoch, pid, purchaseId, d.at.millisecondsSinceEpoch]);
        if (later.isNotEmpty) continue;
        final cost = db.select('''
          SELECT cl.unit_cost FROM purchase_correction_line cl WHERE cl.correction_id = ? AND cl.product_id = ? AND cl.qty > 0 LIMIT 1''', [id, pid]);
        if (cost.isEmpty) continue;
        db.execute('UPDATE product SET cost = ?, updated_at = ? WHERE id = ?', [cost.first['unit_cost'], at, pid]);
        recordChange(db, t, session.tillCode, 'product', pid, productRecord(db, pid));
      }
      recordChange(db, t, session.tillCode, 'purchase_correction', id, {
        'id': id, 'number': number, 'purchaseId': purchaseId, 'supplierId': d.supplierId, 'at': at, 'day': today, 'userId': session.userId,
        'reason': why, 'totalChange': change, 'lines': rows, 'movements': movements,
      });
      audit(db, userId: session.userId, action: 'purchase_correction',
          summary: 'Delivery ${d.number} corrected on $number: ${pending.length} ${pending.length == 1 ? 'line' : 'lines'}, '
              'total ${change >= 0 ? 'up' : 'down'} UGX ${shillings(change.abs())}. $why',
          entity: 'purchase', entityId: purchaseId, now: t);
      return (id, number);
    });
  }

  /// Medicines bought from more than one supplier, with each supplier's latest unit cost, the widest gaps first.
  List<SupplierPrices> supplierPrices({String query = ''}) {
    final latest = <String, Map<String, (String, int, int)>>{}; // product → supplier → (name, cost, at)
    final names = <String, String>{};
    for (final r in db.select('''
      SELECT l.product_id, pr.name, s.id AS sid, s.name AS supplier, l.unit_cost, p.at
      FROM purchase_line l JOIN purchase p ON p.id = l.purchase_id JOIN supplier s ON s.id = p.supplier_id
      JOIN product pr ON pr.id = l.product_id
      WHERE pr.active = 1 AND (? = '' OR pr.name LIKE ?)
      UNION ALL
      SELECT cl.product_id, pr.name, s.id, s.name, cl.unit_cost, c.at
      FROM purchase_correction_line cl JOIN purchase_correction c ON c.id = cl.correction_id JOIN supplier s ON s.id = c.supplier_id
      JOIN product pr ON pr.id = cl.product_id
      WHERE cl.qty > 0 AND pr.active = 1 AND (? = '' OR pr.name LIKE ?)
      ORDER BY 6''', [query, '%$query%', query, '%$query%'])) {
      final pid = r['product_id']! as String;
      names[pid] = r['name']! as String;
      (latest[pid] ??= {})[r['sid']! as String] = (r['supplier']! as String, r['unit_cost']! as int, r['at']! as int);
    }
    final out = <SupplierPrices>[
      for (final e in latest.entries)
        if (e.value.length > 1)
          SupplierPrices(e.key, names[e.key]!, [
            for (final v in (e.value.values.toList()..sort((a, b) => a.$2.compareTo(b.$2)))) (v.$1, v.$2, DateTime.fromMillisecondsSinceEpoch(v.$3)),
          ]),
    ]..sort((a, b) {
        final g = b.gapPct.compareTo(a.gapPct);
        return g != 0 ? g : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return out;
  }
}
