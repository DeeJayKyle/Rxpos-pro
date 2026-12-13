import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../core/money.dart';
import '../data/database.dart';
import 'a4.dart';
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
/// The sale as an A4 invoice: logo and pharmacy, bill-to, lines with batch and expiry, totals, how to pay and signatures.
Future<Uint8List> invoicePdf(InvoiceData d, A4Style st) {
  final r = d.receipt;
  final gross = d.lines.fold(0, (a, l) => a + l.qty * l.unitPrice);
  final rewarded = r.rewards.fold(0, (a, x) => a + x.$2);
  final discount = gross - r.total - rewarded;
  final anyVat = d.lines.any((l) => l.vatRateBp > 0);
  final pay = a4HowToPay(st);
  return a4Document(st, title: 'Invoice ${r.number}', build: () => [
        a4Head(st,
            title: r.training ? 'PRACTICE INVOICE' : 'INVOICE',
            mark: r.voided ? 'VOIDED' : null,
            facts: [
              ('Invoice no.', r.number),
              ('Date', a4Time(r.at)),
              if (d.credit > 0) ('Balance due', 'UGX ${shillings(d.credit)}'),
            ]),
        a4Rule(),
        a4Parties([
          a4Party('Bill to', r.customer ?? 'Walk-in client', [
            if (d.customerPhone.isNotEmpty) 'Tel ${d.customerPhone}',
            if (r.insurer != null) '${r.insurer} · member no. ${r.memberNo}',
          ]),
          if (st.showServedBy) a4Party('Served by', r.cashier, [r.branch]),
        ]),
        pw.SizedBox(height: 16),
        a4Table(
          headers: ['#', 'Description', 'Batch / expiry', 'Qty', 'Unit price', 'VAT', 'Amount'],
          widths: [-22, 4, 2, -62, -62, -30, -72],
          right: {3, 4, 6},
          centre: {5},
          rows: [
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
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(anyVat ? 'VAT: A = standard rate, included in the price. E = exempt.' : 'All items are VAT exempt (E).', style: a4Small),
              if (r.pointsBalance != null) ...[
                pw.SizedBox(height: 4),
                pw.Text('Points earned: ${r.pointsEarned} · Points balance: ${r.pointsBalance}', style: a4Small),
              ],
            ]),
          ),
          pw.SizedBox(width: 24),
          a4Totals([
            if (gross != r.total) ('Subtotal', shillings(gross), false),
            if (discount > 0) ('Discount', '-${shillings(discount)}', false),
            for (final (label, amount) in r.rewards) (label, '-${shillings(amount)}', false),
            if (r.vat > 0) ('VAT included', shillings(r.vat), false),
            ('Total, UGX', shillings(r.total), true),
            if (r.insurerShare > 0) ('Billed to ${r.insurer}', '-${shillings(r.insurerShare)}', false),
            ('Paid', shillings(r.clientPart - d.credit), false),
            ('Balance due, UGX', shillings(d.credit), true),
          ]),
        ]),
        if (pay != null && d.credit > 0) ...[pw.SizedBox(height: 16), pay],
        pw.SizedBox(height: 18),
        a4Signatures(['Received by (name and signature)', 'Date', 'Pharmacy stamp']),
      ]);
}
