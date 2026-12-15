import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing_lib/common.dart' show HybridBinarizer;
import 'package:zxing_lib/zxing.dart';

/// The barcodes a medicine pack or a slip carries (RxPOS src/camscan.tsx FORMATS).
const scanFormats = [
  BarcodeFormat.ean13, BarcodeFormat.ean8, BarcodeFormat.upcA, BarcodeFormat.upcE, BarcodeFormat.code128,
  BarcodeFormat.code39, BarcodeFormat.code93, BarcodeFormat.itf, BarcodeFormat.codabar, BarcodeFormat.qrCode,
  BarcodeFormat.dataMatrix,
];

/// The barcode in a photo (JPG or PNG bytes) from the camera, or null when none can be read. Pure Dart (the zxing
/// reader), so it works the same on Windows and Android and runs in a background isolate.
String? readBarcode(Uint8List photo) {
  final decoded = img.decodeImage(photo);
  if (decoded == null) return null;
  return readBarcodeImage(decoded);
}

/// The barcode in a decoded picture, or null. A barcode held upright is tried again turned a quarter.
String? readBarcodeImage(img.Image picture) {
  var im = picture;
  final longest = math.max(im.width, im.height);
  if (longest > 1600) {
    im = im.width >= im.height ? img.copyResize(im, width: 1600) : img.copyResize(im, height: 1600);
  }
  return _read(im) ?? _read(img.copyRotate(im, angle: 90));
}

String? _read(img.Image im) {
  final w = im.width, h = im.height;
  final lum = Uint8List(w * h);
  var i = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = im.getPixel(x, y);
      lum[i++] = ((p.r.toInt() + 2 * p.g.toInt() + p.b.toInt()) ~/ 4).clamp(0, 255);
    }
  }
  const hints = DecodeHint(tryHarder: true, possibleFormats: scanFormats, alsoInverted: true);
  try {
    return MultiFormatReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource.orig(w, h, lum))), hints).text;
  } on ReaderException {
    return null;
  }
}
