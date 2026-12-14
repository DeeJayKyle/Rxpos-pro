import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device.dart';

/// The smallest screen the pages are laid out for: a little under the Windows app's 1366 x 768 window.
const fitWidth = 1280.0;
const fitHeight = 720.0;

/// Whether a screen smaller than [fitWidth] x [fitHeight] draws the pages at that size and shrinks them to fit. On for
/// Android, where 7-inch tablets and phones are smaller than any Windows window; tests turn it on to check them.
final fitSmallScreensProvider = Provider<bool>((ref) => onAndroid);

/// Draws [child] at least [fitWidth] x [fitHeight] and scales it down to the screen, so a small tablet shows the same
/// page as Windows, only smaller, instead of cutting it off. Taps land where they are drawn.
class FitScreen extends StatelessWidget {
  const FitScreen({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final scale = math.min(1.0, math.min(size.width / fitWidth, size.height / fitHeight));
    if (scale >= 1.0 || size.isEmpty) return child;
    final inner = Size(size.width / scale, size.height / scale);
    return FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: inner,
        child: MediaQuery(
          data: mq.copyWith(
            size: inner,
            padding: mq.padding / scale,
            viewPadding: mq.viewPadding / scale,
            viewInsets: mq.viewInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}
