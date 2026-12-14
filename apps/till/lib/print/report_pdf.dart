import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// One table of a report PDF: a heading, column names, rows, and an optional totals row.
class ReportTable {
  const ReportTable({required this.heading, required this.columns, required this.rows, this.right = const {}, this.totals});
  final String heading;
  final List<String> columns;
  final List<List<String>> rows;
  final Set<int> right; // columns aligned right (amounts)
  final List<String>? totals;
}

/// The pharmacy's details at the top of every report.
class ReportHeader {
  const ReportHeader({required this.pharmacy, this.branch = '', this.address = '', this.phone = ''});
  final String pharmacy;
  final String branch;
  final String address;
  final String phone;
}

/// The built-in PDF fonts cover Latin-1 only, so a few signs are swapped for plain ones.
String pdfText(String s) => s.replaceAll('−', '-').replaceAll('–', '-').replaceAll('—', '-').replaceAll('’', "'").replaceAll('…', '...');

/// A report as an A4 PDF: the summary figures first, then each table. Wide tables turn the page sideways.
Future<Uint8List> reportPdf({
  required ReportHeader header,
  required String title,
  String subtitle = '',
  List<(String, String)> figures = const [],
  List<ReportTable> tables = const [],
  required DateTime printed,
}) async {
  final doc = pw.Document(title: title, author: header.pharmacy);
  final wide = tables.any((t) => t.columns.length > 7);
  const grey = PdfColor.fromInt(0xff5e5e5b);
  const line = PdfColor.fromInt(0xffdddcd6);
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp = '${printed.year}-${two(printed.month)}-${two(printed.day)} ${two(printed.hour)}:${two(printed.minute)}';
  doc.addPage(pw.MultiPage(
    pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
    header: (c) => c.pageNumber == 1
        ? pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Expanded(
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(pdfText(header.pharmacy), style: const pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                  if (header.branch.isNotEmpty) pw.Text(pdfText(header.branch), style: const pw.TextStyle(fontSize: 9, color: grey)),
                  if (header.address.isNotEmpty) pw.Text(pdfText(header.address), style: const pw.TextStyle(fontSize: 9, color: grey)),
                  if (header.phone.isNotEmpty) pw.Text('Tel ${header.phone}', style: const pw.TextStyle(fontSize: 9, color: grey)),
                ]),
              ),
              pw.Text('Printed $stamp', style: const pw.TextStyle(fontSize: 9, color: grey)),
            ]),
            pw.SizedBox(height: 14),
            pw.Text(pdfText(title), style: const pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
            if (subtitle.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(top: 3), child: pw.Text(pdfText(subtitle), style: const pw.TextStyle(fontSize: 10, color: grey))),
            pw.SizedBox(height: 14),
          ])
        : pw.SizedBox(),
    footer: (c) => pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: line, width: 0.5))),
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(pdfText('${header.pharmacy} · $title'), style: const pw.TextStyle(fontSize: 8, color: grey))),
        pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: grey)),
      ]),
    ),
    build: (c) => [
      if (figures.isNotEmpty) ...[
        pw.Text('Summary', style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (label, value) in figures)
            pw.Container(
              width: 120,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: line, width: 0.6), borderRadius: pw.BorderRadius.circular(4)),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(pdfText(label), style: const pw.TextStyle(fontSize: 8, color: grey)),
                pw.SizedBox(height: 3),
                pw.Text(pdfText(value), style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
              ]),
            ),
        ]),
        pw.SizedBox(height: 16),
      ],
      for (final t in tables) ...[
        if (t.heading.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 6), child: pw.Text(pdfText(t.heading), style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold))),
        if (t.rows.isEmpty)
          pw.Text('Nothing in this time', style: const pw.TextStyle(fontSize: 9.5, color: grey))
        else
          pw.TableHelper.fromTextArray(
            headers: [for (final h in t.columns) pdfText(h)],
            data: [
              for (final r in t.rows) [for (final v in r) pdfText(v)],
              if (t.totals != null) [for (final v in t.totals!) pdfText(v)],
            ],
            headerStyle: const pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: grey),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headerDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: line))),
            rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: line, width: 0.3))),
            cellAlignments: {for (var i = 0; i < t.columns.length; i++) i: t.right.contains(i) ? pw.Alignment.centerRight : pw.Alignment.centerLeft},
            headerAlignments: {for (var i = 0; i < t.columns.length; i++) i: t.right.contains(i) ? pw.Alignment.centerRight : pw.Alignment.centerLeft},
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            border: null,
          ),
        pw.SizedBox(height: 16),
      ],
    ],
  ));
  return doc.save();
}
