import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme.dart';

/// Asks the shell to show the till tour (from the till's help, or Get help). Each request bumps the number.
class TourRequest extends Notifier<int> {
  @override
  int build() => 0;
  void start() => state++;
}

final tourRequestProvider = NotifierProvider<TourRequest, int>(TourRequest.new);

final _targets = <String, BuildContext>{};

/// Marks a part of the screen the tour can point at. The newest one with an id wins, so a page fading out while
/// the next fades in never confuses it.
class TourTarget extends StatefulWidget {
  const TourTarget({super.key, required this.id, required this.child});
  final String id;
  final Widget child;
  @override
  State<TourTarget> createState() => _TourTargetState();
}

class _TourTargetState extends State<TourTarget> {
  @override
  void initState() {
    super.initState();
    _targets[widget.id] = context;
  }

  @override
  void dispose() {
    if (identical(_targets[widget.id], context)) _targets.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TourStep {
  const TourStep(this.target, this.title, this.body);
  final String target;
  final String title;
  final String body;
}

const tillTour = [
  TourStep('search', 'Find a medicine', 'Scan a barcode, or type part of a name and press Enter. Up and Down choose another.'),
  TourStep('cart', 'The sale', 'Each line shows here. Type a number and press Enter to change how many. Removing a line offers Undo.'),
  TourStep('pay', 'Pay', 'Press F9 or click Charge. Choose how the client pays, type what was handed over, and press Enter.'),
  TourStep('keys', 'A key for everything', 'These keys work anywhere on the till: Alt+H holds the sale, Alt+C picks a client, Alt+D gives a discount, F9 charges.'),
  TourStep('menu', 'Everything else', 'Every other page is in the menu. Ctrl+K searches pages, settings and medicines from anywhere.'),
];

/// Shows the steps one by one, each lighting up its part of the screen. Skippable at any step; Esc closes it.
Future<void> showTour(BuildContext context, List<TourStep> steps) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      transitionDuration: Motion.of(context, const Duration(milliseconds: 200)),
      pageBuilder: (_, _, _) => _Tour(steps: [for (final s in steps) if (_targets[s.target]?.mounted ?? false) s]),
      transitionBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    );

class _Tour extends StatefulWidget {
  const _Tour({required this.steps});
  final List<TourStep> steps;
  @override
  State<_Tour> createState() => _TourState();
}

class _TourState extends State<_Tour> {
  int _at = 0;

  Rect? _rectOf(String id) {
    final c = _targets[id];
    final box = c != null && c.mounted ? c.findRenderObject() as RenderBox? : null;
    if (box == null || !box.hasSize) return null;
    return (box.localToGlobal(Offset.zero) & box.size).inflate(6);
  }

  void _next() => _at + 1 >= widget.steps.length ? Navigator.pop(context) : setState(() => _at++);

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty) return const SizedBox.shrink();
    final step = widget.steps[_at];
    final hole = _rectOf(step.target);
    final screen = MediaQuery.sizeOf(context);
    const cardWidth = 380.0;
    // the card sits beside the lit part: below it if there is room, else above, else to its right
    var left = ((hole?.center.dx ?? screen.width / 2) - cardWidth / 2).clamp(16.0, screen.width - cardWidth - 16);
    double? top, bottom;
    if (hole == null) {
      top = screen.height / 2 - 90;
    } else if (hole.height > screen.height * 0.6) {
      left = hole.right + 16 + cardWidth < screen.width ? hole.right + 16 : (hole.left - cardWidth - 16).clamp(16.0, screen.width);
      top = hole.top + 40;
    } else if (screen.height - hole.bottom > 200) {
      top = hole.bottom + 14;
    } else {
      bottom = screen.height - hole.top + 14;
    }
    final last = _at == widget.steps.length - 1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _next,
        const SingleActivator(LogicalKeyboardKey.arrowRight): _next,
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
      },
      child: Focus(
        autofocus: true,
        child: Stack(children: [
          Positioned.fill(
            child: TweenAnimationBuilder<Rect?>(
              tween: RectTween(end: hole ?? Rect.fromCenter(center: screen.center(Offset.zero), width: 0, height: 0)),
              duration: Motion.of(context, const Duration(milliseconds: 320)),
              curve: Motion.curve,
              builder: (_, r, _) => CustomPaint(painter: _Dim(r)),
            ),
          ),
          AnimatedPositioned(
            duration: Motion.of(context, const Duration(milliseconds: 320)),
            curve: Motion.curve,
            left: left,
            top: top,
            bottom: bottom,
            width: cardWidth,
            child: Material(
              color: Palette.page,
              elevation: 10,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 14, 10),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_at + 1} of ${widget.steps.length}', style: TextStyle(fontSize: 13, color: Palette.quiet)),
                  const SizedBox(height: 4),
                  Text(step.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(step.body, style: const TextStyle(fontSize: 15.5, height: 1.35)),
                  const SizedBox(height: 10),
                  Row(children: [
                    TextButton(onPressed: () => Navigator.pop(context), child: Text(last ? 'Close' : 'Skip the tour')),
                    const Spacer(),
                    if (_at > 0) TextButton(onPressed: () => setState(() => _at--), child: const Text('Back')),
                    const SizedBox(width: 4),
                    FilledButton(onPressed: _next, child: Text(last ? 'Done' : 'Next')),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Dims the screen except a rounded hole over the part being shown.
class _Dim extends CustomPainter {
  _Dim(this.hole);
  final Rect? hole;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Path()..addRect(Offset.zero & size);
    final h = hole;
    final path = h == null || h.isEmpty
        ? all
        : Path.combine(PathOperation.difference, all, Path()..addRRect(RRect.fromRectAndRadius(h, const Radius.circular(12))));
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.55));
    if (h != null && !h.isEmpty) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(h, const Radius.circular(12)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(_Dim old) => old.hole != hole;
}
