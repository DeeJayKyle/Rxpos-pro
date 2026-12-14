import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/device_prefs.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/sync/backup.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart' show rxposLiveAddress;
import 'package:rxpos_pro/ui/rxpos_sign_in.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9);
  const herbert = SetupDetails(
      pharmacy: 'Herbert Pharmacy', branch: 'Ntinda', address: 'Plot 4, Ntinda Road', phone: '0772 000111', ownerName: 'Herbert', ownerPin: '4826',
      look: 'cobalt-horizon', lookMode: 'light', paperWidth: 32);

  test('a new computer starts fresh; trying puts the samples in; setting up puts only the pharmacy in', () {
    final db = AppDatabase.memory();
    expect(setupStage(db), SetupStage.fresh);
    startPharmacy(db, herbert, now: now);
    expect(setupStage(db), SetupStage.live);
    final b = db.select('SELECT name, pharmacy, till_code FROM branch').single;
    expect((b['name'], b['pharmacy'], b['till_code']), ('Ntinda', 'Herbert Pharmacy', 'N1'));
    final owner = db.select("SELECT id, name FROM app_user WHERE role = 'owner'").single;
    expect(owner['name'], 'Herbert');
    expect(People(db).check(owner['id']! as String, '4826', now: now), isA<PinOk>());
    expect(db.select('SELECT COUNT(*) n FROM product').first['n'], 0);
    expect(db.setting('receipt.address'), 'Plot 4, Ntinda Road');
    expect(PrinterSetup.read(db).width, 32);
    expect(devicePref(db, 'look'), 'cobalt-horizon');
    expect(() => startPharmacy(db, herbert, now: now), throwsStateError, reason: 'never over a pharmacy');
    db.close();

    final t = AppDatabase.memory();
    startTrying(t, now: now);
    expect(setupStage(t), SetupStage.trying);
    expect(t.select('SELECT COUNT(*) n FROM product').first['n'], greaterThan(10));
    t.close();
  });

  test('setup details say what is missing', () {
    expect(herbert.problem(), isNull);
    expect(const SetupDetails(pharmacy: '', branch: 'X1', ownerName: 'Ann', ownerPin: '4826').problem(), contains('pharmacy'));
    expect(const SetupDetails(pharmacy: 'Ph', branch: '', ownerName: 'Ann', ownerPin: '4826').problem(), contains('branch'));
    expect(const SetupDetails(pharmacy: 'Ph', branch: 'X1', ownerName: '', ownerPin: '4826').problem(), contains('owner'));
    expect(const SetupDetails(pharmacy: 'Ph', branch: 'X1', ownerName: 'Ann', ownerPin: '12').problem(), isNotNull);
    expect(const SetupDetails(pharmacy: 'Ph', branch: '12 Main', ownerName: 'Ann', ownerPin: '4826').tillCode, 'M1');
  });

  test('clearing the sample: an empty database is staged beside it and swapped in on the next start', () {
    final dir = Directory.systemTemp.createTempSync('rxpos-clear');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/rxpos-pro.db';
    final db = AppDatabase.file(path);
    startTrying(db, now: now);
    setDevicePref(db, 'text.someone', 'large');
    stageEmpty(db, path);
    db.close();
    expect(File('$path.restore').existsSync(), isTrue);
    final kept = Backups.applyStagedRestore(path, now: now);
    expect(kept, isNotNull, reason: 'the sample database is kept beside it');
    final fresh = AppDatabase.file(path);
    expect(setupStage(fresh), SetupStage.fresh);
    expect(fresh.select('SELECT COUNT(*) n FROM app_user').first['n'], 0);
    expect(devicePref(fresh, 'text.someone'), 'large', reason: 'this computer\'s own choices come across');
    fresh.close();
    final old = AppDatabase.file(kept!);
    expect(old.select('SELECT COUNT(*) n FROM product').first['n'], greaterThan(10));
    old.close();
  });

  test('the setup checklist says what is left, and the samples do not count as set up', () {
    final db = AppDatabase.memory();
    startTrying(db, now: now);
    var list = setupChecklist(db);
    expect(list.where((i) => i.done).map((i) => i.label), isEmpty);
    db.setSetting('setup.state', 'live');
    db.setSetting('receipt.address', 'Plot 4');
    db.setSetting('receipt.phone', '0772');
    list = setupChecklist(db);
    expect(list.firstWhere((i) => i.label.startsWith('Pharmacy address')).done, isTrue);
    expect(list.firstWhere((i) => i.label.startsWith('Medicines')).done, isTrue);
    expect(list.firstWhere((i) => i.label.startsWith('Receipt printer')).done, isFalse);
    expect(setupChecklistHidden(db), isFalse);
    hideSetupChecklist(db);
    expect(setupChecklistHidden(db), isTrue);
    db.close();
  });

  ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(Shell)));

  Future<AppDatabase> open(WidgetTester tester, CloudTransport transport, {bool rxposSignIn = true}) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      cloudTransportProvider.overrideWithValue(transport),
      rxposSignInProvider.overrideWithValue(rxposSignIn),
      printerServiceProvider.overrideWithValue(RecordingPrinterService(printers: const [InstalledPrinter('EPSON TM-T20III Receipt', likely: true)])),
    ], child: const RxPosApp()));
    await tester.pump();
    return db;
  }

  Future<void> signIn(WidgetTester tester, String login, String password) async {
    await tester.enterText(find.byKey(const ValueKey('rxpos-login')), login);
    await tester.enterText(find.byKey(const ValueKey('rxpos-password')), password);
    await tester.tap(find.byKey(const ValueKey('rxpos-sign-in')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a new computer opens on the RxPOS sign-in: no setup, no sample data, no joining', (tester) async {
    final rx = _FakeRxpos(online: false);
    await open(tester, rx);
    expect(find.byType(RxposSignInScreen), findsOneWidget);
    expect(find.byType(Shell), findsNothing);
    for (final gone in ['Set up my pharmacy', 'Try it with sample data first', 'Join it']) {
      expect(find.textContaining(gone), findsNothing);
    }
    expect(find.text('Email or username'), findsOneWidget);
    autoUpdateGoldenFiles = true; // a picture to look at, never a comparison
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/105-rxpos-sign-in.png'));
    autoUpdateGoldenFiles = false;
    await signIn(tester, 'grace@herbert.rx', 'grace-pass-123');
    expect(find.textContaining('No internet connection. The first sign-in'), findsOneWidget);
    expect(find.byType(Shell), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the first sign-in downloads the pharmacy and its people; after that it also works offline', (tester) async {
    final rx = _FakeRxpos();
    final db = await open(tester, rx);
    await signIn(tester, 'Grace@Herbert.rx', 'wrong-pass');
    expect(find.textContaining('Wrong email or password'), findsOneWidget);
    await signIn(tester, 'Grace@Herbert.rx', 'grace-pass-123');
    expect(find.byType(Shell), findsOneWidget, reason: 'signed in, straight to the till');
    expect(rx.logins.last['email'], 'grace@herbert.rx');
    expect(db.select('SELECT pharmacy FROM branch').single['pharmacy'], 'Herbert Pharmacy');
    expect(db.setting('rxpos.url'), rxposLiveAddress, reason: 'the app signs in to the RxPOS cloud itself');
    expect(db.setting('rxpos.pharmacy'), 'herbert-pharmacy');
    final people = {for (final r in db.select('SELECT id, name, role, custom_role, rxpos_role, active FROM app_user WHERE id <> \'rxpos-link\'')) r['id']: r};
    expect(people['u-grace']!['role'], 'owner', reason: 'an RxPOS administrator can do everything');
    expect(people['u-sam']!['role'], 'cashier');
    expect(people['u-joan']!['custom_role'], 'manager');
    expect(people['u-old']!['active'], 0, reason: 'an account switched off in RxPOS cannot sign in');
    expect(db.select("SELECT name FROM product WHERE id = 'p1'").single['name'], 'Panadol 500 mg');
    expect(container(tester).read(sessionProvider).userId, 'u-grace');

    // Locked, without the internet: Grace signs in again with the password she used here; Sam, who never signed in on
    // this computer, cannot yet.
    container(tester).read(lockedProvider.notifier).lock();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RxposSignInScreen), findsOneWidget);
    expect(find.text('Grace'), findsOneWidget, reason: 'the people who signed in here are there to tap');
    await tester.pump(const Duration(seconds: 1));
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/106-rxpos-sign-in-locked.png'));
    autoUpdateGoldenFiles = false;
    rx.online = false;
    await signIn(tester, 'sam', 'sam-pass-123');
    expect(find.textContaining('signed in on this computer before'), findsOneWidget);
    await signIn(tester, 'grace@herbert.rx', 'not-it');
    expect(find.textContaining('tries left'), findsOneWidget);
    await signIn(tester, 'grace@herbert.rx', 'grace-pass-123');
    expect(container(tester).read(lockedProvider), isFalse);
    expect(container(tester).read(sessionProvider).userId, 'u-grace');

    // Online again: Sam signs in with his username; the link keeps the administrator's pass for sending.
    container(tester).read(lockedProvider.notifier).lock();
    await tester.pump(const Duration(milliseconds: 400));
    rx.online = true;
    await signIn(tester, 'sam', 'sam-pass-123');
    expect(container(tester).read(sessionProvider).userId, 'u-sam');
    expect(rx.logins.last['tenant'], 'herbert-pharmacy', reason: 'usernames are per pharmacy: this computer\'s goes with it');
    expect(db.setting('rxpos.token'), 'token-u-grace');
    await tester.pump(const Duration(seconds: 6));
  });

  test('sample data is still there for every other test', () {
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    expect(setupStage(db), SetupStage.live, reason: 'a sample database without the trying mark counts as set up');
    db.close();
  });
}

/// A stand-in for the RxPOS cloud: its sign-in and its sync, as the RxPOS worker answers them.
class _FakeRxpos implements CloudTransport {
  _FakeRxpos({this.online = true});
  bool online;
  final logins = <Map<String, Object?>>[];
  static const _accounts = {
    'grace@herbert.rx': ('u-grace', 'Grace Nakato', 'admin', 'grace-pass-123'),
    'sam': ('u-sam', 'Sam Okello', 'cashier', 'sam-pass-123'),
  };

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    if (!online) throw CloudOffline('No internet connection');
    CloudReply reply(int status, Object json) => CloudReply(status, utf8.encode(jsonEncode(json)));
    final b = body == null ? const <String, Object?>{} : jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    if (url.path == '/api/login') {
      logins.add(b);
      final a = _accounts[b['email']];
      if (a == null || a.$4 != b['password']) return reply(401, {'error': 'Wrong email or password (4 attempts left before a 15-minute lock).'});
      return reply(200, {
        'token': 'token-${a.$1}', 'tenant': 't-herbert', 'slug': 'herbert-pharmacy', 'pharmacy': 'Herbert Pharmacy',
        'user': {'id': a.$1, 'name': a.$2, 'email': a.$1 == 'u-grace' ? 'grace@herbert.rx' : '', 'role': a.$3},
      });
    }
    if (url.path == '/api/sync') {
      final at = DateTime(2026, 12, 1).toIso8601String();
      return reply(200, {
        'cursor': 5,
        'applied': (b['changes'] as List?)?.length ?? 0,
        'changes': (b['since'] as int? ?? 0) > 0
            ? const []
            : [
                {'t': 'users', 'id': 'u-grace', 'at': at, 'rec': {'name': 'Grace Nakato', 'email': 'grace@herbert.rx', 'role': 'admin'}},
                {'t': 'users', 'id': 'u-sam', 'at': at, 'rec': {'name': 'Sam Okello', 'username': 'sam', 'role': 'cashier'}},
                {'t': 'users', 'id': 'u-joan', 'at': at, 'rec': {'name': 'Joan Atim', 'email': 'joan@herbert.rx', 'role': 'manager'}},
                {'t': 'users', 'id': 'u-old', 'at': at, 'rec': {'name': 'Old Staff', 'email': 'old@herbert.rx', 'role': 'pharmacist', 'disabled': true}},
                {'t': 'products', 'id': 'p1', 'at': at, 'rec': {'name': 'Panadol 500 mg', 'price': 500, 'unit': 'tablet', 'updatedAt': at}},
              ],
      });
    }
    return reply(404, {'error': 'not here'});
  }
}
