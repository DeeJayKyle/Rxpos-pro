import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/standard_catalogue.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the standard list holds about 9,700 medicines, names only, and finds them from a few letters', () async {
    final list = await StandardCatalogue.load();
    expect(list.entries.length, greaterThan(9000));
    expect(list.entries.every((e) => productForms.contains(e.form)), isTrue);
    final hits = list.search('actilosa');
    expect(hits.map((e) => e.name), contains('Actilosa Caps'));
    expect(hits.first.name.toLowerCase(), startsWith('actilosa'));
    expect(list.search('ac'), isEmpty, reason: 'too few letters');
    expect(list.search('actilosa', have: {'actilosa caps'}).map((e) => e.name), isNot(contains('Actilosa Caps')));
  });

  testWidgets('a new medicine is filled in from the standard list with one click', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 13, 9);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    c.read(pageProvider.notifier).open('stock.medicines');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a medicine').first);
    await tester.pumpAndSettle();
    await tester.runAsync(StandardCatalogue.load);
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.autofocus).last, 'actilosa ca');
    await tester.pumpAndSettle();
    expect(find.text('From the standard list:'), findsOneWidget);
    autoUpdateGoldenFiles = true; // a picture to look at, never a comparison
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/104-standard-list.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.widgetWithText(ActionChip, 'Actilosa Caps'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Actilosa Caps'), findsOneWidget);
    expect(find.text('Capsules'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
