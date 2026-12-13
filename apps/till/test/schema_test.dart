import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/schema.dart';

void main() {
  test('the app carries the shared steps unchanged (run tool/sync_schema.sh after changing them)', () {
    final files = Directory('../../packages/schema/migrations').listSync().whereType<File>().where((f) => f.path.endsWith('.sql')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(migrations, hasLength(files.length));
    expect(schemaVersion, files.length);
    for (var i = 0; i < files.length; i++) {
      expect(migrations[i], files[i].readAsStringSync(), reason: files[i].path);
    }
  });

  test('a new database is at the latest version', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    expect(db.userVersion, schemaVersion);
  });

  test('a version 1 database moves to the latest version and keeps its sales', () {
    final db = AppDatabase.memoryAt(1);
    addTearDown(db.close);
    db.execute("INSERT INTO branch VALUES ('b', 'Main', 'Ph', 'W1')");
    db.execute("INSERT INTO app_user (id, name, role) VALUES ('u', 'Amina', 'cashier')");
    db.execute('INSERT INTO sale (id, number, at, day, branch_id, user_id, price_list, subtotal, discount, vat, total) '
        "VALUES ('s', 'W1-000001', 1, '2026-12-13', 'b', 'u', 'retail', 1000, 0, 0, 1000)");
    db.upgrade();
    expect(db.userVersion, schemaVersion);
    expect(db.select('SELECT number, shift_id FROM sale').single['number'], 'W1-000001');
    expect(db.select('SELECT pin_hash, pin_failures FROM app_user').single['pin_failures'], 0);
  });
}
