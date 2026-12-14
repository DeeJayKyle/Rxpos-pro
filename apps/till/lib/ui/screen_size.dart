import 'package:flutter/widgets.dart';

/// The widths pages lay out for. The Windows till is wide; an Android tablet or countertop till held sideways is
/// wide too; a tablet held upright is medium; a phone is compact.
enum ScreenSize { compact, medium, wide }

ScreenSize screenSizeOf(BuildContext context) => screenSizeFor(MediaQuery.sizeOf(context).width);

ScreenSize screenSizeFor(double width) => width < 640
    ? ScreenSize.compact
    : width < 1000
        ? ScreenSize.medium
        : ScreenSize.wide;

extension ScreenSizeOf on BuildContext {
  /// A phone held upright: one column, the menu in a drawer, side panels opened full screen.
  bool get isCompact => screenSizeOf(this) == ScreenSize.compact;

  /// Narrower than a laptop: the menu folds to icons.
  bool get isNarrow => screenSizeOf(this) != ScreenSize.wide;
}
