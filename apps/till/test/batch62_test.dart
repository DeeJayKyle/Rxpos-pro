import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/vault.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/backup.dart';
import 'package:rxpos_pro/ui/settings/cloud_page.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

int _products(AppDatabase db) => db.select('SELECT count(*) AS n FROM product').single['n']! as int;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vault'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the records are encrypted with a key the system keeps, and a missing or wrong key changes nothing', () async {
    final path = '${dir.path}/rxpos-pro.db';
    final store = MemoryKeyStore();
    var (db, vault) = await Vault.open(path, store);
    SampleData.install(db, now: DateTime(2026, 12, 15, 9));
    final n = _products(db);
    expect(vault.on, isFalse);
    expect(isEncryptedFile(path), isFalse);

    await vault.switchOn(db, 'backup pass 1');
    expect(vault.on, isTrue);
    expect(isEncryptedFile(path), isTrue);
    expect(store.keys['device-key'], hasLength(64));
    expect(_products(db), n, reason: 'the till carries on with the same records');
    db.execute("UPDATE product SET name = 'Paracetamol 500 mg tabs' WHERE name = 'Paracetamol 500 mg'");
    db.close();
    final secret = File(path).readAsBytesSync();
    expect(String.fromCharCodes(secret).contains('Paracetamol'), isFalse, reason: 'nothing readable in the file');

    (db, vault) = await Vault.open(path, store);
    expect(vault.on, isTrue);
    expect(db.select("SELECT count(*) AS n FROM product WHERE name = 'Paracetamol 500 mg tabs'").single['n'], 1);
    db.close();

    // another computer or Windows account: no key. Never a fresh pharmacy: the reason, and the file as it was
    await expectLater(Vault.open(path, MemoryKeyStore()), throwsA(isA<VaultLocked>().having((e) => e.message, 'why', contains('Nothing was changed'))));
    await expectLater(Vault.open(path, MemoryKeyStore()..keys['device-key'] = newDeviceKey()), throwsA(isA<VaultLocked>()));
    expect(File(path).readAsBytesSync(), secret);

    // switched on and stopped half-way (the key kept, the file still plain): encrypted at the next start
    final plain = '${dir.path}/half.db';
    AppDatabase.file(plain).close();
    final half = MemoryKeyStore()..keys['device-key'] = newDeviceKey();
    final (h, _) = await Vault.open(plain, half);
    expect(isEncryptedFile(plain), isTrue);
    h.close();

    (db, vault) = await Vault.open(path, store);
    await vault.switchOff(db);
    expect(isEncryptedFile(path), isFalse);
    expect(store.keys, isEmpty);
    expect(_products(db), n);
    db.close();
  });

  test('backups are locked with the backup password and still restore on another computer', () async {
    final path = '${dir.path}/a/rxpos-pro.db';
    final store = MemoryKeyStore();
    var (db, vault) = await Vault.open(path, store);
    SampleData.install(db, now: DateTime(2026, 12, 15, 9));
    final n = _products(db);
    final plainBackup = Backups(db, Directory('${dir.path}/a/backups'), vault: vault).make(now: DateTime(2026, 12, 15, 10));
    await vault.switchOn(db, 'backup pass 1');
    final backups = Backups(db, Directory('${dir.path}/a/backups'), vault: vault);
    final b = backups.make(now: DateTime(2026, 12, 15, 11));
    final raw = File('${dir.path}/raw.db')..writeAsBytesSync(gzip.decode(b.file.readAsBytesSync()));
    expect(isEncryptedFile(raw.path), isTrue);
    expect(keyOpens(raw.path, 'backup pass 1'), isTrue);
    expect(keyOpens(raw.path, vault.deviceKey!), isFalse, reason: 'locked with the password, not this computer\'s key');

    // the same computer: no password to type
    backups.stageRestore(b.file, path);
    expect(keyOpens('$path.restore', vault.deviceKey!), isTrue);
    File('$path.restore').deleteSync();
    // a plain backup from before restored here comes in encrypted
    backups.stageRestore(plainBackup.file, path);
    expect(keyOpens('$path.restore', vault.deviceKey!), isTrue);
    File('$path.restore').deleteSync();
    db.close();

    // another computer, encrypted with its own key: asks for the backup's password
    final other = '${dir.path}/b/rxpos-pro.db';
    final otherStore = MemoryKeyStore();
    var (o, ov) = await Vault.open(other, otherStore);
    await ov.switchOn(o, 'another password');
    final there = Backups(o, Directory('${dir.path}/b/backups'), vault: ov);
    expect(() => there.stageRestore(b.file, other), throwsA(isA<RestoreRefused>().having((e) => e.needsPassword, 'asks', isTrue)));
    expect(() => there.stageRestore(b.file, other, typed: 'wrong one'),
        throwsA(isA<RestoreRefused>().having((e) => e.message, 'why', 'That is not the backup\'s password')));
    expect(File('$other.restore').existsSync(), isFalse, reason: 'a backup that was not opened is not left beside the records');
    there.stageRestore(b.file, other, typed: 'backup pass 1');
    o.close();
    Backups.applyStagedRestore(other);
    (o, ov) = await Vault.open(other, otherStore);
    expect(_products(o), n, reason: 'the backup\'s records, opened with that computer\'s own key');
    expect(isEncryptedFile(other), isTrue);
    o.close();

    // a computer that does not encrypt: the backup comes in plain
    final third = '${dir.path}/c/rxpos-pro.db';
    final (t, tv) = await Vault.open(third, MemoryKeyStore());
    Backups(t, Directory('${dir.path}/c/backups'), vault: tv).stageRestore(b.file, third, typed: 'backup pass 1');
    t.close();
    expect(isEncryptedFile('$third.restore'), isFalse);
    expect(AppDatabase.checkFile('$third.restore'), isNull);
  });

  testWidgets('the owner encrypts the records from Cloud & Backups, with what it means said first', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 15, 9);
    final path = '${dir.path}/rxpos-pro.db';
    final store = MemoryKeyStore();
    final (db, vault) = (await tester.runAsync(() => Vault.open(path, store)))!;
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      vaultProvider.overrideWithValue(vault),
      backupFolderProvider.overrideWithValue(Directory('${dir.path}/backups')),
      databasePathProvider.overrideWithValue(path),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    c.read(pageProvider.notifier).open('settings.cloud');
    await settle();

    await tester.scrollUntilVisible(find.byKey(const Key('vault-on')), 200, scrollable: find.descendant(of: find.byType(CloudPage), matching: find.byType(Scrollable)).first);
    await settle();
    expect(find.text('Not encrypted: a copy of the data folder can be read'), findsOneWidget);
    await tester.tap(find.byKey(const Key('vault-on')));
    await settle();
    expect(find.textContaining('Write it down and keep it safe'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('backup-password')), 'short');
    await tester.enterText(find.byKey(const Key('backup-password-again')), 'short');
    await tester.tap(find.byKey(const Key('vault-confirm')));
    await settle();
    expect(find.text('Use 8 letters or more'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('backup-password')), 'kampala road 2026');
    await tester.enterText(find.byKey(const Key('backup-password-again')), 'kampala road 2026');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('vault-confirm')));
      for (var i = 0; i < 100 && !vault.on; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await settle();
    expect(vault.on, isTrue);
    expect(isEncryptedFile(path), isTrue);
    expect(store.keys['backup-password'], 'kampala road 2026');
    expect(find.text('Encrypted'), findsOneWidget);
    expect(find.textContaining('are encrypted.'), findsOneWidget);
    expect(db.select("SELECT count(*) AS n FROM audit_log WHERE summary LIKE 'Encrypted the records%'").single['n'], 1);
    await tester.ensureVisible(find.byKey(const Key('vault-state')));
    await settle();
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/128-records-encrypted.png'));
    autoUpdateGoldenFiles = false;
  });
}
