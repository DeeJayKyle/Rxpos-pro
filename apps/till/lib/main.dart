import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/database.dart';
import 'data/seed.dart';
import 'state/app_state.dart';
import 'state/sync_state.dart';
import 'state/customer_display.dart';
import 'sync/backup.dart';
import 'ui/customer_display_app.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The screen that faces the client: the till starts this same program with --customer-display. It opens no database.
  if (args.contains('--customer-display')) {
    final port = int.tryParse(args.firstWhere((a) => a.startsWith('--port='), orElse: () => '--port=0').substring(7)) ?? 0;
    runApp(CustomerDisplayApp(feed: displayFeed(port)));
    return;
  }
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
