import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/database.dart';
import '../data/import_rxpos.dart';
import '../data/sales.dart' show Session;

/// A RxPOS backup the owner picked, read and checked, ready to show before anything is written.
class PickedBackup {
  PickedBackup({required this.name, required this.data, required this.hash});
  final String name;
  final Map<String, Object?> data;
  final String hash;

  /// Reads the file's text. Throws [ImportRefused] when it is not a RxPOS backup.
  factory PickedBackup.fromBytes(String name, List<int> bytes) {
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw ImportRefused('That file is not a RxPOS backup');
    }
    return PickedBackup(name: name, data: RxposImport.parse(text), hash: sha256.convert(bytes).toString());
  }
}

/// Builds the new database beside the till's own, from this till's people and settings and the old data, and stages
/// it so the next start of RxPos Pro swaps it in. Today's database is kept beside it, so this can be undone.
/// Nothing is written to the till's own database. Returns what came over.
ImportResult stageRxposImport({
  required AppDatabase current,
  required String dbPath,
  required PickedBackup backup,
  required Session session,
  String? branch,
  DateTime? now,
}) {
  final building = File('$dbPath.import-building');
  final staged = File('$dbPath.restore');
  void clear(File f) {
    for (final p in [f.path, '${f.path}-wal', '${f.path}-shm', '${f.path}-journal']) {
      final x = File(p);
      if (x.existsSync()) x.deleteSync();
    }
  }

  clear(building);
  ImportResult result;
  final target = AppDatabase.file(building.path);
  try {
    result = RxposImport.build(
      current: current,
      target: target,
      data: backup.data,
      session: session,
      fileName: backup.name,
      fileHash: backup.hash,
      branch: branch,
      now: now,
    );
    target.execute('PRAGMA wal_checkpoint(TRUNCATE)');
  } catch (_) {
    target.close();
    clear(building);
    rethrow;
  }
  target.close();
  final why = AppDatabase.checkFile(building.path);
  if (why != null) {
    clear(building);
    throw ImportRefused('The new database did not pass its check, so nothing was changed');
  }
  clear(staged);
  building.renameSync(staged.path);
  clear(building);
  return result;
}
