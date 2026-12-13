import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

/// The app's message bar, so a problem met outside any page (a file that would not save) can still be told.
final appMessenger = GlobalKey<ScaffoldMessengerState>();

/// Plain words for an error nothing else caught. The usual one: a report saved again while the last copy is still
/// open in Excel, which Windows refuses.
String problemWords(Object e) {
  if (e is FileSystemException) {
    final name = (e.path ?? '').split(RegExp(r'[\\/]')).last;
    return 'Could not save ${name.isEmpty ? 'the file' : name}. If it is open in Excel or another program, close it and try again.';
  }
  if (e is SocketException || e is HttpException || e is TimeoutException) {
    return 'The internet did not answer. Try again when this computer is online.';
  }
  return 'Something went wrong. It was kept for support: see Team and care, Get help.';
}

/// Shows [problemWords] for [e] in the message bar.
void tellUser(Object e) {
  final m = appMessenger.currentState;
  if (m == null) return;
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(problemWords(e)), duration: const Duration(seconds: 6)));
}
