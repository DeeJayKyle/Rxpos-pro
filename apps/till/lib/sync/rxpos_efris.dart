import 'dart:convert';

import '../data/database.dart';
import 'cloud.dart';
import 'rxpos_link.dart';

// URA EFRIS fiscal receipts, as the RxPOS apps get them (RxPOS src/efris.ts, src/efrisqueue.tsx, worker/efris.ts).
//
// The pharmacy's EFRIS keys (TIN, device number, private key) live in the RxPOS cloud only, never on a till. A till
// asks the cloud to fiscalise a sale once the sale has synced; the cloud builds the invoice from the synced sale, sends
// it to URA and keeps the answer as a 'fiscal' record under the sale's id, which comes down to every till. A refund
// of the whole sale (a void here) or a return of part of it is a credit note, asked for the same way.
//
// EFRIS is switched on in the RxPOS apps (Settings, URA EFRIS: efrisOn and efrisFrom), which this till reads from the
// pharmacy's settings record. Nothing here holds a key or talks to URA.

/// The pharmacy's EFRIS switch, from the settings the RxPOS apps keep.
class EfrisSettings {
  const EfrisSettings({this.on = false, this.from});
  final bool on;
  final DateTime? from;

  static EfrisSettings read(AppDatabase db) {
    final r = db.select("SELECT rec FROM rxpos_record WHERE t = 'settings' AND deleted = 0 ORDER BY at DESC LIMIT 1");
    if (r.isEmpty) return const EfrisSettings();
    Object? rec;
    try {
      rec = jsonDecode(r.first['rec']! as String);
    } on FormatException {
      return const EfrisSettings();
    }
    if (rec is! Map) return const EfrisSettings();
    return EfrisSettings(on: rec['efrisOn'] == true, from: DateTime.tryParse('${rec['efrisFrom'] ?? ''}'));
  }
}

/// A sale's fiscal record as the cloud keeps it (id: the sale's id, or a return's for the credit note of a part).
Map<String, Object?>? fiscalOf(AppDatabase db, String id) {
  final r = db.select("SELECT rec FROM rxpos_record WHERE t = 'fiscal' AND id = ? AND deleted = 0", [id]);
  if (r.isEmpty) return null;
  try {
    final v = jsonDecode(r.first['rec']! as String);
    return v is Map ? v.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  }
}

/// The lines EFRIS adds to a receipt, word for word as the RxPOS apps print them (fiscalText in RxPOS src/efris.ts).
List<String> fiscalText(Map<String, Object?>? f) {
  if (f == null) return const [];
  String s(Object? v) => v == null ? '' : '$v';
  if (f['kind'] == 'credit') {
    final cn = f['creditNote'] is Map ? (f['creditNote']! as Map).cast<String, Object?>() : const <String, Object?>{};
    return [
      'Credit note for FDN ${s(f['oriFdn'])}',
      if (s(cn['fdn']).isNotEmpty)
        'Credit note FDN: ${s(cn['fdn'])}'
      else if (cn['status'] == 'pending')
        'Waiting for URA approval'
      else if (cn['status'] == 'failed')
        'Not sent to URA: ${s(cn['error'])}'
      else
        'URA: ${s(cn['status'])}',
    ];
  }
  if (f['status'] != 'issued') return const ['Fiscal receipt pending (URA EFRIS)'];
  final cn = f['creditNote'] is Map ? (f['creditNote']! as Map).cast<String, Object?>() : const <String, Object?>{};
  return [
    'FDN: ${s(f['fdn'])}',
    'Verification code: ${s(f['code'])}',
    if (s(f['deviceNo']).isNotEmpty) 'Device no: ${s(f['deviceNo'])}',
    if (s(cn['fdn']).isNotEmpty) 'Credit note FDN: ${s(cn['fdn'])}',
  ];
}

/// The cloud has not got this sale yet: it is fiscalised once the sale has synced.
class NotSyncedYet implements Exception {
  const NotSyncedYet();
}

class EfrisQueue {
  EfrisQueue(this.db, this.transport);
  final AppDatabase db;
  final CloudTransport transport;

  static const every = Duration(seconds: 60);
  static const _retryAfter = Duration(hours: 6);
  static const _checkAfter = Duration(minutes: 15);

  bool get on => EfrisSettings.read(db).on && RxposAccount.read(db).ready;

  DateTime? _time(Object? v) => DateTime.tryParse('${v ?? ''}');

  bool _retryDue(Map<String, Object?>? x, DateTime now, String field) {
    final t = _time(x?[field]);
    return t == null || now.difference(t) > _retryAfter;
  }

  /// This till's sales still needing a fiscal receipt: from when EFRIS was switched on, the last 30 days, never failed
  /// in the last six hours (URA refusing a receipt is tried again after that).
  List<String> unfiscalised(DateTime now) {
    final s = EfrisSettings.read(db);
    if (!s.on) return const [];
    var from = now.subtract(const Duration(days: 30));
    if (s.from != null && s.from!.isAfter(from)) from = s.from!;
    return [
      for (final r in db.select('SELECT id FROM sale WHERE at >= ? ORDER BY at', [from.millisecondsSinceEpoch]))
        if (fiscalOf(db, r['id']! as String) case final f
            when f == null || (f['status'] == 'failed' && _retryDue(f, now, 'lastTry')))
          r['id']! as String,
    ];
  }

  /// Credit notes to ask for (a voided sale with a fiscal receipt, a return from one) and ones waiting for URA's
  /// approval that are due a check (every 15 minutes).
  ({List<String> apply, List<String> check}) creditsToDo(DateTime now) {
    final apply = <String>[], check = <String>[];
    if (!EfrisSettings.read(db).on) return (apply: apply, check: check);
    bool due(Map<String, Object?> cn) {
      final t = _time(cn['checked']) ?? _time(cn['at']);
      return cn['status'] == 'pending' && (t == null || now.difference(t) > _checkAfter);
    }

    void sort(String id, Map<String, Object?>? f) {
      final cn = f?['creditNote'] is Map ? (f!['creditNote']! as Map).cast<String, Object?>() : null;
      if (cn == null || (cn['status'] == 'failed' && _retryDue(cn, now, 'lastTry'))) {
        apply.add(id);
      } else if (due(cn)) {
        check.add(id);
      }
    }

    // A return of part of a sale is its own credit note under the return's id; a void is the whole sale's.
    for (final r in db.select('SELECT x.id, x.sale_id FROM sale_return x WHERE NOT EXISTS '
        '(SELECT 1 FROM sale_void v WHERE v.return_id = x.id) ORDER BY x.at')) {
      if (fiscalOf(db, r['sale_id']! as String)?['status'] != 'issued') continue;
      sort(r['id']! as String, fiscalOf(db, r['id']! as String));
    }
    for (final r in db.select('SELECT sale_id FROM sale_void ORDER BY at')) {
      final f = fiscalOf(db, r['sale_id']! as String);
      if (f?['status'] != 'issued') continue;
      sort(r['sale_id']! as String, f);
    }
    return (apply: apply, check: check);
  }

  /// Asks the cloud for one sale's fiscal receipt (or credit note) and keeps the answer here at once, so the receipt
  /// can carry it before the next sync brings it down. Throws [NotSyncedYet] when the sale has not reached the cloud,
  /// [CloudOffline] when the cloud or URA cannot be reached now.
  Future<Map<String, Object?>?> ask(String path, String id) async {
    final account = RxposAccount.read(db);
    if (!account.ready) throw CloudOffline('This till is not linked');
    final reply = await transport.send('POST', account.endpoint(path),
        headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
        body: utf8.encode(jsonEncode({'id': id})));
    final j = reply.json;
    if (reply.status == 409 && j['pending'] == true) throw const NotSyncedYet();
    if (!reply.ok) throw CloudOffline(reply.error);
    final f = j['fiscal'];
    if (f is! Map) return null;
    final rec = f.cast<String, Object?>();
    // Kept as the cloud sent it; the copy that comes down with the next sync replaces it.
    db.execute(
        "INSERT INTO rxpos_record (t, id, rec, at, deleted) VALUES ('fiscal', ?, ?, 0, 0) "
        'ON CONFLICT (t, id) DO UPDATE SET rec = excluded.rec, deleted = 0',
        [id, jsonEncode(rec)]);
    return rec;
  }

  Future<Map<String, Object?>?> sale(String id) => ask('/api/efris/sale', id);

  /// One pass, as the RxPOS apps run it: up to ten sales, then credit notes. Stops at the first sign the cloud or URA
  /// cannot be reached; the next pass tries again. Returns how many fiscal records changed.
  Future<int> run({DateTime? now}) async {
    if (!on) return 0;
    final t = now ?? DateTime.now();
    var changed = 0;
    Future<bool> each(List<String> ids, String path) async {
      for (final id in ids.take(10)) {
        try {
          if (await ask(path, id) != null) changed++;
        } on NotSyncedYet {
          continue; // that sale syncs first
        } on CloudOffline {
          return false;
        }
      }
      return true;
    }

    if (!await each(unfiscalised(t), '/api/efris/sale')) return changed;
    final c = creditsToDo(t);
    if (await each(c.apply, '/api/efris/refund')) await each(c.check, '/api/efris/credit');
    return changed;
  }
}
