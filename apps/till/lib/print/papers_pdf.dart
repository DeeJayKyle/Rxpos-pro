import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../core/money.dart';
import '../data/backoffice.dart';
import '../data/database.dart';
import 'a4.dart';
import 'invoice_pdf.dart';

// ---------------------------------------------------------------------------------------------------------------------
// Delivery note: what was handed over, without prices, for a branch transfer or an insurer's claim.

class DeliveryLine {
  const DeliveryLine(this.name, this.unit, this.batch, this.expiry, this.qty, this.received);
  final String name;
  final String unit;
  final String batch;
  final String expiry; // "Mar 2027", or empty
  final int qty;
  final int? received; // filled in once the other side has counted it
}

class DeliveryNote {
  const DeliveryNote({required this.number, required this.at, required this.fromName, required this.fromLines, required this.toName,
      required this.toLines, required this.reference, required this.lines, this.note = '', this.receivedNote = ''});
  final String number;
  final DateTime at;
  final String fromName;
  final List<String> fromLines;
  final String toName;
  final List<String> toLines;
  final String reference; // "Transfer W1-TR000004" or "Sale W1-000123"
  final List<DeliveryLine> lines;
  final String note;
  final String receivedNote; // "Received 14 Dec 2026 by Peter" once taken in

  bool get counted => lines.every((l) => l.received != null);

  static String _expiry(String? e) => e == null || e.length < 7 ? '' : a4Day('${e.substring(0, 7)}-01').substring(2);

  /// A branch transfer: from one branch to the other, every batch sent, and what arrived once received.
  static DeliveryNote? transfer(AppDatabase db, String transferId) {
    final h = db.select('''
      SELECT t.*, r.at AS got_at, r.user_name AS got_by FROM stock_transfer t
      LEFT JOIN transfer_receipt r ON r.transfer_id = t.id WHERE t.id = ?''', [transferId]);
    if (h.isEmpty) return null;
    final t = h.first;
    final rows = db.select('''
      SELECT l.*, rl.qty AS arrived FROM stock_transfer_line l
      LEFT JOIN transfer_receipt r ON r.transfer_id = l.transfer_id
      LEFT JOIN transfer_receipt_line rl ON rl.receipt_id = r.id AND rl.line_id = l.id
      WHERE l.transfer_id = ? ORDER BY l.line_no''', [transferId]);
    final got = t['got_at'] as int?;
    return DeliveryNote(
      number: t['number']! as String,
      at: DateTime.fromMillisecondsSinceEpoch(t['at']! as int),
      fromName: t['from_name']! as String,
      fromLines: ['Sent by ${t['user_name']}'],
      toName: t['to_name']! as String,
      toLines: const [],
      reference: 'Transfer between branches',
      note: t['note']! as String,
      receivedNote: got == null ? '' : 'Received ${a4Time(DateTime.fromMillisecondsSinceEpoch(got))} by ${t['got_by']}',
      lines: [
        for (final l in rows)
          DeliveryLine(l['name']! as String, l['unit']! as String, l['batch_no']! as String, _expiry(l['expiry'] as String?), l['qty']! as int,
              got == null ? null : (l['arrived'] as int? ?? 0)),
      ],
    );
  }

  /// A sale handed to a client, most often for an insurer's claim: the medicines and batches, no prices.
  static DeliveryNote? sale(AppDatabase db, String saleId, {required String pharmacy, required String branch}) {
    final d = InvoiceData.load(db, saleId);
    if (d == null) return null;
    final r = d.receipt;
    final rows = db.select('''
      SELECT l.name, l.unit, l.qty, (SELECT GROUP_CONCAT(b.batch_no, ', ') FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.line_id = l.id AND m.kind = 'sale' AND b.batch_no <> '') AS batches,
        (SELECT MIN(b.expiry) FROM stock_movement m JOIN batch b ON b.id = m.batch_id WHERE m.line_id = l.id AND m.kind = 'sale') AS expiry
      FROM sale_line l WHERE l.sale_id = ? ORDER BY l.line_no''', [saleId]);
    return DeliveryNote(
      number: 'DN-${r.number}',
      at: r.at,
      fromName: pharmacy,
      fromLines: [branch, 'Served by ${r.cashier}'],
      toName: r.customer ?? 'Walk-in client',
      toLines: [
        if (d.customerPhone.isNotEmpty) 'Tel ${d.customerPhone}',
        if (r.insurer != null) '${r.insurer}',
        if (r.memberNo.isNotEmpty) 'Member no. ${r.memberNo}',
      ],
      reference: r.insurer == null ? 'Sale ${r.number}' : 'Claim on sale ${r.number}',
      lines: [
        for (final l in rows)
          DeliveryLine(l['name']! as String, l['unit']! as String, (l['batches'] as String?) ?? '', _expiry(l['expiry'] as String?),
              l['qty']! as int, null),
      ],
    );
  }
}

/// The delivery note on A4: who sent it and who it went to, the medicines and batches, and lines to sign on both sides.
Future<Uint8List> deliveryNotePdf(DeliveryNote n, A4Style st) {
  final units = n.lines.fold(0, (a, l) => a + l.qty);
  return a4Document(st, title: 'Delivery note ${n.number}', build: () => [
        a4Head(st, title: 'DELIVERY NOTE', facts: [('Number', n.number), ('Date', a4Time(n.at)), ('For', n.reference)]),
        a4Rule(),
        a4Parties([a4Party('From', n.fromName, n.fromLines), a4Party('Delivered to', n.toName, n.toLines)]),
        pw.SizedBox(height: 16),
        a4Table(
          headers: ['#', 'Medicine', 'Batch', 'Expiry', 'Quantity', 'Received'],
          widths: [-22, 5, 2, -64, -80, -80],
          right: {4, 5},
          rows: [
            for (var i = 0; i < n.lines.length; i++)
              [
                '${i + 1}',
                n.lines[i].name,
                n.lines[i].batch.isEmpty ? '-' : n.lines[i].batch,
                n.lines[i].expiry.isEmpty ? '-' : n.lines[i].expiry,
                '${n.lines[i].qty} ${n.lines[i].unit}',
                n.lines[i].received == null ? '' : '${n.lines[i].received} ${n.lines[i].unit}',
              ],
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              if (n.note.isNotEmpty) pw.Text('Note: ${n.note}', style: a4Cell),
              if (n.receivedNote.isNotEmpty) pw.Text(n.receivedNote, style: a4Cell),
              if (!n.counted) pw.Text('Count each line on arrival and write what came in the Received column.', style: a4Small),
            ]),
          ),
          pw.SizedBox(width: 24),
          a4Totals([('Lines', '${n.lines.length}', false), ('Units handed over', '$units', true)], width: 200),
        ]),
        pw.SizedBox(height: 22),
        a4Signatures(['Handed over by (name and signature)', 'Received by (name and signature)', 'Date and stamp']),
      ]);
}

// ---------------------------------------------------------------------------------------------------------------------
// Quotation

class QuoteDoc {
  const QuoteDoc({required this.number, required this.at, required this.validUntil, required this.preparedBy, required this.customer,
      required this.customerPhone, required this.lines, required this.discount, required this.vat, required this.total, required this.status});
  final String number;
  final DateTime at;
  final String validUntil; // YYYY-MM-DD
  final String preparedBy;
  final String? customer;
  final String customerPhone;
  final List<(String name, String unit, int qty, int unitPrice, int discount, int total)> lines;
  final int discount;
  final int vat;
  final int total;
  final String status;

  int get gross => lines.fold(0, (a, l) => a + l.$3 * l.$4);

  static QuoteDoc? load(AppDatabase db, String quoteId) {
    final h = db.select('''
      SELECT q.*, u.name AS by_name, c.name AS customer, c.phone FROM quote q JOIN app_user u ON u.id = q.user_id
      LEFT JOIN customer c ON c.id = q.customer_id WHERE q.id = ?''', [quoteId]);
    if (h.isEmpty) return null;
    final q = h.first;
    return QuoteDoc(
      number: q['number']! as String,
      at: DateTime.fromMillisecondsSinceEpoch(q['at']! as int),
      validUntil: q['valid_until']! as String,
      preparedBy: q['by_name']! as String,
      customer: q['customer'] as String?,
      customerPhone: (q['phone'] as String?) ?? '',
      discount: q['discount']! as int,
      vat: q['vat']! as int,
      total: q['total']! as int,
      status: q['status']! as String,
      lines: [
        for (final l in db.select('SELECT * FROM quote_line WHERE quote_id = ? ORDER BY line_no', [quoteId]))
          (l['name']! as String, l['unit']! as String, l['qty']! as int, l['unit_price']! as int, l['discount']! as int, l['total']! as int),
      ],
    );
  }
}

/// The quotation on A4, in the invoice's style, with "Valid until" up top and the terms note at the foot.
Future<Uint8List> quotationPdf(QuoteDoc q, A4Style st) {
  final anyDiscount = q.lines.any((l) => l.$5 > 0);
  final pay = a4HowToPay(st);
  return a4Document(st, title: 'Proforma ${q.number}', build: () => [
        a4Head(st,
            title: 'PROFORMA INVOICE',
            mark: switch (q.status) { 'cancelled' => 'CANCELLED', 'sold' => 'SOLD', _ => null },
            facts: [('Proforma no.', q.number), ('Date', a4Date(q.at)), ('Valid until', a4Day(q.validUntil))]),
        a4Rule(),
        a4Parties([
          a4Party('Prepared for', q.customer ?? 'Client', [if (q.customerPhone.isNotEmpty) 'Tel ${q.customerPhone}']),
          if (st.showServedBy) a4Party('Prepared by', q.preparedBy, [st.branch]),
        ]),
        pw.SizedBox(height: 16),
        a4Table(
          headers: ['#', 'Description', 'Qty', 'Unit price', if (anyDiscount) 'Discount', 'Amount'],
          widths: [-22, 5, -70, -70, if (anyDiscount) -64, -78],
          right: anyDiscount ? {2, 3, 4, 5} : {2, 3, 4},
          rows: [
            for (var i = 0; i < q.lines.length; i++)
              [
                '${i + 1}',
                q.lines[i].$1,
                '${q.lines[i].$3} ${q.lines[i].$2}',
                shillings(q.lines[i].$4),
                if (anyDiscount) q.lines[i].$5 > 0 ? '-${shillings(q.lines[i].$5)}' : '',
                shillings(q.lines[i].$6),
              ],
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(child: pw.Text(q.vat > 0 ? 'Prices include VAT.' : 'All items are VAT exempt.', style: a4Small)),
          pw.SizedBox(width: 24),
          a4Totals([
            if (q.discount > 0) ('Subtotal', shillings(q.gross), false),
            if (q.discount > 0) ('Discount', '-${shillings(q.discount)}', false),
            if (q.vat > 0) ('VAT included', shillings(q.vat), false),
            ('Total, UGX', shillings(q.total), true),
          ]),
        ]),
        pw.SizedBox(height: 16),
        a4Note('Terms', [pw.Text('Valid until ${a4Day(q.validUntil)}. ${st.terms}', style: a4Cell)]),
        if (pay != null) ...[pw.SizedBox(height: 8), pay],
        pw.SizedBox(height: 14),
        a4Signatures(['Prepared by (signature)', 'Pharmacy stamp']),
      ]);
}

// ---------------------------------------------------------------------------------------------------------------------
// Customer statement

/// A customer's statement on A4: every sale on credit, return and payment with the balance after it, then what is owed
/// by age (30, 60, 90 days and over) and how to pay.
Future<Uint8List> statementPdf(CustomerRow c, List<StatementLine> oldestFirst, A4Style st, {required DateTime asOf}) {
  final owed = oldestFirst.isEmpty ? 0 : oldestFirst.last.balance;
  final aged = ageing(oldestFirst, asOf);
  final pay = a4HowToPay(st);
  return a4Document(st, title: 'Statement for ${c.name}', build: () => [
        a4Head(st, title: 'STATEMENT', facts: [
          ('Date', a4Date(asOf)),
          if (oldestFirst.isNotEmpty) ('From', a4Date(oldestFirst.first.at)),
          ('Balance owed', 'UGX ${shillings(owed)}'),
        ]),
        a4Rule(),
        a4Parties([
          a4Party('Statement for', c.name, [if (c.phone.isNotEmpty) 'Tel ${c.phone}', if (c.insuranceNo.isNotEmpty) 'Member no. ${c.insuranceNo}']),
          a4Party('Credit limit', c.creditLimit == 0 ? 'None set' : 'UGX ${shillings(c.creditLimit)}', [
            if (c.creditLimit > 0) 'UGX ${shillings((c.creditLimit - owed).clamp(0, c.creditLimit))} left',
          ]),
        ]),
        pw.SizedBox(height: 16),
        if (oldestFirst.isEmpty)
          pw.Text('Nothing on credit yet.', style: a4Cell)
        else
          a4Table(
            headers: ['Date', 'Document', 'Details', 'Charged', 'Paid or returned', 'Balance'],
            widths: [-74, -96, 3, -70, -84, -76],
            right: {3, 4, 5},
            rows: [
              for (final l in oldestFirst)
                [
                  a4Date(l.at),
                  l.document,
                  l.what,
                  l.debit > 0 ? shillings(l.debit) : '',
                  l.credit > 0 ? shillings(l.credit) : '',
                  shillings(l.balance),
                ],
            ],
          ),
        pw.SizedBox(height: 16),
        pw.Text('WHAT IS OWED, BY AGE', style: const pw.TextStyle(fontSize: 8, color: a4Grey, letterSpacing: 0.8, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        a4Table(
          headers: [...ageingLabels, 'Total owed'],
          widths: [1, 1, 1, 1, 1],
          right: {0, 1, 2, 3, 4},
          rows: [
            [for (final a in aged) shillings(a), shillings(owed)],
          ],
        ),
        if (aged[2] + aged[3] > 0) ...[
          pw.SizedBox(height: 6),
          pw.Text('Some of this has been owed for over 60 days. Please settle it, or call us to agree a plan.',
              style: const pw.TextStyle(fontSize: 9.5, color: a4Red)),
        ],
        if (pay != null && owed > 0) ...[pw.SizedBox(height: 14), pay],
      ]);
}
