import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/loyalty.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Session owner;
  late String grace;
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);
  // Small numbers so a few sales earn enough to spend: 1 point per 100, worth 10 each, from 20 points.
  const settings = Settings(loyaltySpend: 100, loyaltyWorth: 10, loyaltyMin: 20);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    grace = Customers(db).save(owner, name: 'Grace Nansubuga', now: now);
  });
  tearDown(() => db.close());

  Cart sale(String name, int qty, {bool client = true}) {
    final hit = Catalog(db).search(name, today).firstWhere((p) => p.name == name);
    final c = const Cart().add(hit, qty);
    return client ? c.copyWith(customer: Customer(grace, 'Grace Nansubuga')) : c;
  }

  SavedSale pay(Cart c, {Settings s = settings}) =>
      Sales(db).complete(cart: c, tender: Tender(c.clientDue, [PaymentPart(PayMethod.cash, c.clientDue)]), session: owner, settings: s, now: now);

  int count(String table) => db.select('SELECT COUNT(*) AS n FROM $table').first['n']! as int;

  test('a registered client earns a point for every 100 paid; a walk-in earns none', () {
    final c = sale('Amoxicillin 500 mg', 2);
    final saved = pay(c);
    expect(saved.pointsEarned, c.clientDue ~/ 100);
    expect(saved.pointsBalance, c.clientDue ~/ 100);
    expect(Loyalty(db).balance(grace), c.clientDue ~/ 100);
    final walkIn = pay(sale('Paracetamol 500 mg', 1, client: false));
    expect(walkIn.pointsEarned, 0);
    expect(walkIn.pointsBalance, isNull);
  });

  test('loyalty off earns nothing', () {
    pay(sale('Amoxicillin 500 mg', 2), s: const Settings(loyaltyOn: false));
    expect(Loyalty(db).balance(grace), 0);
  });

  test('spending points takes them off after the discount, is kept apart from staff discount, and is printed', () {
    pay(sale('Amoxicillin 500 mg', 4));
    final balance = Loyalty(db).balance(grace);
    final c = sale('Amoxicillin 500 mg', 1).withSaleDiscount(100);
    final most = Loyalty.maxRedeem(balance, c.beforeRewards, settings);
    expect(most, min(balance, c.beforeRewards ~/ 10));
    final withPoints = c.withPoints(most, 10);
    expect(withPoints.pointsOff, most * 10);
    expect(withPoints.figures.total, c.figures.total - most * 10);
    final saved = pay(withPoints);
    final row = db.select('SELECT discount FROM sale WHERE id = ?', [saved.id]).first;
    expect(row['discount'], withPoints.figures.discount);
    // The discount report counts only the staff discount: 100.
    expect(Reports(db).totals(from: today, to: today).discounts, 100);
    expect(Loyalty(db).balance(grace), balance - most + saved.pointsEarned);
    final receipt = ReceiptData.load(db, saved.id)!;
    expect(receipt.rewards, [('Loyalty points ($most)', most * 10)]);
    final text = layoutReceipt(receipt, const ReceiptStyle()).map((l) => l.text).join('\n');
    expect(text, contains('Loyalty points ($most)'));
    expect(text, contains('Points earned: ${saved.pointsEarned} · Points balance: ${saved.pointsBalance}'));
  });

  test('points are refused beyond the balance, below the fewest allowed, or for a walk-in', () {
    final c = sale('Amoxicillin 500 mg', 1);
    expect(() => pay(c.withPoints(30, 10)), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('has 0 points'))));
    pay(sale('Amoxicillin 500 mg', 4));
    expect(() => pay(c.withPoints(5, 10)), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('At least 20'))));
    expect(() => pay(c.withPoints(20, 5)), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('worth'))));
    expect(Loyalty.maxRedeem(19, 100000, settings), 0);
    expect(Loyalty.maxRedeem(500, 300, settings), 30);
  });

  test('a new client never spends the last client\'s points, nor their voucher', () {
    final codes = Loyalty(db).issue(session: owner, worth: 500, count: 1, customerId: grace, now: now);
    final v = Loyalty(db).check(codes.first, customer: Customer(grace, 'Grace Nansubuga'), today: today);
    final c = sale('Amoxicillin 500 mg', 1).withPoints(20, 10).withVoucher(v);
    final other = c.copyWith(walkIn: true);
    expect(other.pointsUsed, 0);
    expect(other.voucher, isNull);
    final same = c.copyWith(lastAdded: 0);
    expect(same.pointsUsed, 20);
    expect(same.voucher, isNotNull);
    // A held sale never keeps its rewards.
    expect(Cart.fromJson(c.toJson()).hasRewards, isFalse);
  });

  test('a voucher is used once, off before the points, and never more than the sale', () {
    final l = Loyalty(db);
    final codes = l.issue(session: owner, worth: 100000, count: 2, expires: '2027-03-13', note: 'Christmas', now: now, random: Random(7));
    expect(codes.length, 2);
    expect(codes.every((c) => RegExp(r'^V-[A-HJKMNP-Z2-9]{6}$').hasMatch(c)), isTrue);
    final typed = codes.first.toLowerCase().replaceAll('-', ' ');
    final v = l.check(typed, today: today);
    expect(v.code, codes.first);
    final c = sale('Paracetamol 500 mg', 1, client: false).withVoucher(v);
    expect(c.voucherOff, c.beforeRewards);
    expect(c.figures.total, 0);
    final saved = Sales(db).complete(cart: c, tender: Tender(0, const []), session: owner, settings: settings, now: now);
    expect(() => l.check(codes.first, today: today),
        throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', '${codes.first} was already used (${saved.number})')));
    // Used on another till a moment ago: the second sale is refused when saved.
    final again = sale('Paracetamol 500 mg', 1, client: false).withVoucher(v);
    expect(() => pay(again), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('Remove it from the sale and charge again'))));
    expect(l.vouchers(only: VoucherState.used, today: today).single.saleNumber, saved.number);
    expect(l.vouchers(only: VoucherState.active, today: today).single.code, codes.last);
  });

  test('voucher checks: unknown, too short, cancelled, expired and for one client', () {
    final l = Loyalty(db);
    expect(() => l.check('ab', today: today), throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', 'Enter the voucher code')));
    expect(() => l.check('V-AAAAAA', today: today), throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', 'No voucher V-AAAAAA')));
    final [a, b, c] = l.issue(session: owner, worth: 500, count: 3, expires: today, now: now);
    l.cancel(l.vouchers(today: today).firstWhere((v) => v.code == a).id, session: owner, now: now);
    expect(() => l.check(a, today: today), throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', '$a was cancelled')));
    expect(() => l.check(b, today: '2026-12-14'), throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', '$b expired on 13 Dec 2026')));
    expect(l.check(c, today: today).worth, 500);
    final [d] = l.issue(session: owner, worth: 500, count: 1, customerId: grace, now: now);
    expect(() => l.check(d, today: today),
        throwsA(isA<LoyaltyRefused>().having((e) => e.message, 'message', '$d is for Grace Nansubuga: choose that client first')));
    expect(() => l.issue(session: owner, worth: 500, count: 51, now: now), throwsA(isA<LoyaltyRefused>()));
    expect(() => l.issue(session: owner, worth: 500, count: 1, expires: '2026-12-12', now: now), throwsA(isA<LoyaltyRefused>()));
    // A voucher is only ever cancelled, once, and never deleted.
    expect(() => db.execute('UPDATE voucher SET worth = 1 WHERE code = ?', [c]), throwsA(anything));
    expect(() => db.execute('DELETE FROM voucher WHERE code = ?', [c]), throwsA(anything));
  });

  test('voiding a sale gives back the points spent, takes back those earned, and makes the voucher good again', () {
    pay(sale('Amoxicillin 500 mg', 4));
    final before = Loyalty(db).balance(grace);
    final [code] = Loyalty(db).issue(session: owner, worth: 300, count: 1, now: now);
    final v = Loyalty(db).check(code, customer: Customer(grace, 'Grace Nansubuga'), today: today);
    final c = sale('Amoxicillin 500 mg', 2).withVoucher(v).withPoints(20, 10);
    final saved = pay(c);
    expect(Loyalty(db).balance(grace), before - 20 + saved.pointsEarned);
    Returns(db).voidSale(saleId: saved.id, reason: 'Wrong client', session: owner, settings: settings, now: now);
    expect(Loyalty(db).balance(grace), before);
    expect(Loyalty(db).check(code, customer: Customer(grace, 'Grace Nansubuga'), today: today).code, code);
    expect(count('sale_reward'), 2); // what the sale was given stays on record
  });

  test('a part return takes back the points earned on what came back', () {
    final c = sale('Amoxicillin 500 mg', 4);
    final saved = pay(c);
    final earned = saved.pointsEarned;
    final line = SaleForReturn.load(db, saved.id)!.lines.first;
    Returns(db).save(saleId: saved.id, qty: {line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: now);
    expect(Loyalty(db).balance(grace), earned * 3 ~/ 4);
    Returns(db).save(saleId: saved.id, qty: {line.saleLineId: 3}, reason: 'Customer returned it', session: owner, settings: settings, now: now);
    expect(Loyalty(db).balance(grace), 0);
  });

  test('the clients with the most points', () {
    pay(sale('Amoxicillin 500 mg', 2));
    final leaders = Loyalty(db).leaders();
    expect(leaders.single.name, 'Grace Nansubuga');
    expect(leaders.single.points, Loyalty(db).balance(grace));
  });
}
