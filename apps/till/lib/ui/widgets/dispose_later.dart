import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Disposes a text box's controller or focus once the box that used it has finished closing. A dialog still draws
/// its fields while it fades out after `showDialog` returns; disposing them at once breaks that last animation.
void disposeLater(VoidCallback dispose) => _afterClosing().then((_) => dispose());

Future<void> _afterClosing() async {
  final binding = SchedulerBinding.instance;
  Duration? start;
  for (var i = 0; i < 240; i++) {
    await binding.endOfFrame;
    final t = binding.currentSystemFrameTimeStamp;
    start ??= t;
    if (t - start >= const Duration(milliseconds: 400)) return;
  }
}
