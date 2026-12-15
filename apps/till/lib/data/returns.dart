import 'dart:convert';

import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'loyalty.dart';
import 'people.dart';
import 'sales.dart';

/// Why something came back. "Other" needs a note.
const returnReasons = [
  'Customer returned it',
  'Wrong medicine or strength',
  'Wrong price or quantity',
  'Side effect or reaction',
  'Sold twice by mistake',
  'Other',
];

/// The reason on the credit note of a voided sale. It is not offered for ordinary returns.
const voidReason = 'Sale voided';

class ReturnableLine {
  const ReturnableLine({
    required this.saleLineId,
    required this.productId,
    required this.name,
    required this.unit,
    required this.sold,
    required this.unitPrice,
    required this.total,
    required this.vat,
    required this.returned,
    required this.returnedAmount,
    required this.returnedVat,
    this.packSize = 1,
  });
  final int packSize; // units in one of what was sold
  final String saleLineId;
  final String productId;
  final String name;
  final String unit;
  final int sold;
  final int unitPrice;
  final int total; // what the line was sold for, after its share of any discount
  final int vat;
  final int returned;
  final int returnedAmount;
  final int returnedVat;
  int get left => sold - returned;

  /// The money and VAT for taking back [qty] more. Worked out on everything returned so far, so taking back the
  /// last unit brings the line to exactly what it was sold for, with no shilling left over either way.
  (int amount, int vat) valueOf(int qty) {
    final upTo = returned + qty;
    int share(int whole) => upTo >= sold ? whole : (whole * upTo * 2 + sold) ~/ (2 * sold);
    return (share(total) - returnedAmount, share(vat) - returnedVat);
  }
}

class EarlierReturn {
  const EarlierReturn(this.id, this.number, this.at, this.amount, this.userName);
  final String id;
  final String number;
  final DateTime at;
  final int amount;
  final String userName;
}

/// A sale as it stands for a return: what was sold, what came back already and how it was paid.
class SaleForReturn {
  const SaleForReturn({
    required this.saleId,
    required this.number,
    required this.at,
    required this.day,
    required this.userName,
    required this.customerName,
    required this.total,
    required this.voided,
    required this.lines,
    required this.paid,
    required this.refunded,
    required this.earlier,
    this.insurerName,
    this.insurerShare = 0,
    this.insurerTakenOff = 0,
    this.refundedElsewhere = false,
  });
  /// The whole sale was refunded at another till, so nothing more comes back here.
  final bool refundedElsewhere;
  final String? insurerName;
  final int insurerShare; // billed to the insurer at the sale
  final int insurerTakenOff; // taken off that bill by earlier returns
  final String saleId;
  final String number;
  final DateTime at;
  final String day;
  final String userName;
  final String? customerName;
  final int total;
  final bool voided;
  final List<ReturnableLine> lines;
  final List<(PayMethod, int)> paid; // in the order the tenders were taken
  final Map<PayMethod, int> refunded;
  final List<EarlierReturn> earlier;

  bool get anythingLeft => !voided && !refundedElsewhere && lines.any((l) => l.left > 0);
  int get returnedSoFar => earlier.fold(0, (a, r) => a + r.amount);

  static SaleForReturn? load(AppDatabase db, String saleId) {
    final s = db.select('''
      SELECT s.id, s.number, s.at, s.day, s.total, u.name AS user_name, c.name AS customer_name,
        EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id) AS voided
      FROM sale s JOIN app_user u ON u.id = s.user_id LEFT JOIN customer c ON c.id = s.customer_id
      WHERE s.id = ?''', [saleId]);
    if (s.isEmpty) return null;
    final r = s.first;
    final lines = [
      for (final l in db.select('''
        SELECT l.*, COALESCE(SUM(rl.qty), 0) AS r_qty, COALESCE(SUM(rl.amount), 0) AS r_amount, COALESCE(SUM(rl.vat), 0) AS r_vat
        FROM sale_line l LEFT JOIN return_line rl ON rl.sale_line_id = l.id
        WHERE l.sale_id = ? GROUP BY l.id ORDER BY l.line_no''', [saleId]))
        ReturnableLine(
          saleLineId: l['id'] as String,
          productId: l['product_id'] as String,
          name: l['name'] as String,
          unit: l['unit'] as String,
          sold: l['qty'] as int,
          unitPrice: l['unit_price'] as int,
          total: l['total'] as int,
          vat: l['vat'] as int,
          returned: l['r_qty'] as int,
          returnedAmount: l['r_amount'] as int,
          returnedVat: l['r_vat'] as int,
          packSize: l['pack_size'] as int,
        ),
    ];
    final (withOutside, refundedThere) = _takenBackElsewhere(db, saleId, lines);
    PayMethod method(Object? code) => PayMethod.values.firstWhere((m) => m.code == code);
    final refunded = <PayMethod, int>{};
    for (final p in db.select('''
      SELECT rp.method, SUM(rp.amount) AS amount FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id
      WHERE r.sale_id = ? GROUP BY rp.method''', [saleId])) {
      refunded[method(p['method'])] = p['amount'] as int;
    }
    final ins = db.select('''
      SELECT si.insurer_name, si.share,
        (SELECT COALESCE(SUM(ri.amount), 0) FROM return_insurance ri JOIN sale_return x ON x.id = ri.return_id WHERE x.sale_id = si.sale_id) AS off
      FROM sale_insurance si WHERE si.sale_id = ?''', [saleId]);
    return SaleForReturn(
      insurerName: ins.isEmpty ? null : ins.first['insurer_name'] as String,
      insurerShare: ins.isEmpty ? 0 : ins.first['share'] as int,
      insurerTakenOff: ins.isEmpty ? 0 : ins.first['off'] as int,
      saleId: saleId,
      number: r['number'] as String,
      at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
      day: r['day'] as String,
      userName: r['user_name'] as String,
      customerName: r['customer_name'] as String?,
      total: r['total'] as int,
      voided: (r['voided'] as int) == 1,
      refundedElsewhere: refundedThere && (r['voided'] as int) == 0,
      lines: withOutside,
      paid: [
        for (final p in db.select('SELECT method, amount FROM payment WHERE sale_id = ? ORDER BY rowid', [saleId]))
          (method(p['method']), p['amount'] as int),
      ],
      refunded: refunded,
      earlier: [
        for (final e in db.select('''
          SELECT r.id, r.number, r.at, r.amount, u.name FROM sale_return r JOIN app_user u ON u.id = r.user_id
          WHERE r.sale_id = ? ORDER BY r.at, r.rowid''', [saleId]))
          EarlierReturn(e['id'] as String, e['number'] as String, DateTime.fromMillisecondsSinceEpoch(e['at'] as int),
              e['amount'] as int, e['name'] as String),
      ],
    );
  }
}

/// What other tills sharing this pharmacy's cloud took back of this sale: their credit notes (`returnOf` this sale)
/// count against each line, and a whole-sale refund there closes the sale here. This till's own credit notes come back
/// from the cloud too, so those are left out. A credit note names its line by `line` (its place on the sale) and gives
/// stock units; one without `line` is matched by product.
(List<ReturnableLine>, bool) _takenBackElsewhere(AppDatabase db, String saleId, List<ReturnableLine> lines) {
  final own = db.select("SELECT rec FROM rxpos_record WHERE t = 'sales' AND id = ? AND deleted = 0", [saleId]).firstOrNull;
  final refundedThere = own != null && (jsonDecode(own['rec']! as String) as Map<String, Object?>)['status'] == 'refunded';
  final units = List<int>.filled(lines.length, 0); // stock units taken back, per line
  for (final c in db.select('''
      SELECT rec FROM rxpos_record WHERE t = 'sales' AND deleted = 0 AND json_extract(rec, '\$.returnOf') = ?
        AND id NOT IN (SELECT id FROM sale_return)''', [saleId])) {
    final rec = jsonDecode(c['rec']! as String) as Map<String, Object?>;
    for (final i in (rec['items'] as List? ?? const []).whereType<Map<String, Object?>>()) {
      final q = ((i['qty'] as num?) ?? 0).abs().round();
      if (q == 0) continue;
      var n = i['line'] is num ? (i['line']! as num).toInt() : -1;
      if (n < 0 || n >= lines.length || lines[n].productId != i['id']) n = lines.indexWhere((l) => l.productId == i['id']);
      if (n >= 0) units[n] += q;
    }
  }
  final back = [
    for (var n = 0; n < lines.length; n++)
      (units[n] ~/ (lines[n].packSize < 1 ? 1 : lines[n].packSize)).clamp(0, lines[n].left),
  ];
  if (back.every((b) => b == 0)) return (lines, refundedThere);
  ReturnableLine less(ReturnableLine l, int b) {
    final (a, v) = l.valueOf(b);
    return ReturnableLine(
      saleLineId: l.saleLineId, productId: l.productId, name: l.name, unit: l.unit, sold: l.sold,
      unitPrice: l.unitPrice, total: l.total, vat: l.vat, packSize: l.packSize,
      returned: l.returned + b, returnedAmount: l.returnedAmount + a, returnedVat: l.returnedVat + v,
    );
  }

  return ([for (var n = 0; n < lines.length; n++) back[n] == 0 ? lines[n] : less(lines[n], back[n])], refundedThere);
}

/// What a return comes to before it is saved, so the cashier sees the money before pressing the button.
class ReturnFigures {
  const ReturnFigures({required this.lines, required this.amount, required this.vat, required this.creditCancelled, required this.back, required this.rest,
      this.insurerOff = 0});
  final int insurerOff; // taken off the insurer's bill
  final List<(ReturnableLine line, int qty, int amount, int vat)> lines;
  final int amount; // the value taken back
  final int vat;
  final int creditCancelled; // what the customer no longer owes on this sale
  final List<(PayMethod, int)> back; // money handed back, by how it was paid
  final bool rest; // everything that was left on the sale comes back
  int get moneyBack => back.fold(0, (a, b) => a + b.$2);
  int get cashBack => back.where((b) => b.$1 == PayMethod.cash).fold(0, (a, b) => a + b.$2);
  bool get isEmpty => lines.isEmpty;
}

class ReturnRefused implements Exception {
  ReturnRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Splits [amount] across [caps] in proportion to them; the last takes the rounding, and none goes over its cap.
List<int> splitInProportion(int amount, List<int> caps) {
  final total = caps.fold(0, (a, c) => a + c);
  if (total <= 0 || amount <= 0) return [for (final _ in caps) 0];
  final shares = [for (final c in caps) amount * c ~/ total];
  shares[shares.length - 1] = amount - shares.take(shares.length - 1).fold(0, (a, s) => a + s);
  var over = 0;
  for (var i = shares.length - 1; i >= 0; i--) {
    if (shares[i] > caps[i]) {
      over += shares[i] - caps[i];
      shares[i] = caps[i];
    }
  }
  for (var i = shares.length - 1; i >= 0 && over > 0; i--) {
    final room = caps[i] - shares[i];
    final take = room < over ? room : over;
    shares[i] += take;
    over -= take;
  }
  return shares;
}

ReturnFigures figureReturn(SaleForReturn sale, Map<String, int> qty) {
  final lines = <(ReturnableLine, int, int, int)>[];
  for (final l in sale.lines) {
    final q = qty[l.saleLineId] ?? 0;
    if (q <= 0) continue;
    final (a, v) = l.valueOf(q > l.left ? l.left : q);
    lines.add((l, q, a, v));
  }
  final amount = lines.fold(0, (a, l) => a + l.$3);
  final vat = lines.fold(0, (a, l) => a + l.$4);

  final rest = lines.isNotEmpty && sale.lines.every((l) => (qty[l.saleLineId] ?? 0) >= l.left);

  // The insurer's part comes off its bill first, in proportion to the value returned, worked out on the running total
  // so that returning everything brings the bill exactly to nothing.
  var insurer = 0;
  final insurerLeft = sale.insurerShare - sale.insurerTakenOff;
  if (insurerLeft > 0 && amount > 0) {
    if (rest) {
      insurer = insurerLeft;
    } else {
      final soFar = sale.returnedSoFar + amount;
      insurer = sale.total <= 0 ? 0 : sale.insurerShare * soFar ~/ sale.total - sale.insurerTakenOff;
    }
    if (insurer < 0) insurer = 0;
    if (insurer > insurerLeft) insurer = insurerLeft;
    if (insurer > amount) insurer = amount;
  }
  // The customer's credit on this sale is cancelled first; only the rest is paid back, the way it was paid.
  final creditPaid = sale.paid.where((p) => p.$1 == PayMethod.credit).fold(0, (a, p) => a + p.$2);
  final creditLeft = creditPaid - (sale.refunded[PayMethod.credit] ?? 0);
  final tenders = <PayMethod, int>{};
  for (final (m, a) in sale.paid) {
    if (m != PayMethod.credit) tenders[m] = (tenders[m] ?? 0) + a;
  }
  final methods = tenders.keys.toList();
  final caps = [for (final m in methods) tenders[m]! - (sale.refunded[m] ?? 0)];
  // Rounding can never leave the client owed more than they paid: any shilling over comes off the insurer's bill.
  final clientRoom = creditLeft + caps.fold<int>(0, (a, c) => a + c);
  if (amount - insurer > clientRoom && insurer < insurerLeft) {
    final more = amount - insurer - clientRoom;
    insurer += more < insurerLeft - insurer ? more : insurerLeft - insurer;
  }
  final clientPart = amount - insurer;
  final credit = clientPart < creditLeft ? clientPart : creditLeft;
  final shares = splitInProportion(clientPart - credit, caps);
  return ReturnFigures(
    insurerOff: insurer,
    lines: lines,
    amount: amount,
    vat: vat,
    creditCancelled: credit,
    back: [for (var i = 0; i < methods.length; i++) if (shares[i] > 0) (methods[i], shares[i])],
    rest: rest,
  );
}

class SavedReturn {
  const SavedReturn(this.id, this.number, this.figures);
  final String id;
  final String number;
  final ReturnFigures figures;
}

class Returns {
  Returns(this.db);
  final AppDatabase db;

  static String formatNumber(String tillCode, int n) => '$tillCode-CN${n.toString().padLeft(6, '0')}';

  /// People who may approve a large refund with their PIN, other than [exceptUserId].
  List<Person> approvers(String exceptUserId) => [
        for (final p in People(db).all(activeOnly: true))
          if (p.id != exceptUserId && permissionsOf(db, p.role).contains('approve')) p,
      ];

  bool needsApproval(ReturnFigures f, Session session, Settings settings) =>
      settings.refundApproveAbove > 0 && f.moneyBack > settings.refundApproveAbove && !session.can('approve');

  /// Saves the return as its own credit note: lines, money back, stock back to the batches it came from, the change
  /// record and the audit line, all in one transaction. The sale itself is never changed.
  SavedReturn save({
    required String saleId,
    required Map<String, int> qty,
    required String reason,
    String note = '',
    required Session session,
    required Settings settings,
    String? approverId,
    String? approverPin,
    DateTime? now,
    bool asVoid = false,
    String? approvedBy, // a manager whose PIN the caller has just checked (a void)
  }) {
    if (!session.can('refund')) throw ReturnRefused('Your role may not take back items. Ask a manager.');
    if (!(asVoid ? reason == voidReason : returnReasons.contains(reason))) throw ReturnRefused('Choose why it is coming back');
    final n = note.trim();
    if (reason == 'Other' && n.isEmpty) throw ReturnRefused('Say why in the note');
    if (n.length > 200) throw ReturnRefused('Keep the note under 200 characters');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);

    // A manager's PIN is checked first, on its own, so wrong tries count even when the return is not saved.
    String? approver = approvedBy;
    final before = SaleForReturn.load(db, saleId);
    if (approver == null && before != null && needsApproval(figureReturn(before, qty), session, settings)) {
      final f = figureReturn(before, qty);
      if (approverId == null || approverPin == null || approverPin.isEmpty) {
        throw ReturnRefused('UGX ${shillings(f.moneyBack)} back needs a manager: choose them and enter their PIN');
      }
      if (!approvers(session.userId).any((p) => p.id == approverId)) throw ReturnRefused('That person may not approve refunds');
      final check = People(db).check(approverId, approverPin, now: t);
      if (check is! PinOk) {
        final name = People(db).byId(approverId)?.name ?? '';
        throw ReturnRefused(check is PinLocked ? '$name is locked out after wrong PINs' : 'That PIN is not right for $name');
      }
      approver = approverId;
    }

    return db.transaction(() {
      // Read the sale again inside the transaction, so a return made a moment ago on another screen counts.
      final sale = SaleForReturn.load(db, saleId);
      if (sale == null) throw ReturnRefused('That sale was not found');
      if (sale.voided) throw ReturnRefused('This sale was voided, so nothing can be returned');
      if (sale.refundedElsewhere) throw ReturnRefused('This sale was refunded at another till, so nothing can be returned');
      if (!qty.values.any((q) => q > 0)) throw ReturnRefused('Choose what is coming back');
      for (final l in sale.lines) {
        final q = qty[l.saleLineId] ?? 0;
        if (q < 0) throw ReturnRefused('Quantities are whole numbers from 0');
        if (q > 0 && l.left == 0) throw ReturnRefused('${l.name} has nothing left to return');
        if (q > l.left) throw ReturnRefused('Only ${units(l.left, l.unit)} of ${l.name} left to return');
      }
      final f = figureReturn(sale, qty);
      if (needsApproval(f, session, settings) && approver == null) {
        throw ReturnRefused('Part of this sale was returned in the meantime. Open it again and check the amount.');
      }

      final id = newId();
      final number = _takeNumber(session.tillCode);
      final fullReason = n.isEmpty ? reason : '$reason: $n';
      db.execute(
        'INSERT INTO sale_return (id, number, sale_id, at, day, shift_id, user_id, approver_id, reason, note, amount, vat) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, saleId, at, day, _openShift(session.tillCode), session.userId, approver, reason, n, f.amount, f.vat],
      );
      final lineJson = <Map<String, Object?>>[];
      final movementJson = <Map<String, Object?>>[];
      for (final (l, q, amount, vat) in f.lines) {
        final rlId = newId();
        db.execute('INSERT INTO return_line (id, return_id, sale_line_id, qty, amount, vat) VALUES (?, ?, ?, ?, ?, ?)',
            [rlId, id, l.saleLineId, q, amount, vat]);
        lineJson.add({'id': rlId, 'saleLineId': l.saleLineId, 'qty': q, 'amount': amount, 'vat': vat});
        // Back to the batches this line took from: the last batch first, never more than each one gave. A kit puts back
        // each medicine it was made of, as sold.
        final parts = db.select('SELECT product_id, name, qty_per_kit FROM sale_kit_part WHERE sale_line_id = ? AND product_id IS NOT NULL',
            [l.saleLineId]);
        final puts = parts.isEmpty
            ? [(l.productId, l.name, q * l.packSize)]
            : [for (final r in parts) (r['product_id']! as String, r['name']! as String, q * (r['qty_per_kit']! as int))];
        for (final (pid, pname, units) in puts) {
          final gave = db.select('''
            SELECT m.batch_id,
              -SUM(CASE WHEN m.kind = 'sale' THEN m.qty ELSE 0 END) AS out_qty,
              SUM(CASE WHEN m.kind = 'sale_return' THEN m.qty ELSE 0 END) AS back_qty,
              MAX(m.rowid) AS last
            FROM stock_movement m WHERE m.line_id = ? AND m.product_id = ? AND m.kind IN ('sale', 'sale_return')
            GROUP BY m.batch_id ORDER BY last DESC''', [l.saleLineId, pid]);
          var left = units; // units back on the shelf
          for (final g in gave) {
            if (left == 0) break;
            final room = (g['out_qty'] as int) - (g['back_qty'] as int);
            if (room <= 0) continue;
            final put = room < left ? room : left;
            final mid = newId();
            db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, line_id, user_id, note) '
              "VALUES (?, ?, ?, ?, ?, ?, 'sale_return', 'return', ?, ?, ?, ?)",
              [mid, at, day, g['batch_id'], pid, put, id, l.saleLineId, session.userId, number],
            );
            movementJson.add({'id': mid, 'batchId': g['batch_id'], 'productId': pid, 'qty': put, 'lineId': l.saleLineId});
            left -= put;
          }
          if (left != 0) throw ReturnRefused('The stock records for $pname do not add up, so nothing was changed');
        }
      }
      if (f.insurerOff + f.creditCancelled + f.moneyBack != f.amount) {
        throw ReturnRefused('The money on this return does not add up, so nothing was changed');
      }
      if (f.insurerOff > 0) {
        db.execute('INSERT INTO return_insurance (return_id, amount) VALUES (?, ?)', [id, f.insurerOff]);
      }
      final refundJson = <Map<String, Object?>>[];
      final parts = [
        if (f.creditCancelled > 0) (PayMethod.credit, f.creditCancelled),
        ...f.back,
      ];
      for (final (m, a) in parts) {
        final pid = newId();
        db.execute('INSERT INTO refund_payment (id, return_id, method, amount) VALUES (?, ?, ?, ?)', [pid, id, m.code, a]);
        refundJson.add({'id': pid, 'method': m.code, 'amount': a});
      }
      loyaltyAfterReturn(db, saleId: saleId, returnId: id, at: at, userId: session.userId, now: t);
      final loyaltyJson = [
        for (final e in db.select('SELECT id, customer_id, kind, points FROM loyalty_entry WHERE return_id = ?', [id]))
          {'id': e['id'], 'customerId': e['customer_id'], 'kind': e['kind'], 'points': e['points']},
      ];
      _record(at, session.tillCode, id, {
        'id': id, 'number': number, 'saleId': saleId, 'at': at, 'day': day, 'userId': session.userId,
        'approverId': approver, 'reason': reason, 'note': n, 'amount': f.amount, 'vat': f.vat,
        'lines': lineJson, 'refunds': refundJson, 'movements': movementJson,
        if (f.insurerOff > 0) 'insurerOff': f.insurerOff,
        if (loyaltyJson.isNotEmpty) 'loyalty': loyaltyJson,
      });
      final money = f.moneyBack > 0 ? 'UGX ${shillings(f.moneyBack)} back' : 'no money back';
      audit(db,
          userId: session.userId,
          action: 'return',
          summary: '$number for sale ${sale.number}: ${f.lines.length} ${f.lines.length == 1 ? 'item' : 'items'}, $money ($fullReason)'
              '${approver == null ? '' : ', approved by ${People(db).byId(approver)?.name ?? ''}'}',
          entity: 'return',
          entityId: id,
          now: t);
      return SavedReturn(id, number, f);
    });
  }

  /// Whether [sale] can still be voided today: made today, nothing returned yet, not voided.
  static String? whyNoVoid(SaleForReturn sale, String today) {
    if (sale.voided) return 'This sale was already voided';
    if (sale.refundedElsewhere) return 'This sale was refunded at another till';
    if (sale.day != today) return 'Only today\'s sales can be voided. Take items back as a return instead.';
    if (sale.earlier.isNotEmpty || sale.lines.any((l) => l.returned > 0)) return 'Part of this sale has come back already. Take the rest back as a return.';
    return null;
  }

  /// Voids a whole sale made today: everything goes back to the shelf and every shilling back the way it was paid, as one
  /// credit note, and the void row says why. Someone without the approve permission needs a manager's PIN.
  SavedReturn voidSale({
    required String saleId,
    required String reason,
    required Session session,
    required Settings settings,
    String? approverId,
    String? approverPin,
    DateTime? now,
  }) {
    if (!session.can('refund')) throw ReturnRefused('Your role may not void sales. Ask a manager.');
    final why = reason.trim();
    if (why.length < 3) throw ReturnRefused('Say why the sale is being voided');
    if (why.length > 200) throw ReturnRefused('Keep the reason under 200 characters');
    final t = now ?? DateTime.now();
    final before = SaleForReturn.load(db, saleId);
    if (before == null) throw ReturnRefused('That sale was not found');
    final no = whyNoVoid(before, dayOf(t));
    if (no != null) throw ReturnRefused(no);
    String? approver;
    if (!session.can('approve')) {
      if (approverId == null || approverPin == null || approverPin.isEmpty) {
        throw ReturnRefused('A void needs a manager: choose them and enter their PIN');
      }
      if (!approvers(session.userId).any((p) => p.id == approverId)) throw ReturnRefused('That person may not approve voids');
      final check = People(db).check(approverId, approverPin, now: t);
      if (check is! PinOk) {
        final name = People(db).byId(approverId)?.name ?? '';
        throw ReturnRefused(check is PinLocked ? '$name is locked out after wrong PINs' : 'That PIN is not right for $name');
      }
      approver = approverId;
    }
    return db.transaction(() {
      final sale = SaleForReturn.load(db, saleId)!;
      final again = whyNoVoid(sale, dayOf(t));
      if (again != null) throw ReturnRefused(again);
      final saved = save(
        saleId: saleId,
        qty: {for (final l in sale.lines) if (l.left > 0) l.saleLineId: l.left},
        reason: voidReason,
        note: why,
        session: session,
        settings: settings,
        now: t,
        asVoid: true,
        approvedBy: approver,
      );
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO sale_void (id, sale_id, at, day, user_id, reason, return_id, approver_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, saleId, at, dayOf(t), session.userId, why, saved.id, approver]);
      final rec = newId();
      db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
        rec, at, 'sale_void', id,
        jsonEncode({'id': rec, 'at': at, 'till': session.tillCode, 'entity': 'sale_void', 'entityId': id, 'schemaVersion': 1,
          'data': {'id': id, 'saleId': saleId, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'reason': why,
            'returnId': saved.id, 'approverId': approver}}),
      ]);
      audit(db,
          userId: session.userId,
          action: 'void',
          summary: 'Sale ${sale.number} voided with ${saved.number}: $why'
              '${approver == null ? '' : ', approved by ${People(db).byId(approver)?.name ?? ''}'}',
          entity: 'sale',
          entityId: saleId,
          now: t);
      return saved;
    });
  }

  String _takeNumber(String tillCode) {
    db.execute("INSERT INTO doc_counter (doc_type, till_code, next) VALUES ('return', ?, 1) ON CONFLICT DO NOTHING", [tillCode]);
    final n = db.select("SELECT next FROM doc_counter WHERE doc_type = 'return' AND till_code = ?", [tillCode]).first['next'] as int;
    db.execute("UPDATE doc_counter SET next = next + 1 WHERE doc_type = 'return' AND till_code = ?", [tillCode]);
    return formatNumber(tillCode, n);
  }

  String? _openShift(String tillCode) {
    final r = db.select('SELECT id FROM shift WHERE till_code = ? AND closed_at IS NULL', [tillCode]);
    return r.isEmpty ? null : r.first['id'] as String;
  }

  void _record(int at, String till, String entityId, Map<String, Object?> data) {
    final id = newId();
    db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
      id, at, 'return', entityId,
      jsonEncode({'id': id, 'at': at, 'till': till, 'entity': 'return', 'entityId': entityId, 'schemaVersion': 1, 'data': data}),
    ]);
  }
}
