import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// Stands in for the RxPOS cloud: answers each POST /api/sync with the next reply it was given (then an empty page),
/// and keeps what was asked.
class _ScriptedCloud implements CloudTransport {
  final asked = <({Uri url, Map<String, Object?> body})>[];
  final replies = <Object>[]; // a reply's JSON, or a CloudOffline to throw
  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    final b = body == null ? const <String, Object?>{} : jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    asked.add((url: url, body: b));
    final next = replies.isEmpty ? null : replies.removeAt(0);
    if (next is CloudOffline) throw next;
    final j = next ?? {'changes': <Object>[], 'cursor': b['since'] ?? 0, 'more': false};
    return CloudReply(200, utf8.encode(jsonEncode(j)));
  }
}

void main() {
  final now = DateTime(2026, 12, 15, 9);
  DateTime at(int s) => now.add(Duration(seconds: s));
  String iso(int s) => at(s).toUtc().toIso8601String();

  /// A pharmacy linked to the RxPOS cloud, with nothing waiting to go up.
  AppDatabase linked({String url = 'https://rx.example'}) {
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Trial Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: now);
    RxposAccount(url: url, pharmacy: 'trial', email: 'h@trial.rx', token: 't').save(db);
    db.setSetting('rxpos.started', true);
    db.setSetting('rxpos.sent_seq', db.select('SELECT COALESCE(MAX(seq), 0) AS s FROM change_record').first['s']);
    return db;
  }

  Map<String, Object?> client(String id, String name, int s) =>
      {'t': 'customers', 'id': id, 'at': iso(s), 'rec': {'id': id, 'name': name, 'phone': '0772000000', 'updatedAt': iso(s)}};

  test('the sync goes straight to the RxPOS cloud server and asks for pages of 10,000, as the RxPOS apps do', () async {
    expect(const RxposAccount(url: 'https://rxposug.com').syncEndpoint('/api/sync').toString(), 'https://api.rxposug.com/api/sync');
    expect(const RxposAccount(url: 'https://www.rxposug.com/').syncEndpoint('/api/sync').toString(), 'https://api.rxposug.com/api/sync');
    expect(const RxposAccount(url: 'https://rx.example').syncEndpoint('/api/sync').toString(), 'https://rx.example/api/sync');
    // Everything else (sign-in, Mobile Money, SMS) still goes through the address the till was linked with.
    expect(const RxposAccount(url: 'https://rxposug.com').endpoint('/api/login').toString(), 'https://rxposug.com/api/login');

    final db = linked(url: 'https://rxposug.com');
    final cloud = _ScriptedCloud();
    expect((await RxposSync(db, cloud).run(now: () => at(1))).ok, isTrue);
    expect(cloud.asked.single.url.toString(), 'https://api.rxposug.com/api/sync');
    expect(cloud.asked.single.body['limit'], 10000);
  });

  test('a record this till cannot take is passed over: the rest of the page still comes in and the place moves on', () async {
    final db = linked();
    final cloud = _ScriptedCloud()
      ..replies.add({
        'changes': [
          // A held sale whose basket is not a list: taking it fails (it used to stop the whole page, round after round).
          {'t': 'drafts', 'id': 'd-bad', 'at': iso(1), 'rec': {'id': 'd-bad', 'kind': 'sale', 'data': {'cart': 'not a list'}}},
          client('c-1', 'Agnes Nambi', 1),
        ],
        'cursor': 41,
        'more': false,
      });
    final r = await RxposSync(db, cloud).run(now: () => at(2));
    expect(r.ok, isTrue);
    expect(db.select("SELECT name FROM customer WHERE id = 'c-1'").single['name'], 'Agnes Nambi');
    expect(db.setting('rxpos.cursor'), 41);
    expect(db.setting('rxpos.skipped'), 1);
  });

  test('a reply that cannot be read is shown as the reason, and the quick rounds wait longer after each failure', () async {
    final db = linked();
    final cloud = _ScriptedCloud()..replies.add({'changes': [1, 2], 'cursor': 9, 'more': false});
    final link = RxposSync(db, cloud);
    final r = await link.run(now: () => at(0));
    expect(r.ok, isFalse);
    expect(link.lastError, startsWith('The sync stopped part-way'));
    expect(db.setting('rxpos.cursor'), isNull, reason: 'nothing of the page was taken, so it comes again');
    expect(link.due(at(0)), isFalse);
    expect(link.due(at(3)), isTrue, reason: 'the first wait is 1 to 3 seconds');

    cloud.replies.add(CloudOffline('No internet connection'));
    expect((await link.run(now: () => at(3))).error, 'No internet connection');
    expect(link.due(at(4)), isFalse, reason: 'the second wait is at least 2 seconds');
    expect(link.due(at(10)), isTrue);
    expect((await link.run(now: () => at(10))).ok, isTrue);
    expect(link.lastError, isNull);
    expect(link.due(at(10)), isTrue);
  });

  test('the wait after failures doubles up to a minute, give or take half', () {
    expect(rxposBackoff(1, () => 0.5), 2000);
    expect(rxposBackoff(2, () => 0.5), 4000);
    expect(rxposBackoff(3, () => 0.5), 8000);
    expect(rxposBackoff(9, () => 0.5), 60000);
    expect(rxposBackoff(40, () => 0.5), 60000);
    expect(rxposBackoff(1, () => 0), 1000);
    expect(rxposBackoff(1, () => 1), 3000);
  });

  test('a cloud restored from a backup: the download starts again at once and everything here goes up again', () async {
    final db = linked();
    final cloud = _ScriptedCloud()
      ..replies.addAll([
        {'changes': [client('c-1', 'Agnes Nambi', 1)], 'cursor': 50, 'more': false, 'epoch': 'e1'},
        // Restored: its places are older, below this till's.
        {'changes': <Object>[], 'cursor': 50, 'more': false, 'epoch': 'e2'},
        {'changes': [client('c-1', 'Agnes Nambi', 1), client('c-2', 'Brian Ouma', 2)], 'cursor': 30, 'more': false, 'epoch': 'e2'},
      ]);
    final link = RxposSync(db, cloud);
    expect((await link.run(now: () => at(1))).ok, isTrue);
    expect(db.setting('rxpos.epoch'), 'e1');
    expect((await link.run(now: () => at(2))).ok, isTrue);
    expect([for (final a in cloud.asked) a.body['since']], [0, 50, 0], reason: 'from the start again, in the same round');
    expect(db.select("SELECT name FROM customer WHERE id = 'c-2'").single['name'], 'Brian Ouma');
    expect(db.setting('rxpos.cursor'), 30);
    expect(db.setting('rxpos.started'), isNull, reason: 'the next round sends everything this till holds');
    expect(db.setting('rxpos.seed_round'), 1);
  });

  test('a pass that now receives more tables downloads again from the start', () {
    expect(rxposWidened('all', 'all'), isFalse);
    expect(rxposWidened('mp', 'm'), isTrue);
    expect(rxposWidened('m', 'mp'), isFalse);
    expect(rxposWidened('m', 'all'), isTrue);
    expect(rxposWidened('all', 'm'), isFalse);
  });

  test('the view widening restarts the download in the same round', () async {
    final db = linked();
    final cloud = _ScriptedCloud()
      ..replies.addAll([
        {'changes': <Object>[], 'cursor': 20, 'more': false, 'view': 'mp'},
        {'changes': <Object>[], 'cursor': 25, 'more': false, 'view': 'all'},
        {'changes': [client('c-9', 'Clare Akello', 3)], 'cursor': 25, 'more': false, 'view': 'all'},
      ]);
    final link = RxposSync(db, cloud);
    await link.run(now: () => at(1));
    await link.run(now: () => at(2));
    expect([for (final a in cloud.asked) a.body['since']], [0, 20, 0]);
    expect(db.select("SELECT name FROM customer WHERE id = 'c-9'").single['name'], 'Clare Akello');
    expect(db.setting('rxpos.started'), isTrue, reason: 'a wider view sends nothing again');
  });

  test('the quick round: every few seconds while the till is open, once a minute while it is locked', () async {
    final db = linked();
    addTearDown(db.close);
    final cloud = _ScriptedCloud();
    var clock = at(0);
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      cloudTransportProvider.overrideWithValue(cloud),
      clockProvider.overrideWithValue(() => clock),
    ]);
    addTearDown(c.dispose);
    final sync = c.read(syncProvider.notifier);
    await sync.quick();
    expect(cloud.asked, hasLength(1));
    expect(c.read(syncProvider), isFalse, reason: 'the top bar is not turned to syncing for it');
    clock = at(5);
    await sync.quick();
    expect(cloud.asked, hasLength(2));

    c.read(lockedProvider.notifier).lock();
    clock = at(10);
    await sync.quick();
    expect(cloud.asked, hasLength(2), reason: 'locked: not before a minute has passed');
    clock = at(66);
    await sync.quick();
    expect(cloud.asked, hasLength(3));
  });

  test('a round asked for while another is going waits for it, then does its own (no "already sending")', () async {
    final db = linked();
    final cloud = _ScriptedCloud();
    final link = RxposSync(db, cloud);
    final first = link.run(now: () => at(1));
    final second = link.run(now: () => at(1));
    final r = await Future.wait([first, second]);
    expect(r.every((x) => x.ok), isTrue);
    expect(cloud.asked, hasLength(2));
  });
}
