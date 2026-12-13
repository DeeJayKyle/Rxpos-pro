import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/money.dart';
import '../data/labels.dart';

/// How many labels fit on one page: one on a label roll, 21 (3 across, 7 down) on an A4 sheet.
int labelsPerPage(LabelSize size) => size == LabelSize.sheet ? 21 : 1;

/// The labels as a PDF, each item repeated for its copies, ready to print on a label printer or an A4 sheet.
Future<Uint8List> labelsPdf(List<LabelItem> items, LabelOptions o, {required String pharmacy}) async {
  final mm = PdfPageFormat.mm;
  final all = [for (final i in items) for (var n = 0; n < i.copies; n++) i];
  final doc = pw.Document(title: 'Shelf labels', author: pharmacy, version: PdfVersion.pdf_1_4);
  final w = o.size.widthMm * mm, h = o.size.heightMm * mm;
  final scale = o.size.heightMm / 30; // text grows with the label

  pw.Widget label(LabelItem i) {
    final code = i.barcode;
    return pw.Container(
      width: w,
      height: h,
      padding: pw.EdgeInsets.all(1.6 * mm),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (o.pharmacy) pw.Text(pharmacy, maxLines: 1, style: pw.TextStyle(fontSize: 5.5 * scale, color: PdfColors.grey700)),
        pw.Text(i.name, maxLines: 2, style: pw.TextStyle(fontSize: 8 * scale, fontWeight: pw.FontWeight.bold)),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          if (o.price) pw.Text('UGX ${shillings(i.price)}', style: pw.TextStyle(fontSize: 9 * scale, fontWeight: pw.FontWeight.bold)),
          if (o.price) pw.Text(' a ${i.unit}', style: pw.TextStyle(fontSize: 5.5 * scale)),
          pw.Spacer(),
          if (o.expiry && i.expiry != null)
            pw.Text('Exp ${i.expiry!.substring(5, 7)}/${i.expiry!.substring(2, 4)}', style: pw.TextStyle(fontSize: 5.5 * scale)),
        ]),
        pw.Spacer(),
        if (code != null && code.isNotEmpty)
          pw.BarcodeWidget(
            barcode: isEan13(code) ? pw.Barcode.ean13() : pw.Barcode.code128(),
            data: code,
            height: h * 0.34,
            textStyle: pw.TextStyle(fontSize: 5 * scale),
          ),
      ]),
    );
  }

  if (o.size == LabelSize.sheet) {
    for (var start = 0; start < all.length; start += 21) {
      final page = all.sublist(start, start + 21 > all.length ? all.length : start + 21);
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4.copyWith(marginTop: 0, marginBottom: 0, marginLeft: 0, marginRight: 0),
        build: (_) => pw.Padding(
          padding: pw.EdgeInsets.symmetric(vertical: (297 - 7 * 42.3) / 2 * mm),
          child: pw.Wrap(children: [for (final i in page) label(i)]),
        ),
      ));
    }
  } else {
    final format = PdfPageFormat(w, h);
    for (final i in all) {
      doc.addPage(pw.Page(pageFormat: format, build: (_) => label(i)));
    }
  }
  return doc.save();
}
