import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/schema.dart';

void main() {
  test('the app carries the shared schema unchanged (run tool/sync_schema.sh after changing it)', () {
    final shared = File('../../packages/schema/schema.sql').readAsStringSync();
    expect(schemaSql, shared);
  });
}
