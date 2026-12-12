// Speed: a watched record type re-reads only when that type changes (core/database/app_database.dart
// createTableVersions), so a synced sale no longer makes every screen re-read its medicines, customers and batches;
// the stock figures are worked out again only when stock movements change. Fictional records.

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/data/record_store.dart';
import 'package:rxpos/core/database/app_database.dart';

void main() {
  late AppDatabase db;
  late RecordStore store;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = RecordStore(db);
  });
  tearDown(() => db.close());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  test('customers re-read only when a customer changes, not when a sale is saved', () async {
    final seen = <int>[];
    final sub = store.watch('customers').listen((rows) => seen.add(rows.length));
    await settle();
    final before = seen.length;
    await store.update((d) => d.put('sales', {'id': 's1', 'total': 5000, 'items': <Object?>[]}));
    await store.update((d) => d.put('sales', {'id': 's2', 'total': 7000, 'items': <Object?>[]}));
    await settle();
    expect(seen.length, before, reason: 'two sales saved: the customers list was not read again');
    await store.update((d) => d.put('customers', {'id': 'c1', 'name': 'Test Client'}));
    await settle();
    expect(seen.length, before + 1);
    expect(seen.last, greaterThanOrEqualTo(1));
    await store.update((d) => d.put('customers', {'id': 'c1', 'name': 'Test Client Renamed'}));
    await settle();
    expect(seen.length, before + 2, reason: 'an edit to a customer (same count) is still seen');
    await store.update((d) => d.del('customers', 'c1'));
    await settle();
    expect(seen.length, before + 3, reason: 'a deletion is seen');
    await sub.cancel();
  });

  test('stock is worked out again only when movements change', () async {
    final seen = <double>[];
    final sub = store.watchStock().listen((s) => seen.add(s.ofBatch('main', 'b1')));
    await settle();
    final before = seen.length;
    await store.update((d) => d.put('customers', {'id': 'c2', 'name': 'Another Client'}));
    await settle();
    expect(seen.length, before, reason: 'a customer saved: stock not recounted');
    await store.update((d) => d.put('movements', {'id': 'm1', 'productId': 'p1', 'batchId': 'b1', 'qty': 12, 'branchId': 'main', 'date': '2026-11-01'}));
    await settle();
    expect(seen.length, before + 1);
    expect(seen.last, 12);
    await sub.cancel();
  });

  test('long lists decode the same off the main isolate', () async {
    final json = [for (var i = 0; i < 2000; i++) '{"id":"r$i","n":$i}'];
    final rows = await decodeAll(json);
    expect(rows, hasLength(2000));
    expect(rows[1999], {'id': 'r1999', 'n': 1999});
  });

  test('a watched list reads only what changed and still matches the stored records', () async {
    Map<String, Object?> byId(List<Map<String, Object?>> rows) => {for (final r in rows) '${r['id']}': r['total']};
    await store.update((d) {
      for (var i = 0; i < 30; i++) {
        d.put('sales', {'id': 's$i', 'total': i * 100, 'items': <Object?>[]});
      }
    });
    final seen = <List<Map<String, Object?>>>[];
    final sub = store.watch('sales').listen(seen.add);
    await settle();
    expect(byId(seen.last), byId(await store.rows('sales')));
    final first = seen.last.firstWhere((r) => r['id'] == 's1');
    await store.update((d) => d.put('sales', {'id': 's2', 'total': 999, 'items': <Object?>[]}));
    await store.update((d) => d.put('sales', {'id': 's30', 'total': 3000, 'items': <Object?>[]}));
    await store.update((d) => d.del('sales', 's3'));
    await settle();
    expect(byId(seen.last), byId(await store.rows('sales')));
    expect(byId(seen.last)['s2'], 999);
    expect(byId(seen.last).containsKey('s3'), isFalse);
    expect(identical(seen.last.firstWhere((r) => r['id'] == 's1'), first), isTrue, reason: 'an unchanged sale is not decoded again');
    await sub.cancel();
    // a screen opened again starts from what is already decoded, and still sees a change made meanwhile
    await store.update((d) => d.put('sales', {'id': 's4', 'total': 1, 'items': <Object?>[]}));
    final again = await store.watch('sales').first;
    expect(byId(again), byId(await store.rows('sales')));
  });
}
