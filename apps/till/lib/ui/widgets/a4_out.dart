import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../print/pdf_output.dart';
import 'common.dart';

/// Makes an A4 paper, saves it under Documents\RxPos Pro `<folder>` and opens it to print or send, then says where it went.
Future<void> openA4(BuildContext context, WidgetRef ref,
    {required String folder, required String file, required String what, required Future<Uint8List> Function() make}) async {
  try {
    final pdf = await make();
    final path = await ref.read(pdfOutputProvider)(folder, file.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-'), pdf);
    if (context.mounted) notify(context, '$what opened to print. Saved at $path');
  } catch (e) {
    if (context.mounted) notify(context, '$what could not be made: $e', problem: true);
  }
}
