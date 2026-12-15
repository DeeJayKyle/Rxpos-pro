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
  final known = pid.isNotEmpty ? db.select('SELECT name FROM product WHERE id = ?', [pid]).toList() : const [];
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
  final icon = pageIcons.contains(rec['icon']) ? rec['icon']! as String : 'page';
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
