import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/device.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/fit_screen.dart';

import 'support/fonts.dart';

/// The Android app: the same pages as Windows, printing to a paired Bluetooth printer or a network printer, and every
/// page fits a landscape tablet.
void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('Each device offers the printers it can reach', () {
    expect(PrinterMode.here(android: false), [PrinterMode.none, PrinterMode.windows, PrinterMode.network]);
    expect(PrinterMode.here(android: true), [PrinterMode.none, PrinterMode.bluetooth, PrinterMode.network]);
    expect(const PrinterSetup(mode: PrinterMode.bluetooth).ready, isFalse, reason: 'no printer picked yet');
    const bt = PrinterSetup(mode: PrinterMode.bluetooth, name: 'MTP-II · 66:22:B3:01:9C:44');
    expect(bt.ready, isTrue);
    expect(bt.where, 'MTP-II · 66:22:B3:01:9C:44');
    expect(PrinterMode.of('bluetooth'), PrinterMode.bluetooth);
    expect(deviceWord, 'PC', reason: 'tests run off Android');
  });

  test('A Bluetooth printer choice is kept like a Windows one', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    const PrinterSetup(mode: PrinterMode.bluetooth, name: 'MTP-II · 66:22:B3:01:9C:44', width: 32).save(db);
    final back = PrinterSetup.read(db);
    expect(back.mode, PrinterMode.bluetooth);
    expect(back.name, 'MTP-II · 66:22:B3:01:9C:44');
    expect(back.width, 32);
  });

  testWidgets('A tablet picks a paired Bluetooth printer', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final owner = SampleData.firstSession(db, role: 'owner');
    final printer = RecordingPrinterService(printers: const [InstalledPrinter('MTP-II · 66:22:B3:01:9C:44', likely: true)]);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(printer),
      printerModesProvider.overrideWithValue(PrinterMode.here(android: true)),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    c.read(pageProvider.notifier).open('settings.tills');
    await settle();
    expect(find.text('Bluetooth printer'), findsOneWidget);
    expect(find.text('Windows printer'), findsNothing, reason: 'a tablet has no Windows printers');
    await tester.tap(find.text('Bluetooth printer'));
    await settle();
    expect(find.text('Receipt printers are marked'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await settle();
    await tester.tap(find.textContaining('MTP-II').last);
    await settle();
    expect(find.textContaining('MTP-II'), findsOneWidget, reason: 'the paired printer is picked');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final size in [const Size(1280, 800), const Size(1024, 600)]) {
    testWidgets('Every page fits a ${size.width.toInt()} x ${size.height.toInt()} tablet', (tester) async {
      await loadFonts();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final db = AppDatabase.memory();
      SampleData.install(db, now: now);
      addTearDown(db.close);
      final owner = SampleData.firstSession(db, role: 'owner');
      await tester.pumpWidget(ProviderScope(overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        printerServiceProvider.overrideWithValue(RecordingPrinterService()),
        fitSmallScreensProvider.overrideWithValue(true),
      ], child: const RxPosApp()));
      await tester.pump();
      final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
      c.read(sessionProvider.notifier).switchTo(owner.userId);
      await tester.pump();
      Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

      // A screen smaller than 1280 x 720 draws the page at that size and shrinks it; a larger one draws it as it is.
      final drawn = tester.getSize(find.byType(Shell));
      expect(drawn.width, size.width < fitWidth ? fitWidth : size.width);
      final problems = <String>[];
      var pages = 0;
      var at = '';
      final was = FlutterError.onError;
      FlutterError.onError = (d) {
        final text = d.toString();
        final where = RegExp(r'lib/ui/[^ :]+:\d+').firstMatch(text)?.group(0) ?? '';
        final what = RegExp(r'overflowed by [^.]+').firstMatch(text)?.group(0) ?? d.exceptionAsString().split('\n').first;
        final line = '$at: $what ($where)';
        if (!problems.contains(line)) problems.add(line);
      };
      for (final s in visibleSections(c.read(sessionProvider)!)) {
        for (final p in s.pages) {
          at = p.id;
          c.read(pageProvider.notifier).open(p.id);
          await settle();
          pages++;
        }
      }
      FlutterError.onError = was;
      expect(pages, greaterThan(50));
      expect(problems, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
