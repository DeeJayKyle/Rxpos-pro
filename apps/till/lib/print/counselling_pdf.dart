import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/drug_info.dart';

/// A one- or two-page sheet for the client: the label's sections, with who gave it and a word of caution.
Future<Uint8List> counsellingPdf(DrugLabel label, {required String pharmacy, required String phone, required DateTime at,
    Set<String>? only}) async {
  final doc = pw.Document(title: 'About ${label.title}');
  String two(int n) => n.toString().padLeft(2, '0');
  final sections = [
    for (final (key, title, _) in drugInfoSections)
      if (label.sections[key] case final text? when only == null || only.contains(key)) (title, text),
  ];
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 40, marginRight: 40, marginTop: 36, marginBottom: 36),
    header: (_) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(pharmacy, style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
      pw.Text([if (phone.isNotEmpty) phone, '${two(at.day)}/${two(at.month)}/${at.year}'].join(' · '), style: const pw.TextStyle(fontSize: 9)),
    ]),
    footer: (c) => pw.Column(children: [
      pw.Divider(thickness: 0.5),
      pw.Text('A summary of the US FDA label. Check local guidelines and follow what your prescriber and pharmacist tell you. '
          'Page ${c.pageNumber} of ${c.pagesCount}', style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700)),
    ]),
    build: (_) => [
      pw.SizedBox(height: 10),
      pw.Text('About ${label.title}', style: const pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 12),
      for (final (title, text) in sections) ...[
        pw.Text(title, style: const pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 3),
        pw.Paragraph(text: text.length > 2500 ? '${text.substring(0, 2500).trimRight()}…' : text, style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 1.5)),
        pw.SizedBox(height: 6),
      ],
    ],
  ));
  return doc.save();
}
