import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The RxPOS mark, drawn as RxPOS draws it (its `logomark.ts`): a white medical cross with a two-tone capsule laid
/// across it, on a teal to emerald tile with rounded corners.
class RxposLogo extends StatelessWidget {
  const RxposLogo({super.key, this.size = 34});
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'RxPos Pro',
        image: true,
        child: SizedBox.square(dimension: size, child: const CustomPaint(painter: _LogoPainter())),
      );
}

/// The mark beside the app's name, as on the RxPOS sign-in page and menu.
class RxposBrand extends StatelessWidget {
  const RxposBrand({super.key, this.size = 34, this.name = 'RxPos Pro', this.color, this.fontSize = 19});
  final double size;
  final String name;
  final Color? color;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        RxposLogo(size: size),
        SizedBox(width: size * 0.3),
        Flexible(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: color)),
        ),
      ]);
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64, size.height / 64);
    final tile = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 64, 64), const Radius.circular(15));
    canvas.drawRRect(
        tile,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F766E), Color(0xFF0D9488), Color(0xFF10B981)],
            stops: [0, .55, 1],
          ).createShader(const Rect.fromLTWH(0, 0, 64, 64)));
    canvas.drawRRect(
        tile,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x47FFFFFF), Color(0x00FFFFFF)],
            stops: [0, .5],
          ).createShader(const Rect.fromLTWH(0, 0, 64, 64)));
    // The cross: two bars with rounded outer corners.
    const r = Radius.circular(2.5);
    final cross = Path()
      ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(24, 12, 40, 52), r))
      ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(12, 24, 52, 40), r));
    canvas.drawPath(cross, Paint()..color = Colors.white);
    // The capsule, turned 45 degrees about the middle; its colours split level across the tile: teal above the middle,
    // amber below, as in the RxPOS drawing (only the capsule's outline is turned, not the two colours).
    final turned = Matrix4.identity()
      ..translateByDouble(32, 32, 0, 1)
      ..rotateZ(math.pi / 4)
      ..translateByDouble(-32, -32, 0, 1);
    final capsule = (Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(27, 18, 10, 28), const Radius.circular(5))))
        .transform(turned.storage);
    canvas.save();
    canvas.clipPath(capsule);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 64, 32), Paint()..color = const Color(0xFF0D9488));
    canvas.drawRect(const Rect.fromLTWH(0, 32, 64, 32), Paint()..color = const Color(0xFFF59E0B));
    canvas.restore();
    canvas.drawPath(
        capsule,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
