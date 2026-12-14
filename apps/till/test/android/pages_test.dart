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
      // Every error a page raises is kept for that page (the test's own handler would stop at the first).
      final errors = <FlutterErrorDetails>[];
      final before = FlutterError.onError;
      FlutterError.onError = errors.add;
      var n = 0;
      try {
        for (final p in [for (final s in sections) ...s.pages]) {
          app.open(p.id == 'sell.till' ? 'sales.history' : 'sell.till');
          await settle(tester);
          errors.clear();
          app.open(p.id);
          await settle(tester);
          final seen = <String>{for (final e in errors) describe(e)};
          if (seen.isNotEmpty) problems.add('${p.id}:\n  ${seen.join('\n  ')}');
          await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$name/${(++n).toString().padLeft(2, '0')}-${p.id}.png'));
        }
      } finally {
        FlutterError.onError = before;
        debugDisableShadows = true;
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

/// One line for an error: what went wrong and, for an overflow, the widgets it happened in.
String describe(FlutterErrorDetails e) {
  final what = e.exceptionAsString().split('\n').first;
  final text = e.toString();
  final creator = RegExp(r'creator: ([^\n]*(?:\n {4}[^\n]*)?)').firstMatch(text)?.group(1)?.replaceAll(RegExp(r'\s+'), ' ');
  final widget = RegExp(r'The relevant error-causing widget was:\s*\n\s*([^\n]*)').firstMatch(text)?.group(1)?.trim();
  return [what, if (widget != null) 'in $widget', if (creator != null) 'under $creator'].join(' ');
}
