import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('deleting a user, as RxPOS does: never yourself or an owner; they leave the list and their past stays', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final people = People(db);
    final owner = people.all().firstWhere((p) => p.role == 'owner');
    final id = people.save(name: 'Moses', role: 'cashier', maxDiscountPct: 5, active: true, byUserId: owner.id, now: now);
    people.setPin(id, '5813', byUserId: owner.id, now: now);

    expect(() => people.delete(owner.id, byUserId: owner.id), throwsArgumentError, reason: 'not yourself');
    expect(() => people.delete(owner.id, byUserId: id), throwsArgumentError, reason: 'managed by the RxPOS provider');

    people.delete(id, byUserId: owner.id, now: now);
    expect(people.all().map((p) => p.id), isNot(contains(id)));
    expect(people.check(id, '5813', now: now), isNot(isA<PinOk>()), reason: 'cannot sign in any more');
    final row = db.select('SELECT name, active, deleted FROM app_user WHERE id = ?', [id]).single;
    expect((row['name'], row['active'], row['deleted']), ('Moses', 0, 1), reason: 'the row stays for the past sales');
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'user_deleted'").single['summary'], 'User deleted: Moses');
    expect(() => people.delete(id, byUserId: owner.id), throwsArgumentError);
  });

  test('a deleted RxPOS account is deleted in RxPOS too, but never an administrator', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = People(db).all().firstWhere((p) => p.role == 'owner');
    for (final (id, role) in [('u-amy', 'cashier'), ('u-boss', 'admin')]) {
      db.execute("INSERT INTO app_user (id, name, role, rxpos_role, max_discount_pct, active, phone, updated_at) VALUES (?, ?, 'cashier', ?, 0, 1, '', 0)",
          [id, id, role]);
    }
    People(db).delete('u-amy', byUserId: owner.id, now: now);
    expect(rxposChangesFor(db, 'r1', 'user', 'u-amy', 'main'), [
      {'t': 'users', 'id': 'u-amy', 'deleted': true, 'at': now.toUtc().toIso8601String(), 'op': 'r1:0'},
    ]);
    db.execute("UPDATE app_user SET deleted = 1 WHERE id = 'u-boss'");
    expect(rxposChangesFor(db, 'r2', 'user', 'u-boss', 'main'), isEmpty, reason: 'only the RxPOS owner changes administrators');
    expect(rxposChangesFor(db, 'r3', 'user', owner.id, 'main'), isEmpty, reason: 'people made here stay here');
  });
}
