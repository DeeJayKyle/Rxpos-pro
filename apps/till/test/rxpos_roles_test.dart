// RxPOS's roles, its own and the ones a pharmacy makes, give the same rights here (lib/sync/rxpos_accounts.dart).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  final now = DateTime(2026, 12, 15, 9);
  late AppDatabase db;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
  });
  tearDown(() => db.close());

  String iso() => now.toUtc().toIso8601String();
  bool apply(String t, String id, Map<String, Object?> rec) {
    final c = {'t': t, 'id': id, 'at': iso(), 'rec': {...rec, 'updatedAt': iso()}};
    keepRxposRecord(db, c);
    return applyRxposChange(db, c);
  }
  Session who(String id) => Session.forUser(db, id);

  test('a role the pharmacy made in RxPOS keeps its name, its switches and its discount limit', () {
    apply('roles', 'stores', {'id': 'stores', 'name': 'Stores clerk', 'maxDiscount': 0,
      'permissions': ['inventory.view', 'stock.receive', 'stock.count', 'transfers']});
    apply('users', 'u-kato', {'id': 'u-kato', 'name': 'Kato', 'role': 'stores', 'email': 'kato@example.com'});
    final s = who('u-kato');
    expect(s.role, 'rx-stores');
    expect(s.can('receive') && s.can('count') && s.can('stock_view'), isTrue);
    expect(s.can('sell') || s.can('refund') || s.can('settings'), isFalse, reason: 'it was not given those in RxPOS');
    expect(s.maxDiscountPct, 0);
    expect(jsonEncode(db.setting('roles.extra')), contains('Stores clerk'));
  });

  test('changing the role in RxPOS changes what its people may do here', () {
    apply('roles', 'stores', {'id': 'stores', 'name': 'Stores clerk', 'permissions': ['inventory.view']});
    apply('users', 'u-kato', {'id': 'u-kato', 'name': 'Kato', 'role': 'stores'});
    expect(who('u-kato').can('sell'), isFalse);
    apply('roles', 'stores', {'id': 'stores', 'name': 'Stores clerk', 'permissions': ['inventory.view', 'pos.sell']});
    expect(who('u-kato').can('sell'), isTrue);
  });

  test("RxPOS's built-in roles: a dispenser sells and counts but sets no prices; an administrator can do everything", () {
    apply('users', 'u-d', {'id': 'u-d', 'name': 'Dee', 'role': 'dispenser'});
    final d = who('u-d');
    expect([d.role, d.can('sell'), d.can('count'), d.can('prescriptions'), d.can('price_set'), d.can('refund')],
        ['dispenser', true, true, true, false, false]);
    apply('users', 'u-a', {'id': 'u-a', 'name': 'Ann', 'role': 'admin'});
    expect(who('u-a').role, 'owner');
    apply('users', 'u-x', {'id': 'u-x', 'name': 'X', 'role': 'no-such-role'});
    expect(who('u-x').can('settings'), isFalse, reason: 'an unknown role gets the least');
  });
}
