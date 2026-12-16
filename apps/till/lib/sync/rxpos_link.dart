import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../core/clock.dart';
import '../core/money.dart' show shillings, PayMethod;
import '../data/database.dart';
import '../data/catalog.dart';
import '../data/loyalty.dart' show normaliseVoucherCode;
import '../data/notes.dart' show NoteBlock, pageCovers, pageIcons;
import '../data/storage_log.dart' show StorageLimits, storagePlaces;
import '../data/shifts.dart' show DaySnapshot, countedSql;
import '../data/standard_catalogue.dart';
import '../data/vat.dart';
import '../state/cart.dart';
import 'cloud.dart';
import 'rxpos_accounts.dart' show applyRxposUser, refreshRxposRole;

part 'rxpos_money.dart';
part 'rxpos_more.dart';
part 'rxpos_out.dart';
part 'rxpos_share.dart';

/// The link to the RxPOS cloud, so RxPos Pro and the RxPOS apps (Windows, Android, web) work on one pharmacy.
///
/// It speaks the RxPOS apps' own sync (protocol 2: `POST /api/sync`, each change applied once by its op id, pulled by
/// the cloud's cursor) and changes nothing in RxPOS. What goes up: medicines, batches, every stock movement, sales
/// (with their lines, payments and insurer), returns as credit notes, voids as refunded sales, clients and suppliers.
/// What comes down from the RxPOS apps: medicines, batches, stock movements, clients and suppliers, so stock and prices
/// agree in both. RxPOS sales stay in RxPOS's reports; their stock movements are what this till takes.
/// People come down from RxPOS (their accounts are made there) and sign in here with them (rxpos_accounts.dart); none
/// go up. The link sends with the pass of the person who signed in here and may do most.
/// The address the RxPOS apps use for their cloud.
const rxposLiveAddress = 'https://rxposug.com';

/// The RxPOS cloud server itself. The website addresses only forward /api requests to it, so the sync talks to the
/// server directly, as the RxPOS apps' sync does (RxPOS src/sync.ts apiBase): one hop less on every round.
const rxposServerAddress = 'https://api.rxposug.com';
const _rxposWebsites = {'https://rxposug.com', 'https://www.rxposug.com'};

class RxposAccount {
  const RxposAccount({this.url = '', this.pharmacy = '', this.email = '', this.token = '', this.name = '', this.branch = 'main'});
  final String url;
  final String pharmacy; // the pharmacy's RxPOS code (slug)
  final String email;
  final String token;
  final String name; // the pharmacy's name in RxPOS
  final String branch; // the RxPOS branch this till sells for

  bool get ready => safeAddress(url) && token.isNotEmpty;

  Uri endpoint(String path) {
    final base = Uri.parse(url.endsWith('/') ? url.substring(0, url.length - 1) : url);
    return base.replace(path: '${base.path}$path');
  }

  /// Where the sync goes: the RxPOS cloud server directly when the link is to the RxPOS website, else [endpoint].
  Uri syncEndpoint(String path) {
    final site = url.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');
    return _rxposWebsites.contains(site) ? Uri.parse('$rxposServerAddress$path') : endpoint(path);
  }

  static RxposAccount read(AppDatabase db) {
    String s(String k, [String d = '']) => (db.setting(k) as String?) ?? d;
    return RxposAccount(url: s('rxpos.url'), pharmacy: s('rxpos.pharmacy'), email: s('rxpos.email'), token: s('rxpos.token'),
        name: s('rxpos.name'), branch: s('rxpos.branch', 'main'));
  }

  void save(AppDatabase db) {
    db.setSetting('rxpos.url', url);
    db.setSetting('rxpos.pharmacy', pharmacy);
    db.setSetting('rxpos.email', email);
    db.setSetting('rxpos.token', token);
    db.setSetting('rxpos.name', name);
    db.setSetting('rxpos.branch', branch);
  }

  /// Forgets the link. What was sent stays in RxPOS; what came down stays here.
  static void forget(AppDatabase db) {
    for (final k in ['rxpos.url', 'rxpos.pharmacy', 'rxpos.email', 'rxpos.token', 'rxpos.name', 'rxpos.cursor', 'rxpos.sent_seq',
      'rxpos.last_error', 'rxpos.last_sync', 'rxpos.kept_all', 'rxpos.refetch_cursor', 'rxpos.epoch', 'rxpos.view']) {
      db.setSetting(k, null);
    }
  }
}

/// Signs in to the RxPOS cloud with an RxPOS account (as in the RxPOS apps). The password is used once and never kept.
Future<RxposAccount> rxposSignIn(CloudTransport transport,
    {required String url, required String pharmacy, required String email, required String password, String branch = 'main'}) async {
  if (!safeAddress(url)) throw CloudOffline('The cloud address must start with https://');
  final account = RxposAccount(url: url.trim(), pharmacy: pharmacy.trim().toLowerCase(), email: email.trim(), branch: branch);
  final reply = await transport.send('POST', account.endpoint('/api/login'),
      headers: {'content-type': 'application/json'},
      body: utf8.encode(jsonEncode({'email': account.email, 'password': password, if (account.pharmacy.isNotEmpty) 'tenant': account.pharmacy})));
  final j = reply.json;
  if (!reply.ok) throw CloudOffline((j['error'] as String?) ?? 'The cloud refused the sign-in (${reply.status})');
  if (j['twoFactor'] == true) throw CloudOffline('This account uses two-step sign-in. Use an account without it for the link.');
  if (j['choose'] is List) throw CloudOffline('This email is at more than one pharmacy: type the pharmacy\'s code too.');
  final token = j['token'];
  if (token is! String || token.isEmpty) throw CloudOffline('The cloud did not give a sign-in pass');
  final role = ((j['user'] as Map?)?['role'] as String?) ?? '';
  if (role != 'admin' && role != 'manager' && role != 'owner') {
    throw CloudOffline('Use an administrator\'s account: a $role cannot send medicines and prices');
  }
  return RxposAccount(url: account.url, pharmacy: (j['slug'] as String?) ?? account.pharmacy, email: account.email, token: token,
      name: (j['pharmacy'] as String?) ?? '', branch: branch);
}

/// Sends a text message through the RxPOS cloud (its SMS account), for a till linked to RxPOS.
/// Throws [CloudOffline] with the reason in words.
Future<void> rxposSendSms(AppDatabase db, CloudTransport transport, {required String phone, required String message}) async {
  final account = RxposAccount.read(db);
  if (!account.ready) throw CloudOffline('Link this till to the cloud first (Settings, Cloud & Backups)');
  final reply = await transport.send('POST', account.endpoint('/api/sms'),
      headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
      body: utf8.encode(jsonEncode({'to': [phone], 'message': message})));
  if (reply.status == 401) throw CloudOffline('Sign in to the cloud again (Settings, Cloud & Backups)');
  if (!reply.ok) throw CloudOffline(reply.error);
}

/// MTN or Airtel, from a Ugandan number, as the RxPOS apps guess it (Airtel: 070, 074, 075 and 020).
String rxposNetwork(String phone) {
  final local = phone.replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp('^256'), '').replaceFirst(RegExp('^0'), '');
  return RegExp('^(7[045]|20)').hasMatch(local) ? 'airtel' : 'mtn';
}

/// A Ugandan number in the form the networks want: 2567XXXXXXXX.
String rxposPhone(String phone) {
  final d = phone.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('256')) return d;
  if (d.startsWith('0')) return '256${d.substring(1)}';
  return d.length == 9 ? '256$d' : d;
}

class RxposPayment {
  const RxposPayment(this.provider, this.ref);
  final String provider; // mtn or airtel
  final String ref;
}

/// Asks the client's phone to approve a Mobile Money payment, through the RxPOS cloud's MTN or Airtel account, as an
/// RxPOS till does. The cloud keeps the request with the basket, so a payment approved after this till closed is still
/// found. Throws [CloudOffline] with the reason in words.
Future<RxposPayment> rxposAskPhone(AppDatabase db, CloudTransport transport,
    {required String phone, required int amount, required String reference, required String note, String? deviceId,
    Map<String, Object?>? basket}) async {
  final account = RxposAccount.read(db);
  if (!account.ready) throw CloudOffline('Link this till to the cloud first (Settings, Cloud & Backups)');
  final number = rxposPhone(phone);
  if (number.length != 12) throw CloudOffline('Enter the client’s mobile money number');
  final provider = rxposNetwork(number);
  final reply = await transport.send('POST', account.endpoint('/api/pay/request'),
      headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
      body: utf8.encode(jsonEncode({
        'provider': provider, 'phone': number, 'amount': amount, 'reference': reference, 'note': note,
        // The basket goes with the request, as the RxPOS apps send it: if this till closes after the client approves,
        // any till of the pharmacy, in either app, can record the sale from it (rxpos_momo.dart).
        'basket': {...?basket, 'branchId': account.branch, 'source': 'RxPos Pro', 'reference': reference}, 'deviceId': ?deviceId,
      })));
  if (reply.status == 401) throw CloudOffline('Sign in to the cloud again (Settings, Cloud & Backups)');
  if (!reply.ok) throw CloudOffline(reply.error);
  return RxposPayment(provider, '${reply.json['ref']}');
}

/// Where a Mobile Money request stands: PENDING, SUCCESSFUL or FAILED, with the network's transaction id once paid
/// and the sale already recorded for it, if any till recorded one.
Future<({String status, String reason, String txid, String? saleNumber})> rxposPaymentStatus(
    AppDatabase db, CloudTransport transport, RxposPayment p) async {
  final account = RxposAccount.read(db);
  final reply = await transport.send('GET', account.endpoint('/api/pay/status').replace(queryParameters: {'provider': p.provider, 'ref': p.ref}),
      headers: {'authorization': 'Bearer ${account.token}'});
  if (!reply.ok) throw CloudOffline(reply.error);
  final j = reply.json;
  return (status: '${j['status'] ?? 'PENDING'}', reason: '${j['reason'] ?? ''}', txid: '${j['txid'] ?? ''}', saleNumber: j['saleNumber'] as String?);
}

/// Tells the RxPOS cloud which sale recorded a payment, so it leaves the list of payments still to record.
Future<void> rxposPaymentRecorded(AppDatabase db, CloudTransport transport, RxposPayment p, {required String saleId, required String saleNumber}) async {
  final account = RxposAccount.read(db);
  final reply = await transport.send('POST', account.endpoint('/api/pay/link'),
      headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
      body: utf8.encode(jsonEncode({'provider': p.provider, 'ref': p.ref, 'saleId': saleId, 'saleNumber': saleNumber})));
  if (!reply.ok) throw CloudOffline(reply.error);
}

class RxposResult {
  const RxposResult({this.sent = 0, this.received = 0, this.applied = 0, this.refused = 0, this.error});
  final int sent;
  final int received;
  final int applied;
  final int refused;
  final String? error;
  bool get ok => error == null;
}

/// Sends this till's work to the RxPOS cloud and takes what the RxPOS apps changed.
class RxposSync {
  RxposSync(this.db, this.transport);
  final AppDatabase db;
  final CloudTransport transport;
  static const maxChanges = 400; // the RxPOS apps send at most 400 in one request (the cloud takes 500)
  /// Records asked for in one reply, as the RxPOS apps ask (src/sync.ts PULL_LIMIT). Without it the cloud sends 2,500.
  static const pullLimit = 10000;
  bool _running = false;
  int _failures = 0; // rounds in a row that failed, for the wait before the next quick round
  DateTime? _retryAt;
  bool _restart = false; // the cloud asked for everything again (restored from a backup, or more tables for this pass)

  /// Whether a quick automatic round may go now. After a failure it waits 2 s, 4 s, 8 s ... up to a minute, give or
  /// take half, so the tills of a pharmacy don't all retry at the same moment (as the RxPOS apps do: src/sync.ts backoff).
  bool due(DateTime now) => _retryAt == null || !now.isBefore(_retryAt!);

  void _failed(DateTime now) {
    _failures++;
    _retryAt = now.add(Duration(milliseconds: rxposBackoff(_failures)));
  }

  int get _sentSeq => (db.setting('rxpos.sent_seq') as int?) ?? 0;
  int get waiting =>
      (db.select('SELECT COUNT(*) AS n FROM change_record WHERE seq > ?', [_sentSeq]).first['n']! as int) +
      (db.select('SELECT (SELECT COUNT(*) FROM team_message WHERE sent_at IS NULL) + (SELECT COUNT(*) FROM team_mark WHERE sent_at IS NULL) + '
              '(SELECT COUNT(*) FROM team_pin WHERE sent_at IS NULL) + (SELECT COUNT(*) FROM team_read WHERE sent_at IS NULL) AS n')
          .first['n']! as int) +
      (db.select('SELECT (SELECT COUNT(*) FROM held_sale WHERE sent_at IS NULL) + (SELECT COUNT(*) FROM held_sale_gone WHERE sent_at IS NULL) AS n')
          .first['n']! as int);
  String? get lastError => db.setting('rxpos.last_error') as String?;
  DateTime? get lastSync {
    final v = db.setting('rxpos.last_sync');
    return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
  }

  String get deviceId {
    final had = db.setting('rxpos.device');
    if (had is String && had.isNotEmpty) return had;
    final r = Random.secure();
    final id = 'rxpos-pro-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
    db.setSetting('rxpos.device', id);
    return id;
  }

  Future<RxposResult>? _going;

  /// One round. When a round is already going (the quick one every few seconds), this waits for it to end and then
  /// does its own, so linking, signing in or a press of sync never comes back with "already sending".
  Future<RxposResult> run({DateTime Function() now = DateTime.now}) async {
    while (_going != null) {
      await _going;
    }
    final round = _round(now);
    _going = round;
    try {
      return await round;
    } finally {
      if (identical(_going, round)) _going = null;
    }
  }

  Future<RxposResult> _round(DateTime Function() now) async {
    final account = RxposAccount.read(db);
    if (!account.ready) return const RxposResult(error: 'This till is not linked to the cloud yet');
    if (_running) return const RxposResult(error: 'Already sending');
    _running = true;
    var sent = 0, received = 0, applied = 0, refused = 0;
    try {
      // The standard list, to know the standard medicines the other tills sell (cat-N) by their ids. A round never waits
      // for it: until it is loaded such a medicine comes in under its id, and is filled in on the round after.
      if (StandardCatalogue.loaded case final list?) {
        fillStandardMedicines(db, list);
        layStandardMedicines(db, list);
      } else {
        unawaited(StandardCatalogue.load().then((_) {}, onError: (Object _) {}));
      }
      // A new link downloads everything from the start, so it keeps everything already.
      if (db.setting('rxpos.kept_all') == null && ((db.setting('rxpos.cursor') as int?) ?? 0) == 0) db.setSetting('rxpos.kept_all', true);
      // The first time, everything this till already holds goes up (medicines, clients and suppliers first), then
      // only what changes. Sending again after a break is harmless: each change keeps its op id.
      if (db.setting('rxpos.started') != true) {
        if (db.setting('rxpos.seed_upto') == null) {
          db.setSetting('rxpos.seed_upto', db.select('SELECT COALESCE(MAX(seq), 0) AS s FROM change_record').first['s']! as int);
        }
        final items = _everything();
        // After the cloud was restored from a backup, everything goes up once more under new op ids (the restored
        // cloud may remember the first round's ids, while it lost what came after them).
        final round = (db.setting('rxpos.seed_round') as int?) ?? 0;
        final seed = round == 0 ? 'seed' : 'seed$round';
        var i = 0;
        while (i < items.length) {
          final changes = <Map<String, Object?>>[];
          while (i < items.length) {
            final (entity, id) = items[i];
            final more = rxposChangesFor(db, '$seed-$entity-$id', entity, id, account.branch);
            if (changes.isNotEmpty && changes.length + more.length > maxChanges) break;
            changes.addAll(more);
            i++;
          }
          final reply = await _post(account, changes);
          received += _apply(reply, account);
          applied += (reply['applied'] as int?) ?? 0;
          refused += _keepRefused(reply);
          sent += changes.length;
        }
        // (unless the cloud was restored meanwhile: then everything goes up again next round)
        if (((db.setting('rxpos.seed_round') as int?) ?? 0) == round) {
          db.setSetting('rxpos.sent_seq', db.setting('rxpos.seed_upto'));
          db.setSetting('rxpos.started', true);
        }
      }
      // Once: everything the RxPOS cloud holds is downloaded again from the start and kept (rxpos_record), so the kinds
      // RxPos Pro did not keep before (shifts, banks, payroll and the rest) and the older records come too. Only kept:
      // what this till already took from them stays as it is.
      if (db.setting('rxpos.kept_all') != true) {
        if ((db.setting('rxpos.cursor') as int? ?? 0) > 0) received += await _keepEverything(account);
        db.setSetting('rxpos.kept_all', true);
      }
      while (true) {
        final rows = db.select('SELECT seq, id, entity, entity_id, payload FROM change_record WHERE seq > ? ORDER BY seq LIMIT 200', [_sentSeq]);
        final changes = <Map<String, Object?>>[];
        var lastSeq = _sentSeq;
        for (final r in rows) {
          final more = rxposChangesFor(db, r['id']! as String, r['entity']! as String, r['entity_id']! as String, account.branch);
          // One document's changes are never split across requests.
          if (changes.isNotEmpty && changes.length + more.length > maxChanges) break;
          changes.addAll(more);
          lastSeq = r['seq']! as int;
        }
        final reply = await _post(account, changes);
        received += _apply(reply, account);
        applied += (reply['applied'] as int?) ?? 0;
        refused += _keepRefused(reply);
        sent += changes.length;
        db.setSetting('rxpos.sent_seq', lastSeq);
        // The cloud asked for everything again: the download starts over from the beginning now, not next round.
        final again = _restart;
        _restart = false;
        if (rows.isEmpty && reply['more'] != true && !again) break;
      }
      // The team chat: messages written, edited or deleted here, then reactions, stars, pins and read marks.
      final waitingChat = db.select('SELECT * FROM team_message WHERE sent_at IS NULL ORDER BY updated_at LIMIT ?', [maxChanges]);
      final waitingMarks = {
        for (final e in _chatTables.entries)
          e.key: db.select('SELECT * FROM ${e.value} WHERE sent_at IS NULL ORDER BY updated_at LIMIT ?', [maxChanges ~/ 4]),
      };
      if (waitingChat.isNotEmpty || waitingMarks.values.any((l) => l.isNotEmpty)) {
        final changes = [
          for (final m in waitingChat) rxposMessage(m, account.branch),
          for (final e in waitingMarks.entries)
            for (final r in e.value) rxposChatChange(e.key, r),
        ];
        final reply = await _post(account, changes);
        received += _apply(reply, account);
        applied += (reply['applied'] as int?) ?? 0;
        refused += _keepRefused(reply);
        sent += changes.length;
        final at = now().millisecondsSinceEpoch;
        db.transaction(() {
          for (final m in waitingChat) {
            db.execute('UPDATE team_message SET sent_at = ? WHERE id = ? AND updated_at = ?', [at, m['id'], m['updated_at']]);
          }
          for (final e in waitingMarks.entries) {
            for (final r in e.value) {
              db.execute('UPDATE ${_chatTables[e.key]} SET sent_at = ? WHERE id = ? AND updated_at = ?', [at, r['id'], r['updated_at']]);
            }
          }
        });
      }
      // Held sales (RxPOS's held-sale drafts): their slips can be charged at any till of the branch, in either app.
      final heldWaiting = db.select('SELECT h.*, u.name AS who FROM held_sale h LEFT JOIN app_user u ON u.id = h.user_id '
          'WHERE h.sent_at IS NULL ORDER BY h.at LIMIT ?', [maxChanges]);
      final gone = db.select('SELECT * FROM held_sale_gone WHERE sent_at IS NULL ORDER BY at LIMIT ?', [maxChanges]);
      if (heldWaiting.isNotEmpty || gone.isNotEmpty) {
        final changes = [
          for (final h in heldWaiting)
            {'t': 'drafts', 'id': h['id'], 'rec': rxposDraft(h, account.branch), 'at': _iso(h['at']! as int), 'op': 'held:${h['id']}'},
          for (final g in gone) {'t': 'drafts', 'id': g['id'], 'deleted': true, 'at': _iso(g['at']! as int), 'op': 'gone:${g['id']}'},
        ];
        final reply = await _post(account, changes);
        received += _apply(reply, account);
        applied += (reply['applied'] as int?) ?? 0;
        refused += _keepRefused(reply);
        sent += changes.length;
        final at = now().millisecondsSinceEpoch;
        db.transaction(() {
          for (final h in heldWaiting) {
            db.execute('UPDATE held_sale SET sent_at = ? WHERE id = ?', [at, h['id']]);
          }
          for (final g in gone) {
            db.execute('DELETE FROM held_sale_gone WHERE id = ? AND at = ?', [g['id'], g['at']]);
          }
        });
      }
      db.setSetting('rxpos.last_sync', now().millisecondsSinceEpoch);
      db.setSetting('rxpos.last_error', null);
      _failures = 0;
      _retryAt = null;
      return RxposResult(sent: sent, received: received, applied: applied, refused: refused);
    } on CloudOffline catch (e) {
      db.setSetting('rxpos.last_error', e.message);
      _failed(now());
      return RxposResult(sent: sent, received: received, applied: applied, refused: refused, error: e.message);
    } on Object catch (e) {
      // Anything else (a reply this till could not read) is shown too, instead of the sync stopping without a word.
      // What already arrived is saved with its place, so the next round carries on after it.
      final why = 'The sync stopped part-way: $e';
      db.setSetting('rxpos.last_error', why.length > 300 ? why.substring(0, 300) : why);
      _failed(now());
      return RxposResult(sent: sent, received: received, applied: applied, refused: refused, error: why);
    } finally {
      _running = false;
    }
  }

  /// Downloads every record of the pharmacy from the start and keeps it (nothing else here changes). Returns how many.
  Future<int> _keepEverything(RxposAccount account) async {
    var since = (db.setting('rxpos.refetch_cursor') as int?) ?? 0;
    var n = 0;
    while (true) {
      final reply = await _post(account, const [], since: since);
      final changes = (reply['changes'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
      db.transaction(() {
        for (final c in changes) {
          _keepOne(c);
        }
        if (reply['cursor'] case final int c) {
          since = c;
          db.setSetting('rxpos.refetch_cursor', c); // a break carries on from here
        }
      });
      n += changes.length;
      if (reply['more'] != true || changes.isEmpty) {
        db.setSetting('rxpos.refetch_cursor', null);
        return n;
      }
    }
  }

  Future<Map<String, Object?>> _post(RxposAccount account, List<Map<String, Object?>> changes, {int? since}) async {
    since ??= (db.setting('rxpos.cursor') as int?) ?? 0;
    final reply = await transport.send('POST', account.syncEndpoint('/api/sync'),
        headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
        body: utf8.encode(jsonEncode({'v': 2, 'deviceId': deviceId, 'since': since, 'changes': changes, 'limit': pullLimit})));
    if (reply.status == 401) {
      db.setSetting('rxpos.token_bad', true); // the next person to sign in online renews the link's pass
      throw CloudOffline('The cloud asks for a new sign-in: lock the till and sign in again');
    }
    if (!reply.ok) throw CloudOffline(reply.error);
    return reply.json;
  }

  /// Takes the changes the RxPOS apps made. Returns how many came.
  int _apply(Map<String, Object?> reply, RxposAccount account) {
    final changes = (reply['changes'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
    var skipped = 0;
    db.transaction(() {
      // Medicines and batches before the movements that need them.
      // Accounts, loans and deliveries before the payments against them.
      const order = {'users': 0, 'products': 0, 'customers': 1, 'suppliers': 1, 'banks': 1, 'branches': 1, 'insurers': 1, 'employees': 1,
        'batches': 2, 'movements': 3, 'loans': 3, 'purchases': 3, 'supplierReturns': 3, 'purchaseOrders': 3, 'payments': 4, 'expenses': 4,
        'bankTx': 4, 'attendance': 4, 'vouchers': 4, 'sales': 5, 'drafts': 5, 'messages': 6, 'chatMarks': 7, 'chatPins': 7, 'chatReads': 7};
      final sorted = [...changes]..sort((a, b) => (order[a['t']] ?? 9).compareTo(order[b['t']] ?? 9));
      // Every record is kept first, so a payment can count against a sale that came in the same batch.
      for (final c in sorted) {
        if (!_keepOne(c)) skipped++;
      }
      // One record this till can't take is counted and passed over (as before for a database refusal), whatever went
      // wrong with it: it no longer holds back the whole page, and with it every record after it, round after round.
      for (final c in sorted) {
        try {
          db.transaction(() => applyRxposChange(db, c, branch: account.branch));
        } on Object {
          skipped++;
        }
      }
      final cursor = reply['cursor'];
      final restart = _watchCloud(reply);
      if (restart) {
        db.setSetting('rxpos.cursor', 0);
        _restart = true;
      } else if (cursor is int) {
        db.setSetting('rxpos.cursor', cursor);
      }
    });
    if (skipped > 0) db.setSetting('rxpos.skipped', ((db.setting('rxpos.skipped') as int?) ?? 0) + skipped);
    return changes.length;
  }

  /// Keeps one record as it came; false when it could not be kept (it is passed over, not the whole page).
  bool _keepOne(Map<String, Object?> c) {
    try {
      db.transaction(() => keepRxposRecord(db, c));
      return true;
    } on Object {
      return false;
    }
  }

  /// What the reply says about the cloud as a whole, as the RxPOS apps read it (src/sync.ts). Returns true when the
  /// download must start again from the beginning:
  /// - the cloud was restored from a backup (its `epoch` changed): restored records keep their old places, below this
  ///   till's, and the cloud lost what this till sent after the backup, so everything goes up once more too;
  /// - the pass the link uses now receives tables it did not before (`view`: a manager's or administrator's pass after a
  ///   cashier's): the records of those tables are behind this till's place.
  /// Records are taken as before, newest copy wins, so downloading again changes nothing that is already here.
  bool _watchCloud(Map<String, Object?> reply) {
    var restart = false;
    final epoch = reply['epoch'];
    if (epoch is String && epoch.isNotEmpty) {
      final had = db.setting('rxpos.epoch') as String?;
      if (had != null && had != epoch) {
        restart = true;
        db.setSetting('rxpos.seed_round', ((db.setting('rxpos.seed_round') as int?) ?? 0) + 1);
        db.setSetting('rxpos.seed_upto', null);
        db.setSetting('rxpos.started', null); // the next round sends everything this till holds
      }
      db.setSetting('rxpos.epoch', epoch);
    }
    final view = reply['view'];
    if (view is String && view.isNotEmpty) {
      final had = db.setting('rxpos.view') as String?;
      if (had != null && rxposWidened(had, view)) restart = true;
      db.setSetting('rxpos.view', view);
    }
    return restart;
  }

  /// Refused changes are kept for someone to look at, as the RxPOS apps do; the rest went up. Returns how many.
  int _keepRefused(Map<String, Object?> reply) {
    final keys = (reply['refusedKeys'] as List<Object?>? ?? const []).cast<String>();
    if (keys.isNotEmpty) {
      final old = (db.setting('rxpos.refused') as List<Object?>? ?? const []).cast<String>();
      final all = [...old, ...keys];
      db.setSetting('rxpos.refused', all.sublist(all.length > 200 ? all.length - 200 : 0));
    }
    return keys.length;
  }

  /// What this till holds, as (entity, id), for the first send: medicines, clients, suppliers, then every stock
  /// document, sale, return and void in the order they happened.
  List<(String, String)> _everything() => [
        // A standard medicine nobody changed stays off the cloud, as at the other tills (each lays the list itself).
        for (final r in db.select("SELECT id FROM product WHERE NOT (id GLOB 'cat-[0-9]*' AND updated_at = 0) ORDER BY rowid"))
          ('product', r['id']! as String),
        for (final r in db.select('SELECT id FROM customer ORDER BY rowid')) ('customer', r['id']! as String),
        for (final r in db.select('SELECT id FROM supplier ORDER BY rowid')) ('supplier', r['id']! as String),
        for (final r in db.select("SELECT id FROM voucher WHERE created_by <> 'rxpos-link' ORDER BY created_at")) ('voucher', r['id']! as String),
        for (final r in db.select("SELECT doc_type, doc_id FROM stock_movement WHERE doc_type NOT IN ('rxpos', 'sale_void') "
            'GROUP BY doc_type, doc_id ORDER BY MIN(rowid)'))
          (switch (r['doc_type']) {
            'sale' => 'sale', 'return' => 'return', 'purchase' => 'purchase', 'supplier_return' => 'supplier_return', _ => 'stock_doc' },
            r['doc_id']! as String),
        for (final r in db.select('SELECT id FROM sale_void ORDER BY at')) ('sale_void', r['id']! as String),
        for (final r in db.select("SELECT id FROM customer_payment WHERE number NOT LIKE 'RXPOS-%' AND number NOT LIKE 'CLOUD-%' ORDER BY at")) ('customer_payment', r['id']! as String),
        for (final r in db.select("SELECT id FROM expense WHERE number NOT LIKE 'RXPOS-%' AND number NOT LIKE 'CLOUD-%' ORDER BY at")) ('expense', r['id']! as String),
        ..._everythingMore(db),
      ];
}

/// The wait before quick round [n] (1, 2, ...) after failures: 2 s, 4 s, 8 s ... up to a minute, give or take half,
/// as the RxPOS apps wait (src/sync.ts backoff). [rand] gives 0 to 1 (tests fix it).
int rxposBackoff(int n, [double Function()? rand]) =>
    (min(60000, 1000 * pow(2, min(n, 16)).toInt()) * (0.5 + (rand ?? Random().nextDouble)())).round();

/// Does the view [next] show any table [before] hid? Views are the codes of the hidden groups, 'all' when none is
/// hidden (RxPOS src/sync.ts widened).
bool rxposWidened(String before, String next) {
  String hid(String v) => v == 'all' ? '' : v;
  final now = hid(next);
  return hid(before).split('').any((c) => !now.contains(c));
}

// ---------------------------------------------------------------- RxPos Pro → RxPOS

String _iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

const _moneyName = {'cash': 'Cash', 'mobile_money': 'Mobile Money', 'card': 'Card', 'bank': 'Bank Transfer'};
/// RxPOS's client types by the words it keeps.
const _clientTypeName = {'retail': 'Retail', 'wholesale': 'Wholesale', 'clinic': 'Clinic / Hospital', 'insurance': 'Insurance'};

const _methodName = {'cash': 'Cash', 'mobile_money': 'Mobile Money', 'card': 'Card', 'credit': 'Credit'};
const _methodType = {'cash': 'cash', 'mobile_money': 'momo', 'card': 'other', 'credit': 'credit'};

/// The RxPOS changes for one change record of this till. Each has an op id made from the record's id, so sending it
/// again is skipped by the cloud.
List<Map<String, Object?>> rxposChangesFor(AppDatabase db, String recordId, String entity, String entityId, String branch) {
  final out = <Map<String, Object?>>[];
  void add(String t, String id, Map<String, Object?> rec, int at) =>
      out.add({'t': t, 'id': id, 'rec': rec, 'at': _iso(at), 'op': '$recordId:${out.length}'});
  final batchesSent = <String>{};
  // The voucher a sale took, as it stands now (used by it, or good again once the whole sale came back).
  void vouchersOf(String saleId, int when) {
    for (final r in db.select("SELECT voucher_id FROM sale_reward WHERE sale_id = ? AND kind = 'voucher'", [saleId])) {
      final v = rxposVoucher(db, r['voucher_id']! as String);
      if (v != null) {
        final at = v.remove('_at')! as int;
        add('vouchers', v['id']! as String, v, max(at, when)); // a voucher good again is newer than its use
      }
    }
  }
  void movements(String where, List<Object?> args) {
    for (final m in db.select('SELECT m.*, u.name AS who FROM stock_movement m LEFT JOIN app_user u ON u.id = m.user_id WHERE $where ORDER BY m.rowid', args)) {
      final b = m['batch_id']! as String;
      if (batchesSent.add(b)) {
        final batch = rxposBatch(db, b);
        if (batch != null) add('batches', b, batch, (m['at']! as int));
      }
      add('movements', m['id']! as String, rxposMovement(db, m, branch), m['at']! as int);
    }
  }

  switch (entity) {
    case 'product':
    case 'unit_change':
      final p = rxposProduct(db, entityId);
      if (p != null) add('products', entityId, p, p['_at']! as int);
      p?.remove('_at');
      if (entity == 'product') movements('m.doc_id = ? AND m.doc_type <> ?', [entityId, 'rxpos']);
    case 'customer':
      final c = db.select('SELECT c.*, i.name AS insurer FROM customer c LEFT JOIN insurer i ON i.id = c.insurer_id WHERE c.id = ?', [entityId]);
      if (c.isNotEmpty) {
        final r = c.first;
        // RxPOS: insurance is the insurer's name ("Insurance / HMO"), insuranceNo the policy number.
        add('customers', entityId, {
          'id': entityId, 'name': r['name'], 'phone': r['phone'], 'email': r['email'] ?? '', 'address': r['address'] ?? '',
          'creditLimit': r['credit_limit'] ?? 0, 'allergies': r['allergies'] ?? '', 'insurance': r['insurer'] ?? '',
          'insuranceNo': r['insurance_no'] ?? '', 'dob': r['birth_date'] ?? '', 'type': _clientTypeName[r['client_type']] ?? '',
          'notes': r['note'] ?? '', if ((r['active'] as int? ?? 1) == 0) 'inactive': true,
          'updatedAt': _iso(r['updated_at']! as int),
        }, r['updated_at']! as int);
      }
    case 'supplier':
      final s = db.select('SELECT * FROM supplier WHERE id = ?', [entityId]);
      if (s.isNotEmpty) {
        final r = s.first;
        add('suppliers', entityId, {
          'id': entityId, 'name': r['name'], 'phone': r['phone'], 'email': r['email'], 'address': r['address'],
          'contact': r['contact'] ?? '', 'tin': r['tin'] ?? '', if ((r['active'] as int? ?? 1) == 0) 'inactive': true,
          'updatedAt': _iso(r['updated_at']! as int),
        }, r['updated_at']! as int);
      }
    case 'voucher':
      final v = rxposVoucher(db, entityId);
      if (v != null) add('vouchers', entityId, v, v['_at']! as int);
      v?.remove('_at');
    case 'sale':
      final s = rxposSale(db, entityId, branch);
      if (s != null) {
        vouchersOf(entityId, DateTime.parse(s['date']! as String).millisecondsSinceEpoch);
        movements('m.doc_type = ? AND m.doc_id = ?', ['sale', entityId]);
        // The sale before its movements would be neater, but the cloud takes one request as one whole.
        add('sales', entityId, s, DateTime.parse(s['date']! as String).millisecondsSinceEpoch);
      }
    case 'return':
      final voided = db.select('SELECT 1 FROM sale_void WHERE return_id = ?', [entityId]).isNotEmpty;
      // A void is RxPOS's refund of the whole sale: the sale marked refunded (with the void) and its stock put back.
      if (!voided) {
        final cn = rxposCreditNote(db, entityId, branch);
        if (cn != null) add('sales', entityId, cn, DateTime.parse(cn['date']! as String).millisecondsSinceEpoch);
        // The sale again, with the points it earns now (see rxposSale), when the return changed them.
        final saleId = db.select('SELECT sale_id FROM sale_return WHERE id = ?', [entityId]).firstOrNull?['sale_id'] as String?;
        if (saleId != null && db.select('SELECT 1 FROM loyalty_entry WHERE return_id = ?', [entityId]).isNotEmpty) {
          final s = rxposSale(db, saleId, branch);
          final at = db.select('SELECT at FROM sale_return WHERE id = ?', [entityId]).first['at']! as int;
          if (s != null) add('sales', saleId, s, at);
        }
      }
      movements('m.doc_type = ? AND m.doc_id = ?', ['return', entityId]);
      for (final r in db.select('SELECT sale_id, at FROM sale_return WHERE id = ?', [entityId])) {
        vouchersOf(r['sale_id']! as String, r['at']! as int);
      }
    case 'sale_void':
      final v = db.select('SELECT v.*, u.name AS who FROM sale_void v JOIN app_user u ON u.id = v.user_id WHERE v.id = ?', [entityId]);
      if (v.isNotEmpty) {
        final s = rxposSale(db, v.first['sale_id']! as String, branch);
        if (s != null) add('sales', s['id']! as String, s, v.first['at']! as int);
        vouchersOf(v.first['sale_id']! as String, v.first['at']! as int);
      }
    case 'customer_payment':
      final r = db.select('SELECT p.*, u.name AS who FROM customer_payment p JOIN app_user u ON u.id = p.user_id WHERE p.id = ?', [entityId]);
      if (r.isNotEmpty) {
        final p = r.first;
        add('payments', entityId, {
          'id': entityId, 'kind': 'customer', 'partyId': p['customer_id'], 'amount': p['amount'], 'date': p['day'],
          'method': _moneyName[p['method']] ?? 'Cash', 'bankId': p['method'] == 'cash' ? 'cash-drawer' : null,
          'note': [p['number'], p['reference'], p['note']].where((x) => '$x'.isNotEmpty).join(' · '), 'by': p['who'], 'source': 'RxPos Pro',
        }, p['at']! as int);
      }
    case 'expense':
      final r = db.select('SELECT e.*, u.name AS who FROM expense e JOIN app_user u ON u.id = e.user_id WHERE e.id = ?', [entityId]);
      if (r.isNotEmpty) {
        final e = r.first;
        final category = e['category']! as String;
        final catId = 'expcat-${category.toLowerCase().replaceAll(RegExp(r'\W+'), '-')}';
        add('expenseCategories', catId, {'id': catId, 'name': category}, e['at']! as int);
        add('expenses', entityId, {
          'id': entityId, 'date': e['day'], 'categoryId': catId, 'description': (e['note'] as String).isEmpty ? category : e['note'],
          'amount': e['amount'], 'method': _moneyName[e['method']] ?? 'Cash', 'bankId': e['method'] == 'cash' ? 'cash-drawer' : null,
          'payee': e['payee'], 'recordedBy': e['who'], 'ref': e['number'], 'source': 'RxPos Pro',
        }, e['at']! as int);
      }
    case 'setting':
    case 'user':
      // A user deleted on the Users page here is deleted in RxPOS too, as RxPOS's own Users page does: the RxPOS cloud
      // takes it from a pass that may manage users, and never for an administrator (only the RxPOS owner may).
      final u = db.select('SELECT deleted, rxpos_role, updated_at FROM app_user WHERE id = ?', [entityId]);
      if (u.isNotEmpty && u.first['deleted'] == 1 && u.first['rxpos_role'] != null && u.first['rxpos_role'] != 'admin') {
        out.add({'t': 'users', 'id': entityId, 'deleted': true, 'at': _iso(u.first['updated_at']! as int), 'op': '$recordId:0'});
      }
      // Everything else about people is made in RxPOS and comes down from it.
    default:
      void gone(String t, String id, int at) => out.add({'t': t, 'id': id, 'deleted': true, 'at': _iso(at), 'op': '$recordId:${out.length}'});
      // Shifts, cash in and out, closed days, prescriptions, counts and transfers (rxpos_share.dart).
      if (_rxposShare(db, entity, entityId, branch, add, movements)) break;
      // Deliveries, payments, accounts, loans, returns to suppliers, orders, insurers, staff and the rest (rxpos_out.dart).
      if (_rxposOut(db, entity, entityId, branch, add, gone, movements)) break;
      // Every other document that moves stock (counts, corrections, transfers, write-offs): its movements.
      movements('m.doc_id = ? AND m.doc_type <> ?', [entityId, 'rxpos']);
  }
  return out;
}

Map<String, Object?>? rxposProduct(AppDatabase db, String id) {
  final r = db.select('SELECT * FROM product WHERE id = ?', [id]);
  if (r.isEmpty) return null;
  final p = r.first;
  final at = p['updated_at']! as int;
  return {
    'id': id, 'name': p['name'], 'generic': p['generic'], 'form': p['form'], 'unit': p['unit'],
    'price': p['retail_price'], 'wholesale': p['wholesale_price'] ?? p['retail_price'], 'cost': p['cost'] ?? 0,
    'barcode': p['barcode'] ?? '', 'reorder': p['reorder_level'], 'category': p['category'] ?? '', 'shelf': p['shelf'] ?? '',
    if ((p['rx_only'] as int? ?? 0) == 1) 'rxOnly': true,
    if ((p['controlled'] as int? ?? 0) == 1) 'controlled': true,
    if ((p['active'] as int? ?? 1) == 0) 'inactive': true,
    // Its VAT category, as RxPOS keeps it; none means the pharmacy's default for medicines not classified yet.
    if (TaxCategory.of(p['tax_category']) case final c?) 'taxCategory': c.code,
    'updatedAt': _iso(at), '_at': at,
  };
}

/// A basket's lines as the RxPOS apps keep a cart (held sales, Mobile Money baskets).
List<Map<String, Object?>> rxposCartLines(Cart cart) {
  final list = cart.priceList;
  return [
    for (final l in cart.lines)
      () {
        final each = l.pctOff > 0 ? (l.price(list) * (100 - l.pctOff) / 100).round() : l.price(list);
        // RxPOS counts a line in single units, with the pack it was sold by.
        return l.packSize > 1
            ? {'id': l.productId, 'name': l.name, 'price': each / l.packSize, 'qty': l.units, 'pack': {'name': l.unit, 'size': l.packSize, 'price': each}}
            : {'id': l.productId, 'name': l.name, 'price': each, 'qty': l.qty};
      }(),
  ];
}

/// The sale on the till as the basket the RxPOS apps send with a Mobile Money request, so a till of either app can
/// record it later from the payment.
Map<String, Object?> rxposBasket(Cart cart, {required DateTime at}) => {
      'at': _iso(at.millisecondsSinceEpoch), 'cart': rxposCartLines(cart), 'customerId': cart.customer?.id ?? 'walk-in',
      'discount': cart.saleDiscount, 'mode': cart.priceList == PriceList.wholesale ? 'wholesale' : 'retail', 'total': cart.clientDue,
    };

/// A basket the RxPOS apps keep (a held sale's or a Mobile Money payment's) as a cart on this till, at today's prices.
/// Medicines this till does not have are left off. Null when nothing on it is sold here.
Cart? cartFromRxposBasket(AppDatabase db, Map<String, Object?> data, {String? mode, DateTime? today}) {
  final day = dayOf(today ?? DateTime.now());
  final catalog = Catalog(db);
  var cart = Cart(priceList: (mode ?? data['mode']) == 'wholesale' ? PriceList.wholesale : PriceList.retail);
  for (final raw in (data['cart'] as List<Object?>? ?? const [])) {
    if (raw is! Map) continue;
    final l = raw.cast<String, Object?>();
    final hit = catalog.byId(_str(l['id']), day);
    final qty = _int(l['qty']);
    if (hit == null || qty <= 0) continue;
    final pack = l['pack'] is Map ? (l['pack']! as Map).cast<String, Object?>() : null;
    final size = _int(pack?['size']);
    final byPack = size > 1 && qty % size == 0 ? hit.packs.where((p) => p.size == size).firstOrNull : null;
    cart = byPack != null ? cart.add(hit, qty ~/ size, pack: byPack) : cart.add(hit, qty);
  }
  if (cart.isEmpty) return null;
  final client = _str(data['customerId']);
  final name = client.isEmpty || client == 'walk-in' ? null : db.select('SELECT name FROM customer WHERE id = ?', [client]).firstOrNull?['name'];
  if (name != null) cart = cart.copyWith(customer: Customer(client, name as String));
  if (_int(data['discount']) > 0) cart = cart.withSaleDiscount(_int(data['discount']));
  return cart;
}

/// A held sale as an RxPOS held-sale draft. Its slip code there is worked out from the same id, so it is the same.
Map<String, Object?> rxposDraft(Map<String, Object?> h, String branch) {
  final cart = Cart.fromJson(jsonDecode(h['cart']! as String) as Map<String, Object?>);
  final list = cart.priceList;
  final at = _iso(h['at']! as int);
  final lines = rxposCartLines(cart);
  final client = cart.customer;
  return {
    'id': h['id'], 'kind': 'sale', 'branchId': branch, 'mode': list == PriceList.wholesale ? 'wholesale' : 'retail',
    'userId': h['user_id'], 'userName': h['who'] ?? '', 'order': h['at'], 'startedAt': at,
    'title': client?.name ?? (h['label']! as String).split(' · ').first, 'count': lines.length, 'total': cart.figures.total,
    'data': {
      'id': h['id'], 'at': at, 'cart': lines, 'customerId': client?.id ?? 'walk-in', 'discount': cart.saleDiscount, 'tendered': '',
    },
    'source': 'RxPos Pro',
  };
}

/// A sale held at an RxPOS till of this branch, put in this till's held sales at today's prices, so its slip can be
/// charged here. Medicines this till does not have are left off.
bool _heldFromRxpos(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if (rec['kind'] != 'sale') return false; // also another RxPos Pro till's: its slip opens here
  if (_str(rec['branchId']).isNotEmpty && _str(rec['branchId']) != branch) return false;
  if (db.select('SELECT 1 FROM held_sale WHERE id = ? UNION ALL SELECT 1 FROM held_sale_gone WHERE id = ?', [id, id]).isNotEmpty) return false;
  final data = rec['data'] is Map ? (rec['data']! as Map).cast<String, Object?>() : const <String, Object?>{};
  final cart = cartFromRxposBasket(db, data, mode: _str(rec['mode']));
  if (cart == null) return false;
  final name = cart.customer?.name;
  final who = _str(rec['userName']).isEmpty ? 'Another till' : _str(rec['userName']);
  final title = _str(rec['title']).isEmpty ? (name ?? 'Walk-in') : _str(rec['title']);
  _ensureLinkUser(db);
  db.execute('INSERT INTO held_sale (id, at, user_id, label, cart, sent_at, held_by) VALUES (?, ?, ?, ?, ?, ?, ?)', [
    id, _ms(rec['startedAt'] ?? data['at'], at), rxposUserId,
    '$title · ${cart.lines.length} item${cart.lines.length == 1 ? '' : 's'} · UGX ${shillings(cart.figures.total)}', jsonEncode(cart.toJson()), at,
    '$who at another till',
  ]);
  return true;
}

/// A voucher as the RxPOS apps keep one: what it is worth, until when, for whom, and the sale that used it.
Map<String, Object?>? rxposVoucher(AppDatabase db, String id) {
  final r = db.select('''
    SELECT v.*, u.sale_id, u.at AS used_at, s.number AS used_number, o.at AS out_at, o.ref AS out_ref FROM voucher v
      LEFT JOIN voucher_use u ON u.voucher_id = v.id LEFT JOIN sale s ON s.id = u.sale_id
      LEFT JOIN voucher_outside_use o ON o.voucher_id = v.id WHERE v.id = ?''', [id]);
  if (r.isEmpty) return null;
  final v = r.first;
  final at = [v['created_at'], v['cancelled_at'], v['used_at']].whereType<int>().reduce(max);
  return {
    'id': id, 'code': v['code'], 'value': v['worth'], 'expiry': v['expires'] ?? '', 'note': v['note'],
    if (v['customer_id'] != null) 'customerId': v['customer_id'],
    'created': _iso(v['created_at']! as int),
    if (v['cancelled_at'] != null) ...{'cancelled': true, 'cancelledAt': _iso(v['cancelled_at']! as int)},
    if (v['sale_id'] != null) ...{'usedAt': _iso(v['used_at']! as int), 'usedSaleId': v['sale_id'], 'usedNumber': v['used_number']},
    if (v['sale_id'] == null && v['out_at'] != null) ...{'usedAt': _iso(v['out_at']! as int), 'usedNumber': v['out_ref']},
    'source': 'RxPos Pro', '_at': at,
  };
}

Map<String, Object?>? rxposBatch(AppDatabase db, String id) {
  final r = db.select('SELECT * FROM batch WHERE id = ?', [id]);
  if (r.isEmpty) return null;
  final b = r.first;
  return {
    'id': id, 'productId': b['product_id'], 'batch': b['batch_no'], 'expiry': b['expiry'] ?? '', 'cost': b['cost'],
    'received': dayOf(DateTime.fromMillisecondsSinceEpoch(b['created_at']! as int)),
  };
}

const _moveType = {'sale': 'Sale', 'sale_return': 'Refund', 'reverse': 'Refund', 'adjust': 'Adjustment', 'count': 'Stock count',
  'transfer_out': 'Transfer out', 'transfer_in': 'Transfer in', 'expire': 'Expired write-off'};

Map<String, Object?> rxposMovement(AppDatabase db, Map<String, Object?> m, String branch) {
  final kind = m['kind']! as String;
  final docType = m['doc_type']! as String;
  final type = kind == 'receive'
      ? (docType == 'opening_stock' ? 'Opening stock' : (docType == 'supplier_return' ? 'Supplier return' : 'Purchase'))
      : (docType == 'supplier_return' ? 'Supplier return' : (_moveType[kind] ?? 'Adjustment'));
  return {
    'id': m['id'], 'productId': m['product_id'], 'qty': m['qty'], 'type': type, 'ref': _docNumber(db, docType, m['doc_id']! as String),
    'note': m['note'] ?? '', 'user': m['who'] ?? '', 'batchId': m['batch_id'], 'branchId': branch,
    'date': _iso(m['at']! as int),
  };
}

String _docNumber(AppDatabase db, String docType, String id) {
  // A void puts the stock back under the sale's own number, as an RxPOS refund does.
  if (docType == 'return') {
    final v = db.select('SELECT s.number FROM sale_void v JOIN sale s ON s.id = v.sale_id WHERE v.return_id = ?', [id]);
    if (v.isNotEmpty) return v.first['number']! as String;
  }
  final table = switch (docType) { 'sale' => 'sale', 'return' => 'sale_return', 'purchase' => 'purchase', _ => null };
  if (table == null) return id;
  final r = db.select('SELECT number FROM $table WHERE id = ?', [id]);
  return r.isEmpty ? id : r.first['number']! as String;
}

List<Map<String, Object?>> _alloc(AppDatabase db, String lineId, String kind) => [
      for (final a in db.select(
          'SELECT m.batch_id, b.batch_no, b.expiry, SUM(m.qty) AS q FROM stock_movement m JOIN batch b ON b.id = m.batch_id '
          'WHERE m.line_id = ? AND m.kind = ? GROUP BY m.batch_id ORDER BY MIN(m.rowid)',
          [lineId, kind]))
        {'batchId': a['batch_id'], 'qty': (a['q']! as int).abs(), 'batch': a['batch_no'], 'expiry': a['expiry'] ?? ''},
    ];

Map<String, Object?>? rxposSale(AppDatabase db, String saleId, String branch) {
  final r = db.select(
      'SELECT s.*, u.name AS who, c.name AS client, v.at AS void_at, v.reason AS void_reason, vu.name AS void_by '
      'FROM sale s JOIN app_user u ON u.id = s.user_id LEFT JOIN customer c ON c.id = s.customer_id '
      'LEFT JOIN sale_void v ON v.sale_id = s.id LEFT JOIN app_user vu ON vu.id = v.user_id WHERE s.id = ?',
      [saleId]);
  if (r.isEmpty) return null;
  final s = r.first;
  // Line discounts here are the sale's discount spread over its lines; RxPOS keeps lines at full price and the discount
  // (and the rewards) on the sale, so the lines add up to the subtotal in both apps.
  //
  // VAT: here it is inside the price; in RxPOS prices are before VAT and a sale's total is its subtotal, less the
  // discount, plus the VAT (src/tax.ts), which is what the cloud builds the EFRIS receipt from (saleLines in RxPOS
  // src/efris.ts). So a sale that carries VAT goes with each VAT line's price before VAT, the subtotal and discount
  // before VAT, and each line's own VAT; its total and VAT are the same as here. A sale with no VAT is unchanged.
  final saleLines = db.select('SELECT * FROM sale_line WHERE sale_id = ? ORDER BY line_no', [saleId]);
  final withVat = (s['vat']! as int) > 0;
  double two(num v) => (v * 100).round() / 100;
  num priceOf(Map<String, Object?> l) {
    final bp = l['vat_rate_bp']! as int;
    return withVat && bp > 0 ? two((l['unit_price']! as int) * 10000 / (10000 + bp)) : l['unit_price']! as int;
  }

  final items = [
    for (final l in saleLines)
      {
        'id': l['product_id'], 'name': l['name'], 'price': priceOf(l), 'qty': l['qty'],
        'cost': _lineCost(db, l['id']! as String, l['qty']! as int), 'alloc': _alloc(db, l['id']! as String, 'sale'),
        if (TaxCategory.of(l['tax_category']) case final c?) ...{'taxCategory': c.code, 'tax': l['vat']},
      },
  ];
  final subtotal = withVat ? two(saleLines.fold<num>(0, (a, l) => a + (l['qty']! as int) * priceOf(l))) : s['subtotal']! as int;
  // What came off before VAT: the subtotal before VAT less what the lines come to before VAT.
  final offBeforeVat = withVat
      ? two(subtotal - saleLines.fold<int>(0, (a, l) => a + (l['total']! as int) - (l['vat']! as int)))
      : s['discount']! as int;
  // VAT by category as the RxPOS apps keep it on a sale (net is the value before VAT; here VAT is inside the price).
  // Sales from before categories have none, and RxPOS shows their VAT as one "not classified" row.
  final vatRows = db.select(
      'SELECT tax_category AS c, MAX(vat_rate_bp) AS bp, SUM(total - vat) AS net, SUM(vat) AS tax FROM sale_line '
      'WHERE sale_id = ? AND tax_category IS NOT NULL GROUP BY tax_category',
      [saleId]);
  final breakdown = [
    for (final c in TaxCategory.values)
      for (final r in vatRows)
        if (r['c'] == c.code)
          {'category': c.code, 'efris': c.efris, 'rate': c == TaxCategory.standard ? (r['bp']! as int) / 100 : 0, 'net': r['net'], 'tax': r['tax']},
  ];
  final pays = db.select('SELECT * FROM payment WHERE sale_id = ? ORDER BY rowid', [saleId]);
  final ins = db.select('SELECT * FROM sale_insurance WHERE sale_id = ?', [saleId]);
  final paid = pays.where((p) => p['method'] != 'credit').fold<int>(0, (a, p) => a + (p['amount']! as int));
  final tendered = pays.where((p) => p['method'] != 'credit').fold<int>(0, (a, p) => a + (p['tendered']! as int));
  final split = pays.length > 1;
  final one = pays.isEmpty ? 'cash' : pays.first['method']! as String;
  String nameOf(Map<String, Object?> p) => (p['label'] as String? ?? '').isNotEmpty ? p['label']! as String : _methodName[p['method']]!;
  // Rewards come off inside the discount here; RxPOS keeps them apart from it.
  final rewards = {for (final w in db.select('SELECT * FROM sale_reward WHERE sale_id = ?', [saleId])) w['kind']! as String: w};
  final rewardOff = rewards.values.fold<int>(0, (a, w) => a + (w['amount']! as int));
  // The points it earned. After a return (not a void, which RxPOS counts as a refund) RxPOS keeps the sale's points as
  // they were, so the sale goes again with what it earns now, plus any points given back, so the client's balance is the
  // same in both apps.
  final pts = db.select('''
    SELECT COALESCE(SUM(CASE WHEN kind = 'earn' THEN points END), 0) AS earned,
      COALESCE(SUM(CASE WHEN kind IN ('earn', 'earn_back', 'spend_back') THEN points END), 0) AS now
    FROM loyalty_entry WHERE sale_id = ?''', [saleId]).first;
  final earned = s['void_at'] != null ? pts['earned']! as int : pts['now']! as int;
  return {
    'id': saleId, 'number': s['number'], 'date': _iso(s['at']! as int), 'type': s['price_list'], 'branchId': branch,
    'items': items, 'subtotal': subtotal, 'discount': max<num>(0, offBeforeVat - rewardOff), 'tax': s['vat'], 'total': s['total'],
    if (breakdown.isNotEmpty) ...{'taxRate': Vat(db).standardBp / 100, 'taxBreakdown': breakdown},
    if (rewards.isNotEmpty)
      'rewards': {
        if (rewards['points'] case final p?) ...{'points': p['points'], 'pointsValue': p['amount']},
        if (rewards['voucher'] case final v?) ...{'voucherId': v['voucher_id'], 'voucherCode': v['code'], 'voucherValue': v['amount']},
      },
    if (earned > 0) 'pointsEarned': earned,
    'payment': split ? 'Split' : pays.isEmpty ? _methodName[one] : nameOf(pays.first), 'paid': paid, 'tendered': tendered,
    if (split)
      'payments': [
        for (final p in pays)
          {'method': nameOf(p), 'type': _methodType[p['method']], 'amount': p['amount'],
            if ((p['reference'] as String? ?? '').isNotEmpty) 'ref': p['reference']},
      ],
    if (!split && pays.isNotEmpty && (pays.first['reference'] as String? ?? '').isNotEmpty) 'paymentRef': pays.first['reference'],
    'bankId': 'cash-drawer',
    'customerId': s['customer_id'] ?? 'walk-in', 'customerName': s['client'] ?? 'Walk-in Customer', 'cashier': s['who'],
    if (ins.isNotEmpty)
      'insurance': {
        'insurerId': ins.first['insurer_id'], 'insurer': ins.first['insurer_name'], 'schemeId': ins.first['scheme_id'],
        'scheme': ins.first['scheme_name'], 'memberNo': ins.first['member_no'], 'share': ins.first['share'],
      },
    'status': s['void_at'] == null ? 'completed' : 'refunded',
    if (s['void_at'] != null) ...{
      'refundedBy': s['void_by'], 'refundedAt': _iso(s['void_at']! as int), 'refundReason': s['void_reason'],
    },
    'source': 'RxPos Pro',
    ..._rxposRegister(db, saleId),
  };
}

int _lineCost(AppDatabase db, String lineId, int qty) {
  final r = db.select('SELECT COALESCE(SUM(-m.qty * b.cost), 0) AS c FROM stock_movement m JOIN batch b ON b.id = m.batch_id '
      "WHERE m.line_id = ? AND m.kind = 'sale'", [lineId]).first['c']! as int;
  return qty == 0 ? 0 : (r / qty).round();
}

/// A return of part of a sale, as RxPOS keeps one: a sale record of its own with negative amounts and `returnOf`.
Map<String, Object?>? rxposCreditNote(AppDatabase db, String returnId, String branch) {
  final r = db.select(
      'SELECT r.*, s.number AS sale_number, s.customer_id, s.price_list, c.name AS client, u.name AS who FROM sale_return r '
      'JOIN sale s ON s.id = r.sale_id JOIN app_user u ON u.id = r.user_id LEFT JOIN customer c ON c.id = s.customer_id WHERE r.id = ?',
      [returnId]);
  if (r.isEmpty) return null;
  final x = r.first;
  final items = [
    for (final l in db.select(
        'SELECT rl.*, sl.product_id, sl.name, sl.unit_price, '
        '(SELECT COUNT(*) FROM sale_line o WHERE o.sale_id = sl.sale_id AND o.line_no < sl.line_no) AS line '
        'FROM return_line rl JOIN sale_line sl ON sl.id = rl.sale_line_id WHERE rl.return_id = ? ORDER BY sl.line_no',
        [returnId]))
      {
        'id': l['product_id'], 'name': l['name'], 'price': l['unit_price'], 'qty': -(l['qty']! as int), 'total': -(l['amount']! as int),
        // Which line of the sale it was, as RxPOS returns keep it (src/returns.ts): the EFRIS credit note credits that line.
        'line': l['line'],
        'alloc': [
          for (final a in db.select(
              'SELECT m.batch_id, b.batch_no, b.expiry, SUM(m.qty) AS q FROM stock_movement m JOIN batch b ON b.id = m.batch_id '
              "WHERE m.doc_id = ? AND m.line_id = ? AND m.kind = 'sale_return' GROUP BY m.batch_id",
              [returnId, l['sale_line_id']]))
            {'batchId': a['batch_id'], 'qty': -(a['q']! as int), 'batch': a['batch_no'], 'expiry': a['expiry'] ?? ''},
        ],
      },
  ];
  final back = db.select("SELECT method, amount FROM refund_payment WHERE return_id = ? AND method <> 'credit'", [returnId]);
  final money = back.fold<int>(0, (a, p) => a + (p['amount']! as int));
  final amount = x['amount']! as int;
  return {
    'id': returnId, 'number': x['number'], 'date': _iso(x['at']! as int), 'branchId': branch, 'cashier': x['who'],
    'returnOf': x['sale_id'], 'returnOfNumber': x['sale_number'], 'type': x['price_list'],
    'customerId': x['customer_id'] ?? 'walk-in', 'customerName': x['client'] ?? 'Walk-in Customer',
    'items': items, 'subtotal': -amount, 'discount': 0, 'tax': -(x['vat']! as int), 'total': -amount,
    'paid': -money, 'tendered': -money, 'payment': back.isEmpty ? 'Credit' : _methodName[back.first['method']], 'bankId': 'cash-drawer',
    'status': 'completed', 'refundReason': x['reason'], 'source': 'RxPos Pro',
  };
}

/// A team chat message as the RxPOS apps keep one: General ("team") or a private chat (`dm:<id>:<id>`). A message that
/// came from RxPOS keeps the rest of its record (attachments, calls), so editing or deleting it here takes nothing away.
Map<String, Object?> rxposMessage(Map<String, Object?> m, String branch) {
  final id = m['id']! as String;
  final updated = m['updated_at']! as int;
  final deleted = m['deleted'] == 1;
  Map<String, Object?> base = {};
  try {
    final v = jsonDecode((m['rec'] as String?) ?? '{}');
    if (v is Map) base = v.cast<String, Object?>();
  } on FormatException {
    base = {};
  }
  Object? reply;
  try {
    reply = m['reply_to'] == null ? null : jsonDecode(m['reply_to']! as String);
  } on FormatException {
    reply = null;
  }
  final edited = m['edited_at'] as int? ?? (updated > (m['at']! as int) && !deleted ? updated : null);
  final rec = <String, Object?>{
    ...base,
    'id': id, 'date': _iso(m['at']! as int), 'fromId': m['from_id'], 'fromName': m['from_name'],
    'conv': m['conv'] ?? 'team', 'channel': base['channel'] ?? 'team', 'branchId': base['branchId'] ?? branch, 'text': m['text'],
    if (reply != null && !deleted) 'replyTo': reply,
    if (m['forwarded'] == 1 && !deleted) 'forwarded': true,
    if (deleted) ...{'deleted': true, 'deletedAt': _iso(updated)},
    if (!deleted && edited != null) 'editedAt': _iso(edited),
    'updatedAt': _iso(updated),
  };
  if (deleted) {
    rec.remove('attachment');
    rec.remove('replyTo');
    rec.remove('forwarded');
  }
  return {'t': 'messages', 'id': id, 'at': _iso(updated), 'op': 'msg-$id-$updated', 'rec': rec};
}

/// A reaction or star (chatMarks), a pin (chatPins) or a read mark (chatReads) made here, as the RxPOS apps keep them.
/// A reaction and star both taken off, or a pin taken off, goes as a deletion.
Map<String, Object?> rxposChatChange(String table, Map<String, Object?> r) {
  final id = r['id']! as String;
  final updated = r['updated_at']! as int;
  final op = '$table-$id-$updated';
  if (r['gone'] == 1) return {'t': table, 'id': id, 'deleted': true, 'at': _iso(updated), 'op': op};
  final rec = switch (table) {
    'chatMarks' => {'id': id, 'msgId': r['msg_id'], 'userId': r['user_id'], 'userName': r['user_name'], 'conv': r['conv'],
        'emoji': r['emoji'], 'star': r['star'] == 1},
    'chatPins' => {'id': id, 'conv': r['conv'], 'msgId': r['msg_id'], 'by': r['by_name'], 'at': _iso(r['at']! as int)},
    _ => {'id': id, 'conv': r['conv'], 'userId': r['user_id'], 'at': _iso(r['at']! as int)},
  };
  return {'t': table, 'id': id, 'rec': {...rec, 'updatedAt': _iso(updated)}, 'at': _iso(updated), 'op': op};
}

const _chatTables = {'chatMarks': 'team_mark', 'chatPins': 'team_pin', 'chatReads': 'team_read'};

/// Whether a conversation from RxPOS belongs here: General, or a private chat with someone who signs in on this PC.
bool _chatHere(AppDatabase db, String conv) {
  if (conv == 'team') return true;
  if (!conv.startsWith('dm:')) return false; // client conversations (WhatsApp and SMS logs) stay in the RxPOS apps
  final ids = conv.substring(3).split(':');
  return ids.length == 2 && db.select('SELECT 1 FROM app_user WHERE id IN (?, ?) AND id <> ?', [ids[0], ids[1], rxposUserId]).isNotEmpty;
}

/// Applies a reaction, pin or read mark from the RxPOS apps, unless a newer change of ours is still waiting to go up.
bool _chatRow(AppDatabase db, String t, String id, Map<String, Object?>? rec, int at) {
  final table = _chatTables[t]!;
  final had = db.select('SELECT updated_at, sent_at FROM $table WHERE id = ?', [id]);
  if (had.isNotEmpty && (had.first['sent_at'] == null || (had.first['updated_at']! as int) > at)) return false;
  if (rec == null) {
    if (had.isEmpty) return false;
    if (t == 'chatReads') {
      db.execute('DELETE FROM team_read WHERE id = ?', [id]);
    } else {
      db.execute('UPDATE $table SET gone = 1, updated_at = ?, sent_at = ? WHERE id = ?', [at, at, id]);
    }
    return true;
  }
  final conv = _str(rec['conv']);
  if (!_chatHere(db, conv)) return false;
  switch (t) {
    case 'chatMarks':
      final emoji = _str(rec['emoji']);
      final star = rec['star'] == true;
      db.execute(
          'INSERT INTO team_mark (id, msg_id, user_id, user_name, conv, emoji, star, gone, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET user_name = excluded.user_name, emoji = excluded.emoji, star = excluded.star, gone = excluded.gone, '
          'updated_at = excluded.updated_at, sent_at = excluded.sent_at',
          [id, _str(rec['msgId']), _str(rec['userId']), _str(rec['userName']), conv, emoji.length > 16 ? emoji.substring(0, 16) : emoji,
            star ? 1 : 0, emoji.isEmpty && !star ? 1 : 0, at, at]);
    case 'chatPins':
      db.execute(
          'INSERT INTO team_pin (id, conv, msg_id, by_name, at, gone, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, 0, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET by_name = excluded.by_name, at = excluded.at, gone = 0, updated_at = excluded.updated_at, sent_at = excluded.sent_at',
          [id, conv, _str(rec['msgId']), _str(rec['by']), _ms(rec['at'], at), at, at]);
    default:
      final userId = _str(rec['userId']);
      if (userId.isEmpty) return false;
      db.execute(
          'INSERT INTO team_read (id, conv, user_id, at, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET at = MAX(team_read.at, excluded.at), updated_at = excluded.updated_at, sent_at = excluded.sent_at',
          [id, conv, userId, _ms(rec['at'], 0), at, at]);
  }
  return true;
}

// ---------------------------------------------------------------- RxPOS → RxPos Pro

const rxposUserId = 'rxpos-link';

int _ms(Object? iso, [int fallback = 0]) => DateTime.tryParse('${iso ?? ''}')?.millisecondsSinceEpoch ?? fallback;
int _int(Object? v) => v is num ? v.round() : (int.tryParse('${v ?? ''}') ?? 0);
String _str(Object? v) => v == null ? '' : '$v';

/// The person RxPOS's own work is put under here (it has no PIN and cannot sign in).
void _ensureLinkUser(AppDatabase db) {
  db.execute("INSERT OR IGNORE INTO app_user (id, name, role, max_discount_pct, active, updated_at) VALUES (?, 'Other tills', 'cashier', 0, 0, 0)",
      [rxposUserId]);
}

/// Keys left out of every kept record: passwords, PINs and their hashes, salts, secrets, tokens and API keys.
final _secretKey = RegExp(r'^(password|salt|secret|token|totp)|(password|pass|hash|salt|secret|token|apikey|privatekey|secretkey|accesskey|pin|otp|codes)$', caseSensitive: false);

Object? _withoutSecrets(Object? v) => switch (v) {
      Map() => {
          for (final e in v.entries)
            if (!_secretKey.hasMatch('${e.key}')) '${e.key}': _withoutSecrets(e.value),
        },
      List() => [for (final x in v) _withoutSecrets(x)],
      _ => v,
    };

/// Keeps one record from the RxPOS cloud as it came (its newest copy), whatever its kind. Secrets are left out.
void keepRxposRecord(AppDatabase db, Map<String, Object?> c) {
  final t = _str(c['t']);
  final id = _str(c['id']);
  if (t.isEmpty || id.isEmpty) return;
  final rec = c['rec'];
  final deleted = c['deleted'] == true;
  final at = _ms(rec is Map ? rec['updatedAt'] ?? c['at'] : c['at'], DateTime.now().millisecondsSinceEpoch);
  db.execute(
      'INSERT INTO rxpos_record (t, id, rec, at, deleted) VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT (t, id) DO UPDATE SET rec = CASE WHEN excluded.deleted = 1 THEN rxpos_record.rec ELSE excluded.rec END, '
      'at = excluded.at, deleted = excluded.deleted WHERE excluded.at >= rxpos_record.at',
      [t, id, rec is Map ? jsonEncode(_withoutSecrets(rec)) : '{}', at, deleted ? 1 : 0]);
  if (t == 'sales') keepRxposOwed(db, id);
}

/// What the client and the insurer owe on one sale kept from the cloud, as the RxPOS apps count it (src/insurance.ts
/// clientOwes and insurerShare), from its newest copy in rxpos_record. The same as migration 041.
void keepRxposOwed(AppDatabase db, String id) {
  db.execute('DELETE FROM rxpos_owed WHERE id = ?', [id]);
  db.execute('''
    INSERT INTO rxpos_owed (id, customer_id, client, insurer_id, insurer)
    SELECT id, customer_id,
      CASE WHEN refunded THEN 0 ELSE CAST(ROUND(total - paid - share) AS INTEGER) END,
      insurer_id,
      CASE WHEN refunded THEN 0 ELSE CAST(ROUND(share) AS INTEGER) END
    FROM (
      SELECT id,
        NULLIF(NULLIF(json_extract(rec, '\$.customerId'), 'walk-in'), '') AS customer_id,
        COALESCE(json_extract(rec, '\$.status') = 'refunded', 0) AS refunded,
        COALESCE(CAST(json_extract(rec, '\$.total') AS REAL), 0) AS total,
        COALESCE(CAST(json_extract(rec, '\$.paid') AS REAL), CAST(json_extract(rec, '\$.total') AS REAL), 0) AS paid,
        CASE WHEN json_type(rec, '\$.insurance') = 'object' THEN json_extract(rec, '\$.insurance.insurerId') END AS insurer_id,
        CASE WHEN json_type(rec, '\$.insurance') <> 'object' OR json_type(rec, '\$.insurance') IS NULL THEN 0
          WHEN json_extract(rec, '\$.returnOf') IS NOT NULL THEN MIN(0, COALESCE(CAST(json_extract(rec, '\$.insurance.share') AS REAL), 0))
          ELSE MAX(0, COALESCE(CAST(json_extract(rec, '\$.insurance.share') AS REAL), 0)) END AS share
      FROM rxpos_record WHERE t = 'sales' AND deleted = 0 AND id = ?
    )''', [id]);
}

/// Applies one change from the RxPOS cloud. Returns true when it changed something here.
bool applyRxposChange(AppDatabase db, Map<String, Object?> c, {String branch = 'main'}) {
  final t = c['t'];
  final id = _str(c['id']);
  final rec = c['rec'];
  if (id.isEmpty) return false;
  if (c['deleted'] == true || rec is! Map<String, Object?>) {
    if (t == 'products') db.execute('UPDATE product SET active = 0 WHERE id = ?', [id]);
    if (_chatTables.containsKey(t)) return _chatRow(db, t! as String, id, null, _ms(c['at'], DateTime.now().millisecondsSinceEpoch));
    if (t == 'users') {
      // An account deleted in RxPOS can no longer sign in here, and leaves the Users page as it does there.
      db.execute('UPDATE app_user SET active = 0, deleted = 1, pass_hash = NULL WHERE id = ? AND rxpos_role IS NOT NULL', [id]);
      return true;
    }
    if (t == 'drafts') {
      // A held sale charged or thrown away at an RxPOS till: it leaves the held sales here too.
      final had = db.select('SELECT 1 FROM held_sale WHERE id = ?', [id]).isNotEmpty;
      db.execute('DELETE FROM held_sale WHERE id = ?', [id]);
      db.execute('DELETE FROM held_sale_gone WHERE id = ?', [id]); // RxPOS knows already
      return had;
    }
    if (_rxposMoreGone(db, '$t', id, _ms(c['at'], DateTime.now().millisecondsSinceEpoch))) return true;
    return t == 'products';
  }
  final at = _ms(rec['updatedAt'] ?? c['at'], DateTime.now().millisecondsSinceEpoch);
  switch (t) {
    case 'users':
      applyRxposUser(db, id, rec, at: at);
      return true;
    case 'roles':
      // A role made or changed in RxPOS: its people's rights here follow (rxpos_accounts.dart).
      refreshRxposRole(db, id);
      return true;
    case 'products':
      return _product(db, id, rec, at);
    case 'settings':
      return _settings(db, rec);
    case 'vouchers':
      return _voucher(db, id, rec, at);
    case 'drafts':
      return _heldFromRxpos(db, id, rec, at, branch);
    case 'sales':
      return _salePoints(db, id, rec, at);
    case 'payments':
      // A client paying what they owe, at an RxPOS app.
      if (rec['kind'] != 'customer') return _otherPayment(db, id, rec, at) ?? false;
      if (db.select('SELECT 1 FROM customer_payment WHERE id = ?', [id]).isNotEmpty) return false;
      final client = _str(rec['partyId']);
      final amount = _int(rec['amount']);
      if (amount <= 0 || db.select('SELECT 1 FROM customer WHERE id = ?', [client]).isEmpty) return false;
      _ensureLinkUser(db);
      final when = _ms(rec['date'], at);
      db.execute(
          'INSERT INTO customer_payment (id, number, customer_id, amount, method, reference, at, day, user_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, 'CLOUD-${id.length > 12 ? id.substring(0, 12) : id}', client, amount, _moneyMethod(rec['method']), '', when,
            dayOf(DateTime.fromMillisecondsSinceEpoch(when)), rxposUserId,
            'Paid at another till${_str(rec['by']).isEmpty ? '' : ' to ${_str(rec['by'])}'}${_str(rec['note']).isEmpty ? '' : ': ${_str(rec['note'])}'}']);
      return true;
    case 'expenses':
      if (db.select('SELECT 1 FROM expense WHERE id = ?', [id]).isNotEmpty) return false;
      final amount = _int(rec['amount']);
      if (amount <= 0) return false;
      _ensureLinkUser(db);
      final when = _ms(rec['date'], at);
      final method = _moneyMethod(rec['method']);
      db.execute(
          'INSERT INTO expense (id, number, category, payee, amount, method, reference, at, day, user_id, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, 'CLOUD-${id.length > 12 ? id.substring(0, 12) : id}', _expenseCategory(rec['categoryId']), _str(rec['payee']), amount,
            method == 'card' ? 'bank' : method, '', when, dayOf(DateTime.fromMillisecondsSinceEpoch(when)), rxposUserId,
            'At another till${_str(rec['recordedBy']).isEmpty ? '' : ' by ${_str(rec['recordedBy'])}'}: ${_str(rec['description'])}']);
      return true;
    case 'messages':
      final conv = _str(rec['conv']).isEmpty ? 'team' : _str(rec['conv']);
      if (!_chatHere(db, conv)) return false; // client conversations, and private chats of people not on this PC
      final had = db.select('SELECT updated_at, sent_at FROM team_message WHERE id = ?', [id]);
      // A change of ours still waiting to go up is newer than what the cloud has.
      if (had.isNotEmpty && (had.first['sent_at'] == null || (had.first['updated_at']! as int) > at)) return false;
      final deleted = rec['deleted'] == true;
      final text = _str(rec['text']);
      final reply = rec['replyTo'] is Map && !deleted ? jsonEncode(rec['replyTo']) : null;
      final edited = deleted ? null : _ms(rec['editedAt'], 0);
      db.execute(
          'INSERT INTO team_message (id, at, from_id, from_name, text, deleted, updated_at, sent_at, conv, reply_to, forwarded, edited_at, rec) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET text = excluded.text, deleted = excluded.deleted, updated_at = excluded.updated_at, sent_at = excluded.sent_at, '
          'conv = excluded.conv, reply_to = excluded.reply_to, forwarded = excluded.forwarded, edited_at = excluded.edited_at, rec = excluded.rec',
          [id, _ms(rec['date'], at), _str(rec['fromId']), _str(rec['fromName']).isEmpty ? 'Another till' : _str(rec['fromName']),
            deleted ? '' : (text.length > 4000 ? text.substring(0, 4000) : text), deleted ? 1 : 0, at, at, conv, reply,
            rec['forwarded'] == true && !deleted ? 1 : 0, edited == null || edited == 0 ? null : edited, jsonEncode(rec)]);
      return true;
    case 'chatMarks':
    case 'chatPins':
    case 'chatReads':
      return _chatRow(db, t! as String, id, rec, at);
    case 'customers':
      if (_newer(db, 'customer', id, at)) {
        // The policy number is insuranceNo (RxPOS's insurance is the insurer's name); a date of birth only when it reads as one.
        // A record without the field (an older RxPOS) keeps what is here.
        final had = db.select('SELECT birth_date, client_type, insurance_no FROM customer WHERE id = ?', [id]).firstOrNull;
        final dob = rec.containsKey('dob') ? _str(rec['dob']) : (had?['birth_date'] as String? ?? '');
        final type = rec.containsKey('type')
            ? _clientTypeName.entries.where((e) => e.value == _str(rec['type'])).firstOrNull?.key ?? ''
            : (had?['client_type'] as String? ?? '');
        db.execute(
            'INSERT INTO customer (id, name, phone, email, address, credit_limit, allergies, insurance_no, note, active, birth_date, '
            'client_type, updated_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, '
            'email = excluded.email, address = excluded.address, credit_limit = excluded.credit_limit, allergies = excluded.allergies, '
            'insurance_no = excluded.insurance_no, note = excluded.note, active = excluded.active, birth_date = excluded.birth_date, '
            'client_type = excluded.client_type, updated_at = excluded.updated_at',
            [id, _str(rec['name']).isEmpty ? 'Client' : _str(rec['name']), _str(rec['phone']), _str(rec['email']), _str(rec['address']),
              _int(rec['creditLimit']).clamp(0, 1 << 40), _str(rec['allergies']),
              rec.containsKey('insuranceNo') ? _str(rec['insuranceNo']) : (had?['insurance_no'] as String? ?? ''), _str(rec['notes']),
              rec['inactive'] == true ? 0 : 1, RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dob) ? dob : null, type, at]);
        return true;
      }
      return false;
    case 'suppliers':
      if (_newer(db, 'supplier', id, at)) {
        final name = _str(rec['name']).isEmpty ? 'Supplier' : _str(rec['name']);
        // Two suppliers of one name: RxPOS's is kept under its own id with a mark, as names here are unique.
        final clash = db.select('SELECT id FROM supplier WHERE name = ? COLLATE NOCASE AND id <> ?', [name, id]).isNotEmpty;
        db.execute(
            'INSERT INTO supplier (id, name, phone, email, address, contact, tin, active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
            'ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, email = excluded.email, '
            'address = excluded.address, contact = excluded.contact, tin = excluded.tin, active = excluded.active, updated_at = excluded.updated_at',
            [id, clash ? '$name (cloud)' : name, _str(rec['phone']), _str(rec['email']), _str(rec['address']), _str(rec['contact']),
              _str(rec['tin']), rec['inactive'] == true ? 0 : 1, at]);
        return true;
      }
      return false;
    case 'batches':
      final pid = _str(rec['productId']);
      if (pid.isEmpty || !_hasProduct(db, pid, rec)) return false;
      final expiry = _str(rec['expiry']);
      db.execute(
          'INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET batch_no = excluded.batch_no, expiry = excluded.expiry, cost = excluded.cost',
          [id, pid, _str(rec['batch']), RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(expiry) ? expiry : null, _int(rec['cost']).clamp(0, 1 << 40),
            _ms(rec['received'], at)]);
      return true;
    case 'movements':
      // Only this till's branch: other branches keep their own stock.
      if (_str(rec['branchId']).isNotEmpty && _str(rec['branchId']) != branch) return false;
      if (db.select('SELECT 1 FROM stock_movement WHERE id = ?', [id]).isNotEmpty) return false;
      final qty = _int(rec['qty']);
      final pid = _str(rec['productId']);
      if (qty == 0 || pid.isEmpty || !_hasProduct(db, pid, rec)) return false;
      var batchId = _str(rec['batchId']);
      if (batchId.isEmpty || db.select('SELECT 1 FROM batch WHERE id = ?', [batchId]).isEmpty) {
        // RxPOS lets a movement have no batch: here it goes on the medicine's "no batch" line.
        batchId = 'rxpos-nobatch-$pid';
        db.execute("INSERT OR IGNORE INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, 'No batch', NULL, 0, ?)",
            [batchId, pid, at]);
      }
      _ensureLinkUser(db);
      final when = _ms(rec['date'], at);
      var day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
      var note = '${_str(rec['type'])} ${_str(rec['ref'])} at another till${_str(rec['user']).isEmpty ? '' : ' by ${_str(rec['user'])}'}'.trim();
      if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) {
        // A day already closed here keeps its figures: the movement lands on today, saying when it happened.
        note = '$note (made $day)';
        day = dayOf(DateTime.now());
        if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) return false;
      }
      final type = _str(rec['type']);
      final kind = switch (type) {
        'Sale' || 'Sale edit' => 'sale',
        'Refund' => 'sale_return',
        'Purchase' || 'Opening stock' || 'Purchase edit' || 'Supplier return' => qty > 0 ? 'receive' : 'adjust',
        'Stock count' => 'count',
        'Transfer out' => 'transfer_out',
        'Transfer in' => 'transfer_in',
        'Expired write-off' => 'expire',
        _ => 'adjust',
      };
      db.execute(
          'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
          "VALUES (?, ?, ?, ?, ?, ?, ?, 'rxpos', ?, ?, ?)",
          [id, when, day, batchId, pid, qty, kind, _str(rec['ref']).isEmpty ? id : _str(rec['ref']), rxposUserId, note]);
      return true;
  }
  return _applyRxposMoney(db, '$t', id, rec, at, branch) ?? _applyRxposMore(db, '$t', id, rec, at, branch);
}

/// A voucher issued, cancelled or used at an RxPOS till. One of this till's own comes back only to say it was used or
/// cancelled there; a voucher here is never changed in any other way.
bool _voucher(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final had = db.select('SELECT cancelled_at FROM voucher WHERE id = ?', [id]);
  var changed = false;
  if (had.isEmpty) {
    final code = normaliseVoucherCode(_str(rec['code']));
    final worth = _int(rec['value']);
    if (worth <= 0 || !RegExp(r'^V-[A-Z2-9]{6}$').hasMatch(code)) return false;
    if (db.select('SELECT 1 FROM voucher WHERE code = ?', [code]).isNotEmpty) return false; // a code already taken here
    final expiry = _str(rec['expiry']);
    final client = _str(rec['customerId']);
    _ensureLinkUser(db);
    db.execute(
        'INSERT INTO voucher (id, code, worth, expires, customer_id, note, created_at, created_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [id, code, worth, expiry.length >= 10 ? expiry.substring(0, 10) : null,
          client.isNotEmpty && db.select('SELECT 1 FROM customer WHERE id = ?', [client]).isNotEmpty ? client : null,
          _upTo('Issued at another till${_str(rec['note']).isEmpty ? '' : ': ${_str(rec['note'])}'}', 200),
          _ms(rec['created'] ?? rec['createdAt'], at), rxposUserId]);
    changed = true;
  }
  if (rec['cancelled'] == true && (had.isEmpty || had.first['cancelled_at'] == null)) {
    _ensureLinkUser(db);
    db.execute('UPDATE voucher SET cancelled_at = ?, cancelled_by = ? WHERE id = ?', [_ms(rec['cancelledAt'], at), rxposUserId, id]);
    changed = true;
  }
  final usedHere = db.select('SELECT 1 FROM voucher_use WHERE voucher_id = ?', [id]).isNotEmpty;
  final usedThere = rec['usedAt'] != null || rec['usedSaleId'] != null;
  final saleHere = db.select('SELECT 1 FROM sale WHERE id = ?', [_str(rec['usedSaleId'])]).isNotEmpty;
  if (usedThere && !usedHere && !saleHere) {
    db.execute('INSERT OR IGNORE INTO voucher_outside_use (voucher_id, at, ref) VALUES (?, ?, ?)',
        [id, _ms(rec['usedAt'], at), _str(rec['usedNumber'])]);
    changed = true;
  } else if (!usedThere) {
    // Good again at RxPOS (its sale refunded).
    changed = db.select('SELECT 1 FROM voucher_outside_use WHERE voucher_id = ?', [id]).isNotEmpty || changed;
    db.execute('DELETE FROM voucher_outside_use WHERE voucher_id = ?', [id]);
  }
  return changed;
}

/// The loyalty points a sale at an RxPOS till earned and spent, for its client's balance here. A refund takes them
/// back, as RxPOS does. The sale itself (its money and stock) stays in RxPOS: its stock comes as movements.
bool _salePoints(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  // Another RxPos Pro till's sale counts too: tills share loyalty only through the RxPOS cloud.
  if (rec['returnOf'] != null) return false;
  final client = _str(rec['customerId']);
  if (client.isEmpty || client == 'walk-in' || db.select('SELECT 1 FROM customer WHERE id = ?', [client]).isEmpty) return false;
  final rewards = rec['rewards'] is Map ? rec['rewards']! as Map : const {};
  final net = rec['status'] == 'refunded' || rec['deleted'] == true ? 0 : _int(rec['pointsEarned']) - _int(rewards['points']);
  final had = db.select('SELECT points FROM outside_points WHERE id = ?', [id]);
  if (had.isEmpty && net == 0) return false;
  if (had.isNotEmpty && had.first['points'] == net) return false;
  db.execute(
      'INSERT INTO outside_points (id, customer_id, points, ref, at, updated_at) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET points = excluded.points, updated_at = excluded.updated_at',
      [id, client, net, _str(rec['number']), _ms(rec['date'], at), at]);
  return true;
}

String _upTo(String t, int n) => t.length > n ? t.substring(0, n) : t;

String _moneyMethod(Object? name) => switch (_str(name).toLowerCase()) {
      'cash' => 'cash',
      'mobile money' || 'momo' || 'mtn momo' || 'airtel money' => 'mobile_money',
      'card' => 'card',
      _ => 'bank',
    };

/// RxPOS keeps expense categories as ids like expcat-electricity; here a category is its name.
String _expenseCategory(Object? id) {
  final s = _str(id).replaceFirst('expcat-', '').replaceAll('-', ' ').trim();
  return s.isEmpty ? 'Other' : '${s[0].toUpperCase()}${s.substring(1)}';
}

bool _newer(AppDatabase db, String table, String id, int at) {
  final had = db.select('SELECT updated_at FROM $table WHERE id = ?', [id]);
  return had.isEmpty || (had.first['updated_at'] as int? ?? 0) <= at;
}

/// A medicine RxPOS refers to but never sent (one of its built-in catalogue, say): made here from what is known.
bool _hasProduct(AppDatabase db, String pid, Map<String, Object?> rec) {
  if (db.select('SELECT 1 FROM product WHERE id = ?', [pid]).isNotEmpty) return true;
  // A standard medicine (cat-N) the other tills lay under the pharmacy's own and never send while it is unchanged.
  if (StandardCatalogue.loaded?.byId(pid) case final e?) return _product(db, pid, standardMedicineRecord(e), 0);
  final name = _str(rec['productName']).isNotEmpty ? _str(rec['productName']) : 'Medicine $pid';
  return _product(db, pid, {'name': name, 'price': 0}, 0);
}

bool _product(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (!_newer(db, 'product', id, at)) return false;
  final name = _str(rec['name']).trim();
  if (name.isEmpty) return false;
  var barcode = _str(rec['barcode']).trim();
  if (barcode.isNotEmpty && db.select('SELECT 1 FROM product WHERE barcode = ? AND id <> ?', [barcode, id]).isNotEmpty) barcode = '';
  final price = _int(rec['price']).clamp(0, 1 << 40);
  final wholesale = rec['wholesale'] == null ? null : _int(rec['wholesale']).clamp(0, 1 << 40);
  // The VAT category: RxPOS merges a medicine field by field, so a record without one leaves the category here as it
  // is (a new medicine is then not classified yet). The rate follows from the category and the pharmacy's VAT.
  final had = db.select('SELECT tax_category FROM product WHERE id = ?', [id]).firstOrNull;
  final category = rec.containsKey('taxCategory') ? TaxCategory.of(rec['taxCategory'])?.code : had?['tax_category'] as String?;
  final vat = Vat(db).rateBp(category);
  db.execute(
      'INSERT INTO product (id, name, generic, form, unit, barcode, retail_price, wholesale_price, cost, reorder_level, category, shelf, '
      'rx_only, controlled, vat_rate_bp, active, updated_at, tax_category) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET name = excluded.name, generic = excluded.generic, form = excluded.form, unit = excluded.unit, '
      'barcode = excluded.barcode, retail_price = excluded.retail_price, wholesale_price = excluded.wholesale_price, cost = excluded.cost, '
      'reorder_level = excluded.reorder_level, category = excluded.category, shelf = excluded.shelf, rx_only = excluded.rx_only, '
      'controlled = excluded.controlled, vat_rate_bp = excluded.vat_rate_bp, active = excluded.active, updated_at = excluded.updated_at, '
      'tax_category = excluded.tax_category',
      [id, name, _str(rec['generic']), _str(rec['form']), _str(rec['unit']).isEmpty ? 'pc' : _str(rec['unit']),
        barcode.isEmpty ? null : barcode, price, wholesale, _int(rec['cost']).clamp(0, 1 << 40), _int(rec['reorder']),
        _str(rec['category']), _str(rec['shelf']), rec['rxOnly'] == true ? 1 : 0, rec['controlled'] == true ? 1 : 0, vat,
        rec['inactive'] == true ? 0 : 1, at, category]);
  return true;
}

/// A standard medicine as the other tills lay it: the list's name, generic name, form, unit, prices, cost and barcode.
Map<String, Object?> standardMedicineRecord(CatalogueEntry e) => {
      'name': e.name, 'generic': e.generic, 'form': e.form, 'unit': e.unit, 'price': e.price, 'wholesale': e.wholesalePrice,
      'cost': e.cost, 'barcode': e.barcode,
    };

/// Standard medicines that came in before the list was known here (under their id, "Medicine cat-12", or a sale line's
/// name, with no price) get their name, form, prices and the rest from the list. Only those never changed anywhere
/// (still at time 0); one changed at a till came with its own record and is left as it is. Returns how many.
int fillStandardMedicines(AppDatabase db, StandardCatalogue list) {
  var n = 0;
  final rows = db.select("SELECT id, name, retail_price FROM product WHERE id GLOB 'cat-[0-9]*' AND updated_at = 0");
  for (final r in rows) {
    final e = list.byId(r['id']! as String);
    if (e == null || (r['name'] == e.name && r['retail_price'] == e.price)) continue;
    if (_product(db, r['id']! as String, standardMedicineRecord(e), 0)) n++;
  }
  return n;
}

/// The standard medicines laid under the pharmacy's own, as the other tills show them: every one the owner has not
/// hidden, out of stock until it is received, at the list's prices. They stay here (time 0, never sent) until someone
/// changes, sells or receives one. One hidden since, or the whole list switched off in the cloud's licence, goes again
/// if nobody used it. Returns how many were added and taken away.
({int added, int removed}) layStandardMedicines(AppDatabase db, StandardCatalogue list) {
  final hidden = {
    for (final r in db.select("SELECT id FROM rxpos_record WHERE t = 'catalogHidden' AND deleted = 0")) r['id']! as String,
  };
  final licence = db.select("SELECT rec FROM rxpos_record WHERE t = 'license' AND deleted = 0 ORDER BY at DESC LIMIT 1").firstOrNull;
  var on = true;
  if (licence != null) {
    try {
      final features = (jsonDecode(licence['rec']! as String) as Map)['features'];
      if (features is Map && features['catalog'] == false) on = false;
    } on FormatException {
      on = true;
    }
  }
  var added = 0, removed = 0;
  db.transaction(() {
    // Untouched ones that should not show: taken away when nothing refers to them.
    for (final r in db.select("SELECT id FROM product WHERE id GLOB 'cat-[0-9]*' AND updated_at = 0")) {
      final id = r['id']! as String;
      if (on && !hidden.contains(id)) continue;
      if (db.select('SELECT 1 FROM batch WHERE product_id = ? UNION ALL SELECT 1 FROM stock_movement WHERE product_id = ? '
          'UNION ALL SELECT 1 FROM sale_line WHERE product_id = ? LIMIT 1', [id, id, id]).isNotEmpty) {
        continue;
      }
      try {
        db.execute('DELETE FROM product WHERE id = ?', [id]);
        removed++;
      } on SqliteException {
        // something else still refers to it: it stays
      }
    }
    if (!on) return;
    final have = {for (final r in db.select("SELECT id FROM product WHERE id GLOB 'cat-[0-9]*'")) r['id']! as String};
    final codes = {
      for (final r in db.select('SELECT barcode FROM product WHERE barcode IS NOT NULL')) r['barcode']! as String,
    };
    final vat = Vat(db).rateBp(null);
    final insert = db.db.prepare(
        'INSERT INTO product (id, name, generic, form, unit, barcode, retail_price, wholesale_price, cost, reorder_level, category, '
        'shelf, rx_only, controlled, vat_rate_bp, active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, \'\', \'\', 0, 0, ?, 1, 0) '
        'ON CONFLICT (id) DO NOTHING');
    try {
      for (final e in list.entries) {
        if (e.number <= 0 || have.contains(e.id) || hidden.contains(e.id) || e.name.trim().isEmpty) continue;
        final code = e.barcode;
        final barcode = codes.add(code) ? code : null;
        insert.execute([e.id, e.name, e.generic, e.form, e.unit.isEmpty ? 'pc' : e.unit, barcode, e.price, e.wholesalePrice, e.cost, vat]);
        added++;
      }
    } finally {
      insert.close();
    }
  });
  return (added: added, removed: removed);
}

/// The pharmacy settings the RxPOS apps share. Only the VAT is taken: its standard rate, and the category of medicines
/// not classified yet (standard in the RxPOS apps unless the pharmacy chose otherwise). The rest of RxPOS's settings
/// stay there, and RxPos Pro never sends this record back.
bool _settings(AppDatabase db, Map<String, Object?> rec) {
  final named = _payNames(db, rec['paymentMethods']);
  var capture = false;
  if (rec['clientCapture'] case final String c when const ['off', 'optional', 'required'].contains(c) && db.setting('till.client_capture') != c) {
    db.setSetting('till.client_capture', c);
    db.setSetting('till.client_required', c == 'required');
    capture = true;
  }
  final vat = Vat(db);
  final rate = rec['taxRate'];
  final bp = ((rate is num ? rate : num.tryParse('${rate ?? ''}') ?? 0) * 100).round().clamp(0, 10000);
  final category = TaxCategory.of(rec['defaultTaxCategory']) ?? TaxCategory.standard;
  if (vat.standardBp == bp && db.setting('vat.default_category') == category.code) return named || capture;
  vat.set(standardBp: bp, unclassified: category);
  return true;
}

/// RxPOS's payment methods by name and type become the till's (`pay.list`); unchanged ones are left alone.
bool _payNames(AppDatabase db, Object? methods) {
  final l = readPayNames(methods);
  if (l == null) return false;
  final now = [for (final o in l) o.toJson()];
  if (jsonEncode(db.setting('pay.list')) == jsonEncode(now)) return false;
  db.setSetting('pay.list', now);
  db.setSetting('pay.methods', [for (final m in PayMethod.values) if (l.any((o) => o.method == m)) m.code]);
  return true;
}
