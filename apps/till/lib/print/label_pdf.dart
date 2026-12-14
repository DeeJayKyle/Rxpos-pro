import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/directions.dart';
import '../core/money.dart' show units;

/// What goes on a medicine label.
class LabelInfo {
  const LabelInfo({required this.pharmacy, required this.phone, required this.medicine, required this.qty, required this.unit,
      required this.directions, required this.date});
  final String pharmacy;
  final String phone;
  final String medicine;
  final int qty;
  final String unit;
  final Directions directions;
  final DateTime date;
}

/// The text of a label, top to bottom, for the preview and the PDF alike.
List<String> labelLines(LabelInfo l) => [
      l.phone.isEmpty ? l.pharmacy : '${l.pharmacy} · ${l.phone}',
      '${l.medicine} × ${units(l.qty, l.unit).trim()}',
      ...l.directions.lines,
      if (l.directions.patient.isNotEmpty) 'Patient: ${l.directions.patient}',
      'Date: ${_two(l.date.day)}/${_two(l.date.month)}/${l.date.year}',
    ];

String _two(int n) => n.toString().padLeft(2, '0');

/// One label per page, 70 × 45 mm, the size of common pharmacy label rolls.
Future<Uint8List> labelPdf(List<LabelInfo> labels) async {
  final doc = pw.Document(title: 'Medicine labels');
  const format = PdfPageFormat(70 * PdfPageFormat.mm, 45 * PdfPageFormat.mm, marginAll: 3 * PdfPageFormat.mm);
  for (final l in labels) {
    final d = l.directions;
    doc.addPage(pw.Page(
      pageFormat: format,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(l.pharmacy, style: const pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold), maxLines: 1),
        if (l.phone.isNotEmpty) pw.Text(l.phone, style: const pw.TextStyle(fontSize: 6.5)),
        pw.Divider(height: 4, thickness: 0.5),
        pw.Text('${l.medicine} × ${units(l.qty, l.unit).trim()}', style: const pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold), maxLines: 2),
        if (d.line.isNotEmpty) pw.Text(d.line, style: const pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold), maxLines: 2),
        for (final w in d.warningTexts) pw.Text(w, style: const pw.TextStyle(fontSize: 6.5), maxLines: 1),
        if (d.note.isNotEmpty) pw.Text(d.note, style: const pw.TextStyle(fontSize: 6.5), maxLines: 2),
        pw.Spacer(),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Expanded(child: pw.Text(d.patient.isEmpty ? '' : d.patient, style: const pw.TextStyle(fontSize: 7), maxLines: 1)),
          pw.Text('${_two(l.date.day)}/${_two(l.date.month)}/${l.date.year}', style: const pw.TextStyle(fontSize: 7)),
        ]),
      ]),
    ));
  }
  return doc.save();
}
