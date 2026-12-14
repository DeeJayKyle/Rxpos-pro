import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/database.dart';
import 'logo.dart';
import 'receipt.dart';
import 'report_pdf.dart' show pdfText;

/// What every A4 paper (invoice, quotation, statement, delivery note) carries about the pharmacy.
class A4Style {
  const A4Style({
    required this.pharmacy,
    required this.branch,
    this.address = '',
    this.phone = '',
    this.tin = '',
    this.footer = '',
    this.logo,
    this.bank = '',
    this.momo = '',
    this.terms = usualTerms,
    this.showServedBy = true,
  });
  final String pharmacy;
  final String branch;
  final String address;
  final String phone;
  final String tin;
  final String footer;
  final ReceiptLogo? logo;

  /// Whether papers name the person who served, as the receipt does.
  final bool showServedBy;

  /// How to pay by bank: bank, account name and number, one per line. Empty leaves it off.
  final String bank;

  /// How to pay by mobile money: merchant code or number and name. Empty leaves it off.
  final String momo;

  /// The short note at the foot of a quotation.
  final String terms;

  static const usualTerms = 'Prices hold until the date above. Stock is not set aside until you buy. '
      'This proforma is not a receipt or an invoice.';

  bool get howToPay => bank.trim().isNotEmpty || momo.trim().isNotEmpty;
}

/// Reads the A4 details from settings, with the address, phone, TIN, footer and logo shared with the receipt.
A4Style readA4Style(AppDatabase db) {
  final r = readReceiptStyle(db, width: 48);
  final b = db.select('SELECT name, pharmacy FROM branch LIMIT 1');
  String text(String key, String fallback) => switch (db.setting(key)) { final String v => v, _ => fallback };
  return A4Style(
    pharmacy: b.isEmpty ? '' : b.first['pharmacy']! as String,
    branch: b.isEmpty ? '' : b.first['name']! as String,
    address: r.address,
    phone: r.phone,
    tin: r.tin,
    footer: r.footer,
    logo: r.logo,
    bank: text('a4.bank', ''),
    momo: text('a4.momo', ''),
    terms: text('a4.terms', A4Style.usualTerms),
    showServedBy: r.showCashier,
  );
}

void saveA4Extras(AppDatabase db, {required String bank, required String momo, required String terms}) {
  db.setSetting('a4.bank', bank);
  db.setSetting('a4.momo', momo);
  db.setSetting('a4.terms', terms);
}

// The paper's tones: one dark ink for headings and the table head, quiet grey for labels, a pale band for totals.
const a4Ink = PdfColor.fromInt(0xff16243f);
const a4Grey = PdfColor.fromInt(0xff5e6472);
const a4Line = PdfColor.fromInt(0xffd9dce3);
const a4Band = PdfColor.fromInt(0xfff2f4f7);
const a4Red = PdfColor.fromInt(0xffb3261e);

const a4Small = pw.TextStyle(fontSize: 8.5, color: a4Grey);
const a4Cell = pw.TextStyle(fontSize: 9.5);
final a4Bold = const pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold);

String _two(int n) => n.toString().padLeft(2, '0');
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "13 Dec 2026": clear on paper whichever way round the reader writes dates.
String a4Date(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';
String a4Day(String yyyyMmDd) => a4Date(DateTime.parse(yyyyMmDd));
String a4Time(DateTime t) => '${a4Date(t)}, ${_two(t.hour)}:${_two(t.minute)}';

/// The logo as a picture the PDF can draw: black dots on clear paper.
pw.ImageProvider? a4Logo(ReceiptLogo? logo) {
  if (logo == null) return null;
  final rgba = Uint8List(logo.width * logo.height * 4);
  for (var y = 0; y < logo.height; y++) {
    for (var x = 0; x < logo.width; x++) {
      final i = (y * logo.width + x) * 4;
      final ink = logo.dot(x, y);
      rgba[i] = rgba[i + 1] = rgba[i + 2] = ink ? 0x16 : 0xff;
      rgba[i + 3] = ink ? 0xff : 0;
    }
  }
  return pw.RawImage(bytes: rgba, width: logo.width, height: logo.height);
}

/// The top of the first page: logo and pharmacy on the left; the paper's name and its facts (number, date...) right.
pw.Widget a4Head(A4Style s, {required String title, String? mark, required List<(String, String)> facts}) {
  final logo = a4Logo(s.logo);
  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    if (logo != null) ...[
      pw.Container(height: 54, width: 90, alignment: pw.Alignment.topLeft, child: pw.Image(logo, fit: pw.BoxFit.contain)),
      pw.SizedBox(width: 12),
    ],
    pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(pdfText(s.pharmacy), style: const pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: a4Ink)),
        if (s.branch.isNotEmpty) pw.Text(pdfText(s.branch), style: a4Cell),
        if (s.address.isNotEmpty) pw.Text(pdfText(s.address), style: a4Small),
        if (s.phone.isNotEmpty) pw.Text('Tel ${s.phone}', style: a4Small),
        if (s.tin.isNotEmpty) pw.Text('TIN ${s.tin}', style: a4Small),
      ]),
    ),
    pw.SizedBox(width: 16),
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
      pw.Text(title, style: const pw.TextStyle(fontSize: 21, fontWeight: pw.FontWeight.bold, color: a4Ink, letterSpacing: 1.2)),
      if (mark != null)
        pw.Container(
          margin: const pw.EdgeInsets.only(top: 3),
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: a4Red, width: 1), borderRadius: pw.BorderRadius.circular(3)),
          child: pw.Text(mark, style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: a4Red)),
        ),
      pw.SizedBox(height: 8),
      pw.Table(
        defaultColumnWidth: const pw.IntrinsicColumnWidth(),
        children: [
          for (final (label, value) in facts)
            pw.TableRow(children: [
              pw.Padding(padding: const pw.EdgeInsets.only(right: 10, bottom: 2), child: pw.Text(label, style: a4Small)),
              pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 2),
                  child: pw.Text(pdfText(value), style: a4Bold, textAlign: pw.TextAlign.right)),
            ]),
        ],
      ),
    ]),
  ]);
}

/// A thin rule in the paper's ink under the head.
pw.Widget a4Rule() => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 12), child: pw.Container(height: 1.4, color: a4Ink));

/// A labelled block, such as "Bill to" or "Delivered to": a name in bold and the lines under it.
pw.Widget a4Party(String label, String name, List<String> lines) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(label.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: a4Grey, letterSpacing: 0.8)),
      pw.SizedBox(height: 3),
      pw.Text(pdfText(name), style: const pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold)),
      for (final l in lines.where((l) => l.trim().isNotEmpty)) pw.Text(pdfText(l), style: a4Cell),
    ]);

/// Parties side by side with room between them.
pw.Widget a4Parties(List<pw.Widget> parties) => pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      for (var i = 0; i < parties.length; i++) ...[
        if (i > 0) pw.SizedBox(width: 24),
        pw.Expanded(child: parties[i]),
      ],
    ]);

/// The lines of a paper: a dark head row, then rows with a hairline between, every other row lightly banded.
/// [widths] are flex for 0 and above, fixed points for negatives; [right] columns are amounts.
pw.Widget a4Table({required List<String> headers, required List<List<String>> rows, required List<double> widths, Set<int> right = const {},
    Set<int> centre = const {}}) {
  pw.Alignment align(int c) => right.contains(c)
      ? pw.Alignment.centerRight
      : centre.contains(c)
          ? pw.Alignment.center
          : pw.Alignment.centerLeft;
  return pw.TableHelper.fromTextArray(
    border: null,
    headerStyle: const pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
    headerDecoration: const pw.BoxDecoration(color: a4Ink),
    headerPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
    cellStyle: a4Cell,
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
    oddRowDecoration: const pw.BoxDecoration(color: a4Band),
    rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: a4Line, width: 0.5))),
    columnWidths: {
      for (var i = 0; i < widths.length; i++) i: widths[i] < 0 ? pw.FixedColumnWidth(-widths[i]) : pw.FlexColumnWidth(widths[i]),
    },
    headerAlignments: {for (var i = 0; i < headers.length; i++) i: align(i)},
    cellAlignments: {for (var i = 0; i < headers.length; i++) i: align(i)},
    headers: headers,
    data: [for (final r in rows) [for (final c in r) pdfText(c)]],
  );
}

/// Totals on the right, a figure a row; strong rows sit on a band in the paper's ink.
pw.Widget a4Totals(List<(String, String, bool)> rows, {double width = 230}) => pw.SizedBox(
      width: width,
      child: pw.Column(children: [
        for (final (label, value, strong) in rows)
          pw.Container(
            padding: pw.EdgeInsets.symmetric(horizontal: 6, vertical: strong ? 5 : 2.5),
            margin: pw.EdgeInsets.only(top: strong ? 3 : 0),
            color: strong ? a4Ink : null,
            child: pw.Row(children: [
              pw.Expanded(
                  child: pw.Text(pdfText(label),
                      style: strong ? const pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white) : a4Cell)),
              pw.Text(value, style: strong ? const pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white) : a4Cell),
            ]),
          ),
      ]),
    );

/// A boxed note with a heading, such as "How to pay" or "Terms".
pw.Widget a4Note(String heading, List<pw.Widget> body) => pw.Container(
      padding: const pw.EdgeInsets.all(9),
      decoration: pw.BoxDecoration(color: a4Band, borderRadius: pw.BorderRadius.circular(3)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(heading.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: a4Grey, letterSpacing: 0.8, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        ...body,
      ]),
    );

/// Bank and mobile money details, side by side, when the pharmacy has set them.
pw.Widget? a4HowToPay(A4Style s) {
  if (!s.howToPay) return null;
  pw.Widget part(String label, String text) => pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(label, style: a4Bold),
          for (final l in text.trim().split('\n')) pw.Text(pdfText(l.trim()), style: a4Cell),
        ]),
      );
  return a4Note('How to pay', [
    pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      if (s.bank.trim().isNotEmpty) part('Bank', s.bank),
      if (s.bank.trim().isNotEmpty && s.momo.trim().isNotEmpty) pw.SizedBox(width: 16),
      if (s.momo.trim().isNotEmpty) part('Mobile money', s.momo),
    ]),
  ]);
}

/// Lines to sign on, with what each is for under it.
pw.Widget a4Signatures(List<String> labels) => pw.Row(children: [
      for (var i = 0; i < labels.length; i++) ...[
        if (i > 0) pw.SizedBox(width: 28),
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.SizedBox(height: 34),
            pw.Container(height: 0.6, color: a4Grey),
            pw.SizedBox(height: 4),
            pw.Text(labels[i], style: a4Small),
          ]),
        ),
      ],
    ]);

/// One A4 paper: the pages, with the pharmacy's footer and page numbers at the foot of each.
Future<Uint8List> a4Document(A4Style s, {required String title, required List<pw.Widget> Function() build}) async {
  final doc = pw.Document(title: title, author: s.pharmacy, version: PdfVersion.pdf_1_4);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(42, 38, 42, 34),
    footer: (c) => pw.Container(
      margin: const pw.EdgeInsets.only(top: 10),
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: a4Line, width: 0.5))),
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(pdfText(s.footer.isEmpty ? '${s.pharmacy} · $title' : s.footer), style: a4Small)),
        pw.Text('$title · page ${c.pageNumber} of ${c.pagesCount}', style: a4Small),
      ]),
    ),
    build: (c) => build(),
  ));
  return doc.save();
}
