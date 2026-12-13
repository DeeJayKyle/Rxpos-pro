import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../print/escpos.dart' as esc show Align;
import '../../print/logo.dart';
import '../../print/receipt.dart';
import '../theme.dart';

/// Picks a picture for the receipt logo and turns it black and white: null when nothing was chosen. Tests swap in
/// their own.
final logoFileProvider = Provider<Future<ReceiptLogo?> Function()>((ref) => () async {
      final f = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'Pictures', extensions: ['png', 'jpg', 'jpeg', 'bmp', 'gif']),
      ]);
      if (f == null) return null;
      return logoFromPicture(await f.readAsBytes());
    });

/// Decodes a PNG or JPEG and makes a receipt logo of it.
Future<ReceiptLogo?> logoFromPicture(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    return ReceiptLogo.fromRgba(data.buffer.asUint8List(), frame.image.width, frame.image.height);
  } on Object {
    return null;
  }
}

/// The receipt as it will come out of the printer, drawn to scale: [width] characters a line on 58 or 80 mm paper,
/// with the logo's real dots and the QR code's place. [zoom] makes it bigger on the screen, keeping its shape.
class ReceiptPaper extends StatelessWidget {
  const ReceiptPaper({super.key, required this.lines, required this.width, this.zoom = 1.3});
  final List<PrintLine> lines;
  final int width;
  final double zoom;

  /// Paper and printed widths in millimetres; a thermal printer prints 8 dots a millimetre.
  double get paperMm => width == 32 ? 58 : 80;
  double get printMm => width == 32 ? 48 : 72;

  static const _px = 96 / 25.4; // screen pixels a millimetre at normal size

  @override
  Widget build(BuildContext context) {
    final paper = paperMm * _px * zoom;
    final printed = printMm * _px * zoom;
    final charWidth = printed / width;
    // The letter width of the font this computer really has, so a full line just fills the printed width.
    const probe = TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Courier New', 'monospace'], fontSize: 10);
    final tp = TextPainter(text: TextSpan(text: '0' * 40, style: probe), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling)
      ..layout();
    final perPoint = tp.width / 40 / 10;
    tp.dispose();
    final size = charWidth / (perPoint > 0 ? perPoint : 0.6);
    // no letter spacing from the app's text theme: it would push a full line past the paper's edge
    final style = TextStyle(
        color: Paper.ink, fontFamily: 'Consolas', fontFamilyFallback: const ['Courier New', 'monospace'], fontSize: size, height: 1.3, letterSpacing: 0, wordSpacing: 0);
    final dot = printed / (printMm * 8); // one printer dot on screen
    return Container(
      width: paper,
      padding: EdgeInsets.symmetric(horizontal: (paper - printed) / 2, vertical: 14),
      decoration: BoxDecoration(
        color: Paper.white,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final l in lines)
          if (l.logo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Center(child: CustomPaint(size: Size(l.logo!.width * dot, l.logo!.height * dot), painter: LogoPainter(l.logo!))),
            )
          else if (l.qr != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              // A printer draws the real code; this shows its place and size (about 2 cm).
              child: Center(child: CustomPaint(size: Size.square(20 * _px * zoom), painter: _QrPlace(l.qr!))),
            )
          else
            Text(
              l.text,
              maxLines: 1,
              softWrap: false,
              textScaler: TextScaler.noScaling, // drawn to scale, whatever the person's text size
              textAlign: switch (l.align) { esc.Align.left => TextAlign.left, esc.Align.center => TextAlign.center, esc.Align.right => TextAlign.right },
              style: style.copyWith(
                fontWeight: l.bold || l.big ? FontWeight.w700 : FontWeight.w400,
                fontSize: l.big ? size * 2 : size,
                height: l.big ? 1.15 : 1.3,
              ),
            ),
      ]),
    );
  }
}

/// Draws a receipt logo dot by dot, as the printer will.
class LogoPainter extends CustomPainter {
  LogoPainter(this.logo, {Color? ink}) : ink = ink ?? Paper.ink;
  final ReceiptLogo logo;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.width / logo.width;
    final ink = Paint()..color = this.ink;
    for (var y = 0; y < logo.height; y++) {
      for (var x = 0; x < logo.width; x++) {
        if (logo.dot(x, y)) canvas.drawRect(Rect.fromLTWH(x * d, y * d, d, d), ink);
      }
    }
  }

  @override
  bool shouldRepaint(LogoPainter old) => old.logo != logo || old.ink != ink;
}

/// A stand-in drawn like a QR code: its three corner squares and a pattern from the text. The printer makes the real one.
class _QrPlace extends CustomPainter {
  _QrPlace(this.data);
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 25;
    final c = size.width / n;
    final ink = Paint()..color = Paper.ink;
    final rnd = Random(data.hashCode);
    bool corner(int x, int y) => (x < 8 && y < 8) || (x >= n - 8 && y < 8) || (x < 8 && y >= n - 8);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (corner(x, y)) continue;
        if (rnd.nextBool()) canvas.drawRect(Rect.fromLTWH(x * c, y * c, c, c), ink);
      }
    }
    for (final (ox, oy) in [(0, 0), (n - 7, 0), (0, n - 7)]) {
      final o = Offset(ox * c, oy * c);
      canvas.drawRect(o & Size.square(7 * c), ink);
      canvas.drawRect((o + Offset(c, c)) & Size.square(5 * c), Paint()..color = Paper.white);
      canvas.drawRect((o + Offset(2 * c, 2 * c)) & Size.square(3 * c), ink);
    }
  }

  @override
  bool shouldRepaint(_QrPlace old) => old.data != data;
}
