import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Insurers insurers;
  late Session owner;
  late Session cashier;
  late Customer grace;
  final now = DateTime(2026, 12, 13, 10, 30);
  final later = now.add(const Duration(hours: 2));
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    insurers = Insurers(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
    final g = db.select("SELECT id, name FROM customer WHERE name = 'Nakato Grace'").first;
    grace = Customer(g['id']! as String, g['name']! as String);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  int count(String table) => db.select('SELECT COUNT(*) AS n FROM $table').first['n']! as int;
  List<Map<String, Object?>> changes(String entity) => [
        for (final r in db.select('SELECT payload FROM change_record WHERE entity = ? ORDER BY rowid', [entity]))
          (jsonDecode(r['payload']! as String) as Map<String, Object?>)['data']! as Map<String, Object?>,
      ];

  String addJubilee({int copayBp = 1000, int fixed = 0, int limit = 0}) => insurers.save(owner,
      name: 'Jubilee Health', phone: '0414 123456', email: 'claims@example.com',
      schemes: [SchemeInput(name: 'Corporate', copayBp: copayBp, copayFixed: fixed, limit: limit)], now: now);

  CartInsurance scheme(String insurerId) => insurers.forTill().firstWhere((s) => s.insurerId == insurerId);

  Cart insuredCart(String insurerId, {String member = 'JUB-001'}) => const Cart()
      .add(find('Cetirizine 10 mg'), 3)
      .add(find('Paracetamol 500 mg'), 7)
      .copyWith(customer: grace)
      .copyWith(insurance: scheme(insurerId).withMemberNo(member));

  SavedSale sell(Cart cart, {List<PaymentPart>? parts, Session? by}) => Sales(db).complete(
      cart: cart,
      tender: Tender(cart.clientDue, parts ?? [if (cart.clientDue > 0) PaymentPart(PayMethod.cash, cart.clientDue)]),
      session: by ?? cashier,
      settings: settings,
      now: now);

  test('an insurer needs a name and a named scheme; changes are audited, shared and keep old schemes archived', () {
    expect(() => insurers.save(owner, name: ' ', schemes: [const SchemeInput(name: 'A', copayBp: 1000)]), throwsA(isA<BackOfficeRefused>()));
    expect(() => insurers.save(owner, name: 'Jubilee', schemes: [const SchemeInput(name: ' ', copayBp: 1000)]), throwsA(isA<BackOfficeRefused>()));
    expect(() => insurers.save(owner, name: 'Jubilee', schemes: [const SchemeInput(name: 'A', copayBp: 10001)]), throwsA(isA<BackOfficeRefused>()));
    expect(
        () => insurers.save(owner,
            name: 'Jubilee', schemes: [const SchemeInput(name: 'A', copayBp: 1000), const SchemeInput(name: 'a ', copayBp: 500)]),
        throwsA(isA<BackOfficeRefused>()));
    final id = addJubilee();
    expect(() => insurers.save(owner, name: 'jubilee health', schemes: [const SchemeInput(name: 'A', copayBp: 0)]),
        throwsA(isA<BackOfficeRefused>()));
    final first = insurers.byId(id)!;
    expect(first.activeSchemes.single.terms, '10% co-pay');

    // replace Corporate with Family: Corporate stays, archived, so its sales keep their record
    insurers.save(owner, id: id, name: 'Jubilee Health',
        schemes: [const SchemeInput(name: 'Family', copayBp: 2000, copayFixed: 5000, limit: 100000)], now: later);
    final row = insurers.byId(id)!;
    expect(row.activeSchemes.map((s) => s.name), ['Family']);
    expect(row.schemes.length, 2);
    expect(row.activeSchemes.single.terms, '20% co-pay, at least UGX 5,000, cover up to UGX 100,000 a sale');
    expect(() => db.execute('DELETE FROM insurer_scheme'), throwsA(anything));
    expect(() => db.execute('DELETE FROM insurer'), throwsA(anything));

    final shared = changes('insurer');
    expect(shared.length, 2);
    expect((shared.last['schemes']! as List).length, 2);
    expect(db.select("SELECT action FROM audit_log WHERE action IN ('insurer_add', 'insurer_change') ORDER BY rowid").map((r) => r['action']),
        ['insurer_add', 'insurer_change']);

    // a cashier may not change insurers
    final sellOnly = Session(branchId: owner.branchId, pharmacy: owner.pharmacy, branch: owner.branch, tillCode: owner.tillCode,
        userId: cashier.userId, userName: cashier.userName, role: 'cashier', maxDiscountPct: 0, permissions: const {'sell'});
    expect(() => insurers.save(sellOnly, name: 'X Insure', schemes: [const SchemeInput(name: 'A', copayBp: 0)]),
        throwsA(isA<BackOfficeRefused>()));
    expect(() => insurers.receive(sellOnly, insurerId: id, amount: 1, method: 'bank'), throwsA(isA<BackOfficeRefused>()));
  });

  test('an insured sale: the client pays the co-pay, the insurer owes the rest, and the member number is kept', () {
    final id = addJubilee();
    final cart = insuredCart(id);
    final total = cart.figures.total;
    expect(cart.insurerShare, total - percentOf(total, 10));
    expect(cart.clientDue, percentOf(total, 10));

    expect(() => sell(cart.copyWith(walkIn: true)), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('insured client'))));
    expect(() => sell(insuredCart(id, member: ' ')), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('member number'))));
    expect(
        () => Sales(db).complete(
            cart: cart, tender: Tender(total, [PaymentPart(PayMethod.cash, total)]), session: cashier, settings: settings, now: now),
        throwsA(isA<SaleRefused>()));
    expect(count('sale'), 0);

    final saved = Sales(db).complete(
        cart: cart,
        tender: Tender(cart.clientDue, [const PaymentPart(PayMethod.cash, 10000)]),
        session: cashier,
        settings: settings,
        now: now);
    expect(saved.insurerShare, cart.insurerShare);
    expect(saved.change, 10000 - cart.clientDue);
    expect(insurers.owed(id), cart.insurerShare);
    expect(insurers.totalOwed(), cart.insurerShare);
    expect(db.select('SELECT insurance_no FROM customer WHERE id = ?', [grace.id]).first['insurance_no'], 'JUB-001');

    final sale = changes('sale').single;
    expect((sale['insurance']! as Map)['share'], cart.insurerShare);
    expect((sale['insurance']! as Map)['memberNo'], 'JUB-001');

    final r = ReceiptData.load(db, saved.id)!;
    expect(r.insurerShare, cart.insurerShare);
    expect(r.change, 10000 - cart.clientDue);
    expect(r.insurer, 'Jubilee Health (Corporate)');

    final billed = insurers.billed(insurerId: id).single;
    expect(billed.clientPaid, cart.clientDue);
    expect(billed.memberNo, 'JUB-001');
    final csv = insurers.claimCsv(insurerId: id).trim().split('\n');
    expect(csv.length, 2);
    expect(csv[1], contains('Nakato Grace'));
    expect(csv[1], contains('JUB-001'));

    // the insurer's share is not the client's debt
    expect(Customers(db).owed(grace.id), 0);

    // reports and the day's figures show the insurers' part beside the money taken
    final methods = Reports(db).byMethod(from: today, to: today);
    expect(methods['insurance'], cart.insurerShare);
    expect(methods['cash'], cart.clientDue);
  });

  test('a fully covered sale takes no payment; a cover limit puts the rest on the client', () {
    final full = addJubilee(copayBp: 0);
    final covered = insuredCart(full);
    expect(covered.clientDue, 0);
    sell(covered);
    expect(count('payment'), 0);
    expect(insurers.owed(full), covered.figures.total);

    final capped = insurers.save(owner, name: 'AAR', schemes: [const SchemeInput(name: 'Basic', copayBp: 1000, limit: 5000)], now: now);
    final c = insuredCart(capped);
    expect(c.insurerShare, 5000);
    expect(c.clientDue, c.figures.total - 5000);
  });

  test('a scheme changed after the cashier chose it is refused, so the client part is never out of date', () {
    final id = addJubilee();
    final cart = insuredCart(id);
    insurers.save(owner, id: id, name: 'Jubilee Health', schemes: [const SchemeInput(name: 'Corporate', copayBp: 2500)], now: now);
    expect(() => sell(cart), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('changed its terms'))));
    insurers.save(owner, id: id, name: 'Jubilee Health', archived: true, schemes: [const SchemeInput(name: 'Corporate', copayBp: 1000)], now: now);
    expect(insurers.forTill(), isEmpty);
    expect(insurers.anyOffered(), isFalse);
    expect(() => sell(cart), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('no longer offered'))));
    expect(count('sale'), 0);
  });

  test("returns take the insurer's part off first, in proportion, and returning everything brings both to zero", () {
    final id = addJubilee(copayBp: 1500);
    final cart = insuredCart(id);
    final total = cart.figures.total;
    final share = cart.insurerShare;
    final saved = sell(cart, parts: [
      const PaymentPart(PayMethod.credit, 300),
      PaymentPart(PayMethod.mobileMoney, cart.clientDue - 300 - 200, reference: 'MM0001'),
      const PaymentPart(PayMethod.cash, 200),
    ]);
    expect(cart.clientDue, greaterThan(500));
    expect(Customers(db).owed(grace.id), 300);
    final returns = Returns(db);
    var taken = 0, insurerTaken = 0;
    final lines = SaleForReturn.load(db, saved.id)!.lines;
    for (final q in [
      {lines[0].saleLineId: 1},
      {lines[1].saleLineId: 3},
      {lines[0].saleLineId: 2, lines[1].saleLineId: 4},
    ]) {
      final r = returns.save(saleId: saved.id, qty: q, reason: 'Customer returned it', session: owner, settings: settings, now: later);
      final f = r.figures;
      expect(f.insurerOff + f.creditCancelled + f.moneyBack, f.amount);
      taken += f.amount;
      insurerTaken += f.insurerOff;
      // the insurer's part is never ahead of its proportion of what came back
      expect(insurerTaken, lessThanOrEqualTo((share * taken / total).ceil()));
    }
    expect(taken, total);
    expect(insurerTaken, share);
    expect(insurers.owed(id), 0);
    expect(Customers(db).owed(grace.id), 0);
    expect(insurers.billed(insurerId: id).single.stillBilled, 0);
    expect(() => db.execute('DELETE FROM return_insurance'), throwsA(anything));
  });

  test('voiding an insured sale clears the bill; the credit note shows it', () {
    final id = addJubilee();
    final cart = insuredCart(id);
    final saved = sell(cart);
    final r = Returns(db).voidSale(saleId: saved.id, reason: 'Wrong items rung up', session: owner, settings: settings, now: now);
    expect(r.figures.insurerOff, cart.insurerShare);
    expect(r.figures.moneyBack, cart.clientDue);
    expect(insurers.owed(id), 0);
    final note = CreditNoteData.load(db, r.id)!;
    expect(note.insurerOff, cart.insurerShare);
    expect(note.insurer, contains('Jubilee Health'));
  });

  test('an insurer pays: never more than it owes, cash only into an open shift, and recorded for the other tills', () {
    final id = addJubilee();
    final cart = insuredCart(id);
    sell(cart);
    final share = cart.insurerShare;
    expect(() => insurers.receive(owner, insurerId: id, amount: share + 1, method: 'bank', now: later), throwsA(isA<BackOfficeRefused>()));
    expect(() => insurers.receive(owner, insurerId: id, amount: 0, method: 'bank', now: later), throwsA(isA<BackOfficeRefused>()));
    final open = db.select('SELECT 1 FROM shift WHERE closed_at IS NULL').isNotEmpty;
    if (!open) {
      expect(() => insurers.receive(owner, insurerId: id, amount: 100, method: 'cash', now: later), throwsA(isA<BackOfficeRefused>()));
    }
    final number = insurers.receive(owner, insurerId: id, amount: share - 100, method: 'bank', reference: 'TT 554', now: later);
    expect(number, 'W1-IP000001');
    expect(insurers.owed(id), 100);
    expect(insurers.payments(id).single.reference, 'TT 554');
    expect(changes('insurer_payment').single['amount'], share - 100);
    expect(() => db.execute('UPDATE insurer_payment SET amount = 1'), throwsA(anything));
    expect(db.select("SELECT 1 FROM audit_log WHERE action = 'insurer_payment'").length, 1);
  });

  test('the database refuses an insurer share that does not make up the total', () {
    final id = addJubilee();
    final saved = sell(const Cart().add(find('Cetirizine 10 mg'), 1).copyWith(customer: grace));
    final s = scheme(id);
    expect(
        () => db.execute(
            'INSERT INTO sale_insurance (sale_id, insurer_id, scheme_id, insurer_name, scheme_name, member_no, copay_bp, copay_fixed, cover_limit, share) '
            "VALUES (?, ?, ?, 'J', 'C', 'M1', 0, 0, 0, 100)",
            [saved.id, id, s.schemeId]),
        throwsA(anything));
  });

  test('the co-pay words read plainly', () {
    expect(schemeTerms(0, 0, 0), 'no co-pay');
    expect(schemeTerms(1250, 0, 0), '12.5% co-pay');
    expect(schemeTerms(0, 3000, 0), 'UGX 3,000 co-pay');
    expect(schemeTerms(1000, 0, 200000), '10% co-pay, cover up to UGX 200,000 a sale');
  });
}
