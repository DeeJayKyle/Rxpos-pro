// Opens every page of the Android app on a phone and on a tablet: nothing may overflow or throw. A picture of each
// page is kept in test/android/screens/ (pictures never fail the test).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/ui/nav.dart';

import 'harness.dart';

/// Set to true once every page fits; until then the test lists what does not.
// Every page fits every size: a new problem fails the check.
const strict = {'phone': true, 'tablet': true, 'small phone': true, 'upright tablet': true, 'small tablet': true};

/// Pictures are kept for these sizes only (the others are checked, not pictured).
const pictured = {'phone', 'tablet', 'small phone', 'upright tablet'};

void main() {
  autoUpdateGoldenFiles = true;

  for (final (name, size) in [('phone', phone), ('tablet', tablet), ('small phone', smallPhone), ('upright tablet', uprightTablet), ('small tablet', smallTablet)]) {
    testWidgets('every page fits a $name', (tester) async {
      final app = await startAndroid(tester, size, pixelRatio: size.width < 640 ? 2 : 1);
      final problems = <String>[];
      // Every error a page raises is kept for that page (the test's own handler would stop at the first).
      final errors = <String>[];
      final before = FlutterError.onError;
      FlutterError.onError = (e) => errors.add(describe(e));
      var n = 0;
      try {
        for (final p in [for (final s in sections) ...s.pages]) {
          app.open(p.id == 'sell.till' ? 'sales.history' : 'sell.till');
          await settle(tester);
          errors.clear();
          app.open(p.id);
          await settle(tester);
          final seen = errors.toSet();
          if (seen.isNotEmpty) problems.add('${p.id}:\n  ${seen.join('\n  ')}');
          n++;
          if (!pictured.contains(name)) continue;
          await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/$name/${n.toString().padLeft(2, '0')}-${p.id}.png'));
        }
      } finally {
        FlutterError.onError = before;
        debugDisableShadows = true;
      }
      File('test/android/screens/${name.replaceAll(' ', '-')}-problems.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('${problems.join('\n')}\n');
      // ignore: avoid_print
      print('$name: ${problems.length} of $n pages have a problem\n${problems.join('\n')}');
      if (strict[name]!) expect(problems, isEmpty, reason: problems.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}

/// One line for an error: what went wrong and where in the app's own code (file and line) it happened. Call it when
/// the error is reported: later, the widgets it names may be gone.
String describe(FlutterErrorDetails e) {
  final what = e.exceptionAsString().split('\n').first;
  String text;
  try {
    text = e.toString();
  } catch (_) {
    return what;
  }
  final where = RegExp(r'lib/([\w/]+\.dart:\d+)').allMatches(text).map((m) => m.group(1)).toSet().take(2).join(', ');
  if (where.isNotEmpty) return '$what at $where';
  // No line of the app's own code: name the widgets around it instead.
  final creator = RegExp(r'creator: ([^\n]+)').firstMatch(text)?.group(1);
  return creator == null ? what : '$what in ${creator.split(' ← ').take(8).join(' ← ')}';
}
