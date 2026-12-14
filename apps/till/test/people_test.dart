import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/pin.dart';
import 'package:rxpos_pro/data/audit.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  late AppDatabase db;
  late People people;
  late String amina;
  late String owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    people = People(db);
    amina = db.select("SELECT id FROM app_user WHERE name = 'Amina'").first['id'] as String;
    owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String;
  });
  tearDown(() => db.close());

  group('PINs', () {
    test('only a salted hash is kept, never the PIN', () {
      final rows = db.select('SELECT pin_hash, pin_salt FROM app_user');
      for (final r in rows) {
        expect(r['pin_hash'], isNot(contains('1357')));
        expect(r['pin_salt'], isNotEmpty);
      }
      expect(rows.first['pin_salt'], isNot(rows.last['pin_salt']));
      expect(hashPin('1357', 'AAAAAAAAAAAAAAAAAAAAAA=='), hashPin('1357', 'AAAAAAAAAAAAAAAAAAAAAA=='));
      expect(hashPin('1357', 'AAAAAAAAAAAAAAAAAAAAAA=='), isNot(hashPin('1358', 'AAAAAAAAAAAAAAAAAAAAAA==')));
    });

    test('PBKDF2 gives the published answer (RFC 6070 style check with SHA-256)', () {
      // PBKDF2-HMAC-SHA256, password "password", salt "salt", 1 iteration, first 32 bytes.
      expect(
        hashPin('password', 'c2FsdA==', iterations: 1),
        'Eg+2z/z4syxD5yJSVsT4N6hlSMkszDVICAWYfLcL4Xs=',
      );
    });

    test('easy PINs are refused', () {
      expect(weakPin('12'), isNotNull);
      expect(weakPin('1111'), isNotNull);
      expect(weakPin('1234'), isNotNull);
      expect(weakPin('9876'), isNotNull);
      expect(weakPin('12a4'), isNotNull);
      expect(weakPin('1357'), isNull);
      expect(weakPin('40821193'), isNull);
    });

    test('a right PIN signs in and clears the wrong tries', () {
      expect(people.check(amina, '9999', now: now), isA<PinWrong>());
      expect(people.check(amina, '1357', now: now), isA<PinOk>());
      expect(db.select('SELECT pin_failures FROM app_user WHERE id = ?', [amina]).first['pin_failures'], 0);
    });

    test('five wrong PINs lock the name for five minutes, even against the right PIN', () {
      for (var i = 4; i >= 1; i--) {
        expect((people.check(amina, '0000', now: now) as PinWrong).triesLeft, i);
      }
      final locked = people.check(amina, '0000', now: now);
      expect(locked, isA<PinLocked>());
      expect((locked as PinLocked).until, now.add(const Duration(minutes: 5)));
      expect(people.check(amina, '1357', now: now.add(const Duration(minutes: 4))), isA<PinLocked>());
      expect(people.check(amina, '1357', now: now.add(const Duration(minutes: 6))), isA<PinOk>());
      expect(auditEntries(db).where((e) => e.action == 'pin_locked'), hasLength(1));
    });

    test('a new PIN from the owner lifts the lock', () {
      for (var i = 0; i < 5; i++) {
        people.check(amina, '0000', now: now);
      }
      people.setPin(amina, '2580', byUserId: owner, now: now);
      expect(people.check(amina, '2580', now: now), isA<PinOk>());
      expect(people.check(amina, '1357', now: now), isA<PinWrong>());
    });

    test('the owner can unlock early: the old PIN works again and the audit log says who', () {
      for (var i = 0; i < 5; i++) {
        people.check(amina, '0000', now: now);
      }
      expect(people.check(amina, '1357', now: now), isA<PinLocked>());
      people.unlock(amina, byUserId: owner, now: now);
      expect(people.check(amina, '1357', now: now), isA<PinOk>());
      expect(auditEntries(db).where((e) => e.action == 'pin_unlocked').single.summary, contains('unlocked Amina early'));
    });

    test('a turned-off person cannot sign in', () {
      people.save(id: amina, name: 'Amina', role: 'cashier', maxDiscountPct: 10, active: false, byUserId: owner);
      expect(people.check(amina, '1357', now: now), isA<PinWrong>());
    });

    test('someone without a PIN is told so', () {
      final id = people.save(name: 'Juma', role: 'pharmacist', maxDiscountPct: 5, active: true, byUserId: owner);
      expect(people.check(id, '1357', now: now), isA<PinNotSet>());
    });
  });

  group('people and roles', () {
    test('the last active owner can be neither turned off nor made a cashier', () {
      expect(() => people.save(id: owner, name: 'Owner', role: 'owner', maxDiscountPct: 100, active: false, byUserId: owner),
          throwsArgumentError);
      expect(() => people.save(id: owner, name: 'Owner', role: 'cashier', maxDiscountPct: 100, active: true, byUserId: owner),
          throwsArgumentError);
      final second = people.save(name: 'Grace', role: 'owner', maxDiscountPct: 100, active: true, byUserId: owner);
      people.save(id: owner, name: 'Owner', role: 'admin', maxDiscountPct: 100, active: true, byUserId: second);
      expect(people.byId(owner)!.role, 'admin');
    });

    test('a failed save changes nothing at all', () {
      final before = db.select('SELECT COUNT(*) AS n FROM audit_log').first['n'];
      expect(() => db.transaction(() {
            people.save(name: 'Temp', role: 'cashier', maxDiscountPct: 0, active: true, byUserId: owner);
            people.setPin('missing', '1', byUserId: owner); // a weak PIN: throws
          }), throwsArgumentError);
      expect(db.select("SELECT 1 FROM app_user WHERE name = 'Temp'"), isEmpty);
      expect(db.select('SELECT COUNT(*) AS n FROM audit_log').first['n'], before);
    });

    test('roles get what the administrator ticks; the owner always has everything', () {
      expect(permissionsOf(db, 'cashier'), contains('sell'));
      expect(permissionsOf(db, 'cashier'), isNot(contains('settings')));
      people.setPermissions('cashier', {'sell', 'refund'}, byUserId: owner);
      expect(permissionsOf(db, 'cashier'), {'sell', 'refund'});
      expect(() => people.setPermissions('owner', {}, byUserId: owner), throwsArgumentError);
      expect(permissionsOf(db, 'owner'), hasLength(Permission.values.length));
    });

    test('the menu shows a person only the pages their role allows', () {
      final cashier = Session.forUser(db, amina);
      final ids = visibleSections(cashier).expand((s) => s.pages).map((p) => p.id).toSet();
      expect(ids, contains('sell.till'));
      expect(ids, isNot(contains('settings.people')));
      expect(ids, isNot(contains('reports.audit')));
      expect(homePageFor(cashier), 'sell.till');
      final boss = Session.forUser(db, owner);
      expect(visibleSections(boss).expand((s) => s.pages), hasLength(sections.expand((s) => s.pages).length));
      expect(homePageFor(boss), 'reports.dashboard');

      people.setPermissions('cashier', {'sell', 'audit'}, byUserId: owner);
      final changed = Session.forUser(db, amina);
      expect(mayOpen(changed, 'reports.audit'), isTrue);
      expect(mayOpen(changed, 'sales.history'), isTrue, reason: 'anyone who sells sees their own receipts of today');
      expect(mayOpen(changed, 'money.expenses'), isFalse);
    });

    test('a page the administrator turned off is gone for everyone, and can come back', () {
      db.setSetting('modules.off', ['money.expenses', 'sell.quotes', 'sell.till']);
      final boss = Session.forUser(db, owner);
      final ids = visibleSections(boss).expand((s) => s.pages).map((p) => p.id).toSet();
      expect(ids, isNot(contains('money.expenses')));
      expect(ids, isNot(contains('sell.quotes')));
      expect(ids, contains('sell.till'), reason: 'the till cannot be turned off');
      expect(mayOpen(boss, 'money.expenses'), isFalse);
      db.setSetting('modules.off', <String>[]);
      expect(mayOpen(Session.forUser(db, owner), 'money.expenses'), isTrue);
    });

    test('every change to people is in the audit log', () {
      final id = people.save(name: 'Juma', role: 'pharmacist', maxDiscountPct: 5, active: true, byUserId: owner);
      people.setPin(id, '2580', byUserId: owner);
      people.save(id: id, name: 'Juma', role: 'admin', maxDiscountPct: 5, active: true, byUserId: owner);
      final summaries = auditEntries(db).map((e) => e.summary).toList();
      expect(summaries, contains('Added Juma as pharmacist'));
      expect(summaries, contains('PIN set for Juma'));
      expect(summaries, contains('Changed Juma: role to admin'));
    });

    test('the audit log can be neither changed nor emptied', () {
      expect(() => db.execute("UPDATE audit_log SET summary = 'x'"), throwsA(anything));
      expect(() => db.execute('DELETE FROM audit_log'), throwsA(anything));
    });
  });

  testWidgets('the till opens locked; the right PIN opens it, a wrong one says how many tries are left', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(RecordingPrinterService()),
        startLockedProvider.overrideWithValue(true),
      ],
      child: const RxPosApp(),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Who is signing in?'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));

    await tester.tap(find.text('Owner').first); // the name; the role under it reads Owner too
    await tester.pump(const Duration(milliseconds: 300));
    for (final d in ['1', '3', '5', '7']) {
      await tester.tap(find.text(d));
    }
    await tester.pump(); // Sign in turns on once four digits are in
    await tester.tap(find.text('Sign in'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Wrong PIN. 4 tries left.'), findsOneWidget);
    expect(container.read(lockedProvider), isTrue);

    for (final d in ['2', '4', '6', '8']) {
      await tester.tap(find.text(d));
    }
    await tester.pump();
    await tester.tap(find.text('Sign in'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(lockedProvider), isFalse);
    expect(container.read(sessionProvider).role, 'owner');
    expect(container.read(pageProvider), 'reports.dashboard');
    expect(auditEntries(db).first.summary, 'Owner signed in');
  });
}
