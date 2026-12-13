import 'package:flutter/material.dart';

import '../theme.dart';

/// A keyboard key, as shown in the F-key strip and on buttons.
class KeyCap extends StatelessWidget {
  const KeyCap(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Palette.keyCap,
          border: Border.all(color: Palette.line),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(label, style: TextStyle(fontSize: 12.5, color: Palette.ink, height: 1.1)),
      );
}

/// A plain outlined button with an optional key, used across the till.
class TillButton extends StatelessWidget {
  const TillButton({
    super.key,
    required this.label,
    this.onPressed,
    this.primary = false,
    this.selected = false,
    this.height = 44,
    this.fontSize = 15,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool selected;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final on = onPressed != null;
    final strong = primary || selected;
    // A ready main action (Pay, Complete sale) is a solid button in the look's accent.
    final solid = primary && on;
    return SizedBox(
      height: height,
      child: Material(
        color: solid ? Palette.accent : (strong ? Palette.accentSoft : Palette.page),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: strong ? Palette.accent : Palette.line, width: primary ? 2 : (selected ? 1.5 : 1)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onPressed,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: primary || selected ? FontWeight.w600 : FontWeight.w400,
                color: solid ? Palette.onAccent : (on ? Palette.ink : Palette.faint),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The panel frame used by the cart and the pay screen.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(20)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Palette.page,
          border: Border.all(color: Palette.line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: child,
      );
}

/// A short message at the bottom of the window, on a glass panel with a tone icon: a green tick when something was
/// done, a red mark for a problem. A new notice replaces the last; changing page clears it.
void notify(BuildContext context, String message, {bool problem = false, SnackBarAction? action, Duration? duration}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(noticeBar(message, problem: problem, action: action, duration: duration));
}

/// The notice itself, for code that holds a messenger rather than a context.
SnackBar noticeBar(String message, {bool problem = false, SnackBarAction? action, Duration? duration}) => SnackBar(
      content: Row(children: [
        Icon(problem ? Icons.error_outline : Icons.check_circle_outline, size: 20, color: problem ? Palette.bad : Palette.good),
        const SizedBox(width: 12),
        Expanded(child: Text(message, style: TextStyle(fontSize: 15, color: Palette.ink))),
      ]),
      action: action,
      duration: duration ?? Duration(seconds: problem ? 6 : 3),
    );
