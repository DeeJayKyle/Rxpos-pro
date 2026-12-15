// What differs between the Windows app and the Android app, in one place. Everything else is the same code.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// The kind of device RxPos Pro runs on. The same code runs on both.
enum DeviceKind { windows, android }

/// Set by tests to see the Android version on a test machine.
DeviceKind? debugDeviceKind;

DeviceKind get deviceKind => debugDeviceKind ?? (Platform.isAndroid ? DeviceKind.android : DeviceKind.windows);

/// True in the Android app (or a test that sets [debugDeviceKind]). Tests otherwise run as the Windows app.
bool get onAndroid => deviceKind == DeviceKind.android;

/// "PC" on Windows and "device" on Android, for words like "How this PC prints".
String get thisDevice => onAndroid ? 'device' : 'PC';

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

/// Offers saved files to other apps (Android's share sheet); opens the first on Windows.
Future<void> shareSavedFiles(List<String> paths, {String title = 'Send'}) async {
  if (paths.isEmpty) return;
  if (!onAndroid) {
    await launchUrl(Uri.file(paths.first));
    return;
  }
  final mimes = paths.map(_mime).toSet();
  await _files.invokeMethod<bool>('shareMany', {'paths': paths, 'mime': mimes.length == 1 ? mimes.first : '*/*'});
}

final _keyHint = RegExp(r' ?\((?:F\d{1,2}|Esc|Enter|(?:Ctrl|Alt|Shift)\+[\w+]+)\)');

/// Words for a button or a line, without the keyboard key in brackets ("Pay (F12)" is "Pay") on a touch device,
/// which has no such keys.
String keyless(String text) => onAndroid ? text.replaceAll(_keyHint, '') : text;
