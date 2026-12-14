import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';

/// The till's two sounds: a short soft beep when a scan adds a line, a low tone when nothing matches.
abstract class TillSounds {
  void found();
  void notFound();
}

/// No sound: other systems, tests, and computers where sounds are turned off.
class SilentSounds implements TillSounds {
  const SilentSounds();
  @override
  void found() {}
  @override
  void notFound() {}
}

/// Keeps what would have sounded, for tests.
class RecordingSounds implements TillSounds {
  final played = <String>[];
  @override
  void found() => played.add('found');
  @override
  void notFound() => played.add('not found');
}

/// Windows' own Beep (kernel32), played through the speakers. It waits until the tone ends, so it runs on its own
/// isolate and the till never stops for it.
class WindowsBeeps implements TillSounds {
  const WindowsBeeps();
  static void _beep((int, int) tone) {
    final beep = DynamicLibrary.open('kernel32.dll').lookupFunction<Int32 Function(Uint32, Uint32), int Function(int, int)>('Beep');
    beep(tone.$1, tone.$2);
  }

  void _play(int hz, int ms) {
    if (!Platform.isWindows) return;
    Isolate.run(() => _beep((hz, ms))).ignore();
  }

  @override
  void found() => _play(1750, 45);
  @override
  void notFound() => _play(330, 220);
}

/// The same two tones on Android, made by the app's Android part (a short sine tone through the media speaker).
class AndroidBeeps implements TillSounds {
  const AndroidBeeps();
  static const _channel = MethodChannel('rxpos/device');

  void _play(int hz, int ms) => _channel.invokeMethod<void>('beep', {'hz': hz, 'ms': ms}).catchError((Object _) {});

  @override
  void found() => _play(1750, 45);
  @override
  void notFound() => _play(330, 220);
}
