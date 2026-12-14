// Opens the pop-ups people use most, on a phone: none may overflow or throw. A picture of each is kept in
// test/android/screens/phone-dialogs/ (pictures never fail the test).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';

import 'harness.dart';
import 'pages_test.dart' show describe;

/// Set to true once every pop-up fits; until then the test lists what does not.
// Every main pop-up fits a phone: a new problem fails the check.
const strict = true;

/// The page, then the words on the button that opens the pop-up.
const dialogs = [
  ('sell.till', 'Customer'),
  ('sell.till', 'Options'),
  ('stock.medicines', 'Add a medicine'),
  ('sales.customers', 'New customer'),
  ('sales.insurers', 'New insurer'),
  ('sales.loyalty', 'Issue vouchers'),
  ('sales.prescriptions', 'New prescription'),
  ('stock.kits', 'New kit'),
  ('stock.returns', 'New return'),
  ('stock.storage', 'Record'),
  ('money.suppliers', 'New supplier'),
  ('money.expenses', 'New expense'),
  ('money.payroll', 'Add staff'),
  ('money.shifts', 'Pay cash in'),
  ('money.shifts', 'Close shift'),
  ('team.calendar', 'Add an event'),
  ('settings.people', 'Add a person'),
];

void main() {
  autoUpdateGoldenFiles = true;

  testWidgets('the main pop-ups fit a phone', (tester) async {
    final app = await startAndroid(tester, phone);
    final problems = <String>[];
    final errors = <String>[];
    final before = FlutterError.onError;
    FlutterError.onError = (e) => errors.add(describe(e));
    var n = 0;
    try {
      for (final (page, button) in dialogs) {
        app.open(page);
        await settle(tester);
        errors.clear();
        final found = find.text(button);
        if (found.evaluate().isEmpty) {
          problems.add('$page "$button": no such button on a phone');
          continue;
        }
        await tester.ensureVisible(found.first);
        await settle(tester);
        await tester.tap(found.first, warnIfMissed: false);
        await settle(tester);
        final seen = errors.toSet();
        if (seen.isNotEmpty) problems.add('$page "$button":\n  ${seen.join('\n  ')}');
        final name = button.toLowerCase().replaceAll(RegExp(r'[^a-z]+'), '-');
        await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/phone-dialogs/${(++n).toString().padLeft(2, '0')}-$page-$name.png'));
        // Close whatever opened (a dialog asking "leave without saving?" too).
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        for (var i = 0; i < 3 && nav.canPop(); i++) {
          nav.pop();
          await settle(tester);
        }
      }
    } finally {
      FlutterError.onError = before;
      debugDisableShadows = true;
    }
    File('test/android/screens/phone-dialogs-problems.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('${problems.join('\n')}\n');
    // ignore: avoid_print
    print('phone dialogs: ${problems.length} of ${dialogs.length} with a problem\n${problems.join('\n')}');
    if (strict) expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
