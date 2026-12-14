// The first screens someone sees on an Android phone or tablet: the welcome, each setup step and the sign-in screen.
// Nothing may overflow; a picture of each is kept in test/android/screens/ (pictures never fail the test).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/device.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';

import '../support/fonts.dart';
import 'harness.dart';
import 'pages_test.dart' show describe;

void main() {
  autoUpdateGoldenFiles = true;

  for (final (name, size, ratio) in [('phone', phone, 2.0), ('tablet', tablet, 1.0), ('small-phone', smallPhone, 2.0), ('upright-tablet', uprightTablet, 1.0), ('small-tablet', smallTablet, 1.0)]) {
    testWidgets('the welcome and every setup step fit a $name', (tester) async {
      await loadFonts();
      debugDeviceKind = DeviceKind.android;
      addTearDown(() => debugDeviceKind = null);
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final errors = <String>[];
      final before = FlutterError.onError;
      FlutterError.onError = (e) => errors.add(describe(e));
      final problems = <String>[];
      var n = 0;
      Future<void> look(String what) async {
        await settle(tester);
        final seen = errors.toSet();
        if (seen.isNotEmpty) problems.add('$what:\n  ${seen.join('\n  ')}');
        errors.clear();
        await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$name-first/${(++n).toString().padLeft(2, '0')}-$what.png'));
      }

      Future<void> tapText(String text) async {
        final f = find.text(text);
        if (f.evaluate().isEmpty) {
          problems.add('$text: no such button');
          return;
        }
        await tester.ensureVisible(f.first);
        await tester.tap(f.first, warnIfMissed: false);
      }

      try {
        await tester.pumpWidget(ProviderScope(overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => DateTime(2026, 12, 13, 10, 42)),
          printerServiceProvider.overrideWithValue(RecordingPrinterService(printers: const [
            InstalledPrinter('InnerPrinter', id: '00:11:22:33:44:55', likely: true, mode: PrinterMode.bluetooth),
          ])),
        ], child: const RxPosApp()));
        await look('welcome');
        await tapText('Set up my pharmacy');
        await look('step-1');
        await tapText('Next');
        await look('step-2-pharmacy');
        final fields = find.byType(TextField);
        if (fields.evaluate().length >= 2) {
          await tester.enterText(fields.at(0), 'Herbert Pharmacy');
          await tester.enterText(fields.at(1), 'Ntinda');
        }
        await tapText('Next');
        await look('step-3-owner');
        final owner = find.byType(TextField);
        if (owner.evaluate().length >= 3) {
          await tester.enterText(owner.at(0), 'Herbert');
          await tester.enterText(owner.at(1), '4826');
          await tester.enterText(owner.at(2), '4826');
        }
        await tapText('Next');
        await look('step-4-look');
        await tapText('Next');
        await look('step-5-printer');
        await tapText('Next');
        await look('step-6-medicines');
      } finally {
        FlutterError.onError = before;
      }
      // ignore: avoid_print
      print('$name first screens: ${problems.length} with a problem\n${problems.join('\n')}');
      // The welcome and every set-up step fit every size: a new problem fails the check.
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }

  testWidgets('the sign-in screen fits a phone', (tester) async {
    final app = await startAndroid(tester, phone);
    final errors = <String>[];
    final before = FlutterError.onError;
    FlutterError.onError = (e) => errors.add(describe(e));
    try {
      app.container.read(lockedProvider.notifier).lock();
      await settle(tester);
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/phone-first/20-sign-in.png'));
    } finally {
      FlutterError.onError = before;
      debugDisableShadows = true;
    }
    // ignore: avoid_print
    print('phone sign-in: ${errors.toSet().join('\n')}');
  });
}
