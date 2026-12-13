import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/invoice_pdf.dart';
import 'package:rxpos_pro/print/receipt.dart';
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
    final pdf = await invoicePdf(d, const ReceiptStyle(address: 'Plot 4, Kampala Road', phone: '0414000000'));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    db.close();
  });
}
