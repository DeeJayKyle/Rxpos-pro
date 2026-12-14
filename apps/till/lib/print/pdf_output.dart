import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/device.dart';

/// Saves a PDF under Documents\RxPos Pro <folder> and opens it to print or send. Returns where it was saved.
/// Tests swap it for one that keeps the bytes.
final pdfOutputProvider = Provider<Future<String> Function(String folder, String name, Uint8List pdf)>((ref) => (folder, name, pdf) async {
      final dir = Directory('${(await savedFilesDir()).path}${Platform.pathSeparator}RxPos Pro $folder');
      await dir.create(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(pdf, flush: true);
      await openSavedFile(file.path);
      return file.path;
    });
