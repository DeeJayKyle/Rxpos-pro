import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Opens a pop-up the way every pop-up in the app opens: over a lightly frosted, tinted view of the page, so the box
/// stands out while the page behind still shows where you are. Same use as Flutter's `showDialog`.
Future<T?> showGlass<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
}) =>
    showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor ?? Palette.glassVeil,
      builder: (inner) => Frost(child: builder(inner)),
    );

/// Blurs whatever lies behind [child], across the space [child] fills. Used once, behind each pop-up: never on lists or
/// the till, where it would cost speed and clarity.
class Frost extends StatelessWidget {
  const Frost({super.key, required this.child, this.sigma = 5});
  final Widget child;
  final double sigma;
  @override
  Widget build(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) == true
      ? child
      : BackdropFilter(filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: child);
}
