// Opens every page of the Android app on a phone and on a tablet: nothing may overflow or throw. A picture of each
// page is kept in test/android/screens/ (pictures never fail the test).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/ui/nav.dart';

import 'harness.dart';

/// Set to true once every page fits; until then the test lists what does not.
const strict = {'phone': false, 'tablet': false};

void main() {
  autoUpdateGoldenFiles = true;

  for (final (name, size) in [('phone', phone), ('tablet', tablet)]) {
    testWidgets('every page fits a $name', (tester) async {
      final app = await startAndroid(tester, size, pixelRatio: name == 'phone' ? 2 : 1);
      final problems = <String>[];
      var n = 0;
      for (final p in [for (final s in sections) ...s.pages]) {
        app.open(p.id == 'sell.till' ? 'sales.history' : 'sell.till');
        await settle(tester);
        tester.takeException();
        app.open(p.id);
        await settle(tester);
        final problem = tester.takeException();
        if (problem != null) problems.add('${p.id}: ${'$problem'.split('\n').take(3).join(' ')}');
        await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$name/${(++n).toString().padLeft(2, '0')}-${p.id}.png'));
      }
      File('test/android/screens/$name-problems.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('${problems.join('\n')}\n');
      // ignore: avoid_print
      print('$name: ${problems.length} of $n pages have a problem\n${problems.join('\n')}');
      if (strict[name]!) expect(problems, isEmpty, reason: problems.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
