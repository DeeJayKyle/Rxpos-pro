import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Customers customers;
  late Expenses expenses;
  late Prescriptions rx;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    customers = Customers(db);
    expenses = Expenses(db);
    rx = Prescriptions(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  int one(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;
  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  Customer customer(String name) =>
      Customer(db.select('SELECT id FROM customer WHERE name = ?', [name]).first['id']! as String, name);
  SavedSale onCredit(Customer c, int strips, {int minute = 10, int cash = 0}) {
    final cart = const Cart().add(find('Paracetamol 500 mg'), strips).copyWith(customer: c); // 1,000 a strip
    final total = cart.figures.total;
    return Sales(db).complete(
        cart: cart,
        tender: Tender(total, [if (cash > 0) PaymentPart(PayMethod.cash, cash), PaymentPart(PayMethod.credit, total - cash)]),
        session: cashier,
        settings: settings,
        now: at(minute));
  }

  group('customer credit', () {
    test('what a customer owes follows credit sales, credit returns and payments', () {
      final c = customer('Nakato Grace');
      final sale = onCredit(c, 10);
      expect(customers.owed(c.id), 10000);
      final line = SaleForReturn.load(db, sale.id)!.lines.single;
      Returns(db).save(saleId: sale.id, qty: {line.saleLineId: 2}, reason: 'Customer returned it', session: owner, settings: settings, now: at(20));
      expect(customers.owed(c.id), 8000, reason: 'a return of a credit sale takes the debt down');
      customers.pay(owner, customerId: c.id, amount: 3000, method: 'mobile_money', now: at(30));
      expect(customers.owed(c.id), 5000);
      final st = customers.statement(c.id);
      expect(st.map((l) => l.balance).toList(), [10000, 8000, 5000]);
      expect(st.last.what, 'Paid by mobile money');
      expect(customers.totalOwed(), 5000);
    });

    test('a customer cannot pay more than they owe, here or in the database', () {
      final c = customer('Okello James');
      onCredit(c, 4);
      expect(() => customers.pay(owner, customerId: c.id, amount: 4001, method: 'bank', now: at(20)), throwsA(isA<BackOfficeRefused>()));
      expect(() => customers.pay(owner, customerId: c.id, amount: 0, method: 'bank', now: at(20)), throwsA(isA<BackOfficeRefused>()));
      expect(
          () => db.execute(
              'INSERT INTO customer_payment (id, number, customer_id, amount, method, reference, at, day, user_id, note) '
              "VALUES ('x', 'W1-CP-999', ?, 5000, 'bank', '', ?, ?, ?, '')",
              [c.id, at(21).millisecondsSinceEpoch, today, owner.userId]),
          throwsA(anything));
      expect(customers.owed(c.id), 4000);
    });

    test('a sale on credit past the credit limit is refused before anything is saved', () {
      final c = customer('City Clinic');
      customers.save(owner, id: c.id, name: 'City Clinic', creditLimit: 15000, now: now);
      onCredit(c, 10);
      final salesBefore = one('SELECT COUNT(*) FROM sale');
      final stockBefore = one('SELECT SUM(qty) FROM batch');
      expect(() => onCredit(c, 6, minute: 11), throwsA(isA<SaleRefused>()));
      expect(one('SELECT COUNT(*) FROM sale'), salesBefore);
      expect(one('SELECT SUM(qty) FROM batch'), stockBefore);
      // Part cash, so only 5,000 goes on credit: that fits.
      onCredit(c, 6, minute: 12, cash: 1000);
      expect(customers.owed(c.id), 15000);
      expect(one("SELECT COUNT(*) FROM audit_log WHERE action = 'credit_limit'"), 1);
    });

    test('credit paid in cash goes into the drawer', () {
      final s = Shifts(db).start(cashier, float: 20000, now: now);
      final c = customer('Nakato Grace');
      onCredit(c, 5);
      customers.pay(cashier, customerId: c.id, amount: 5000, method: 'cash', now: at(20));
      expect(expectedCashIn(db, s.id), 25000);
      expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'customer_payment'"), 1);
    });

    test('customer details are checked', () {
      expect(() => customers.save(owner, name: 'A', now: now), throwsA(isA<BackOfficeRefused>()));
      expect(() => customers.save(owner, name: 'Bad Phone', phone: '12', now: now), throwsA(isA<BackOfficeRefused>()));
      expect(() => customers.save(owner, name: 'Minus', creditLimit: -1, now: now), throwsA(isA<BackOfficeRefused>()));
      customers.save(owner, name: 'Mukasa Peter', phone: '0772 123 456', now: now);
      expect(() => customers.save(owner, name: 'Other', phone: '0772123456', now: now), throwsA(isA<BackOfficeRefused>()),
          reason: 'phone already used');
      expect(customers.list(query: 'mukasa').single.phone, '0772123456');
    });
  });

  group('expenses', () {
    test('a cash expense leaves the drawer of the open shift', () {
      final s = Shifts(db).start(owner, float: 30000, now: now);
      final number = expenses.add(owner, category: expenseCategories.first, amount: 12000, method: 'cash', payee: 'UMEME', now: at(5));
      expect(number, contains('EX'));
      expect(expectedCashIn(db, s.id), 18000);
      expect(() => expenses.add(owner, category: expenseCategories.first, amount: 18001, method: 'cash', now: at(6)),
          throwsA(isA<BackOfficeRefused>()), reason: 'more than the drawer holds');
      expenses.add(owner, category: expenseCategories.first, amount: 50000, method: 'bank', now: at(7));
      expect(expectedCashIn(db, s.id), 18000, reason: 'a bank payment does not touch the drawer');
      expect(expenses.byCategory(from: today, to: today)[expenseCategories.first], 62000);
      expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'expense'"), 2);
    });

    test('expenses are checked and need the money permission', () {
      expect(() => expenses.add(cashier, category: expenseCategories.first, amount: 100, method: 'bank', now: now),
          throwsA(isA<BackOfficeRefused>()));
      expect(() => expenses.add(owner, category: 'Lunch', amount: 100, method: 'bank', now: now), throwsA(isA<BackOfficeRefused>()));
      expect(() => expenses.add(owner, category: 'Other', amount: 100, method: 'bank', now: now), throwsA(isA<BackOfficeRefused>()),
          reason: 'Other needs a note');
      expect(() => expenses.add(owner, category: expenseCategories.first, amount: 100, method: 'cash', now: now),
          throwsA(isA<BackOfficeRefused>()), reason: 'no open shift');
      expect(one('SELECT COUNT(*) FROM expense'), 0);
    });

    test('a saved expense cannot be changed', () {
      expenses.add(owner, category: expenseCategories.first, amount: 100, method: 'bank', now: now);
      expect(() => db.execute('UPDATE expense SET amount = 1'), throwsA(anything));
      expect(() => db.execute('DELETE FROM expense'), throwsA(anything));
    });
  });

  group('prescriptions', () {
    late String amox;
    setUp(() {
      amox = db.select("SELECT id FROM product WHERE name = 'Amoxicillin 500 mg'").first['id']! as String;
      db.execute('UPDATE product SET rx_only = 1 WHERE id = ?', [amox]);
    });

    SavedSale sellAmox(int strips, int minute, {CartRegister? register}) {
      final cart = const Cart().add(find('Amoxicillin 500 mg'), strips).copyWith(register: register);
      return Sales(db).complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: cashier,
          settings: settings,
          now: at(minute));
    }

    test('a sale of a prescription medicine is listed until its prescription is recorded', () {
      final sale = sellAmox(2, 10);
      expect(rx.missing().map((m) => m.$1), contains(sale.id));
      rx.add(cashier, saleId: sale.id, patient: 'Achieng Mary', prescriber: 'Dr Ssali', issuedOn: today, now: at(11));
      expect(rx.missing().map((m) => m.$1), isNot(contains(sale.id)));
      expect(() => rx.add(cashier, saleId: sale.id, patient: 'Achieng Mary', prescriber: 'Dr Ssali', issuedOn: today, now: at(12)),
          throwsA(isA<BackOfficeRefused>()), reason: 'one per sale');
      expect(() => rx.add(cashier, saleId: sellAmox(1, 13).id, patient: 'X Y', prescriber: 'Dr Z', issuedOn: '2026-12-20', now: at(14)),
          throwsA(isA<BackOfficeRefused>()), reason: 'dated in the future');
      expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'prescription'"), 1);
    });

    test('the controlled-drug register runs a balance per medicine with the prescriber', () {
      db.execute('UPDATE product SET controlled = 1 WHERE id = ?', [amox]);
      expect(() => sellAmox(3, 9), throwsA(isA<SaleRefused>()), reason: 'the register details come before the sale');
      final sale = sellAmox(3, 10,
          register: CartRegister(patient: 'Achieng Mary', patientId: '0772000111', prescriber: 'Dr Ssali', rxNo: 'RX-88', issuedOn: today));
      expect(rx.missing().map((m) => m.$1), isNot(contains(sale.id)), reason: 'recorded with the sale');
      final lines = rx.register(from: today, to: today);
      expect(lines, isNotEmpty);
      final sold = lines.where((l) => l.kind == 'sale').single;
      expect(sold.qty, -3);
      expect(sold.prescriber, 'Dr Ssali');
      expect(sold.balance, 124 - 3, reason: 'opening 24 + 100, less 3');
      expect(lines.every((l) => l.medicine == 'Amoxicillin 500 mg'), isTrue);
    });
  });

  test('a user change is sent to the cloud without the PIN lock counters', () {
    final before = one("SELECT COUNT(*) FROM change_record WHERE entity = 'user'");
    People(db).setPin(cashier.userId, '9753', byUserId: owner.userId, now: at(1));
    final rows = db.select("SELECT payload FROM change_record WHERE entity = 'user' ORDER BY at DESC LIMIT 1");
    expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'user'"), before + 1);
    expect(rows.first['payload'], isNot(contains('pin_failures')));
    expect(rows.first['payload'], isNot(contains('locked_until')));
  });

  test('a shared setting is sent to the cloud, a till-only one is not', () {
    db.setSetting('receipt.footer', 'Get well soon');
    db.setSetting('printer.name', 'EPSON');
    final keys = db.select("SELECT payload FROM change_record WHERE entity = 'setting'").map((r) => r['payload']! as String).toList();
    expect(keys.any((p) => p.contains('receipt.footer')), isTrue);
    expect(keys.any((p) => p.contains('printer.name')), isFalse);
  });

  test('stock refusals and back-office refusals read the same to the person', () {
    expect(BackOfficeRefused('x'), isA<StockRefused>());
  });
}
