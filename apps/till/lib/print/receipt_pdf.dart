import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'escpos.dart' show Align;
import 'logo.dart';
import 'receipt.dart';

/// A receipt as a PDF the width of the paper roll, line for line as the printer would print it: for a client who
/// wants it sent, or a till with no receipt printer.
Future<Uint8List> receiptPdf(List<PrintLine> lines, {required int width}) async {
  final mm = width <= 32 ? 58.0 : 80.0;
  final font = pw.Font.courier();
  final bold = pw.Font.courierBold();
  // Characters per line fill the roll, less a small margin on each side.
  final size = (mm - 6) * PdfPageFormat.mm / width / 0.6;
  final doc = pw.Document();
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat(mm * PdfPageFormat.mm, double.infinity, marginAll: 3 * PdfPageFormat.mm),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      for (final l in lines)
        if (l.qr != null)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: l.qr!, width: 70, height: 70)),
          )
        else if (l.logo case final logo?)
          pw.Center(child: pw.Image(pw.RawImage(bytes: _rgba(logo), width: logo.width, height: logo.height), width: logo.width / 3))
        else
          pw.Text(
            l.text,
            textAlign: switch (l.align) { Align.center => pw.TextAlign.center, Align.right => pw.TextAlign.right, _ => pw.TextAlign.left },
            style: pw.TextStyle(font: l.bold ? bold : font, fontSize: l.big ? size * 2 : size),
          ),
    ]),
  ));
  return doc.save();
}

Uint8List _rgba(ReceiptLogo logo) {
  final w = logo.width;
  final h = logo.height;
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      final v = logo.dot(x, y) ? 0 : 255;
      out[i] = v;
      out[i + 1] = v;
      out[i + 2] = v;
      out[i + 3] = 255;
    }
  }
  return out;
}
