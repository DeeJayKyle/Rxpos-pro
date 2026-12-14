import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// The kind of device RxPos Pro runs on. The same code runs on both; a few things (the printer, saved files, the
/// client's screen, sounds) are reached differently.
enum DeviceKind { windows, android }

/// Set by tests to see the Android version on a test machine.
DeviceKind? debugDeviceKind;

DeviceKind get deviceKind => debugDeviceKind ?? (Platform.isAndroid ? DeviceKind.android : DeviceKind.windows);

bool get onAndroid => deviceKind == DeviceKind.android;

/// "PC" on Windows and "device" on Android, for words like "How this PC prints".
String get thisDevice => onAndroid ? 'device' : 'PC';

const deviceChannel = MethodChannel('rxpos/device');

/// Where the files the app makes for people go (receipts as PDF, labels, claims, exports): Documents on Windows; on
/// Android the app's own folder that a computer can see over USB (Android/data/com.rxpos.pro/files).
Future<Directory> savedFilesDir() async {
  if (onAndroid) return await getExternalStorageDirectory() ?? await getApplicationSupportDirectory();
  return getApplicationDocumentsDirectory();
}

String mimeOf(String path) {
  final p = path.toLowerCase();
  if (p.endsWith('.pdf')) return 'application/pdf';
  if (p.endsWith('.csv')) return 'text/csv';
  if (p.endsWith('.png')) return 'image/png';
  if (p.endsWith('.txt')) return 'text/plain';
  if (p.endsWith('.gz')) return 'application/gzip';
  return '*/*';
}

/// Opens a saved file in the app that reads it: Windows' own choice, or on Android a PDF reader or spreadsheet app
/// (the share sheet when there is none).
Future<void> openSavedFile(String path) async {
  if (onAndroid) {
    await deviceChannel.invokeMethod<bool>('open', {'path': path, 'mime': mimeOf(path)});
    return;
  }
  await launchUrl(Uri.file(path));
}

/// Shows a folder of saved files: Windows opens it in File Explorer; Android has no folder window, so it offers the
/// files to share (email, WhatsApp, Drive).
Future<void> openSavedFolder(String folder, {String title = 'RxPos Pro files'}) async {
  if (onAndroid) {
    final files = Directory(folder).listSync().whereType<File>().map((f) => f.path).toList()..sort();
    if (files.isEmpty) return;
    await deviceChannel.invokeMethod<bool>('share', {
      'paths': files,
      'mime': files.every((f) => f.toLowerCase().endsWith('.csv')) ? 'text/csv' : '*/*',
      'title': title,
    });
    return;
  }
  await launchUrl(Uri.directory(folder));
}

/// Offers saved files to other apps (Android's share sheet).
Future<void> shareSavedFiles(List<String> paths, {String title = 'Send'}) async {
  if (paths.isEmpty) return;
  if (!onAndroid) {
    await launchUrl(Uri.file(paths.first));
    return;
  }
  final mimes = paths.map(mimeOf).toSet();
  await deviceChannel.invokeMethod<bool>('share', {'paths': paths, 'mime': mimes.length == 1 ? mimes.first : '*/*', 'title': title});
}

/// Closes the app and starts it again.
Future<void> restartApp() async {
  if (onAndroid) {
    await deviceChannel.invokeMethod<void>('restart');
    return;
  }
  await Process.start(Platform.resolvedExecutable, const [], mode: ProcessStartMode.detached);
  exit(0);
}

final _keyHint = RegExp(r' ?\((?:F\d{1,2}|Esc|Enter|(?:Ctrl|Alt|Shift)\+[\w+]+)\)');

/// Words for a button or a line, without the keyboard key in brackets ("Pay (F12)" is "Pay") on a touch device,
/// which has no such keys.
String keyless(String text) => onAndroid ? text.replaceAll(_keyHint, '') : text;
