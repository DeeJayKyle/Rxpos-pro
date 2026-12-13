import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/database.dart';
import 'data/seed.dart';
import 'state/app_state.dart';
import 'state/sync_state.dart';
import 'sync/backup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // %APPDATA%\RxPOS\RxPos Pro\v3 on Windows: a fresh folder, so files from earlier test builds are never mixed in.
  final dir = await getApplicationSupportDirectory();
  final sep = Platform.pathSeparator;
  final path = '${dir.path}${sep}v3${sep}rxpos-pro.db';
  // A backup the owner chose to go back to is swapped in before the database opens; today's file is kept beside it.
  Backups.applyStagedRestore(path);
  final db = AppDatabase.file(path);
  if (db.isEmpty) SampleData.install(db);
  final folder = db.setting('backup.folder');
  final backups = Directory(folder is String && folder.isNotEmpty ? folder : '${dir.path}${sep}v3${sep}backups');
  runApp(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      startLockedProvider.overrideWithValue(true),
      databasePathProvider.overrideWithValue(path),
      backupFolderProvider.overrideWithValue(backups),
      autoSyncProvider.overrideWithValue(true),
    ],
    child: const RxPosApp(),
  ));
}
