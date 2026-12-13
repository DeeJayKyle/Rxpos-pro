import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/database.dart';
import 'data/seed.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // %APPDATA%\RxPOS\RxPos Pro\v3 on Windows: a fresh folder, so files from earlier test builds are never mixed in.
  final dir = await getApplicationSupportDirectory();
  final db = AppDatabase.file('${dir.path}${Platform.pathSeparator}v3${Platform.pathSeparator}rxpos-pro.db');
  if (db.isEmpty) SampleData.install(db);
  runApp(ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db), startLockedProvider.overrideWithValue(true)],
    child: const RxPosApp(),
  ));
}
