// The first screens someone sees on an Android phone or tablet: signing in with the cloud account, and the lock screen.
// Nothing may overflow; a picture of each is kept in test/android/screens/ (pictures never fail the test).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/device.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/rxpos_sign_in.dart' show rxposSignInProvider;

import '../support/fonts.dart';
import 'harness.dart';
import 'pages_test.dart' show describe;

void main() {
  autoUpdateGoldenFiles = true;

  for (final (name, size, ratio) in [('phone', phone, 2.0), ('tablet', tablet, 1.0), ('small-phone', smallPhone, 2.0), ('upright-tablet', uprightTablet, 1.0), ('small-tablet', smallTablet, 1.0)]) {
    testWidgets('the first screen fits a $name', (tester) async {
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


      try {
        // A new phone or tablet opens on signing in with the pharmacy's cloud account, as the Windows app does.
        await tester.pumpWidget(ProviderScope(overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => DateTime(2026, 12, 13, 10, 42)),
          rxposSignInProvider.overrideWithValue(true),
          printerServiceProvider.overrideWithValue(RecordingPrinterService(printers: const [
            InstalledPrinter('00:11:22:33:44:55', likely: true),
          ])),
        ], child: const RxPosApp()));
        await look('sign-in');
        // Signing in with nothing typed shows what is missing, which must fit too.
        final signIn = find.widgetWithText(FilledButton, 'Sign in');
        if (signIn.evaluate().isNotEmpty) {
          await tester.ensureVisible(signIn.first);
          await tester.tap(signIn.first, warnIfMissed: false);
        }
        await look('sign-in-missing');
      } finally {
        FlutterError.onError = before;
      }
      // ignore: avoid_print
      print('$name first screens: ${problems.length} with a problem\n${problems.join('\n')}');
      // The first screen fits every size: a new problem fails the check.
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
