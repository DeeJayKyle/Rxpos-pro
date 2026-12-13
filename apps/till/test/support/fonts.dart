import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the app's real fonts into tests, so layouts and pictures match the Windows app.
Future<void> loadFonts() async {
  final inter = FontLoader('Inter');
  for (final f in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    final bytes = File('assets/fonts/Inter-$f.ttf').readAsBytesSync();
    inter.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await inter.load();
  // The receipt preview asks for Consolas, a Windows font. Liberation Mono has the same letter widths as Courier New,
  // so it stands in where the test machine has it.
  const mono = '/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf';
  if (File(mono).existsSync()) {
    await (FontLoader('Consolas')..addFont(Future.value(ByteData.sublistView(File(mono).readAsBytesSync())))).load();
  }
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
    }
  }
}

