// What differs between the Windows app and the Android app, in one place. Everything else is the same code.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// True in the Android app. Tests run as the Windows app.
bool get onAndroid => Platform.isAndroid;

/// The words for this kind of device in messages: "PC" on Windows, "tablet" on Android.
String get deviceWord => onAndroid ? 'tablet' : 'PC';

/// The system the app runs on, as shown under the menu and in This Device & Updates.
String get systemName => onAndroid ? 'Android' : 'Windows';

const _files = MethodChannel('rxpos/files');
const _app = MethodChannel('rxpos/app');

/// The folder saved papers and lists go in, made if needed: Documents\RxPos Pro `<name>` on Windows; the app's own
/// folder on Android (Android/data/com.rxpospro.till/files), where nothing else can read them unless shared.
Future<Directory> savedFolder(String name) async {
  final base = onAndroid ? (await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory()) : await getApplicationDocumentsDirectory();
  final dir = Directory('${base.path}${Platform.pathSeparator}RxPos Pro $name');
  await dir.create(recursive: true);
  return dir;
}

String _mime(String path) => switch (path.split('.').last.toLowerCase()) {
      'pdf' => 'application/pdf',
      'csv' => 'text/csv',
      'ics' => 'text/calendar',
      'txt' => 'text/plain',
      _ => 'application/octet-stream',
    };

/// Opens a saved file: in the PC's own program on Windows; on Android in a viewer, which can print or send it.
Future<void> openSaved(String path) async {
  if (onAndroid) {
    try {
      await _files.invokeMethod<bool>('open', {'path': path, 'mime': _mime(path)});
    } on PlatformException {
      await _files.invokeMethod<bool>('share', {'path': path, 'mime': _mime(path)});
    }
    return;
  }
  await launchUrl(Uri.file(path));
}

/// Opens a folder of saved files: Explorer on Windows; on Android the files are offered to another app (email,
/// Drive, WhatsApp) all at once.
Future<void> openSavedFolder(Directory dir) async {
  if (onAndroid) {
    final paths = [for (final f in dir.listSync()) if (f is File) f.path];
    await _files.invokeMethod<bool>('shareMany', {'paths': paths, 'mime': 'text/csv'});
    return;
  }
  await launchUrl(Uri.directory(dir.path));
}

/// Closes RxPos Pro and opens it again.
Future<void> restartApp() async {
  if (onAndroid) {
    await _app.invokeMethod<void>('restart');
    return;
  }
  await Process.start(Platform.resolvedExecutable, const [], mode: ProcessStartMode.detached);
  exit(0);
}
