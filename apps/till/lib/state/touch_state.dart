import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/device.dart';
import '../data/device_prefs.dart';
import 'app_state.dart';

/// Touch screen mode, for a till worked by finger: bigger buttons and rows everywhere, and a number pad on Pay.
/// Set per computer (Settings > Tills and printers > At the till), so the back office PC is not changed.
class TouchMode extends Notifier<bool> {
  @override
  bool build() {
    final set = devicePref(ref.watch(databaseProvider), 'touch');
    // An Android phone or tablet is worked by finger, so touch mode starts on there.
    return set == null ? onAndroid : set == 'on';
  }

  void set(bool on) {
    state = on;
    setDevicePref(ref.read(databaseProvider), 'touch', on ? 'on' : 'off');
  }
}

final touchModeProvider = NotifierProvider<TouchMode, bool>(TouchMode.new);

/// How much roomier everything is in touch mode: buttons, fields and menus grow by about 12 pixels.
const touchDensity = VisualDensity(horizontal: 2, vertical: 3);

/// A list row's extra height in touch mode, read from the theme so lists need not know about the mode.
double touchExtra(BuildContext context) => Theme.of(context).visualDensity.vertical > 0 ? 12 : 0;
