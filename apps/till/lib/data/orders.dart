import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart' show Session, newId;
import 'stock.dart' show StockRefused;

/// One medicine on an order: units wanted and the expected cost a unit, if one is known.
class OrderLineInput {
  const OrderLineInput(this.productId, this.qty, [this.unitCost]);
  final String productId;
  final int qty;
  final int? unitCost;
}

class OrderLine {
  const OrderLine(this.productId, this.name, this.unit, this.qty, this.unitCost);
  final String productId;
  final String name;
  final String unit;
  final int qty;
  final int? unitCost;
  int? get total => unitCost == null ? null : unitCost! * qty;
}

class OrderRow {
  const OrderRow({
    required this.id,
    required this.number,
    required this.supplierId,
    required this.supplier,
    required this.status,
    required this.createdAt,
    required this.createdBy,
    required this.lines,
    required this.total,
    required this.unpriced,
    required this.note,
    this.sentAt,
    this.receivedAt,
    this.delivery,
    this.short = 0,
  });
  final String id;
  final String number;
  final String supplierId;
  final String supplier;
  final String status; // requested, draft, sent, received, deleted
  final DateTime createdAt;
  final String createdBy;
  final int lines;
  final int total; // of the priced lines
  final int unpriced; // lines with no price yet
  final String note;
  final DateTime? sentAt;
  final DateTime? receivedAt;
  final String? delivery; // the delivery number that filled it
  final int short; // lines the delivery brought fewer units of than ordered, or none of
  bool get partReceived => status == 'received' && short > 0;
  bool get open => status == 'requested' || status == 'draft' || status == 'sent';
  bool get editable => status == 'requested' || status == 'draft';

  String get statusLabel => switch (status) {
        'requested' => 'Waiting for approval',
        'draft' => 'Draft',
        'sent' => 'Sent',
        'received' => short > 0 ? 'Part received' : 'Received',
        _ => 'Deleted',
      };
}

/// One step of an order's life, for its timeline: Made, Approved, Sent, Part received or Received, Deleted.
class OrderStep {
  const OrderStep(this.name, {this.at, this.by, this.detail = '', this.done = true});
  final String name;
  final DateTime? at;
  final String? by;
  final String detail;
  final bool done; // false: still to come
}

/// A line of a received order that came short: ordered [ordered] units, the delivery brought [got].
class ShortLine {
  const ShortLine(this.productId, this.name, this.unit, this.ordered, this.got, this.unitCost);
  final String productId;
  final String name;
  final String unit;
  final int ordered;
  final int got;
  final int? unitCost;
  int get missing => ordered - got;
}

/// What a supplier last charged for a medicine, a unit.
class SupplierPrice {
  const SupplierPrice(this.supplierId, this.supplier, this.unitCost, this.at);
  final String supplierId;
  final String supplier;
  final int unitCost;
  final DateTime at;
}

/// Purchase orders to suppliers. One order is for one supplier. Someone who may approve makes drafts; anyone else who
/// may receive deliveries makes requests, which an approver turns into drafts. Only "Mark as sent" makes an order sent,
/// and only a delivery received against it makes it received. Until then it can be deleted.
class PurchaseOrders {
  PurchaseOrders(this.db);
  final AppDatabase db;

  static const _select = '''
    SELECT o.*, s.name AS supplier, u.name AS by_name, pu.number AS delivery,
      (SELECT COUNT(*) FROM purchase_order_line WHERE order_id = o.id) AS lines,
      (SELECT COALESCE(SUM(qty * unit_cost), 0) FROM purchase_order_line WHERE order_id = o.id AND unit_cost IS NOT NULL) AS total,
      (SELECT COUNT(*) FROM purchase_order_line WHERE order_id = o.id AND unit_cost IS NULL) AS unpriced,
      (SELECT COUNT(*) FROM purchase_order_line l WHERE l.order_id = o.id AND o.purchase_id IS NOT NULL
        AND COALESCE((SELECT SUM(pl.qty) FROM purchase_line pl WHERE pl.purchase_id = o.purchase_id AND pl.product_id = l.product_id), 0) < l.qty) AS short
    FROM purchase_order o JOIN supplier s ON s.id = o.supplier_id JOIN app_user u ON u.id = o.created_by
    LEFT JOIN purchase pu ON pu.id = o.purchase_id''';

  OrderRow _row(Map<String, Object?> r) => OrderRow(
        id: r['id']! as String,
        number: r['number']! as String,
        supplierId: r['supplier_id']! as String,
        supplier: r['supplier']! as String,
        status: r['status']! as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
        createdBy: r['by_name']! as String,
        lines: r['lines']! as int,
        total: r['total']! as int,
        unpriced: r['unpriced']! as int,
        note: r['note']! as String,
        sentAt: r['sent_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['sent_at']! as int),
        receivedAt: r['received_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['received_at']! as int),
        delivery: r['delivery'] as String?,
        short: r['short']! as int,
      );

  /// [show] is 'open' (requested, draft or sent), 'received', 'deleted' or 'all'. Newest first.
  List<OrderRow> list({String show = 'open', String? supplierId, String query = ''}) {
    final where = switch (show) {
      'open' => "o.status IN ('requested', 'draft', 'sent')",
      'received' => "o.status = 'received'",
      'deleted' => "o.status = 'deleted'",
      _ => '1',
    };
    final q = query.trim();
    return [
      for (final r in db.select('$_select WHERE $where AND (? IS NULL OR o.supplier_id = ?) AND (? = \'\' OR o.number LIKE ? OR s.name LIKE ?) '
          'ORDER BY o.created_at DESC LIMIT 500', [supplierId, supplierId, q, '%$q%', '%$q%']))
        _row(r),
    ];
  }

  OrderRow? byId(String id) {
    final r = db.select('$_select WHERE o.id = ?', [id]);
    return r.isEmpty ? null : _row(r.first);
  }

  List<OrderLine> lines(String orderId) => [
        for (final r in db.select('''
          SELECT l.product_id, p.name, p.unit, l.qty, l.unit_cost FROM purchase_order_line l JOIN product p ON p.id = l.product_id
          WHERE l.order_id = ? ORDER BY l.line_no''', [orderId]))
          OrderLine(r['product_id']! as String, r['name']! as String, r['unit']! as String, r['qty']! as int, r['unit_cost'] as int?),
      ];

  /// What each supplier last charged a unit for [productId], cheapest first.
  List<SupplierPrice> pricesFor(String productId) => [
        for (final r in db.select('''
          SELECT s.id, s.name, l.unit_cost, pu.at FROM purchase_line l JOIN purchase pu ON pu.id = l.purchase_id
          JOIN supplier s ON s.id = pu.supplier_id
          WHERE l.product_id = ? AND s.active = 1 AND pu.at = (
            SELECT MAX(p2.at) FROM purchase_line l2 JOIN purchase p2 ON p2.id = l2.purchase_id
            WHERE l2.product_id = l.product_id AND p2.supplier_id = pu.supplier_id)
          GROUP BY s.id ORDER BY l.unit_cost, s.name COLLATE NOCASE''', [productId]))
          SupplierPrice(r['id']! as String, r['name']! as String, r['unit_cost']! as int, DateTime.fromMillisecondsSinceEpoch(r['at']! as int)),
      ];

  void _check(List<OrderLineInput> lines) {
    if (lines.isEmpty) throw StockRefused('Add at least one medicine');
    final seen = <String>{};
    for (final l in lines) {
      if (l.qty < 1 || l.qty > 10000000) throw StockRefused('Order a whole number from 1 to 10,000,000');
      if (l.unitCost != null && l.unitCost! < 0) throw StockRefused('A cost cannot be less than zero');
      if (!seen.add(l.productId)) throw StockRefused('A medicine is on the order twice');
    }
  }

  void _writeLines(String orderId, List<OrderLineInput> lines) {
    db.execute('DELETE FROM purchase_order_line WHERE order_id = ?', [orderId]);
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (db.select('SELECT 1 FROM product WHERE id = ?', [l.productId]).isEmpty) {
        throw StockRefused('A medicine on the order is no longer on the list');
      }
      db.execute('INSERT INTO purchase_order_line (id, order_id, line_no, product_id, qty, unit_cost) VALUES (?, ?, ?, ?, ?, ?)',
          [newId(), orderId, i + 1, l.productId, l.qty, l.unitCost]);
    }
  }

  /// The order as it is now, with its lines, for the cloud.
  void _record(String id, DateTime t, String till) {
    final o = rowOf(db, 'purchase_order', id);
    o['lines'] = [
      for (final r in db.select('SELECT * FROM purchase_order_line WHERE order_id = ? ORDER BY line_no', [id])) {for (final k in r.keys) k: r[k]},
    ];
    recordChange(db, t, till, 'purchase_order', id, o);
  }

  /// Makes one order for [supplierId]. Returns its id and number.
  (String, String) create(Session session, String supplierId, List<OrderLineInput> lines, {String note = '', DateTime? now}) =>
      db.transaction(() => _create(session, supplierId, lines, note, now ?? DateTime.now()));

  (String, String) _create(Session session, String supplierId, List<OrderLineInput> lines, String note, DateTime t) {
    if (!session.can('receive')) throw StockRefused('Your role may not make purchase orders');
    _check(lines);
    final sup = db.select('SELECT name, active FROM supplier WHERE id = ?', [supplierId]);
    if (sup.isEmpty) throw StockRefused('Pick the supplier');
    if (sup.first['active'] != 1) throw StockRefused('${sup.first['name']} is no longer an active supplier');
    if (note.trim().length > 300) throw StockRefused('Keep the note to 300 characters');
    final at = t.millisecondsSinceEpoch;
    final approver = session.can('approve');
    final id = newId();
    final number = takeNumber(db, 'purchase_order', session.tillCode, 'PO');
    db.execute(
        'INSERT INTO purchase_order (id, number, supplier_id, status, created_at, created_by, approved_at, approved_by, note, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, supplierId, approver ? 'draft' : 'requested', at, session.userId, approver ? at : null, approver ? session.userId : null,
          note.trim(), at]);
    _writeLines(id, lines);
    _record(id, t, session.tillCode);
    audit(db, userId: session.userId, action: 'po_create',
        summary: '${approver ? 'Purchase order' : 'Order request'} $number for ${sup.first['name']}: ${counted(lines.length, 'line')}',
        entity: 'purchase_order', entityId: id, now: t);
    return (id, number);
  }

  /// One order a supplier, from a reorder list already split by supplier. All are made, or none.
  List<(String, String)> createMany(Session session, Map<String, List<OrderLineInput>> bySupplier, {DateTime? now}) {
    if (bySupplier.isEmpty) throw StockRefused('Nothing to order');
    final t = now ?? DateTime.now();
    return db.transaction(() => [for (final e in bySupplier.entries) _create(session, e.key, e.value, '', t)]);
  }

  OrderRow _open(String id) {
    final o = byId(id);
    if (o == null) throw StockRefused('That purchase order is not here');
    return o;
  }

  /// Changes the lines and note of a request or a draft.
  void edit(Session session, String id, List<OrderLineInput> lines, {String note = '', DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not change purchase orders');
    _check(lines);
    if (note.trim().length > 300) throw StockRefused('Keep the note to 300 characters');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final o = _open(id);
      if (!o.editable) throw StockRefused('Order ${o.number} is ${o.statusLabel.toLowerCase()}, so it cannot change');
      db.execute('UPDATE purchase_order SET note = ?, updated_at = ? WHERE id = ?', [note.trim(), t.millisecondsSinceEpoch, id]);
      _writeLines(id, lines);
      _record(id, t, session.tillCode);
      audit(db, userId: session.userId, action: 'po_edit', summary: 'Purchase order ${o.number} changed: ${counted(lines.length, 'line')}',
          entity: 'purchase_order', entityId: id, now: t);
    });
  }

  /// Turns a request into a draft. Needs the approve permission.
  void approve(Session session, String id, {DateTime? now}) {
    if (!session.can('approve')) throw StockRefused('Only someone who may approve can approve an order request');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final o = _open(id);
      if (o.status != 'requested') throw StockRefused('Order ${o.number} is not waiting for approval');
      db.execute("UPDATE purchase_order SET status = 'draft', approved_at = ?, approved_by = ?, updated_at = ? WHERE id = ?",
          [t.millisecondsSinceEpoch, session.userId, t.millisecondsSinceEpoch, id]);
      _record(id, t, session.tillCode);
      audit(db, userId: session.userId, action: 'po_approve', summary: 'Order request ${o.number} approved',
          entity: 'purchase_order', entityId: id, now: t);
    });
  }

  /// The supplier has the order. Printing or copying it does not do this.
  void markSent(Session session, String id, {DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not send purchase orders');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final o = _open(id);
      if (o.status == 'requested') throw StockRefused('Order ${o.number} needs approval before it is sent');
      if (o.status != 'draft') throw StockRefused('Order ${o.number} is ${o.statusLabel.toLowerCase()} already');
      db.execute("UPDATE purchase_order SET status = 'sent', sent_at = ?, sent_by = ?, updated_at = ? WHERE id = ?",
          [t.millisecondsSinceEpoch, session.userId, t.millisecondsSinceEpoch, id]);
      _record(id, t, session.tillCode);
      audit(db, userId: session.userId, action: 'po_sent', summary: 'Purchase order ${o.number} sent to ${o.supplier}',
          entity: 'purchase_order', entityId: id, now: t);
    });
  }

  /// Deletes an order that has not been received. The row is kept, marked deleted.
  void delete(Session session, String id, {DateTime? now}) {
    if (!session.can('receive')) throw StockRefused('Your role may not delete purchase orders');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final o = _open(id);
      if (!o.open) throw StockRefused('Order ${o.number} is ${o.statusLabel.toLowerCase()}, so it cannot be deleted');
      db.execute("UPDATE purchase_order SET status = 'deleted', deleted_at = ?, deleted_by = ?, updated_at = ? WHERE id = ?",
          [t.millisecondsSinceEpoch, session.userId, t.millisecondsSinceEpoch, id]);
      _record(id, t, session.tillCode);
      audit(db, userId: session.userId, action: 'po_delete', summary: 'Purchase order ${o.number} for ${o.supplier} deleted',
          entity: 'purchase_order', entityId: id, now: t);
    });
  }

  /// Marks an order received by the delivery [purchaseId]. Called inside the delivery's own transaction.
  void markReceived(Session session, String id, String purchaseId, DateTime t) {
    final o = _open(id);
    final from = db.select('SELECT supplier_id FROM purchase WHERE id = ?', [purchaseId]);
    if (from.isEmpty || from.first['supplier_id'] != o.supplierId) throw StockRefused('Order ${o.number} is for ${o.supplier}, another supplier');
    if (o.status != 'draft' && o.status != 'sent') {
      throw StockRefused(o.status == 'requested'
          ? 'Order ${o.number} needs approval before goods are received against it'
          : 'Order ${o.number} is ${o.statusLabel.toLowerCase()} already');
    }
    db.execute("UPDATE purchase_order SET status = 'received', received_at = ?, purchase_id = ?, updated_at = ? WHERE id = ?",
        [t.millisecondsSinceEpoch, purchaseId, t.millisecondsSinceEpoch, id]);
    _record(id, t, session.tillCode);
  }

  /// The lines a received order's delivery brought fewer units of than ordered. Empty for an order not received.
  List<ShortLine> shortLines(String orderId) => [
        for (final r in db.select('''
          SELECT l.product_id, p.name, p.unit, l.qty, l.unit_cost,
            COALESCE((SELECT SUM(pl.qty) FROM purchase_line pl WHERE pl.purchase_id = o.purchase_id AND pl.product_id = l.product_id), 0) AS got
          FROM purchase_order_line l JOIN purchase_order o ON o.id = l.order_id JOIN product p ON p.id = l.product_id
          WHERE l.order_id = ? AND o.purchase_id IS NOT NULL ORDER BY l.line_no''', [orderId]))
          if ((r['got']! as int) < (r['qty']! as int))
            ShortLine(r['product_id']! as String, r['name']! as String, r['unit']! as String, r['qty']! as int, r['got']! as int,
                r['unit_cost'] as int?),
      ];

  /// The steps of an order so far, oldest first, with the ones still to come after them (not done).
  List<OrderStep> timeline(String orderId) {
    final r = db.select('''
      SELECT o.*, cu.name AS made_by, au.name AS approved_name, su.name AS sent_name, du.name AS deleted_name,
        pu.number AS delivery, ru.name AS received_name
      FROM purchase_order o JOIN app_user cu ON cu.id = o.created_by
      LEFT JOIN app_user au ON au.id = o.approved_by LEFT JOIN app_user su ON su.id = o.sent_by LEFT JOIN app_user du ON du.id = o.deleted_by
      LEFT JOIN purchase pu ON pu.id = o.purchase_id LEFT JOIN app_user ru ON ru.id = pu.user_id
      WHERE o.id = ?''', [orderId]);
    if (r.isEmpty) return const [];
    final o = r.first;
    DateTime? at(String k) => o[k] == null ? null : DateTime.fromMillisecondsSinceEpoch(o[k]! as int);
    final asked = o['approved_at'] == null || o['approved_at'] != o['created_at'];
    final status = o['status']! as String;
    final short = shortLines(orderId);
    final steps = <OrderStep>[
      OrderStep(asked ? 'Asked for' : 'Made', at: at('created_at'), by: o['made_by'] as String?),
      if (asked && o['approved_at'] != null) OrderStep('Approved', at: at('approved_at'), by: o['approved_name'] as String?),
    ];
    if (status == 'deleted') {
      if (o['sent_at'] != null) steps.add(OrderStep('Sent', at: at('sent_at'), by: o['sent_name'] as String?));
      steps.add(OrderStep('Deleted', at: at('deleted_at'), by: o['deleted_name'] as String?));
      return steps;
    }
    if (asked && o['approved_at'] == null) steps.add(const OrderStep('Approved', done: false));
    if (o['sent_at'] != null) {
      steps.add(OrderStep('Sent', at: at('sent_at'), by: o['sent_name'] as String?));
    } else if (status != 'received') {
      steps.add(const OrderStep('Sent', done: false));
    }
    if (status != 'received') {
      steps.add(const OrderStep('Received', done: false));
    } else if (short.isEmpty) {
      steps.add(OrderStep('Received', at: at('received_at'), by: o['received_name'] as String?, detail: 'Delivery ${o['delivery']}, everything ordered'));
    } else {
      steps.add(OrderStep('Part received', at: at('received_at'), by: o['received_name'] as String?,
          detail: 'Delivery ${o['delivery']}, ${counted(short.length, 'line')} short'));
      steps.add(const OrderStep('Received in full', done: false, detail: 'Order the rest as a new order'));
    }
    return steps;
  }

  /// A new order to the same supplier for what a part-received order is still short of. Returns its id and number.
  (String, String) orderRest(Session session, String orderId, {DateTime? now}) {
    final o = _open(orderId);
    final short = shortLines(orderId);
    if (short.isEmpty) throw StockRefused('Order ${o.number} came in full; nothing is left to order');
    return create(session, o.supplierId, [for (final l in short) OrderLineInput(l.productId, l.missing, l.unitCost)],
        note: 'The rest of order ${o.number}', now: now);
  }

  /// The order as plain text, to paste into WhatsApp or an email, or to print.
  String text(String id, {required String pharmacy}) {
    final o = _open(id);
    final b = StringBuffer('Purchase order ${o.number}\nFrom $pharmacy to ${o.supplier}\n\n');
    for (final l in lines(id)) {
      b.writeln('${units(l.qty, l.unit)}  ${l.name}');
    }
    if (o.note.isNotEmpty) b.write('\n${o.note}\n');
    return b.toString();
  }
}
