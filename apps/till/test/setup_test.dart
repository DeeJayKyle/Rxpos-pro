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
import 'package:rxpos_pro/ui/setup/setup_wizard.dart';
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

  test('going live: a fresh database is staged beside the sample one and swapped in on the next start', () {
    final dir = Directory.systemTemp.createTempSync('rxpos-golive');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/rxpos-pro.db';
    final db = AppDatabase.file(path);
    startTrying(db, now: now);
    setDevicePref(db, 'text.someone', 'large');
    stageGoLive(db, path, herbert, now: now);
    db.close();
    expect(File('$path.restore').existsSync(), isTrue);
    final kept = Backups.applyStagedRestore(path, now: now);
    expect(kept, isNotNull, reason: 'the sample database is kept beside it');
    final live = AppDatabase.file(path);
    expect(setupStage(live), SetupStage.live);
    expect(live.select('SELECT COUNT(*) n FROM product').first['n'], 0);
    expect(live.select('SELECT COUNT(*) n FROM sale').first['n'], 0);
    expect(live.select('SELECT name FROM app_user').single['name'], 'Herbert');
    expect(devicePref(live, 'text.someone'), 'large', reason: 'this computer\'s own choices come across');
    live.close();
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

  Future<AppDatabase> open(WidgetTester tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService(printers: const [InstalledPrinter('EPSON TM-T20III Receipt', likely: true)])),
    ], child: const RxPosApp()));
    await tester.pump();
    return db;
  }

  testWidgets('an empty database opens on the wizard; trying the samples opens the till', (tester) async {
    final db = await open(tester);
    expect(find.byType(SetupWizard), findsOneWidget);
    expect(find.byType(Shell), findsNothing);
    await tester.tap(find.text('Try it with sample data first'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Shell), findsOneWidget);
    expect(setupStage(db), SetupStage.trying);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('setting up in five steps, with a check on each', (tester) async {
    final db = await open(tester);
    await tester.tap(find.text('Set up my pharmacy'));
    await tester.pump();
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('Type the pharmacy\'s name'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Pharmacy name'), 'Herbert Pharmacy');
    await tester.enterText(find.widgetWithText(TextField, 'Branch'), 'Ntinda');
    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Your name'), 'Herbert');
    await tester.enterText(find.widgetWithText(TextField, 'PIN, 4 to 6 digits'), '4826');
    await tester.enterText(find.widgetWithText(TextField, 'The same PIN again'), '4827');
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('The two PINs are not the same'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'The same PIN again'), '4826');
    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.tap(find.text('Next')); // look
    await tester.pump();
    await tester.tap(find.text('Next')); // printer
    await tester.pump();
    await tester.tap(find.text('Start selling'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Shell), findsOneWidget);
    expect(db.select('SELECT pharmacy FROM branch').single['pharmacy'], 'Herbert Pharmacy');
    await tester.pump(const Duration(milliseconds: 100));
    expect(container(tester).read(pageProvider), 'stock.import', reason: 'the last step chose to import medicines next');
    await tester.pump(const Duration(seconds: 6));
  });

  test('sample data is still there for every other test', () {
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    expect(setupStage(db), SetupStage.live, reason: 'a sample database without the trying mark counts as set up');
    db.close();
  });
}
