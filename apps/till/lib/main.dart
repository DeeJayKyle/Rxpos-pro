import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/crash_log.dart';
import 'data/database.dart';
import 'state/app_state.dart';
import 'state/sync_state.dart';
import 'state/customer_display.dart';
import 'sync/backup.dart';
import 'ui/customer_display_app.dart';
import 'ui/shell.dart' show appVersion;
import 'ui/splash.dart';
import 'ui/widgets/problem_note.dart';

/// The screen facing the client on an Android till with a second display: the Android part starts this in its own
/// engine on that display (DeviceTools.kt), with the till's port.
@pragma('vm:entry-point')
void customerDisplayMain(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final port = int.tryParse(args.firstWhere((a) => a.startsWith('--port='), orElse: () => '--port=0').substring(7)) ?? 0;
  runApp(CustomerDisplayApp(feed: displayFeed(port)));
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The screen that faces the client: the till starts this same program with --customer-display. It opens no database.
  if (args.contains('--customer-display')) {
    final port = int.tryParse(args.firstWhere((a) => a.startsWith('--port='), orElse: () => '--port=0').substring(7)) ?? 0;
    runApp(CustomerDisplayApp(feed: displayFeed(port)));
    return;
  }
  // The splash is the first thing drawn, so the window opens at once; the data opens behind it.
  runApp(const SplashApp(version: appVersion));
  await WidgetsBinding.instance.endOfFrame;
  // %APPDATA%\RxPOS\RxPos Pro\v3 on Windows: a fresh folder, so files from earlier test builds are never mixed in.
  final dir = await getApplicationSupportDirectory();
  final sep = Platform.pathSeparator;
  final path = '${dir.path}${sep}v3${sep}rxpos-pro.db';
  // A backup the owner chose to go back to is swapped in before the database opens; today's file is kept beside it.
  final AppDatabase db;
  try {
    Backups.applyStagedRestore(path);
    db = AppDatabase.file(path);
  } catch (e) {
    runApp(SplashApp(problem: '$e', version: appVersion));
    return;
  }
  // A new computer opens on the setup wizard: the pharmacy's own details, or the sample data to try it first.
  // Errors the app meets are kept on this computer for support, scrubbed of anything that could name a person.
  final crashes = CrashLog(db);
  final shown = FlutterError.onError;
  FlutterError.onError = (details) {
    try {
      crashes.record(details.exception, details.stack, kind: 'flutter');
    } catch (_) {}
    shown?.call(details);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    try {
      crashes.record(error, stack);
    } catch (_) {}
    tellUser(error); // and say so, rather than fail without a word
    return true;
  };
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
