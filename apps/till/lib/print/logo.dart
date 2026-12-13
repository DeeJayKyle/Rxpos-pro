import 'dart:convert';
import 'dart:typed_data';

/// A black-and-white picture for the top of the receipt: one bit a dot, rows of [width] dots, black is 1.
class ReceiptLogo {
  const ReceiptLogo(this.width, this.height, this.bits);
  final int width; // a multiple of 8
  final int height;
  final Uint8List bits; // width / 8 bytes a row

  /// The widest a logo prints: 384 dots fits 58 mm and 80 mm paper.
  static const most = 384;

  bool dot(int x, int y) => bits[y * (width ~/ 8) + x ~/ 8] & (0x80 >> (x % 8)) != 0;

  String encode() => jsonEncode({'w': width, 'h': height, 'bits': base64Encode(bits)});

  static ReceiptLogo? decode(Object? saved) {
    if (saved is! String || saved.isEmpty) return null;
    try {
      final m = jsonDecode(saved) as Map<String, dynamic>;
      final logo = ReceiptLogo(m['w'] as int, m['h'] as int, base64Decode(m['bits'] as String));
      return logo.bits.length == logo.width ~/ 8 * logo.height ? logo : null;
    } on Object {
      return null;
    }
  }

  /// Turns a picture (RGBA bytes, [w] by [h]) into a logo no wider than [maxWidth] dots: shrunk to fit, then each dot
  /// black where the picture is darker than middle grey. Transparent parts are paper.
  static ReceiptLogo fromRgba(Uint8List rgba, int w, int h, {int maxWidth = most, int maxHeight = 200}) {
    final scale = [1.0, maxWidth / w, maxHeight / h].reduce((a, b) => a < b ? a : b);
    final ow = ((w * scale).round().clamp(8, maxWidth) + 7) ~/ 8 * 8;
    final oh = (h * scale).round().clamp(1, maxHeight);
    final bytesPerRow = ow ~/ 8;
    final out = Uint8List(bytesPerRow * oh);
    for (var y = 0; y < oh; y++) {
      for (var x = 0; x < ow; x++) {
        // The average of the picture's pixels this dot covers.
        final x0 = (x / ow * w).floor(), x1 = ((x + 1) / ow * w).ceil().clamp(x0 + 1, w);
        final y0 = (y / oh * h).floor(), y1 = ((y + 1) / oh * h).ceil().clamp(y0 + 1, h);
        var sum = 0.0, n = 0;
        for (var yy = y0; yy < y1; yy++) {
          for (var xx = x0; xx < x1 && xx < w; xx++) {
            final i = (yy * w + xx) * 4;
            final a = rgba[i + 3] / 255;
            final grey = 0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2];
            sum += grey * a + 255 * (1 - a);
            n++;
          }
        }
        if (n > 0 && sum / n < 128) out[y * bytesPerRow + x ~/ 8] |= 0x80 >> (x % 8);
      }
    }
    return ReceiptLogo(ow, oh, out);
  }
}
