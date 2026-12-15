import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/allocate.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/losses.dart';
import 'package:rxpos_pro/data/safety.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/till_checks.dart';
import 'package:rxpos_pro/state/cart.dart';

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

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  int one(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;
  SavedSale sell(Cart cart, {Settings settings = const Settings(), int minute = 1}) => Sales(db).complete(
      cart: cart,
      tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
      session: cashier,
      settings: settings,
      now: now.add(Duration(minutes: minute)));

  test('expired batches go after every batch in date, and a shortfall never lands on an expired one', () {
    final b = [
      const BatchStock(id: 'old', expiry: '2026-01-31', qty: 5),
      const BatchStock(id: 'soon', expiry: '2027-02-28', qty: 3),
      const BatchStock(id: 'late', expiry: '2028-02-28', qty: 2),
    ];
    final r = allocate(batches: b, want: 6, today: today, allowNegative: false, allowExpired: true);
    expect([for (final a in r.allocations) (a.batchId, a.qty)], [('soon', 3), ('late', 2), ('old', 1)]);
    final neg = allocate(batches: b, want: 20, today: today, allowNegative: true, allowExpired: true);
    expect(neg.allocations.last.batchId, 'late');
  });

  group('expired stock at the till', () {
    late String para;
    setUp(() {
      para = idOf('Paracetamol 500 mg');
      // a box of expired strips besides what is in date
      db.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
          ['xb', para, 'OLD1', '2026-11-30', 300, 1]);
      db.execute(
          'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id) '
          "VALUES ('xm', 1, ?, 'xb', ?, 10, 'receive', 'opening_stock', 'x', ?)", [today, para, owner.userId]);
    });

    test('is never sold while the pharmacy does not allow it, and only with a reason when it does', () {
      final inDate = one('SELECT SUM(qty) FROM batch WHERE product_id = ? AND expiry >= ?', [para, today]);
      final cart = const Cart().add(find('Paracetamol 500 mg'), inDate + 2);
      const allow = Settings(allowExpiredSales: true, allowNegativeStock: false);
      expect(TillChecks(db).expiredNeeded(cart, today, const Settings()), isEmpty, reason: 'not allowed: nothing to ask');
      final needed = TillChecks(db).expiredNeeded(cart, today, allow);
      expect(needed.single.$1, 'Paracetamol 500 mg');
      expect(needed.single.$2, '2 strips');
      expect(() => sell(cart, settings: allow), throwsA(isA<SaleRefused>()), reason: 'no reason given');
      expect(() => sell(cart.copyWith(expiredReason: 'ok'), settings: allow), throwsA(isA<SaleRefused>()), reason: 'too short');
      final sale = sell(cart.copyWith(expiredReason: 'Client insists, doctor agreed'), settings: allow);
      expect(one("SELECT -SUM(qty) FROM stock_movement WHERE doc_id = ? AND batch_id = 'xb'", [sale.id]), 2);
      final log = db.select("SELECT summary FROM audit_log WHERE action = 'sell_expired'").single['summary']! as String;
      expect(log, contains('2 strips of Paracetamol 500 mg'));
      expect(log, contains('Client insists'));
      final check = safetyCheck(db, today);
      expect(check.expired.single.document, sale.number);
      expect(check.words, contains('1 sale of expired stock'));
    });

    test('a sale the stock in date covers takes none of the expired, even with a reason', () {
      const allow = Settings(allowExpiredSales: true);
      final cart = const Cart().add(find('Paracetamol 500 mg'), 3).copyWith(expiredReason: 'just in case');
      expect(TillChecks(db).expiredNeeded(cart, today, allow), isEmpty);
      final sale = sell(cart, settings: allow);
      expect(one("SELECT COUNT(*) FROM stock_movement WHERE doc_id = ? AND batch_id = 'xb'", [sale.id]), 0);
      expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'sell_expired'"), 0);
    });
  });

  group('prescription and controlled medicines', () {
    test('the till knows which are prescription only and which need the register', () {
      db.execute("UPDATE product SET rx_only = 1, controlled = 0 WHERE name = 'Amoxicillin 500 mg'");
      db.execute("UPDATE product SET rx_only = 1, controlled = 1 WHERE name = 'Prednisolone 5 mg'");
      final cart = const Cart().add(find('Amoxicillin 500 mg'), 1).add(find('Prednisolone 5 mg'), 1).add(find('Paracetamol 500 mg'), 1);
      expect(TillChecks(db).rxOnly(cart), ['Amoxicillin 500 mg']);
      expect(TillChecks(db).controlled(cart), ['Prednisolone 5 mg']);
    });

    test('a controlled medicine is charged only with the register filled in, and the prescription is kept with the sale', () {
      db.execute("UPDATE product SET controlled = 1 WHERE name = 'Prednisolone 5 mg'");
      final cart = const Cart().add(find('Prednisolone 5 mg'), 1);
      expect(() => sell(cart), throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('register details'))));
      final half = CartRegister(patient: 'Okello John', patientId: '', prescriber: 'Dr Nambi', rxNo: 'A12', issuedOn: today);
      expect(() => sell(cart.copyWith(register: half)),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('ID or phone'))));
      final future = const CartRegister(patient: 'Okello John', patientId: 'CM900', prescriber: 'Dr Nambi', rxNo: 'A12', issuedOn: '2026-12-20');
      expect(() => sell(cart.copyWith(register: future)), throwsA(isA<SaleRefused>()));
      final ok = CartRegister(
          patient: 'Okello John', patientId: 'CM900', prescriber: 'Dr Nambi', prescriberReg: 'UMDPC 4411', rxNo: 'A12', issuedOn: today);
      final sale = sell(cart.copyWith(register: ok));
      final r = db.select('SELECT patient, patient_id, prescriber, prescriber_reg, rx_no FROM prescription WHERE sale_id = ?', [sale.id]).single;
      expect([r['patient'], r['patient_id'], r['prescriber'], r['prescriber_reg'], r['rx_no']],
          ['Okello John', 'CM900', 'Dr Nambi', 'UMDPC 4411', 'A12']);
      expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'prescription'"), 1);
    });

    test('with the register turned off for the pharmacy, nothing is asked', () {
      db.execute("UPDATE product SET controlled = 1 WHERE name = 'Prednisolone 5 mg'");
      final off = Session(
          userId: cashier.userId, userName: cashier.userName, role: cashier.role, tillCode: cashier.tillCode, branchId: cashier.branchId,
          pharmacy: cashier.pharmacy, branch: cashier.branch, maxDiscountPct: cashier.maxDiscountPct,
          permissions: cashier.permissions, modulesOff: const {'sales.controlled'});
      final cart = const Cart().add(find('Prednisolone 5 mg'), 1);
      expect(Sales(db).complete(
          cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: off, settings: const Settings(), now: now).number, isNotEmpty);
    });
  });

  group('stock losses over the limit', () {
    late Session clerk; // may adjust stock but not approve
    late String batch;
    setUp(() {
      db.setSetting('roles.cashier', ['sell', 'stock_view', 'stock_edit', 'count']);
      clerk = Session.forUser(db, cashier.userId);
      // Amoxiclav: 12,600 a pack at cost; five packs lose 63,000
      batch = db.select('SELECT id FROM batch WHERE product_id = ? AND qty > 0 LIMIT 1', [idOf('Amoxiclav 625 mg')]).first['id']! as String;
    });

    test('a hand adjustment losing more than the limit needs a manager and their PIN', () {
      final control = StockControl(db);
      const lines = [AdjustLine('', 0)];
      expect(control.adjustNeedsApproval(clerk, 'Damaged', lines), isNull);
      final big = [AdjustLine(batch, -5)];
      expect(control.adjustNeedsApproval(clerk, 'Damaged', big), 5 * 12600);
      expect(control.adjustNeedsApproval(owner, 'Damaged', big), isNull, reason: 'the owner may approve');
      expect(control.adjustNeedsApproval(clerk, 'Expired', big), isNull, reason: 'expired stock goes by its date');
      expect(control.adjustNeedsApproval(clerk, 'Damaged', [AdjustLine(batch, -3)]), isNull, reason: '37,800 is under the limit');
      expect(() => control.adjust(clerk, reason: 'Damaged', lines: big, now: now),
          throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('a manager must approve'))));
      expect(() => control.adjust(clerk, reason: 'Damaged', lines: big, now: now, approverId: owner.userId, approverPin: '0000'),
          throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('not right'))));
      expect(control.approvers(clerk.userId).map((p) => p.name), ['Owner']);
      final n = control.adjust(clerk, reason: 'Damaged', lines: big, now: now, approverId: owner.userId, approverPin: SampleData.samplePins['Owner']);
      expect(n, isNotEmpty);
      expect(db.select("SELECT summary FROM audit_log WHERE action = 'stock_adjust'").single['summary'], contains('approved by Owner'));
      // Reports > Stock losses names who approved it, as RxPOS does.
      expect(stockLosses(db, from: dayOf(now), to: dayOf(now)).lines.single.approvedBy, 'Owner');
      db.setSetting('stock.loss_limit', 0);
      expect(control.adjustNeedsApproval(clerk, 'Damaged', big), isNull, reason: '0 turns the check off');
    });

    test('a count line losing more than the limit needs a manager too', () {
      final control = StockControl(db);
      final count = control.startCount(clerk, name: 'Shelf B1', now: now);
      final have = one('SELECT qty FROM batch WHERE id = ?', [batch]);
      control.enter(clerk, count, batch, have - 5, now: now);
      expect(control.countNeedsApproval(clerk, count), 63000);
      expect(() => control.post(clerk, count, now: now), throwsA(isA<StockRefused>()));
      expect(control.openCount(), isNotNull, reason: 'nothing posted');
      control.post(clerk, count, now: now, approverId: owner.userId, approverPin: SampleData.samplePins['Owner']);
      expect(one('SELECT qty FROM batch WHERE id = ?', [batch]), have - 5);
      expect(shillings(63000), '63,000');
    });
  });
}
