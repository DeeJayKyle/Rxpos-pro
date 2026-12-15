// The rest of what the pharmacy's other tills keep in the cloud (docs/HANDOFF.md, batch 51), put into RxPos Pro's own
// pages: storage readings, calendar events, customers turned away, notes, the audit log, insurers, formulations,
// prescriptions, stock counts, transfers, branches, purchase orders, payroll and HR, report emails, sale checks and
// EFRIS receipts. Matched against RxPOS's src/ (read only). Everything also stays in rxpos_record, as batch 48 keeps it.
part of 'rxpos_link.dart';

/// A record of one of these kinds came from the cloud. True when something here changed.
bool _applyRxposMore(AppDatabase db, String t, String id, Map<String, Object?> rec, int at, String branch) {
  switch (t) {
    case 'tempLogs':
      return _tempLog(db, id, rec, at, branch);
    case 'events':
      return _calendarEvent(db, id, rec, at);
    case 'missedSales':
      return _missedSale(db, id, rec, at, branch);
    case 'notes':
      return _notePage(db, id, rec, at);
    case 'audit':
      return _auditEntry(db, id, rec, at);
    case 'insurers':
      return _insurer(db, id, rec, at);
    case 'formulations':
      return _formulation(db, rec);
    case 'branches':
      return _otherBranch(db, id, rec, at, branch);
    case 'purchaseOrders':
      return _purchaseOrder(db, id, rec, at, branch);
    case 'employees':
      return _staffMember(db, id, rec, at);
    case 'attendance':
      return _attendance(db, id, rec, at);
  }
  return false;
}

/// A record of one of these kinds was deleted at another till.
bool _rxposMoreGone(AppDatabase db, String t, String id, int at) {
  switch (t) {
    case 'events':
      return _changed(db, 'UPDATE calendar_event SET deleted = 1, updated_at = ? WHERE id = ? AND deleted = 0', [at, id]) > 0;
    case 'notes':
      return _changed(db, 'UPDATE note_page SET deleted = 1, updated_at = ? WHERE id = ? AND deleted = 0', [at, id]) > 0;
    case 'branches':
      return _changed(db, 'UPDATE other_branch SET active = 0, updated_at = ? WHERE id = ? AND active = 1', [at, id]) > 0;
    case 'purchaseOrders':
      _ensureLinkUser(db);
      return _changed(db,
              "UPDATE purchase_order SET status = 'deleted', deleted_at = ?, deleted_by = ?, updated_at = ? WHERE id = ? AND status IN ('requested', 'draft', 'sent')",
              [at, rxposUserId, at, id]) >
          0;
    case 'insurers':
      return _changed(db, 'UPDATE insurer SET archived = 1, updated_at = ? WHERE id = ? AND archived = 0', [at, id]) > 0;
    case 'employees':
      return _changed(db, 'UPDATE staff_member SET active = 0, updated_at = ? WHERE id = ? AND active = 1', [at, id]) > 0;
    case 'tempLogs':
      // A reading is never removed here; one deleted there is struck out, as this till strikes its own.
      return _changed(db, 
              "UPDATE storage_reading SET struck_at = ?, struck_by = ?, struck_why = 'Deleted at another till' WHERE id = ? AND struck_at IS NULL",
              [at, rxposUserId, id]) >
          0;
  }
  return false;
}

/// Runs [sql] and says how many rows it changed.
int _changed(AppDatabase db, String sql, List<Object?> params) {
  db.execute(sql, params);
  return db.db.updatedRows;
}

String _cut(String s, int max) => s.length > max ? s.substring(0, max) : s;

/// "by Amina" when the other till said who.
String _byWho(Map<String, Object?> rec, [String key = 'by']) => _str(rec[key]).trim().isEmpty ? '' : ' by ${_str(rec[key]).trim()}';

bool _tempLog(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if ((_str(rec['branchId']).isEmpty ? 'main' : _str(rec['branchId'])) != branch) return false;
  if (db.select('SELECT 1 FROM storage_reading WHERE id = ?', [id]).isNotEmpty) return false;
  final place = _str(rec['place']).toLowerCase();
  final temp = rec['temp'];
  if (!storagePlaces.contains(place) || temp is! num) return false;
  final tenths = (temp * 10).round();
  if (tenths < -400 || tenths > 700) return false;
  final h = rec['humidity'];
  final humidity = h is num && h >= 0 && h <= 100 ? h.round() : null;
  final when = _ms(rec['at'], at);
  _ensureLinkUser(db);
  final ok = StorageLimits.read(db).inRange(place, tenths, humidity);
  db.execute(
      'INSERT INTO storage_reading (id, branch_id, place, temp_tenths, humidity, in_range, note, at, day, user_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, branch, place, tenths, humidity, ok ? 1 : 0, _cut('At another till${_byWho(rec)}${_str(rec['note']).trim().isEmpty ? '' : ': ${_str(rec['note']).trim()}'}', 200),
        when, dayOf(DateTime.fromMillisecondsSinceEpoch(when)), rxposUserId]);
  return true;
}

final _hhmm = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

bool _calendarEvent(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final title = _cut(_str(rec['title']).trim(), 120);
  final day = _str(rec['date']);
  if (title.isEmpty || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) || !_newer(db, 'calendar_event', id, at)) return false;
  final start = _hhmm.hasMatch(_str(rec['time'])) ? _str(rec['time']) : null;
  final end = start != null && _hhmm.hasMatch(_str(rec['endTime'])) ? _str(rec['endTime']) : null;
  final repeat = const ['daily', 'weekly', 'monthly', 'yearly'].contains(rec['repeat']) ? rec['repeat']! as String : 'none';
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO calendar_event (id, title, day, start_time, end_time, repeat, notes, created_by, deleted, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?) ON CONFLICT (id) DO UPDATE SET title = excluded.title, day = excluded.day, '
      'start_time = excluded.start_time, end_time = excluded.end_time, repeat = excluded.repeat, notes = excluded.notes, '
      'deleted = 0, updated_at = excluded.updated_at',
      [id, title, day, start, end, repeat, _cut(_str(rec['notes']), 1000), rxposUserId, at]);
  return true;
}

bool _missedSale(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if ((_str(rec['branchId']).isEmpty ? 'main' : _str(rec['branchId'])) != branch || rec['deleted'] == true) return false;
  if (db.select('SELECT 1 FROM missed_sale WHERE id = ?', [id]).isNotEmpty) return false;
  final pid = _str(rec['productId']);
  final known = pid.isNotEmpty ? db.select('SELECT name FROM product WHERE id = ?', [pid]).toList() : const <Map<String, Object?>>[];
  final name = _cut((_str(rec['name']).trim().isNotEmpty ? _str(rec['name']).trim() : known.isEmpty ? '' : known.first['name']! as String), 120);
  if (name.isEmpty) return false;
  final qty = _int(rec['qty']) < 1 ? 1 : _int(rec['qty']);
  final when = _ms(rec['date'], at);
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO missed_sale (id, at, day, user_id, product_id, name, qty, reason) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [id, when, dayOf(DateTime.fromMillisecondsSinceEpoch(when)), rxposUserId, known.isEmpty ? null : pid, name, qty,
        known.isEmpty ? 'not_stocked' : 'out']);
  return true;
}

bool _notePage(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (!_newer(db, 'note_page', id, at)) return false;
  final parent = _str(rec['parentId']);
  final parentHere = parent.isNotEmpty && parent != id && db.select('SELECT 1 FROM note_page WHERE id = ?', [parent]).isNotEmpty;
  final blocks = [
    if (rec['blocks'] is List)
      for (final b in rec['blocks']! as List)
        if (b is Map && b['id'] is String) NoteBlock.fromJson(b)!.toJson(),
  ];
  var json = jsonEncode(blocks);
  if (json.length > 200000) json = '[]';
  final icon = pageIcons.contains(rec['icon']) ? rec['icon']! as String : _noteIconOf(rec['icon']) ?? 'page';
  final cover = pageCovers.contains(rec['cover']) ? rec['cover']! as String : '';
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO note_page (id, parent_id, title, icon, cover, blocks, position, created_by, deleted, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?) ON CONFLICT (id) DO UPDATE SET parent_id = excluded.parent_id, title = excluded.title, '
      'icon = excluded.icon, cover = excluded.cover, blocks = excluded.blocks, position = excluded.position, deleted = 0, '
      'updated_at = excluded.updated_at',
      [id, parentHere ? parent : null, _cut(_str(rec['title']), 120), icon, cover, json, _int(rec['position']), rxposUserId, at]);
  return true;
}

bool _auditEntry(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (db.select('SELECT 1 FROM audit_log WHERE id = ?', [id]).isNotEmpty) return false;
  final action = _str(rec['action']).trim();
  if (action.isEmpty) return false;
  final when = _ms(rec['date'], at);
  final details = _str(rec['details']).trim();
  db.execute(
      "INSERT INTO audit_log (id, at, day, user_id, action, entity, entity_id, summary, detail) VALUES (?, ?, ?, NULL, 'other_till', '', '', ?, ?)",
      [id, when, dayOf(DateTime.fromMillisecondsSinceEpoch(when)),
        _cut('$action${details.isEmpty ? '' : ': $details'} (at another till${_byWho(rec, 'user')})', 500),
        jsonEncode({'action': action, 'details': details, 'user': _str(rec['user']), 'branchId': _str(rec['branchId'])})]);
  return true;
}

/// An insurer and its schemes, as RxPOS keeps them on one record. A scheme left off the record is archived here.
bool _insurer(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final name = _cut(_str(rec['name']).trim(), 80);
  if (name.isEmpty || !_newer(db, 'insurer', id, at)) return false;
  // The same name on an insurer of this till's own: theirs is kept, so the two are never mixed up.
  if (db.select('SELECT 1 FROM insurer WHERE lower(trim(name)) = lower(?) AND id <> ?', [name, id]).isNotEmpty) return false;
  db.execute(
      'INSERT INTO insurer (id, name, phone, email, archived, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, email = excluded.email, archived = excluded.archived, '
      'updated_at = excluded.updated_at',
      [id, name, _cut(_str(rec['phone']), 40), _cut(_str(rec['email']), 120), rec['archived'] == true ? 1 : 0, at, at]);
  final kept = <String>{};
  for (final s in rec['schemes'] is List ? rec['schemes']! as List : const []) {
    if (s is! Map || _str(s['id']).isEmpty || _str(s['name']).trim().isEmpty) continue;
    final sid = _str(s['id']);
    final sname = _cut(_str(s['name']).trim(), 80);
    if (db.select('SELECT 1 FROM insurer_scheme WHERE insurer_id = ? AND lower(trim(name)) = lower(?) AND id <> ?', [id, sname, sid]).isNotEmpty) continue;
    if (db.select('SELECT 1 FROM insurer_scheme WHERE id = ? AND insurer_id <> ?', [sid, id]).isNotEmpty) continue;
    final pct = s['copayPct'] is num ? (s['copayPct']! as num).clamp(0, 100) : 0;
    db.execute(
        'INSERT INTO insurer_scheme (id, insurer_id, name, copay_bp, copay_fixed, cover_limit, archived, updated_at) VALUES (?, ?, ?, ?, ?, ?, 0, ?) '
        'ON CONFLICT (id) DO UPDATE SET name = excluded.name, copay_bp = excluded.copay_bp, copay_fixed = excluded.copay_fixed, '
        'cover_limit = excluded.cover_limit, archived = 0, updated_at = excluded.updated_at',
        [sid, id, sname, (pct * 100).round(), _int(s['copayFixed']).clamp(0, 1 << 40), _int(s['limit']).clamp(0, 1 << 40), at]);
    kept.add(sid);
  }
  db.execute(
      'UPDATE insurer_scheme SET archived = 1, updated_at = ? WHERE insurer_id = ? AND archived = 0 '
      'AND id NOT IN (SELECT value FROM json_each(?))',
      [at, id, jsonEncode(kept.toList())]);
  return true;
}

/// A form a medicine can take (Tablets, Syrup...) added at another till: listed here too.
bool _formulation(AppDatabase db, Map<String, Object?> rec) {
  final name = _cut(_str(rec['name']).trim(), 40);
  if (name.isEmpty) return false;
  final own = switch (db.setting('stock.formulations')) {
    final Map<String, Object?> m => {...m},
    _ => <String, Object?>{},
  };
  if (own.keys.any((k) => k.toLowerCase() == name.toLowerCase())) return false;
  own[name] = _cut(_str(rec['description']), 120);
  db.setSetting('stock.formulations', own);
  return true;
}

/// Another branch of the pharmacy, for transfers and All Branches.
bool _otherBranch(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  final name = _cut(_str(rec['name']).trim(), 80);
  if (id == branch || name.isEmpty || !_newer(db, 'other_branch', id, at)) return false;
  db.execute(
      'INSERT INTO other_branch (id, name, till_code, active, updated_at) VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET name = excluded.name, active = excluded.active, updated_at = excluded.updated_at',
      [id, name, _cut(_str(rec['code']), 8), rec['active'] == false || rec['archived'] == true ? 0 : 1, at]);
  return true;
}

/// A purchase order or stock request made at another till of this branch. One received there shows as sent here,
/// with a note: its delivery is at that till.
bool _purchaseOrder(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if ((_str(rec['branchId']).isEmpty ? 'main' : _str(rec['branchId'])) != branch) return false;
  final supplier = _str(rec['supplierId']);
  if (supplier.isEmpty || db.select('SELECT 1 FROM supplier WHERE id = ?', [supplier]).isEmpty) return false;
  final had = db.select('SELECT status, updated_at FROM purchase_order WHERE id = ?', [id]);
  if (had.isNotEmpty && ((had.first['updated_at']! as int) > at || const ['received', 'deleted'].contains(had.first['status']))) return false;
  final number = _cut(_str(rec['number']).isEmpty ? 'CLOUD-${_cut(id, 12)}' : _str(rec['number']), 40);
  if (db.select('SELECT 1 FROM purchase_order WHERE number = ? AND id <> ?', [number, id]).isNotEmpty) return false;
  const steps = ['requested', 'draft', 'sent'];
  var status = switch (_str(rec['status']).toLowerCase()) {
    'requested' => 'requested',
    'draft' => 'draft',
    _ => 'sent', // sent, or received at that till
  };
  // An order only moves forward here, one step at a time.
  final was = had.isEmpty ? null : had.first['status']! as String;
  if (was != null && steps.indexOf(was) > steps.indexOf(status)) status = was;
  final lines = <List<Object?>>[];
  final seen = <String>{};
  for (final l in rec['items'] is List ? rec['items']! as List : const []) {
    if (l is! Map) continue;
    final pid = _str(l['productId']);
    final qty = _int(l['qty']);
    if (pid.isEmpty || qty < 1 || qty > 10000000 || !seen.add(pid) || !_hasProduct(db, pid, {'productName': l['name']})) continue;
    final cost = l['cost'] is num ? (l['cost']! as num).round() : null;
    lines.add([pid, qty, cost != null && cost >= 0 ? cost : null]);
  }
  if (lines.isEmpty) return false;
  final when = _ms(rec['date'], at);
  _ensureLinkUser(db);
  final received = _str(rec['status']).toLowerCase() == 'received';
  final note = _cut(
      'Made at another till${_byWho(rec, 'createdBy')}${received ? '; received there' : ''}${_str(rec['note']).trim().isEmpty ? '' : ': ${_str(rec['note']).trim()}'}',
      200);
  // Lines change only while the order is still requested or a draft, so a sent order is written as a draft first.
  final first = status == 'sent' ? (was == 'sent' ? 'sent' : 'draft') : status;
  if (was == 'requested' && first == 'draft') {
    db.execute("UPDATE purchase_order SET status = 'draft', updated_at = ? WHERE id = ?", [at, id]);
  }
  db.execute(
      'INSERT INTO purchase_order (id, number, supplier_id, status, created_at, created_by, note, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET status = excluded.status, note = excluded.note, updated_at = excluded.updated_at',
      [id, number, supplier, first, when, rxposUserId, note, at]);
  if (first != 'sent') {
    db.execute('DELETE FROM purchase_order_line WHERE order_id = ?', [id]);
    for (var i = 0; i < lines.length; i++) {
      db.execute('INSERT INTO purchase_order_line (id, order_id, line_no, product_id, qty, unit_cost) VALUES (?, ?, ?, ?, ?, ?)',
          ['$id-${i + 1}', id, i + 1, ...lines[i]]);
    }
  }
  if (status == 'sent' && was != 'sent') {
    db.execute("UPDATE purchase_order SET status = 'sent', sent_at = ?, sent_by = ?, updated_at = ? WHERE id = ?", [at, rxposUserId, at, id]);
  }
  return true;
}

/// A member of staff on Payroll & HR, kept on another till.
bool _staffMember(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final name = _cut(_str(rec['name']).trim(), 80);
  if (name.isEmpty || !_newer(db, 'staff_member', id, at)) return false;
  final started = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(_str(rec['startDate']))?.group(0);
  final paid = switch (_str(rec['paymentMethod']).toLowerCase()) {
    'bank' || 'bank transfer' => 'bank',
    'mobile money' || 'mobile_money' || 'momo' => 'mobile_money',
    'cheque' => 'cheque',
    _ => 'cash',
  };
  int money(Object? v) => v is num && v > 0 ? v.round() : 0;
  db.execute(
      'INSERT INTO staff_member (id, name, job, phone, started, basic, allowances, overtime_rate, paye, nssf, nssf_no, tin, paid_by, pay_to, active, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET name = excluded.name, job = excluded.job, '
      'phone = excluded.phone, started = excluded.started, basic = excluded.basic, allowances = excluded.allowances, '
      'overtime_rate = excluded.overtime_rate, paye = excluded.paye, nssf = excluded.nssf, nssf_no = excluded.nssf_no, tin = excluded.tin, '
      'paid_by = excluded.paid_by, pay_to = excluded.pay_to, active = excluded.active, updated_at = excluded.updated_at',
      [id, name, _cut(_str(rec['jobTitle']), 60), _cut(_str(rec['phone']), 30), started, money(rec['basicSalary']), money(rec['allowances']),
        money(rec['overtimeRate']), rec['paye'] == false ? 0 : 1, rec['nssf'] == false ? 0 : 1, _cut(_str(rec['nssfNo']), 30),
        _cut(_str(rec['tin']), 30), paid, _cut(_str(rec['accountNo'] ?? rec['account'] ?? rec['payTo']), 60), rec['active'] == false ? 0 : 1, at]);
  return true;
}

/// A day's attendance for a member of staff, marked on another till.
bool _attendance(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final staff = _str(rec['employeeId']);
  final day = _str(rec['date']);
  final status = _str(rec['status']);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) || !const ['present', 'absent', 'leave', 'sick', 'off'].contains(status)) return false;
  if (db.select('SELECT 1 FROM staff_member WHERE id = ?', [staff]).isEmpty) return false;
  // A month already paid is closed: its attendance stays as it was paid.
  if (db.select("SELECT 1 FROM payroll_run WHERE month = ? AND status = 'paid'", [day.substring(0, 7)]).isNotEmpty) return false;
  final had = db.select('SELECT updated_at FROM attendance WHERE staff_id = ? AND day = ?', [staff, day]);
  if (had.isNotEmpty && (had.first['updated_at']! as int) > at) return false;
  final ot = rec['overtimeHours'] is num ? (rec['overtimeHours']! as num).toDouble().clamp(0, 24) : 0.0;
  db.execute(
      'INSERT INTO attendance (id, staff_id, day, status, overtime_hours, updated_at) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (staff_id, day) DO UPDATE SET status = excluded.status, overtime_hours = excluded.overtime_hours, updated_at = excluded.updated_at',
      [id, staff, day, status, ot, at]);
  return true;
}
