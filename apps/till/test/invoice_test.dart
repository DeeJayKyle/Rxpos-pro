import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/quotes.dart';
import 'package:rxpos_pro/data/transfers.dart';
import 'package:rxpos_pro/print/a4.dart';
import 'package:rxpos_pro/print/invoice_pdf.dart';
import 'package:rxpos_pro/print/logo.dart';
import 'package:rxpos_pro/print/papers_pdf.dart';
import 'dart:typed_data';

import 'package:rxpos_pro/state/cart.dart';

void main() {
  test('an A4 invoice: lines with their batches, the balance due on credit, and a PDF', () async {
    final db = AppDatabase.memory();
    final now = DateTime(2026, 12, 13, 10);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final grace = Customers(db).save(owner, name: 'Grace Nansubuga', phone: '0772100200', creditLimit: 500000, now: now);
    ProductHit hit(String n) => Catalog(db).search(n, dayOf(now)).firstWhere((p) => p.name == n);
    final cart = const Cart().add(hit('Metformin 500 mg'), 30).add(hit('ORS sachet'), 2).copyWith(customer: Customer(grace, 'Grace Nansubuga'));
    final total = cart.clientDue;
    final saved = Sales(db).complete(
        cart: cart,
        tender: Tender(total, [const PaymentPart(PayMethod.cash, 1000), PaymentPart(PayMethod.credit, total - 1000)]),
        session: owner,
        settings: const Settings(),
        now: now);
    final d = InvoiceData.load(db, saved.id)!;
    expect(d.lines.length, 2);
    expect(d.lines.first.name, 'Metformin 500 mg');
    expect(d.lines.first.batches, isNotEmpty);
    expect(d.customerPhone, '0772100200');
    expect(d.credit, total - 1000);
    expect(d.lines.fold(0, (a, l) => a + l.amount), total);
    final pdf = await invoicePdf(d, const A4Style(pharmacy: 'Sample Pharmacy', branch: 'Kampala Road', address: 'Plot 4, Kampala Road',
        phone: '0414000000', bank: 'Stanbic Bank\n9030012345678', momo: 'MTN merchant 123456'));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');

    // The same sale as a delivery note: the lines and batches, and no prices.
    final note = DeliveryNote.sale(db, saved.id, pharmacy: 'Sample Pharmacy', branch: 'Kampala Road')!;
    expect(note.number, 'DN-${saved.number}');
    expect(note.toName, 'Grace Nansubuga');
    expect(note.lines.map((l) => (l.name, l.qty)), [('Metformin 500 mg', 30), ('ORS sachet', 2)]);
    expect(note.lines.first.batch, isNotEmpty);
    expect(note.counted, isFalse);
    expect(String.fromCharCodes((await deliveryNotePdf(note, readA4Style(db))).take(5)), '%PDF-');
    db.close();
  });

  test('A4 details come from settings, shared with the receipt, and the logo draws as a picture', () {
    final db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 12, 13));
    db.setSetting('receipt.address', 'Plot 4, Kampala Road');
    saveA4Extras(db, bank: 'Stanbic', momo: '', terms: 'Prices hold 7 days.');
    final st = readA4Style(db);
    expect(st.pharmacy, isNotEmpty);
    expect(st.address, 'Plot 4, Kampala Road');
    expect(st.bank, 'Stanbic');
    expect(st.howToPay, isTrue);
    expect(st.terms, 'Prices hold 7 days.');
    expect(const A4Style(pharmacy: 'P', branch: 'B').howToPay, isFalse);
    expect(a4Logo(null), isNull);
    expect(a4Logo(ReceiptLogo(8, 1, Uint8List.fromList([0xF0]))), isNotNull);
    expect(a4Day('2027-03-09'), '9 Mar 2027');
    db.close();
  });

  test('a transfer delivery note shows what was sent, and what arrived once received', () async {
    final db = AppDatabase.memory();
    final now = DateTime(2026, 12, 13, 10);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    db.execute("INSERT INTO other_branch (id, name, till_code, updated_at) VALUES ('b2', 'Ntinda', 'N1', 0)");
    String idOf(String n) => db.select('SELECT id FROM product WHERE name = ?', [n]).first['id']! as String;
    Transfers(db).send(owner, toBranch: 'b2', lines: [SendLine(idOf('ORS sachet'), 5)], note: 'For the weekend', now: now);
    final id = db.select('SELECT id FROM stock_transfer').first['id']! as String;
    final note = DeliveryNote.transfer(db, id)!;
    expect(note.toName, 'Ntinda');
    expect(note.note, 'For the weekend');
    expect(note.lines.fold(0, (a, l) => a + l.qty), 5);
    expect(note.counted, isFalse);
    expect(note.receivedNote, isEmpty);
    expect(String.fromCharCodes((await deliveryNotePdf(note, readA4Style(db))).take(5)), '%PDF-');
    db.close();
  });

  test('an A4 quotation carries its lines, total and valid-until date', () async {
    final db = AppDatabase.memory();
    final now = DateTime(2026, 12, 13, 10);
    SampleData.install(db, now: now);
    final cashier = SampleData.firstSession(db);
    ProductHit hit(String n) => Catalog(db).search(n, dayOf(now)).firstWhere((p) => p.name == n);
    final cart = const Cart().add(hit('Paracetamol 500 mg'), 4).add(hit('Cetirizine 10 mg'), 2);
    final (id, number) = Quotes(db).save(cart, cashier, now: now);
    final q = QuoteDoc.load(db, id)!;
    expect(q.number, number);
    expect(q.lines.length, 2);
    expect(q.total, cart.figures.total);
    expect(q.lines.fold(0, (a, l) => a + l.$6), q.total);
    expect(q.validUntil.compareTo(dayOf(now)), greaterThan(0));
    expect(q.status, 'open');
    expect(String.fromCharCodes((await quotationPdf(q, readA4Style(db))).take(5)), '%PDF-');
    db.close();
  });

  test('ageing: payments clear the oldest credit first, and what is left is put in 30, 60, 90 and over', () {
    final asOf = DateTime(2026, 12, 13, 18);
    StatementLine l(int daysAgo, int debit, int credit) =>
        StatementLine(asOf.subtract(Duration(days: daysAgo)), 'X', debit > 0 ? 'Sale on credit' : 'Paid by cash', debit, credit, 0);
    // 100 days ago 50,000; 70 days ago 30,000; 40 days ago 20,000; 5 days ago 10,000. Paid 60,000 twenty days ago.
    final lines = [l(100, 50000, 0), l(70, 30000, 0), l(40, 20000, 0), l(20, 0, 60000), l(5, 10000, 0)];
    expect(ageing(lines, asOf), [10000, 20000, 20000, 0]);
    expect(ageing(lines, asOf).fold(0, (a, b) => a + b), 50000);
    // Paid ahead: the spare clears the next sale on credit.
    expect(ageing([l(50, 0, 5000), l(10, 8000, 0)], asOf), [3000, 0, 0, 0]);
    // Exactly 30 days is still the first column; 31 is the second.
    expect(ageing([l(30, 100, 0), l(31, 200, 0), l(91, 400, 0)], asOf), [100, 200, 0, 400]);
    expect(ageing(const [], asOf), [0, 0, 0, 0]);
  });

  test('an A4 statement for a customer with credit', () async {
    final db = AppDatabase.memory();
    final now = DateTime(2026, 12, 13, 10);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final grace = Customers(db).save(owner, name: 'Grace Nansubuga', phone: '0772100200', creditLimit: 500000, now: now);
    ProductHit hit(String n) => Catalog(db).search(n, dayOf(now)).firstWhere((p) => p.name == n);
    final cart = const Cart().add(hit('Metformin 500 mg'), 10).copyWith(customer: Customer(grace, 'Grace Nansubuga'));
    Sales(db).complete(
        cart: cart, tender: Tender(cart.clientDue, [PaymentPart(PayMethod.credit, cart.clientDue)]), session: owner, settings: const Settings(), now: now);
    final lines = Customers(db).statement(grace);
    final row = Customers(db).list().firstWhere((c) => c.id == grace);
    expect(lines.last.balance, cart.clientDue);
    expect(ageing(lines, now), [cart.clientDue, 0, 0, 0]);
    expect(String.fromCharCodes((await statementPdf(row, lines, readA4Style(db), asOf: now)).take(5)), '%PDF-');
    db.close();
  });
}
