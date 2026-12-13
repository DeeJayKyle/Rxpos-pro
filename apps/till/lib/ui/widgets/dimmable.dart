import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device_prefs.dart';
import '../../state/app_state.dart';
import '../theme.dart';

/// Night till: everything on the till is dimmed except the total and the Pay button. One click, kept on this computer.
class NightTill extends Notifier<bool> {
  @override
  bool build() => devicePref(ref.watch(databaseProvider), 'till.night') == 'on';

  void toggle() {
    state = !state;
    setDevicePref(ref.read(databaseProvider), 'till.night', state ? 'on' : 'off');
  }
}

final nightTillProvider = NotifierProvider<NightTill, bool>(NightTill.new);

/// Lays a dark veil over [child] when [dim]; it still takes clicks and keys.
class Dimmable extends StatelessWidget {
  const Dimmable({super.key, required this.dim, required this.child});
  final bool dim;
  final Widget child;
  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.of(context, const Duration(milliseconds: 250)),
        foregroundDecoration: BoxDecoration(color: Colors.black.withValues(alpha: dim ? (Palette.dark ? 0.5 : 0.55) : 0)),
        child: child,
      );
}
