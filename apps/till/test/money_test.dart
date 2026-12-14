import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/money.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/stock_sheet.dart';
import 'package:rxpos_pro/state/cart.dart';

// The money books are worked out from the records alone. Every shilling lands in exactly one account once, the drawer's
// own copies of expenses and payments are never counted twice, and the statements add up to the accounts.
void main() {
  late AppDatabase db;
  late Money money;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    money = Money(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(int strips, PayMethod method, {int minute = 10}) {
    final cart = const Cart().add(find('Paracetamol 500 mg'), strips); // 1,000 a strip
    final total = cart.figures.total;
    return Sales(db).complete(cart: cart, tender: Tender(total, [PaymentPart(method, total, reference: 'TX1001')]), session: owner, settings: settings, now: at(minute));
  }

  int bal(String account) => money.balances()[account]!;

  test('three main accounts are always there; others are added, renamed and retired, never deleted', () {
    expect([for (final a in money.accounts()) a.name], ['Cash at hand', 'Mobile money', 'Bank']);
    final id = money.saveAccount(owner, name: 'Stanbic current', kind: 'bank', number: '9030', opening: 250000, now: now);
    expect(money.account(id).balance, 250000);
    expect(() => money.saveAccount(owner, name: 'stanbic CURRENT', kind: 'bank', now: now), throwsA(isA<MoneyRefused>()));
    expect(() => money.saveAccount(owner, id: cashAccount, name: 'Cash at hand', kind: 'cash', active: false, now: now), throwsA(isA<MoneyRefused>()));
    expect(() => money.saveAccount(owner, name: 'Second drawer', kind: 'cash', now: now), throwsA(isA<MoneyRefused>()));
    expect(() => money.saveAccount(cashier, name: 'Mine', kind: 'bank', now: now), throwsA(isA<MoneyRefused>()));
    money.saveAccount(owner, id: id, name: 'Stanbic', kind: 'bank', opening: 250000, active: false, now: now);
    expect(money.accounts().any((a) => a.id == id), isFalse);
    expect(money.accounts(withRetired: true).firstWhere((a) => a.id == id).name, 'Stanbic');
    expect(() => db.execute('DELETE FROM money_account WHERE id = ?', [id]), throwsA(anything));
  });

  test('each payment lands once, in the account for its method; credit sales land nowhere', () {
    Shifts(db).start(owner, float: 20000, now: at(1));
    sell(3, PayMethod.cash, minute: 2);
    sell(2, PayMethod.mobileMoney, minute: 3);
    sell(4, PayMethod.card, minute: 4);
    expect(bal(cashAccount), 3000);
    expect(bal(momoAccount), 2000);
    expect(bal(bankAccount), 4000);

    // a cash expense is in the drawer's own records too; the books count it once
    Expenses(db).add(owner, category: 'Transport', amount: 1500, method: 'cash', now: at(5));
    expect(bal(cashAccount), 1500);
    // cash paid in by hand is counted
    Shifts(db).cash(owner, paidIn: true, amount: 5000, reason: 'Change brought in', now: at(6));
    expect(bal(cashAccount), 6500);
    final book = money.cashBook(cashAccount, from: today, to: today);
    expect(book.opening, 0);
    expect(book.lines.map((l) => l.entry.kind), ['Sales', 'Expenses', 'Till cash']);
    expect(book.lines.last.balance, 6500);
    expect(book.closing, bal(cashAccount));
    expect(money.cashBookCsv(book), contains('Opening balance'));
  });

  test('an expense can name the bank it came from; a retired category takes no more', () {
    final stanbic = money.saveAccount(owner, name: 'Stanbic', kind: 'bank', opening: 100000, now: now);
    Expenses(db).add(owner, category: 'rent', amount: 60000, method: 'bank', accountId: stanbic, now: at(2));
    expect(money.account(stanbic).balance, 40000);
    expect(bal(bankAccount), 0);
    expect(db.select('SELECT category FROM expense').single['category'], 'Rent', reason: 'kept as the category is spelt');
    expect(() => Expenses(db).add(owner, category: 'Rent', amount: 100, method: 'mobile_money', accountId: stanbic, now: at(3)),
        throwsA(isA<StockRefused>()), reason: 'a bank account does not take mobile money');

    final cat = money.categories().firstWhere((c) => c.name == 'Meals');
    money.saveCategory(owner, id: cat.id, name: 'Meals', active: false, now: at(4));
    expect(() => Expenses(db).add(owner, category: 'Meals', amount: 100, method: 'bank', now: at(5)), throwsA(isA<StockRefused>()));
    final salaries = money.categories().firstWhere((c) => c.name == 'Salaries');
    expect(() => money.saveCategory(owner, id: salaries.id, name: 'Salaries', active: false, now: at(6)), throwsA(isA<MoneyRefused>()));
    money.saveCategory(owner, name: 'Security', now: at(7));
    expect(money.categoryName('SECURITY'), 'Security');
    expect(money.categories().firstWhere((c) => c.name == 'Rent').spent, 60000);
  });

  test('a deposit moves cash from the drawer to the bank and changes nothing in total', () {
    Shifts(db).start(owner, float: 0, now: at(1));
    sell(10, PayMethod.cash, minute: 2);
    expect(() => money.move(owner, kind: 'deposit', from: cashAccount, to: bankAccount, amount: 10001, now: at(3)), throwsA(isA<MoneyRefused>()),
        reason: 'more than the drawer should hold');
    final before = money.totalCash();
    final number = money.move(owner, kind: 'deposit', from: cashAccount, to: bankAccount, amount: 8000, reference: 'Slip 44', now: at(3));
    expect(number, endsWith('BK000001'));
    expect(bal(cashAccount), 2000);
    expect(bal(bankAccount), 8000);
    expect(money.totalCash(), before);
    final shift = Shifts(db).openOn(owner.tillCode)!;
    expect(expectedCashIn(db, shift.id), 2000, reason: 'the cash-up expects the deposited cash gone');
    money.move(owner, kind: 'withdrawal', from: bankAccount, to: cashAccount, amount: 3000, now: at(4));
    expect(bal(cashAccount), 5000);
    expect(money.moves(from: today, to: today), hasLength(2));
    expect(() => db.execute('UPDATE bank_move SET amount = 1'), throwsA(anything));
    expect(() => money.move(cashier, kind: 'deposit', from: cashAccount, to: bankAccount, amount: 1, now: at(5)), throwsA(isA<MoneyRefused>()));
  });

  test('moving cash needs an open shift; a closed day takes nothing', () {
    expect(() => money.move(owner, kind: 'deposit', from: cashAccount, to: bankAccount, amount: 100, now: at(1)), throwsA(isA<MoneyRefused>()));
    db.execute('INSERT INTO day_close (day, closed_at, user_id) SELECT ?, 0, id FROM app_user LIMIT 1', [today]);
    expect(() => money.move(owner, kind: 'transfer', from: bankAccount, to: momoAccount, amount: 100, now: at(2)), throwsA(isA<MoneyRefused>()));
  });

  test('a loan comes in, is repaid with its flat interest, and never beyond what is owed', () {
    expect(loanTotal(1000000, 1250), 1125000);
    final number = money.takeLoan(owner, lender: 'Centenary Bank', amount: 1000000, interestBp: 1000, dueDay: '2027-06-30', accountId: bankAccount, now: at(1));
    expect(number, endsWith('LN000001'));
    expect(bal(bankAccount), 1000000);
    final loan = money.loans().single;
    expect(loan.total, 1100000);
    money.repay(owner, loan.id, amount: 600000, accountId: bankAccount, now: at(2));
    expect(money.loans().single.balance, 500000);
    expect(() => money.repay(owner, loan.id, amount: 500001, accountId: bankAccount, now: at(3)), throwsA(isA<MoneyRefused>()));
    expect(bal(bankAccount), 400000);
    expect(() => money.takeLoan(owner, lender: '', amount: 1, accountId: bankAccount, now: at(4)), throwsA(isA<MoneyRefused>()));
    expect(() => money.takeLoan(owner, lender: 'X', amount: 100, accountId: cashAccount, now: at(4)), throwsA(isA<MoneyRefused>()),
        reason: 'cash into the drawer needs an open shift');

    final sheet = money.balanceSheet(today);
    expect(sheet.liabilities.firstWhere((l) => l.label == 'Loans still to repay').amount, 500000);
    final flow = money.cashFlow(from: today, to: today);
    expect(flow.borrowing.map((l) => l.amount), [1000000, -600000]);
  });

  test('debtors and creditors: credit sales show who owes, largest first, and a payment brings it down', () {
    Shifts(db).start(owner, float: 0, now: at(1));
    final customers = Customers(db);
    final grace = customers.save(owner, name: 'Grace Nansubuga', phone: '0772000111', creditLimit: 100000, now: at(2));
    final paul = customers.save(owner, name: 'Paul Okello', creditLimit: 100000, now: at(2));
    void owe(String id, String name, int strips, int minute) {
      final cart = const Cart().add(find('Paracetamol 500 mg'), strips).copyWith(customer: Customer(id, name));
      final total = cart.figures.total;
      Sales(db).complete(cart: cart, tender: Tender(total, [PaymentPart(PayMethod.credit, total)]), session: owner, settings: settings, now: at(minute));
    }

    owe(grace, 'Grace Nansubuga', 3, 3);
    owe(paul, 'Paul Okello', 5, 4);
    var debts = [for (final d in money.debts()) if (d.kind == 'customer') d];
    expect([for (final d in debts) (d.name, d.amount)], [('Paul Okello', 5000), ('Grace Nansubuga', 3000)]);
    expect(debts.last.phone, '0772000111');
    customers.pay(owner, customerId: paul, amount: 5000, method: 'cash', now: at(5));
    debts = [for (final d in money.debts()) if (d.kind == 'customer') d];
    expect([for (final d in debts) d.id], [grace], reason: 'Paul has paid in full');
    expect(money.debtsCsv(debts), contains('Grace Nansubuga,customer,0772000111,3000,'));
  });

  test('the balance sheet balances, and its stock is the stock sheet\'s closing stock', () {
    Shifts(db).start(owner, float: 0, now: at(1));
    sell(5, PayMethod.cash, minute: 2);
    final sheet = money.balanceSheet(today);
    expect(sheet.assets.firstWhere((l) => l.label == 'Stock at cost').amount, StockSheet(db).closingOn(today));
    expect(sheet.assets.firstWhere((l) => l.label == 'Cash at hand').amount, 5000);
    expect(sheet.equity, sheet.totalAssets - sheet.totalLiabilities);
    expect(sheet.expiredStock, greaterThan(0), reason: 'the sample prednisolone batch has expired');
  });

  test('the cash flow runs from the cash at the start to the cash at the end', () {
    Shifts(db).start(owner, float: 0, now: at(1));
    sell(5, PayMethod.cash, minute: 2);
    sell(2, PayMethod.mobileMoney, minute: 3);
    Expenses(db).add(owner, category: 'Transport', amount: 1200, method: 'mobile_money', now: at(4));
    money.move(owner, kind: 'deposit', from: cashAccount, to: bankAccount, amount: 4000, now: at(5));
    final tomorrow = dayOf(now.add(const Duration(days: 1)));
    final flow = money.cashFlow(from: today, to: tomorrow);
    expect(flow.opening, 0);
    expect(flow.closing, money.totalCash(asOf: tomorrow));
    expect(flow.running.firstWhere((l) => l.label == 'Sales received').amount, 7000);
    expect(flow.running.firstWhere((l) => l.label == 'Expenses and pay').amount, -1200);
    expect(flow.running.any((l) => l.label.contains('Deposit')), isFalse, reason: 'moving money between accounts is not a flow');
    final later = money.cashFlow(from: tomorrow, to: tomorrow);
    expect(later.opening, flow.closing);
    expect(dayBefore('2027-03-01'), '2027-02-28');
  });
}
