part of 'rxpos_link.dart';

// What RxPos Pro did not send to RxPOS before, now sent in RxPOS's own shapes: shifts and the cash paid into or out of
// the till by hand, closed (and reopened) days, prescriptions, posted stock counts with their counted lines, and stock
// transfers between branches. The controlled-drug register goes on the sale itself, as RxPOS keeps it (see
// rxposSale). Each record is built from this till's tables as they are now, so sending one again is harmless.

/// RxPOS's register details on a sale of a controlled medicine: patient, ID, prescriber and prescription number.
Map<String, Object?> _rxposRegister(AppDatabase db, String saleId) {
  final controlled = db.select('SELECT 1 FROM sale_line l JOIN product p ON p.id = l.product_id WHERE l.sale_id = ? AND p.controlled = 1 LIMIT 1',
      [saleId]);
  if (controlled.isEmpty) return const {};
  final rx = db.select('SELECT * FROM prescription WHERE sale_id = ?', [saleId]);
  if (rx.isEmpty) return const {};
  final r = rx.first;
  return {
    'controlled': {
      'patient': r['patient'], 'idNo': r['patient_id'] ?? '', 'prescriber': r['prescriber'],
      'prescriberReg': r['prescriber_reg'] ?? '', 'rxNo': r['rx_no'] ?? '',
    },
  };
}

/// The cloud records for one change record of these kinds. False: not one of these kinds.
bool _rxposShare(
  AppDatabase db,
  String entity,
  String id,
  String branch,
  void Function(String t, String id, Map<String, Object?> rec, int at) add,
  void Function(String where, List<Object?> args) movements,
) {
  switch (entity) {
    case 'shift':
      _shiftOut(db, id, branch, add);
      return true;
    case 'shift_recount':
      final s = db.select('SELECT shift_id FROM shift_recount WHERE id = ?', [id]).firstOrNull?['shift_id'] as String?;
      if (s != null) _shiftOut(db, s, branch, add);
      return true;
    case 'cash_movement':
      // Only money paid in or out of the drawer by hand: the others are the cash side of expenses and payments, which
      // go up as those.
      final r = db.select('SELECT * FROM cash_movement WHERE id = ? AND by_hand = 1', [id]);
      if (r.isNotEmpty) {
        final m = r.first;
        final text = m['reason']! as String;
        final cut = text.indexOf(': ');
        add('cashMoves', id, {
          'id': id, 'date': _iso(m['at']! as int), 'branchId': branch, 'shiftId': m['shift_id'], 'user': _who(db, m['user_id']),
          'kind': m['kind'] == 'paid_in' ? 'in' : 'out', 'amount': m['amount'],
          'reason': cut < 0 ? text : text.substring(0, cut), 'note': cut < 0 ? '' : text.substring(cut + 2), 'source': 'RxPos Pro',
        }, m['at']! as int);
      }
      return true;
    case 'day_close' || 'day_reopen':
      _dayOut(db, id, branch, add);
      return true;
    case 'prescription' || 'rx_pending' || 'rx_status':
      final root = _rxRoot(db, entity, id);
      if (root != null) {
        final rec = _rxposPrescription(db, root);
        if (rec != null) add('prescriptions', root, rec, rec.remove('_at')! as int);
      }
      return true;
    case 'stock_count':
      _countOut(db, id, branch, add);
      movements('m.doc_id = ? AND m.doc_type <> ?', [id, 'rxpos']);
      return true;
    case 'stock_transfer':
      _transferOut(db, id, branch, add);
      movements('m.doc_id = ? AND m.doc_type <> ?', [id, 'rxpos']);
      return true;
    case 'transfer_receipt':
      final t = db.select('SELECT transfer_id FROM transfer_receipt WHERE id = ?', [id]).firstOrNull?['transfer_id'] as String?;
      if (t != null) {
        _transferOut(db, t, branch, add);
        // The stock that came in is kept under the transfer, so it is found by the transfer's id.
        movements("m.doc_id = ? AND m.kind = 'transfer_in'", [t]);
      }
      return true;
    case 'stock_doc':
      // The first send: a count or a transfer already in this till's stock history.
      if (db.select("SELECT 1 FROM stock_count WHERE id = ? AND status = 'posted'", [id]).isNotEmpty) _countOut(db, id, branch, add);
      if (db.select('SELECT 1 FROM stock_transfer WHERE id = ?', [id]).isNotEmpty) _transferOut(db, id, branch, add);
      return false; // its movements go as any stock document's
  }
  return false;
}

void _shiftOut(AppDatabase db, String id, String branch, void Function(String, String, Map<String, Object?>, int) add) {
  final r = db.select('SELECT s.*, $countedSql AS counted_now, '
      '(SELECT MAX(at) FROM shift_recount WHERE shift_id = s.id) AS recount_at FROM shift s WHERE s.id = ?', [id]);
  if (r.isEmpty) return;
  final s = r.first;
  final closed = s['closed_at'] as int?;
  final counted = s['counted_now'] as int?;
  final expected = s['expected_cash'] as int?;
  final at = [s['opened_at']! as int, ?closed, ?(s['recount_at'] as int?)].reduce(max);
  add('shifts', id, {
    'id': id, 'userId': s['user_id'], 'user': _who(db, s['user_id']), 'branchId': branch, 'openedAt': _iso(s['opened_at']! as int),
    'date': s['day'], 'float': s['opening_float'], 'till': s['till_code'],
    if (closed != null) ...{
      'closedAt': _iso(closed), 'closedBy': _who(db, s['closed_by']), 'counted': counted, 'expected': expected,
      'variance': (counted ?? 0) - (expected ?? 0), 'note': s['note'] ?? '',
    },
    'source': 'RxPos Pro',
  }, at);
}

void _dayOut(AppDatabase db, String day, String branch, void Function(String, String, Map<String, Object?>, int) add) {
  final id = '$branch:$day';
  final c = db.select('SELECT * FROM day_close WHERE day = ?', [day]);
  if (c.isNotEmpty) {
    final r = c.first;
    final snap = DaySnapshot.fromJson(day, (jsonDecode(r['snapshot'] as String? ?? '{}') as Map).cast<String, Object?>());
    add('dayCloses', id, {
      'id': id, 'branchId': branch, 'day': day, 'open': false, 'closedBy': _who(db, r['user_id']), 'closedAt': _iso(r['closed_at']! as int),
      // RxPOS's own figures for a day, from this till's.
      'snapshot': {
        'sales': snap.salesCount, 'total': snap.net, 'byPayment': {for (final e in snap.byMethod.entries) _methodName[e.key] ?? e.key: e.value},
        'refunded': 0, if (snap.returnsCount > 0) 'returns': snap.returnsCount, 'expenses': 0,
        'cash': {'net': snap.cashNet, 'sales': snap.cashSales, 'refunds': snap.cashRefunds, 'returns': 0, 'debts': 0, 'paidIn': snap.paidIn,
          'paidOut': snap.paidOut, 'spent': 0},
      },
      'source': 'RxPos Pro',
    }, r['closed_at']! as int);
    return;
  }
  final o = db.select('SELECT * FROM day_reopen WHERE day = ? ORDER BY at DESC, rowid DESC LIMIT 1', [day]);
  if (o.isEmpty) return;
  final r = o.first;
  // Reopened: RxPOS takes this only from an administrator, as its own reopen.
  add('dayCloses', id, {
    'id': id, 'branchId': branch, 'day': day, 'open': true, 'closedBy': _who(db, r['closed_by']), 'closedAt': _iso(r['closed_at']! as int),
    'reopenedBy': _who(db, r['user_id']), 'reopenedAt': _iso(r['at']! as int), 'reason': r['reason'], 'source': 'RxPos Pro',
  }, r['at']! as int);
}

/// RxPOS keeps one record per prescription; here a waiting one, its dispensing and its refills are separate rows. The
/// record's id is the first of them: the waiting prescription, or the dispensed one when it never waited.
String? _rxRoot(AppDatabase db, String entity, String id) {
  var rid = id;
  if (entity == 'rx_status') {
    rid = db.select('SELECT rx_id FROM rx_status WHERE id = ?', [id]).firstOrNull?['rx_id'] as String? ?? '';
  }
  if (entity == 'rx_pending' || db.select('SELECT 1 FROM rx_pending WHERE id = ?', [rid]).isNotEmpty) return rid;
  for (var i = 0; i < 20; i++) {
    final p = db.select('SELECT refill_of, pending_id FROM prescription WHERE id = ?', [rid]);
    if (p.isEmpty) return null;
    if (p.first['refill_of'] case final String r) {
      rid = r;
      continue;
    }
    return p.first['pending_id'] as String? ?? rid;
  }
  return null;
}

Map<String, Object?>? _rxposPrescription(AppDatabase db, String root) {
  final pending = db.select('SELECT * FROM rx_pending WHERE id = ?', [root]).firstOrNull;
  final dispensed = pending != null
      ? db.select('SELECT p.*, s.customer_id FROM prescription p JOIN sale s ON s.id = p.sale_id WHERE p.pending_id = ? ORDER BY p.at LIMIT 1',
              [root])
          .firstOrNull
      : db.select('SELECT p.*, s.customer_id FROM prescription p JOIN sale s ON s.id = p.sale_id WHERE p.id = ?', [root]).firstOrNull;
  final p = pending ?? dispensed;
  if (p == null) return null;
  final ids = [root, if (dispensed != null && dispensed['id'] != root) dispensed['id']! as String];
  final status = db.select('SELECT status, at FROM rx_status WHERE rx_id IN (${ids.map((_) => '?').join(', ')}) '
      "AND status IN ('completed', 'cancelled') ORDER BY at DESC, rowid DESC LIMIT 1", ids).firstOrNull;
  final refills = dispensed == null
      ? const <Map<String, Object?>>[]
      : db.select('SELECT at FROM prescription WHERE refill_of = ? ORDER BY at', [dispensed['id']]);
  final meds = dispensed != null
      ? [for (final l in db.select('SELECT name, qty FROM sale_line WHERE sale_id = ? ORDER BY line_no', [dispensed['sale_id']])) '${l['name']} × ${l['qty']}']
      : [
          for (final l in db.select('SELECT p.name, l.qty, l.directions FROM rx_pending_line l JOIN product p ON p.id = l.product_id '
              'WHERE l.pending_id = ? ORDER BY l.line_no', [root]))
            '${l['name']} × ${l['qty']}${(l['directions'] as String).isEmpty ? '' : ' (${l['directions']})'}',
        ];
  String dayOfMs(int ms) => dayOf(DateTime.fromMillisecondsSinceEpoch(ms));
  final at = [p['at']! as int, if (dispensed != null) dispensed['at']! as int, if (status != null) status['at']! as int,
    for (final r in refills) r['at']! as int].reduce(max);
  return {
    'id': root, 'customerId': (pending?['customer_id'] ?? dispensed?['customer_id']) ?? '', 'patient': p['patient'],
    'patientId': p['patient_id'] ?? '', 'date': p['issued_on'], 'doctor': p['prescriber'], 'prescriberReg': p['prescriber_reg'] ?? '',
    'facility': p['facility'] ?? '', 'diagnosis': p['diagnosis'] ?? '', 'rxNo': p['rx_no'] ?? '',
    'status': switch (status?['status']) { 'completed' => 'Completed', 'cancelled' => 'Cancelled', _ => dispensed != null ? 'Dispensed' : 'Pending' },
    'refillsAllowed': p['refills_allowed'] ?? 0, 'refillsUsed': refills.length, 'refillDays': p['refill_days'],
    'medications': meds.join('\n'), 'notes': p['note'] ?? '',
    if (dispensed != null) ...{'dispensedOn': dayOfMs(dispensed['at']! as int), 'saleId': dispensed['sale_id']},
    if (refills.isNotEmpty) 'refillDates': [for (final r in refills) dayOfMs(r['at']! as int)],
    'updatedAt': _iso(at), 'source': 'RxPos Pro', '_at': at,
  };
}

void _countOut(AppDatabase db, String id, String branch, void Function(String, String, Map<String, Object?>, int) add) {
  final r = db.select("SELECT * FROM stock_count WHERE id = ? AND status IN ('posted', 'cancelled')", [id]);
  if (r.isEmpty) return;
  final c = r.first;
  final ended = c['ended_at'] as int? ?? c['started_at']! as int;
  final lines = db.select('SELECT l.*, b.batch_no, b.expiry, b.cost, p.name FROM stock_count_line l JOIN batch b ON b.id = l.batch_id '
      'JOIN product p ON p.id = l.product_id WHERE l.count_id = ? ORDER BY p.name, l.at', [id]);
  final byProduct = <String, List<Map<String, Object?>>>{};
  for (final l in lines) {
    byProduct.putIfAbsent(l['product_id']! as String, () => []).add(l);
  }
  var matched = 0, short = 0, over = 0, shortValue = 0, overValue = 0;
  for (final e in byProduct.entries) {
    var diff = 0, value = 0;
    for (final l in e.value) {
      final d = (l['counted']! as int) - (l['system_qty']! as int);
      diff += d;
      value += d * (l['cost']! as int);
    }
    if (diff == 0) {
      matched++;
    } else if (diff < 0) {
      short++;
      shortValue += -value;
    } else {
      over++;
      overValue += value;
    }
    final last = e.value.map((l) => l['at']! as int).reduce(max);
    add('countItems', '$id:${e.key}', {
      'id': '$id:${e.key}', 'countId': id, 'productId': e.key, 'name': e.value.first['name'], 'branchId': branch,
      'lines': [
        for (final l in e.value)
          {'key': l['batch_id'], 'batchId': l['batch_id'], 'batch': l['batch_no'], 'expiry': l['expiry'] ?? '', 'cost': l['cost'],
            'sys': l['system_qty'], 'qty': l['counted'], 'at': _iso(l['at']! as int)},
      ],
      'total': e.value.fold<int>(0, (a, l) => a + (l['counted']! as int)), 'by': _who(db, e.value.last['user_id']), 'at': _iso(last),
    }, last);
  }
  final products = [for (final i in db.select('SELECT product_id FROM stock_count_item WHERE count_id = ?', [id])) i['product_id']];
  final posted = c['status'] == 'posted';
  add('stockCounts', id, {
    'id': id, 'number': c['number'], 'name': c['name'], 'date': _iso(c['started_at']! as int), 'branchId': branch,
    'scope': c['scope'] ?? 'all', 'scopeLabel': c['scope_label'] ?? '', 'productIds': products, 'blind': (c['blind'] as int? ?? 1) == 1,
    'status': c['status'], 'startedBy': _who(db, c['started_by']), 'startedAt': _iso(c['started_at']! as int),
    'postedBy': _who(db, c['ended_by']), 'postedAt': _iso(ended), if (posted) 'postedOn': dayOf(DateTime.fromMillisecondsSinceEpoch(ended)),
    'summary': {'counted': byProduct.length, 'matched': matched, 'short': short, 'over': over, 'net': overValue - shortValue,
      'shortValue': shortValue, 'overValue': overValue},
    'source': 'RxPos Pro',
  }, ended);
}

void _transferOut(AppDatabase db, String id, String branch, void Function(String, String, Map<String, Object?>, int) add) {
  final h = db.select('SELECT * FROM stock_transfer WHERE id = ?', [id]).firstOrNull;
  if (h == null) return;
  final receipt = db.select('SELECT * FROM transfer_receipt WHERE transfer_id = ?', [id]).firstOrNull;
  // Received here: the transfer as RxPOS holds it (it came down from the sender), marked received.
  final kept = db.select("SELECT rec FROM rxpos_record WHERE t = 'transfers' AND id = ? AND deleted = 0", [id]).firstOrNull;
  final items = <String, Map<String, Object?>>{};
  final order = <String>[];
  if (kept != null) {
    for (final i in ((jsonDecode(kept['rec']! as String) as Map)['items'] as List? ?? const [])) {
      final m = (i as Map).cast<String, Object?>();
      order.add(m['productId']! as String);
      items[m['productId']! as String] = m;
    }
  }
  final lines = db.select('SELECT * FROM stock_transfer_line WHERE transfer_id = ? ORDER BY line_no', [id]);
  if (items.isEmpty) {
    // Sent from here: the batches it left are the ones its "transfer out" movements took from.
    final moves = db.select("SELECT product_id, batch_id, -qty AS qty FROM stock_movement WHERE doc_id = ? AND kind = 'transfer_out' ORDER BY rowid", [id]);
    for (final l in lines) {
      final p = l['product_id']! as String;
      final i = items.putIfAbsent(p, () {
        order.add(p);
        return {'productId': p, 'name': l['name'], 'qty': 0, 'alloc': <Map<String, Object?>>[]};
      });
      i['qty'] = (i['qty']! as int) + (l['qty']! as int);
    }
    for (final m in moves) {
      (items[m['product_id']]?['alloc'] as List?)?.add({'batchId': m['batch_id'], 'qty': m['qty']});
    }
  }
  Map<String, Object?> received = const {};
  if (receipt != null) {
    // What arrived of each medicine, found by its id, or by its name where the two tills' lists differ.
    final got = <String, int>{}, byName = <String, int>{};
    for (final r in db.select('SELECT l.product_id, l.name, rl.qty FROM transfer_receipt_line rl JOIN stock_transfer_line l ON l.id = rl.line_id '
        'WHERE rl.receipt_id = ?', [receipt['id']])) {
      got[r['product_id']! as String] = (got[r['product_id']] ?? 0) + (r['qty']! as int);
      byName[r['name']! as String] = (byName[r['name']] ?? 0) + (r['qty']! as int);
    }
    received = {
      'status': receipt['short'] == 1 ? 'Received (short)' : 'Received', 'receivedBy': receipt['user_name'],
      'receivedAt': _iso(receipt['at']! as int),
      'receivedQty': {for (var n = 0; n < order.length; n++) '$n': got[order[n]] ?? byName[items[order[n]]?['name']] ?? 0},
    };
  }
  final at = receipt?['at'] as int? ?? h['at']! as int;
  if (kept != null) {
    add('transfers', id, {...(jsonDecode(kept['rec']! as String) as Map).cast<String, Object?>(), ...received}, at);
    return;
  }
  // This till's own branch goes by the name RxPOS gives it; the others are RxPOS's branches already.
  final here = db.select('SELECT id FROM branch LIMIT 1').firstOrNull?['id'];
  String cloudBranch(Object? b) => b == here ? branch : '$b';
  add('transfers', id, {
    'id': id, 'number': h['number'], 'date': _iso(h['at']! as int), 'fromId': cloudBranch(h['from_branch']),
    'toId': cloudBranch(h['to_branch']), 'status': 'In transit', 'sentBy': h['user_name'], 'note': h['note'] ?? '',
    'items': [for (final p in order) items[p]],
    ...received,
    'source': 'RxPos Pro',
  }, at);
}
