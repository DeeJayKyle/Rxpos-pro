import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/money.dart';
import '../data/database.dart';
import 'receipt.dart';

/// One line of an A4 invoice.
class InvoiceLine {
  const InvoiceLine({required this.name, required this.contains, required this.batches, required this.qty, required this.unit,
      required this.unitPrice, required this.vatRateBp, required this.amount});
  final String name;
  final String contains;
  final String batches; // "B2611 · 03/27", one per batch the line came from
  final int qty;
  final String unit;
  final int unitPrice;
  final int vatRateBp;
  final int amount; // after its share of every discount and reward
}

/// Everything an A4 sale invoice shows, read back from what was saved.
class InvoiceData {
  const InvoiceData({required this.receipt, required this.lines, required this.customerPhone, required this.credit});
  final ReceiptData receipt;
  final List<InvoiceLine> lines;
  final String customerPhone;
  final int credit; // what the client still owes on this sale (put on account)

  static InvoiceData? load(AppDatabase db, String saleId) {
    final r = ReceiptData.load(db, saleId);
    if (r == null) return null;
    final phone = db.select('SELECT c.phone FROM sale s JOIN customer c ON c.id = s.customer_id WHERE s.id = ?', [saleId]);
    final lines = [
      for (final l in db.select('SELECT id, name, unit, qty, unit_price, vat_rate_bp, total FROM sale_line WHERE sale_id = ? ORDER BY line_no', [saleId]))
        InvoiceLine(
          name: l['name']! as String,
          contains: kitContents(db, l['id']! as String),
          batches: [
            for (final b in db.select('''
              SELECT DISTINCT b.batch_no, b.expiry FROM stock_movement m JOIN batch b ON b.id = m.batch_id
              WHERE m.line_id = ? AND m.kind = 'sale' ORDER BY b.expiry''', [l['id']]))
              [
                if ((b['batch_no']! as String).isNotEmpty) b['batch_no'],
                if (b['expiry'] != null) _expiry(b['expiry'] as String),
              ].join(' · '),
          ].where((s) => s.isNotEmpty).join(', '),
          qty: l['qty']! as int,
          unit: l['unit']! as String,
          unitPrice: l['unit_price']! as int,
          vatRateBp: l['vat_rate_bp']! as int,
          amount: l['total']! as int,
        ),
    ];
    final credit = r.payments.where((p) => p.method == PayMethod.credit).fold(0, (a, p) => a + p.amount);
    return InvoiceData(receipt: r, lines: lines, customerPhone: phone.isEmpty ? '' : phone.first['phone']! as String, credit: credit);
  }
}

String _expiry(String expiry) => '${expiry.substring(5, 7)}/${expiry.substring(2, 4)}';
String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime t) => '${_two(t.day)}/${_two(t.month)}/${t.year}';

/// The sale as an A4 invoice: head, bill-to, lines with batch and expiry, totals, signature and stamp.
Future<Uint8List> invoicePdf(InvoiceData d, ReceiptStyle st) async {
  final r = d.receipt;
  final doc = pw.Document(title: 'Invoice ${r.number}', author: r.pharmacy, version: PdfVersion.pdf_1_4);
  const grey = PdfColors.grey700;
  const small = pw.TextStyle(fontSize: 9, color: grey);
  const cell = pw.TextStyle(fontSize: 9.5);
  final bold = pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold);
  final gross = d.lines.fold(0, (a, l) => a + l.qty * l.unitPrice);
  final rewarded = r.rewards.fold(0, (a, x) => a + x.$2);
  final discount = gross - r.total - rewarded;
  final anyVat = d.lines.any((l) => l.vatRateBp > 0);

  pw.Widget money(String label, int v, {bool strong = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(label, style: strong ? bold : cell)),
          pw.Text(shillings(v), style: strong ? bold : cell),
        ]),
      );

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 40, marginRight: 40, marginTop: 36, marginBottom: 36),
    footer: (c) => pw.Row(children: [
      pw.Expanded(child: pw.Text(st.footer, style: small)),
      pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: small),
    ]),
    build: (c) => [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(r.pharmacy, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
            pw.Text(r.branch, style: cell),
            if (st.address.isNotEmpty) pw.Text(st.address, style: cell),
            if (st.phone.isNotEmpty) pw.Text('Tel ${st.phone}', style: cell),
            if (st.tin.isNotEmpty) pw.Text('TIN ${st.tin}', style: cell),
          ]),
        ),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(r.training ? 'PRACTICE INVOICE' : 'INVOICE', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
          if (r.voided) pw.Text('VOIDED', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.red800)),
          pw.SizedBox(height: 6),
          pw.Text('No. ${r.number}', style: cell),
          pw.Text('Date ${_date(r.at)}', style: cell),
          if (st.showCashier) pw.Text('Served by ${r.cashier}', style: cell),
        ]),
      ]),
      pw.SizedBox(height: 18),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400), borderRadius: pw.BorderRadius.circular(4)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Bill to', style: small),
          pw.Text(r.customer ?? 'Walk-in client', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          if (d.customerPhone.isNotEmpty) pw.Text('Tel ${d.customerPhone}', style: cell),
          if (r.insurer != null) pw.Text('${r.insurer} · member no. ${r.memberNo}', style: cell),
        ]),
      ),
      pw.SizedBox(height: 14),
      pw.TableHelper.fromTextArray(
        border: null,
        headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: grey),
        headerDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey500))),
        cellStyle: cell,
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5))),
        columnWidths: {
          0: const pw.FixedColumnWidth(22),
          1: const pw.FlexColumnWidth(4),
          2: const pw.FlexColumnWidth(2),
          3: const pw.FixedColumnWidth(62),
          4: const pw.FixedColumnWidth(62),
          5: const pw.FixedColumnWidth(28),
          6: const pw.FixedColumnWidth(70),
        },
        cellAlignments: {0: pw.Alignment.centerLeft, 3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight, 5: pw.Alignment.center, 6: pw.Alignment.centerRight},
        headers: ['#', 'Description', 'Batch / expiry', 'Qty', 'Unit price', 'VAT', 'Amount'],
        data: [
          for (var i = 0; i < d.lines.length; i++)
            [
              '${i + 1}',
              d.lines[i].contains.isEmpty ? d.lines[i].name : '${d.lines[i].name}\n${d.lines[i].contains}',
              d.lines[i].batches.isEmpty ? '-' : d.lines[i].batches,
              '${d.lines[i].qty} ${d.lines[i].unit}',
              shillings(d.lines[i].unitPrice),
              d.lines[i].vatRateBp > 0 ? 'A' : 'E',
              shillings(d.lines[i].amount),
            ],
        ],
      ),
      pw.SizedBox(height: 12),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Text(anyVat ? 'VAT: A = standard rate, included in the price. E = exempt.' : 'All items are VAT exempt (E).', style: small),
        ),
        pw.SizedBox(width: 24),
        pw.SizedBox(
          width: 220,
          child: pw.Column(children: [
            if (gross != r.total) money('Subtotal', gross),
            if (discount > 0) money('Discount', -discount),
            for (final (label, amount) in r.rewards) money(label, -amount),
            money('Total, UGX', r.total, strong: true),
            if (r.vat > 0) money('VAT included', r.vat),
            if (r.insurerShare > 0) money('Billed to ${r.insurer}', -r.insurerShare),
            money('Paid', r.clientPart - d.credit),
            pw.Divider(color: PdfColors.grey500, height: 8),
            money('Balance due', d.credit, strong: true),
          ]),
        ),
      ]),
      if (r.pointsBalance != null) ...[
        pw.SizedBox(height: 6),
        pw.Text('Points earned: ${r.pointsEarned} · Points balance: ${r.pointsBalance}', style: small),
      ],
      pw.SizedBox(height: 48),
      pw.Row(children: [
        pw.Expanded(child: _signLine('Received by (name and signature)')),
        pw.SizedBox(width: 40),
        pw.Expanded(child: _signLine('Pharmacy stamp')),
      ]),
    ],
  ));
  return doc.save();
}

pw.Widget _signLine(String label) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Container(height: 0.6, color: PdfColors.grey600),
      pw.SizedBox(height: 4),
      pw.Text(label, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
    ]);
