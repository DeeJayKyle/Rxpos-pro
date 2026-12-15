import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../data/catalog.dart';
import '../data/database.dart';
import '../data/vat.dart';

/// The cloud must be reached over https, except a local copy of it on this same computer (for trying it out).
bool safeAddress(String url) {
  final u = url.trim();
  if (u.startsWith('https://')) return true;
  final local = Uri.tryParse(u);
  return local != null && local.scheme == 'http' && (local.host == '127.0.0.1' || local.host == 'localhost');
}

/// Where this till sends its records. The token is shown once when the owner connects the till, and is kept only here.
class CloudSetup {
  const CloudSetup({this.url = '', this.pharmacy = '', this.token = ''});
  final String url;
  final String pharmacy;
  final String token;

  bool get ready => safeAddress(url) && RegExp(r'^[a-z0-9][a-z0-9-]{2,39}$').hasMatch(pharmacy) && token.length >= 20;

  Uri endpoint(String path, [Map<String, String>? query]) {
    final base = Uri.parse(url.endsWith('/') ? url.substring(0, url.length - 1) : url);
    return base.replace(path: '${base.path}/v1/p/$pharmacy$path', queryParameters: query);
  }

  static CloudSetup read(AppDatabase db) {
    String s(String k) => (db.setting(k) as String?) ?? '';
    return CloudSetup(url: s('cloud.url'), pharmacy: s('cloud.pharmacy'), token: s('cloud.token'));
  }

  void save(AppDatabase db) {
    db.setSetting('cloud.url', url.trim());
    db.setSetting('cloud.pharmacy', pharmacy.trim());
    db.setSetting('cloud.token', token.trim());
  }
}

class CloudReply {
  const CloudReply(this.status, this.body);
  final int status;
  final List<int> body;
  bool get ok => status >= 200 && status < 300;
  Map<String, Object?> get json {
    try {
      final v = jsonDecode(utf8.decode(body));
      return v is Map<String, Object?> ? v : const {};
    } on FormatException {
      return const {};
    }
  }

  String get error => (json['error'] as String?) ?? 'The cloud answered $status';
}

class CloudOffline implements Exception {
  CloudOffline(this.message);
  final String message;
  @override
  String toString() => message;
}

/// How the till reaches the cloud. Tests stand in for it.
abstract class CloudTransport {
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body});
}

class HttpCloudTransport implements CloudTransport {
  HttpCloudTransport({this.timeout = const Duration(seconds: 45)});
  /// How long each step of a request may take. 45 seconds, as the RxPOS apps give a sync request (src/sync.ts): a
  /// page of records on a slow line takes longer than a sign-in.
  final Duration timeout;
  HttpClient? _client;

  /// One connection kept open between requests (as a browser does for the RxPOS apps), so a sync every few seconds
  /// doesn't make a new secure connection each time. It closes by itself after a quiet while.
  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 30);

  /// After a failure the next request starts on a fresh connection (a request still under way on the old one finishes).
  void _drop() {
    _client?.close();
    _client = null;
  }

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    final client = _http;
    try {
      final req = await client.openUrl(method, url).timeout(timeout);
      headers.forEach(req.headers.set);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close().timeout(timeout);
      final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout);
      return CloudReply(res.statusCode, bytes);
    } on SocketException {
      _drop();
      throw CloudOffline('No internet connection');
    } on TimeoutException {
      _drop();
      throw CloudOffline('The cloud did not answer in time');
    } on HandshakeException {
      _drop();
      throw CloudOffline('The secure connection to the cloud failed');
    } on HttpException catch (e) {
      _drop();
      throw CloudOffline(e.message);
    }
  }
}

/// Asks the cloud which till [setup]'s token belongs to, such as "K2". Throws [CloudOffline] with the reason in words.
Future<String> tillOfToken(CloudSetup setup, CloudTransport transport) async {
  if (!setup.ready) throw CloudOffline('Fill in the cloud address, pharmacy id and till token');
  final reply = await transport.send('GET', setup.endpoint('/status'), headers: {'authorization': 'Bearer ${setup.token}'});
  if (!reply.ok) throw CloudOffline(CloudSync._why(reply));
  final till = reply.json['till'];
  if (till is! String || till.isEmpty) throw CloudOffline('The cloud did not say which till this token is for');
  return till;
}

class SyncResult {
  const SyncResult({this.sent = 0, this.received = 0, this.applied = 0, this.conflicts = 0, this.error});
  final int sent;
  final int received;
  final int applied;
  final int conflicts;
  final String? error;
  bool get ok => error == null;
}

/// Settings that belong to one till and never come from another till.
bool tillOnlySetting(String key) => isTillOnlySetting(key);

/// Sends this till's change records to the cloud, oldest first, and applies the shared records the other tills saved.
/// A record is marked sent only after the cloud confirms it, so a failure part-way leaves the rest to send next time.
class CloudSync {
  CloudSync(this.db, this.transport);
  final AppDatabase db;
  final CloudTransport transport;
  static const batch = 200;
  bool _running = false;

  int get waiting => db.select('SELECT COUNT(*) AS n FROM change_record WHERE sent_at IS NULL').first['n']! as int;

  DateTime? get lastSync {
    final v = db.setting('cloud.last_sync');
    return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  }

  String? get lastError => db.setting('cloud.last_error') as String?;

  Future<SyncResult> run({DateTime Function() now = DateTime.now}) async {
    final setup = CloudSetup.read(db);
    if (!setup.ready) return const SyncResult(error: 'This till is not connected to the cloud yet');
    if (_running) return const SyncResult(error: 'Already sending');
    _running = true;
    var sent = 0, received = 0, applied = 0, conflicts = 0, skipped = 0;
    final headers = {'authorization': 'Bearer ${setup.token}', 'content-type': 'application/json'};
    try {
      // Send, oldest first, until nothing is waiting.
      while (true) {
        final rows = db.select('SELECT seq, id, payload FROM change_record WHERE sent_at IS NULL ORDER BY seq LIMIT ?', [batch]);
        if (rows.isEmpty) break;
        final body = utf8.encode('{"records":[${rows.map((r) => r['payload']! as String).join(',')}]}');
        final reply = await transport.send('POST', setup.endpoint('/push'), headers: headers, body: body);
        if (!reply.ok) throw CloudOffline(_why(reply));
        final j = reply.json;
        final confirmed = <String>{
          for (final k in const ['accepted', 'duplicates', 'conflicts'])
            for (final id in (j[k] as List<Object?>? ?? const [])) id! as String,
        };
        conflicts += (j['conflicts'] as List<Object?>? ?? const []).length;
        final ids = [for (final r in rows) r['id']! as String];
        if (!ids.every(confirmed.contains)) throw CloudOffline('The cloud did not confirm every record');
        final at = now().millisecondsSinceEpoch;
        db.transaction(() {
          for (final r in rows) {
            db.execute('UPDATE change_record SET sent_at = ? WHERE seq = ? AND sent_at IS NULL', [at, r['seq']]);
          }
        });
        sent += rows.length;
      }
      // Then take what the other tills shared.
      while (true) {
        final after = (db.setting('cloud.pull_after') as int?) ?? 0;
        final reply = await transport.send('GET', setup.endpoint('/pull', {'after': '$after', 'limit': '$batch'}), headers: headers);
        if (!reply.ok) throw CloudOffline(_why(reply));
        final j = reply.json;
        final records = (j['records'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
        final last = (j['last'] as int?) ?? after;
        db.transaction(() {
          for (final r in records) {
            // One record that clashes here (say, a barcode already on another medicine) is set aside, not allowed to
            // stop every record after it.
            try {
              if (db.transaction(() => applyShared(db, r))) applied++;
            } on SqliteException {
              skipped++;
            }
          }
          db.setSetting('cloud.pull_after', last);
        });
        received += records.length;
        if (j['more'] != true || records.isEmpty) break;
      }
      if (skipped > 0) db.setSetting('cloud.skipped', ((db.setting('cloud.skipped') as int?) ?? 0) + skipped);
      db.setSetting('cloud.last_sync', now().millisecondsSinceEpoch);
      db.setSetting('cloud.last_error', null);
      return SyncResult(sent: sent, received: received, applied: applied, conflicts: conflicts);
    } on CloudOffline catch (e) {
      db.setSetting('cloud.last_error', e.message);
      return SyncResult(sent: sent, received: received, applied: applied, conflicts: conflicts, error: e.message);
    } finally {
      _running = false;
    }
  }

  static String _why(CloudReply r) => switch (r.status) {
        401 => 'This till is not connected: ask the owner for a new token',
        403 => 'The cloud refused records from this till',
        413 => 'Too much to send at once',
        _ => r.error,
      };
}

/// Applies one shared record from another till: medicines, customers, suppliers, insurers, staff and settings. The newer change wins.
/// Returns true when it changed something here.
bool applyShared(AppDatabase db, Map<String, Object?> record) {
  final data = record['data'];
  if (data is! Map<String, Object?>) return false;
  switch (record['entity']) {
    case 'setting':
      final key = data['key'];
      if (key is! String || tillOnlySetting(key)) return false;
      final at = (data['updatedAt'] as int?) ?? (record['at'] as int? ?? 0);
      final had = db.select('SELECT updated_at FROM setting WHERE key = ?', [key]);
      if (had.isNotEmpty && (had.first['updated_at'] as int? ?? 0) > at) return false;
      db.execute(
        'INSERT INTO setting (key, value, updated_at) VALUES (?, ?, ?) '
        'ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
        [key, jsonEncode(data['value']), at],
      );
      if (key.startsWith('vat.')) Vat(db).refresh();
      return true;
    case 'product':
      if (!_upsert(db, 'product', data, skip: const {})) return false;
      final packs = data['packs'];
      if (packs is List) {
        savePacks(db, data['id']! as String, [
          for (final k in packs)
            if (k is Map && k['name'] is String && k['size'] is int && (k['size'] as int) >= 2)
              Pack(k['name'] as String, k['size'] as int, retailPrice: k['retailPrice'] as int?, wholesalePrice: k['wholesalePrice'] as int?),
        ]);
      }
      final kit = data['kit'];
      if (kit is Map<String, Object?> && kit['product_id'] == data['id']) {
        db.execute(
            'INSERT INTO kit (product_id, color, warning, ack, fixed_price, fixed_wholesale, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?) '
            'ON CONFLICT (product_id) DO UPDATE SET color = excluded.color, warning = excluded.warning, ack = excluded.ack, '
            'fixed_price = excluded.fixed_price, fixed_wholesale = excluded.fixed_wholesale, updated_at = excluded.updated_at '
            'WHERE excluded.updated_at >= kit.updated_at',
            [data['id'], kit['color'] ?? 0, kit['warning'] ?? '', kit['ack'] ?? 0, kit['fixed_price'], kit['fixed_wholesale'],
              kit['updated_at'] ?? 0]);
        final items = data['kitItems'];
        if (items is List) {
          db.execute('DELETE FROM kit_item WHERE kit_id = ?', [data['id']]);
          for (final it in items) {
            if (it is Map<String, Object?> && it['kit_id'] == data['id']) _upsert(db, 'kit_item', it, skip: const {});
          }
        }
      }
      return true;
    case 'customer':
      return _upsert(db, 'customer', data, skip: const {});
    case 'supplier':
      return _upsert(db, 'supplier', data, skip: const {});
    case 'insurer':
      if (!_upsert(db, 'insurer', data, skip: const {})) return false;
      final schemes = data['schemes'];
      if (schemes is List) {
        for (final sc in schemes) {
          if (sc is Map<String, Object?> && sc['insurer_id'] == data['id']) _upsert(db, 'insurer_scheme', sc, skip: const {});
        }
      }
      return true;
    case 'user':
      // Wrong tries and lock-outs stay with the till where they happened.
      return _upsert(db, 'app_user', data, skip: const {'pin_failures', 'locked_until'});
  }
  return false;
}

bool _upsert(AppDatabase db, String table, Map<String, Object?> data, {required Set<String> skip}) {
  final id = data['id'];
  if (id is! String) return false;
  final columns = {for (final r in db.select('PRAGMA table_info($table)')) r['name']! as String};
  final values = <String, Object?>{
    for (final e in data.entries)
      if (columns.contains(e.key) && !skip.contains(e.key) && (e.value == null || e.value is num || e.value is String)) e.key: e.value,
  };
  final at = values['updated_at'] as int? ?? 0;
  final had = db.select('SELECT ${columns.contains('updated_at') ? 'updated_at' : '0 AS updated_at'} FROM $table WHERE id = ?', [id]);
  if (had.isNotEmpty && (had.first['updated_at'] as int? ?? 0) > at) return false;
  final names = values.keys.toList();
  db.execute(
    'INSERT INTO $table (${names.join(', ')}) VALUES (${List.filled(names.length, '?').join(', ')}) '
    'ON CONFLICT (id) DO UPDATE SET ${names.where((n) => n != 'id').map((n) => '$n = excluded.$n').join(', ')}',
    [for (final n in names) values[n]],
  );
  return true;
}
