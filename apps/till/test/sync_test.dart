import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/backup.dart';
import 'package:rxpos_pro/sync/cloud.dart';

/// Stands in for the cloud: records what the till sent and answers as told.
class FakeCloud implements CloudTransport {
  final pushed = <Map<String, Object?>>[];
  final calls = <String>[];
  List<Map<String, Object?>> toPull = [];
  int pullPage = 2;
  int? failStatus;
  bool offline = false;
  bool dropLastConfirm = false;
  Set<String> alreadyHave = {};
  List<int>? uploaded;
  Map<String, String> uploadHeaders = {};

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    calls.add('$method ${url.path}${url.hasQuery ? '?${url.query}' : ''}');
    if (offline) throw CloudOffline('No internet connection');
    if (failStatus != null) return CloudReply(failStatus!, utf8.encode('{"error":"no"}'));
    if (headers['authorization'] != 'Bearer ${'t' * 32}') return CloudReply(401, utf8.encode('{"error":"Not connected"}'));
    if (url.path.endsWith('/push')) {
      final records = ((jsonDecode(utf8.decode(body!)) as Map<String, Object?>)['records']! as List<Object?>).cast<Map<String, Object?>>();
      final accepted = <String>[], duplicates = <String>[];
      for (final r in records) {
        final id = r['id']! as String;
        if (alreadyHave.contains(id)) {
          duplicates.add(id);
        } else {
          pushed.add(r);
          alreadyHave.add(id);
          accepted.add(id);
        }
      }
      if (dropLastConfirm && accepted.isNotEmpty) accepted.removeLast();
      return CloudReply(200, utf8.encode(jsonEncode({'accepted': accepted, 'duplicates': duplicates, 'conflicts': <String>[]})));
    }
    if (url.path.endsWith('/pull')) {
      final after = int.parse(url.queryParameters['after']!);
      final page = toPull.where((r) => (r['seq']! as int) > after).take(pullPage).toList();
      final last = page.isEmpty ? after : page.last['seq']! as int;
      final more = toPull.any((r) => (r['seq']! as int) > last);
      return CloudReply(200, utf8.encode(jsonEncode({'records': page, 'last': last, 'more': more})));
    }
    if (url.path.endsWith('/backups') && method == 'PUT') {
      uploaded = body;
      uploadHeaders = headers;
      return CloudReply(201, utf8.encode('{"key":"W1/2026-12-13T10-30-00Z.sqlite.gz"}'));
    }
    return CloudReply(404, utf8.encode('{"error":"Not found"}'));
  }
}

void main() {
  late AppDatabase db;
  late FakeCloud cloud;
  late CloudSync sync;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);
  const settings = Settings();

  void connect() => const CloudSetup(url: 'https://cloud.example', pharmacy: 'kampala-road', token: 'tttttttttttttttttttttttttttttttt').save(db);
  int waiting() => sync.waiting;

  void sell(String name, int qty) {
    final hit = Catalog(db).search(name, today).firstWhere((p) => p.name == name);
    final cart = const Cart().add(hit, qty);
    final total = cart.figures.total;
    Sales(db).complete(cart: cart, tender: Tender(total, [PaymentPart(PayMethod.cash, total)]), session: cashier, settings: settings, now: now);
  }

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    cloud = FakeCloud();
    sync = CloudSync(db, cloud);
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  test('a till that is not connected sends nothing and keeps every record', () async {
    sell('Paracetamol 500 mg', 2);
    final before = waiting();
    expect(before, greaterThan(0));
    final r = await sync.run(now: () => now);
    expect(r.ok, isFalse);
    expect(cloud.calls, isEmpty);
    expect(waiting(), before);
  });

  test('records go oldest first, each once, and are marked sent only when the cloud confirms them', () async {
    connect();
    sell('Paracetamol 500 mg', 2);
    sell('Cetirizine 10 mg', 1);
    final order = [for (final r in db.select('SELECT id FROM change_record WHERE sent_at IS NULL ORDER BY seq')) r['id']! as String];
    final r = await sync.run(now: () => now);
    expect(r.ok, isTrue, reason: r.error);
    expect(r.sent, order.length);
    expect([for (final p in cloud.pushed) p['id']], order);
    expect(waiting(), 0);
    expect(sync.lastSync, now);
    expect(sync.lastError, isNull);

    // A second round sends nothing again.
    cloud.pushed.clear();
    await sync.run(now: () => now);
    expect(cloud.pushed, isEmpty);
  });

  test('records the cloud already has count as sent, so a lost reply never makes a double', () async {
    connect();
    sell('Paracetamol 500 mg', 2);
    final ids = [for (final r in db.select('SELECT id FROM change_record')) r['id']! as String];
    cloud.alreadyHave = ids.toSet();
    final r = await sync.run(now: () => now);
    expect(r.ok, isTrue);
    expect(cloud.pushed, isEmpty);
    expect(waiting(), 0);
  });

  test('when the cloud does not confirm every record, none of that batch is marked sent', () async {
    connect();
    sell('Paracetamol 500 mg', 2);
    final before = waiting();
    cloud.dropLastConfirm = true;
    final r = await sync.run(now: () => now);
    expect(r.ok, isFalse);
    expect(waiting(), before);
    expect(sync.lastError, 'The cloud did not confirm every record');
    // Next time it all goes through, and what arrived the first time is not sent twice.
    cloud.dropLastConfirm = false;
    final again = await sync.run(now: () => now);
    expect(again.ok, isTrue);
    expect(waiting(), 0);
    expect(cloud.pushed.map((p) => p['id']).toSet().length, cloud.pushed.length);
  });

  test('no internet, a wrong code or a refusal keeps every record and says why', () async {
    connect();
    sell('Paracetamol 500 mg', 2);
    final before = waiting();
    cloud.offline = true;
    expect((await sync.run(now: () => now)).error, 'No internet connection');
    expect(waiting(), before);

    cloud.offline = false;
    cloud.failStatus = 401;
    expect((await sync.run(now: () => now)).error, contains('not connected'));
    cloud.failStatus = 403;
    expect((await sync.run(now: () => now)).error, 'The cloud refused records from this till');
    expect(waiting(), before);
  });

  test('more than one batch is sent in order', () async {
    connect();
    for (var i = 0; i < 230; i++) {
      db.execute("INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, 1, 'test', ?, ?)",
          ['r$i', 'e$i', jsonEncode({'id': 'r$i', 'entity': 'test'})]);
    }
    final r = await sync.run(now: () => now);
    expect(r.ok, isTrue);
    expect(cloud.calls.where((c) => c.contains('/push')).length, 2);
    expect(cloud.pushed.length, 230);
    expect(cloud.pushed.first['id'], 'r0');
    expect(cloud.pushed.last['id'], 'r229');
  });

  test('pulling pages through shared records and remembers where it stopped', () async {
    connect();
    final price = db.select("SELECT * FROM product WHERE name = 'Paracetamol 500 mg'").first;
    final row = {for (final k in price.keys) k: price[k]};
    cloud.toPull = [
      {'seq': 1, 'entity': 'setting', 'at': 5, 'data': {'key': 'quote.valid_days', 'value': 14, 'updatedAt': 9999999999999}},
      {'seq': 2, 'entity': 'product', 'data': {...row, 'retail_price': 900, 'updated_at': 9999999999999}},
      {'seq': 3, 'entity': 'setting', 'data': {'key': 'cloud.url', 'value': 'https://evil.example', 'updatedAt': 9999999999999}},
    ];
    final r = await sync.run(now: () => now);
    expect(r.ok, isTrue, reason: r.error);
    expect(r.received, 3);
    expect(cloud.calls.where((c) => c.contains('/pull')).length, 2);
    expect(db.setting('quote.valid_days'), 14);
    expect(db.select("SELECT retail_price FROM product WHERE name = 'Paracetamol 500 mg'").first['retail_price'], 900);
    // Settings that belong to this till never come from another till.
    expect(db.setting('cloud.url'), 'https://cloud.example');
    expect(db.setting('cloud.pull_after'), 3);

    // The next round asks only for what came after.
    cloud.calls.clear();
    await sync.run(now: () => now);
    expect(cloud.calls.where((c) => c.contains('/pull')).single, contains('after=3'));
  });

  test('an older change from another till never overwrites a newer one here', () {
    final p = db.select("SELECT * FROM product WHERE name = 'Cetirizine 10 mg'").first;
    final row = {for (final k in p.keys) k: p[k]};
    final at = p['updated_at']! as int;
    expect(applyShared(db, {'entity': 'product', 'data': {...row, 'retail_price': 1, 'updated_at': at - 1}}), isFalse);
    expect(db.select('SELECT retail_price FROM product WHERE id = ?', [p['id']]).first['retail_price'], p['retail_price']);
    expect(applyShared(db, {'entity': 'product', 'data': {...row, 'retail_price': 777, 'updated_at': at + 1}}), isTrue);
    expect(db.select('SELECT retail_price FROM product WHERE id = ?', [p['id']]).first['retail_price'], 777);

    // A person's wrong PIN tries stay on the till where they happened.
    final u = db.select('SELECT * FROM app_user LIMIT 1').first;
    db.execute('UPDATE app_user SET pin_failures = 2 WHERE id = ?', [u['id']]);
    final user = {for (final k in u.keys) k: u[k]};
    expect(applyShared(db, {'entity': 'user', 'data': {...user, 'name': 'Renamed', 'pin_failures': 0, 'updated_at': 999999999999999}}), isTrue);
    final after = db.select('SELECT name, pin_failures FROM app_user WHERE id = ?', [u['id']]).first;
    expect(after['name'], 'Renamed');
    expect(after['pin_failures'], 2);

    // Anything that is not shared is ignored.
    expect(applyShared(db, {'entity': 'sale', 'data': {'id': 'x'}}), isFalse);
    expect(applyShared(db, {'entity': 'product', 'data': 'nonsense'}), isFalse);
  });

  test('every kind of record the till writes is one the schema and the cloud know, so sending never gets stuck', () {
    final schema = jsonDecode(File('../../packages/schema/change-record.schema.json').readAsStringSync()) as Map<String, Object?>;
    final known = ((schema['properties']! as Map)['entity']! as Map)['enum']! as List;
    final cloud = File('../../cloud/src/records.ts').readAsStringSync();
    final written = <String>{};
    final patterns = [
      RegExp(r"recordChange\(\s*[^,]+,\s*[^,]+,\s*[^,]+,\s*'([a-z_]+)'"),
      RegExp(r"_record\(\s*[^,]+,\s*[^,]+,\s*'([a-z_]+)'"),
      RegExp(r"INSERT INTO change_record[^\]]*?\[\s*\w+,\s*\w+,\s*'([a-z_]+)'"),
    ];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final text = f.readAsStringSync();
      for (final p in patterns) {
        written.addAll(p.allMatches(text).map((m) => m.group(1)!));
      }
    }
    expect(written.length, greaterThan(40));
    for (final e in written) {
      expect(known, contains(e), reason: '$e is missing from change-record.schema.json');
      expect(cloud, contains("'$e'"), reason: '$e is missing from cloud/src/records.ts');
    }
  });

  group('backups', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('rxpos-backups'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('a backup is a whole, checked copy, and only the newest 14 are kept', () {
      sell('Paracetamol 500 mg', 2);
      final b = Backups(db, dir);
      expect(b.dueToday(now), isTrue);
      for (var i = 0; i < 16; i++) {
        b.make(now: now.add(Duration(minutes: i)));
      }
      final list = b.local();
      expect(list.length, Backups.keep);
      expect(list.first.at, now.add(const Duration(minutes: 15)));
      expect(b.dueToday(now.add(const Duration(hours: 1))), isFalse);
      expect(b.dueToday(now.add(const Duration(days: 1))), isTrue);

      final raw = File('${dir.path}/check.db')..writeAsBytesSync(gzip.decode(list.first.file.readAsBytesSync()));
      expect(AppDatabase.checkFile(raw.path), isNull);
      final copy = AppDatabase.file(raw.path);
      expect(copy.select('SELECT COUNT(*) AS n FROM sale').first['n'], 1);
      copy.close();
    });

    test('a restore is checked first, then swapped in at start-up with the old file kept', () {
      final b = Backups(db, dir);
      sell('Paracetamol 500 mg', 2);
      final backup = b.make(now: now);
      final dbPath = '${dir.path}/live.db';
      final live = AppDatabase.file(dbPath);
      SampleData.install(live, now: now);
      live.close();

      // Rubbish is refused and nothing is staged.
      final junk = File('${dir.path}/junk.gz')..writeAsBytesSync(gzip.encode(utf8.encode('not a database')));
      expect(() => b.stageRestore(junk, dbPath), throwsA(isA<RestoreRefused>()));
      expect(File('$dbPath.restore').existsSync(), isFalse);
      final notGz = File('${dir.path}/plain.gz')..writeAsStringSync('hello');
      expect(() => b.stageRestore(notGz, dbPath), throwsA(isA<RestoreRefused>()));

      b.stageRestore(backup.file, dbPath);
      expect(File('$dbPath.restore').existsSync(), isTrue);
      final kept = Backups.applyStagedRestore(dbPath, now: now);
      expect(kept, isNotNull);
      expect(File(kept!).existsSync(), isTrue);
      final back = AppDatabase.file(dbPath);
      expect(back.select('SELECT COUNT(*) AS n FROM sale').first['n'], 1);
      back.close();
      expect(Backups.applyStagedRestore(dbPath), isNull);
    });

    test('a backup goes to the cloud only when connected, with its length and data version', () async {
      final b = Backups(db, dir);
      final made = b.make(now: now);
      await expectLater(b.upload(made, cloud), throwsA(isA<CloudOffline>()));
      connect();
      final key = await b.upload(made, cloud);
      expect(key, startsWith('W1/'));
      expect(cloud.uploaded, made.file.readAsBytesSync());
      expect(cloud.uploadHeaders['x-schema-version'], '${db.userVersion}');
    });
  });
}
