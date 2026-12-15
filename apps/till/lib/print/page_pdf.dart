import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'report_pdf.dart' show pdfText;

/// "Print this page" (RxPOS's page menu): a picture of the page as it is on screen, on one A4 sheet with its title and
/// when it was printed, landscape when the page is wider than it is tall.
Future<Uint8List> pagePdf(Uint8List png, {required String title, required String pharmacy, required DateTime printed,
    required int width, required int height}) async {
  final doc = pw.Document(title: title, creator: 'RxPos Pro');
  final format = width >= height ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  String two(int n) => n.toString().padLeft(2, '0');
  final when = '${printed.year}-${two(printed.month)}-${two(printed.day)} ${two(printed.hour)}:${two(printed.minute)}';
  doc.addPage(pw.Page(
    pageFormat: format,
    margin: const pw.EdgeInsets.all(24),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(pdfText('$pharmacy - $title'), style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.Text('Printed $when', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ]),
      pw.SizedBox(height: 8),
      pw.Expanded(child: pw.Center(child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.contain))),
    ]),
  ));
  return doc.save();
}
