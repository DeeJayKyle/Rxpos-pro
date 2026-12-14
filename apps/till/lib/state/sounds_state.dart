import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sounds.dart';
import '../data/device_prefs.dart';
import 'app_state.dart';

/// What makes the till's sounds. Tests swap in [RecordingSounds].
final tillSoundsProvider = Provider<TillSounds>(
    (ref) => Platform.environment.containsKey('FLUTTER_TEST')
        ? const SilentSounds()
        : Platform.isWindows
            ? const WindowsBeeps()
            : Platform.isAndroid
                ? const AndroidBeeps()
                : const SilentSounds());

/// Scan sounds, on unless turned off on this computer (This Device & Updates).
class ScanSounds extends Notifier<bool> {
  @override
  bool build() => devicePref(ref.watch(databaseProvider), 'till.sounds') != 'off';

  void set(bool on) {
    state = on;
    setDevicePref(ref.read(databaseProvider), 'till.sounds', on ? 'on' : 'off');
  }

  void found() {
    if (state) ref.read(tillSoundsProvider).found();
  }

  void notFound() {
    if (state) ref.read(tillSoundsProvider).notFound();
  }
}

final scanSoundsProvider = NotifierProvider<ScanSounds, bool>(ScanSounds.new);
