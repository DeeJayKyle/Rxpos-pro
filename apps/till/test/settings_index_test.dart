import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/help.dart';
import 'package:rxpos_pro/data/page_help.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/settings/settings_index.dart';
import 'package:rxpos_pro/core/device.dart';

void main() {
  const files = {
    'settings.home': 'settings_home.dart',
    'settings.people': 'people_page.dart',
    'settings.tills': 'printers_page.dart',
    'settings.receipt': 'receipt_page.dart',
    'settings.cloud': 'cloud_page.dart',
    'settings.look': 'look_page.dart',
    'settings.modules': 'modules_page.dart',
  };

  test('every setting the search offers names a row or section that is on its page', () {
    for (final e in settingsIndex) {
      // A label that names the device ("this PC", "this tablet") reads as it does on this device.
      final source = File('lib/ui/settings/${files[e.pageId]}').readAsStringSync().replaceAll(r'$deviceWord', deviceWord);
      final title = pageOf(e.pageId).title;
      expect(source.contains("'${e.label}'") || e.label == title, isTrue, reason: '${e.label} is not on ${e.pageId}');
    }
  });

  test('the settings search matches every typed word, in the label, place or other words', () {
    final hits = settingsIndex.where((e) => e.matches('drawer cash')).map((e) => e.label);
    expect(hits, contains('Open the cash drawer when cash is taken'));
    expect(settingsIndex.where((e) => e.matches('ura')).single.label, 'TIN');
    expect(settingsIndex.where((e) => e.matches('zebra giraffe')), isEmpty);
  });

  test('page help points only at pages and questions that exist', () {
    for (final MapEntry(:key, :value) in pageHelp.entries) {
      expect(() => pageOf(key), returnsNormally, reason: key);
      for (final id in value.faqs) {
        expect(faqs.any((f) => f.id == id), isTrue, reason: '$key asks for question $id');
      }
    }
  });
}
