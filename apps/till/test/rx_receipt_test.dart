import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/recall.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/rx.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/escpos.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/print/receipt_pdf.dart';
import 'package:rxpos_pro/state/cart.dart';

/// Prescriptions with a life of their own, batch recall, the register for the inspector and what a receipt carries,
/// from the gaps plan, batch 29.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  String productId(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int count(String sql) => db.select(sql).first.values.first! as int;
  SavedSale sell(Cart cart, {int minute = 1, List<PaymentPart>? parts}) => Sales(db).complete(
      cart: cart,
      tender: Tender(cart.clientDue, parts ?? [PaymentPart(PayMethod.cash, cart.clientDue)]),
      session: cashier,
      settings: const Settings(),
      now: now.add(Duration(minutes: minute)));

  String waiting({int refills = 2}) => RxBook(db).addPending(owner,
      patient: 'Okello Peter',
      patientId: '0772000111',
      prescriber: 'Dr Namuli',
      rxNo: 'RX-77',
      issuedOn: today,
      diagnosis: 'Malaria',
      refillsAllowed: refills,
      refillDays: 7,
      items: [RxItem(productId: productId('Paracetamol 500 mg'), qty: 2, directions: '2 tablets 3 times a day')],
      now: now);

  group('prescriptions', () {
    test('brought in, waiting, dispensed on the till, refilled until none are left', () {
      final book = RxBook(db);
      final id = waiting();
      expect(book.list(status: RxStatus.pending).single.items, contains('Paracetamol 500 mg'));
      expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'rx_pending'"), 1);

      final cart = book.dispenseCart(id, today);
      expect(cart.lines.single.qty, 2);
      expect(cart.lines.single.directions!.note, '2 tablets 3 times a day');
      expect(cart.rx!.pendingId, id);
      expect(cart.register!.rxNo, 'RX-77', reason: 'the register is filled from the prescription');
      final sale = sell(cart);
      expect(book.list(status: RxStatus.pending), isEmpty, reason: 'it is no longer waiting');
      final first = book.list().single;
      expect(first.status, RxStatus.dispensed);
      expect(first.saleNumber, sale.number);
      expect(first.diagnosis, 'Malaria');
      expect(first.refillsLeft, 2);
      expect(first.nextDue, '2026-12-21');
      expect(() => book.dispenseCart(id, today), throwsA(isA<SaleRefused>()), reason: 'a waiting prescription is dispensed once');
      expect(() => sell(cart, minute: 3), throwsA(isA<SaleRefused>()), reason: 'nor can the same cart be paid twice');

      final r1 = book.refillCart(first.id, today);
      expect(r1.rx!.label, 'Refill 1 of 2 for Okello Peter');
      expect(r1.lines.single.qty, 2);
      sell(r1, minute: 10);
      sell(book.refillCart(first.id, today), minute: 20);
      final done = book.card(first.id)!;
      expect(done.refillsUsed, 2);
      expect(done.status, RxStatus.completed);
      expect(done.nextDue, isNull);
      expect(book.whyNoRefill(done), 'Every refill has been given');
      expect(() => book.refillCart(first.id, today), throwsA(isA<SaleRefused>()));
      expect(book.refills(first.id), hasLength(2));
      expect(count('SELECT COUNT(*) FROM prescription'), 3, reason: 'one row a sale: the first and its two refills');
    });

    test('cancelled while waiting; completed early once dispensed', () {
      final book = RxBook(db);
      final a = waiting();
      expect(() => book.close(owner, a, cancel: false, reason: 'Well now'), throwsA(isA<SaleRefused>()));
      book.close(owner, a, cancel: true, reason: 'The doctor changed it', now: now);
      expect(book.card(a)!.status, RxStatus.cancelled);
      expect(book.card(a)!.closedWhy, 'The doctor changed it');
      expect(() => book.dispenseCart(a, today), throwsA(isA<SaleRefused>()));

      final b = waiting();
      sell(book.dispenseCart(b, today));
      final rx = book.list(status: RxStatus.dispensed).single;
      book.close(owner, rx.id, cancel: false, reason: 'The patient is well', now: now);
      expect(book.card(rx.id)!.status, RxStatus.completed);
      expect(() => book.refillCart(rx.id, today), throwsA(isA<SaleRefused>()));
      expect(() => db.execute("UPDATE rx_status SET reason = 'x'"), throwsA(anything), reason: 'never changed');
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action IN ('rx_cancelled', 'rx_completed')"), 2);
    });

    test('a prescription recorded after the sale keeps its diagnosis and refills', () {
      final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 1));
      Prescriptions(db).add(owner, saleId: sale.id, patient: 'Achieng Rose', prescriber: 'Dr Okot', issuedOn: today, diagnosis: 'Fever',
          refillsAllowed: 1, now: now);
      final c = RxBook(db).list().single;
      expect(c.diagnosis, 'Fever');
      expect(c.status, RxStatus.dispensed);
      expect(c.refillsLeft, 1);
    });

    test('nothing is saved without the patient, prescriber and medicines', () {
      expect(
          () => RxBook(db).addPending(owner, patient: 'A', prescriber: 'Dr X', issuedOn: today, items: const [], now: now),
          throwsA(isA<SaleRefused>()));
      expect(
          () => RxBook(db).addPending(owner, patient: 'Ann', prescriber: 'Dr X', issuedOn: today, items: const [], now: now),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', 'Add the medicines on the prescription')));
      expect(count('SELECT COUNT(*) FROM rx_pending'), 0);
    });
  });

  group('batch recall and the register', () {
    test('shows what is left and every client who has some', () {
      final pid = productId('Paracetamol 500 mg');
      final batch = db.select('SELECT id FROM batch WHERE product_id = ? AND qty > 0 ORDER BY expiry LIMIT 1', [pid]).first['id']! as String;
      final before = db.select('SELECT qty FROM batch WHERE id = ?', [batch]).first['qty']! as int;
      final c = Customer(db.select('SELECT id FROM customer LIMIT 1').first['id']! as String,
          db.select('SELECT name FROM customer LIMIT 1').first['name']! as String);
      final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 3).copyWith(customer: c));
      sell(const Cart().add(find('Paracetamol 500 mg'), 1), minute: 2);
      final line = SaleForReturn.load(db, sale.id)!.lines.single;
      Returns(db).save(saleId: sale.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: const Settings(),
          now: now.add(const Duration(minutes: 5)));
      final r = Recalls(db).of(batch)!;
      expect(r.left, before - 3);
      expect(r.sold, 4);
      expect(r.broughtBack, 1);
      expect(r.holders.firstWhere((h) => h.$1 == c.name).$3, 2);
      expect(r.holders.firstWhere((h) => h.$1 == 'Walk-in').$3, 1);
      expect(r.csv().split('\n').first, 'When,What,Document,In,Out,Who,Phone');
      final no = db.select('SELECT batch_no FROM batch WHERE id = ?', [batch]).first['batch_no']! as String;
      expect(Recalls(db).find(no).map((b) => b.$1), contains(batch));
    });

    test('the controlled register saves as a spreadsheet', () {
      final csv = registerCsv(Prescriptions(db).register(from: today, to: today));
      expect(csv.split('\n').first, 'When,Medicine,Unit,Document,What,Batch,In,Out,Balance,Patient,Prescriber,By');
    });
  });

  group('the receipt', () {
    test('batch and expiry under each line, VAT letters, a REFUNDED block and returns made', () {
      final cart = const Cart().add(find('Paracetamol 500 mg'), 2).add(find('Vitamin C 500 mg'), 1);
      final sale = sell(cart);
      var lines = layoutReceipt(ReceiptData.load(db, sale.id)!, const ReceiptStyle()).map((l) => l.text).toList();
      expect(lines.where((l) => l.trim().startsWith('Batch ')), hasLength(2));
      expect(lines.any((l) => l.endsWith(' E')), isTrue, reason: 'paracetamol is exempt');
      expect(lines.any((l) => l.endsWith(' A')), isTrue, reason: 'vitamin C carries VAT');
      expect(lines, contains('A = VAT 18%  E = Exempt'));
      expect(layoutReceipt(ReceiptData.load(db, sale.id)!, const ReceiptStyle(batches: false)).where((l) => l.text.trim().startsWith('Batch ')),
          isEmpty);

      final back = SaleForReturn.load(db, sale.id)!;
      Returns(db).save(
          saleId: sale.id, qty: {for (final l in back.lines) l.saleLineId: l.left}, reason: 'Customer returned it', session: owner,
          settings: const Settings(), now: now.add(const Duration(minutes: 5)));
      final r = ReceiptData.load(db, sale.id)!;
      expect(r.refunded, isTrue);
      lines = layoutReceipt(r, const ReceiptStyle(), copy: true).map((l) => l.text).toList();
      expect(lines, contains('REFUNDED'));
      expect(lines, contains('REFUNDED IN FULL'));
      expect(lines.any((l) => l.startsWith('Returned ')), isTrue);
      expect(lines.any((l) => l.startsWith('Kept after returns') && l.endsWith('UGX 0')), isTrue);
    });

    test('the balance on account after a credit sale', () {
      final c = Customer(db.select('SELECT id FROM customer LIMIT 1').first['id']! as String, 'Client');
      final cart = const Cart().add(find('Paracetamol 500 mg'), 3).copyWith(customer: c);
      final a = sell(cart, parts: [PaymentPart(PayMethod.credit, cart.figures.total)]);
      final b = sell(cart, minute: 4, parts: [PaymentPart(PayMethod.credit, cart.figures.total)]);
      expect(ReceiptData.load(db, a.id)!.owedAfter, cart.figures.total);
      expect(ReceiptData.load(db, b.id)!.owedAfter, cart.figures.total * 2, reason: 'as it stood after each sale');
      final lines = layoutReceipt(ReceiptData.load(db, b.id)!, const ReceiptStyle()).map((l) => l.text);
      expect(lines.any((l) => l.startsWith('Balance on account')), isTrue);
      final cash = sell(const Cart().add(find('Paracetamol 500 mg'), 1), minute: 6);
      expect(ReceiptData.load(db, cash.id)!.owedAfter, isNull);
    });

    test('a PDF of the receipt, and the drawer on pin 2 or pin 5', () async {
      final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 1));
      final pdf = await receiptPdf(layoutReceipt(ReceiptData.load(db, sale.id)!, const ReceiptStyle()), width: 48);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      List<int> tail(List<int> b) => b.sublist(b.length - 5);
      expect(tail((EscPos()..openDrawer()).bytes()), [0x1b, 0x70, 0x00, 0x19, 0xfa]);
      expect(tail((EscPos()..openDrawer(pin: 5)).bytes()), [0x1b, 0x70, 0x01, 0x19, 0xfa]);
      expect(tail(drawerOnlyBytes(pin: 5)), [0x1b, 0x70, 0x01, 0x19, 0xfa]);
    });
  });
}
