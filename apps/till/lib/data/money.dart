import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'insurers.dart' show insurerOwedSql;
import 'sales.dart';
import 'stock.dart' show Purchasing, StockRefused, expectedCashIn;
import 'stock_sheet.dart';

/// The money books: expense categories, the accounts money sits in, deposits and withdrawals, loans, the cash book,
/// debtors and creditors, the balance sheet and the cash flow. Every figure is worked out from the saved records, so
/// the books always agree with the sales, deliveries and payments behind them.
class MoneyRefused extends StockRefused {
  MoneyRefused(super.message);
}

const cashAccount = 'acct-cash';
const momoAccount = 'acct-momo';
const bankAccount = 'acct-bank';

/// The account a payment goes to when it names none: cash at hand, mobile money, or the bank for card and bank.
String accountForMethod(String method) => switch (method) {
      'cash' => cashAccount,
      'mobile_money' => momoAccount,
      _ => bankAccount,
    };

String _acct(String methodColumn, [String? accountColumn]) {
  final byMethod = "CASE $methodColumn WHEN 'cash' THEN '$cashAccount' WHEN 'mobile_money' THEN '$momoAccount' WHEN '' THEN '$cashAccount' "
      "ELSE '$bankAccount' END";
  return accountColumn == null ? byMethod : 'COALESCE($accountColumn, $byMethod)';
}

const accountKinds = {'cash': 'Cash', 'mobile_money': 'Mobile money', 'bank': 'Bank'};

class CategoryRow {
  const CategoryRow(this.id, this.name, this.active, this.spent);
  final String id;
  final String name;
  final bool active;
  final int spent; // all time
}

class AccountRow {
  const AccountRow(this.id, this.name, this.kind, this.number, this.bankBranch, this.opening, this.active, this.balance);
  final String id;
  final String name;
  final String kind;
  final String number;
  final String bankBranch;
  final int opening;
  final bool active;
  final int balance;
  bool get main => id == cashAccount || id == momoAccount || id == bankAccount;
}

/// One line of the cash book: money into or out of one account.
class LedgerEntry {
  const LedgerEntry(this.day, this.at, this.description, this.kind, this.moneyIn, this.moneyOut, this.account);
  final String day;
  final int at;
  final String description;
  final String kind;
  final int moneyIn;
  final int moneyOut;
  final String account;
}

class BookLine {
  const BookLine(this.entry, this.balance);
  final LedgerEntry entry;
  final int balance;
}

class CashBook {
  const CashBook(this.account, this.opening, this.lines, this.moneyIn, this.moneyOut);
  final AccountRow account;
  final int opening;
  final List<BookLine> lines;
  final int moneyIn;
  final int moneyOut;
  int get closing => opening + moneyIn - moneyOut;
}

class BankMoveRow {
  const BankMoveRow(this.id, this.number, this.kind, this.fromName, this.toName, this.amount, this.reference, this.day, this.user,
      this.note);
  final String id;
  final String number;
  final String kind;
  final String fromName;
  final String toName;
  final int amount;
  final String reference;
  final String day;
  final String user;
  final String note;
}

class LoanRow {
  const LoanRow(this.id, this.number, this.lender, this.amount, this.interestBp, this.day, this.dueDay, this.accountName,
      this.purpose, this.repaid);
  final String id;
  final String number;
  final String lender;
  final int amount;
  final int interestBp;
  final String day;
  final String? dueDay;
  final String accountName;
  final String purpose;
  final int repaid;
  int get total => loanTotal(amount, interestBp);
  int get balance => total - repaid;
}

/// What a loan costs in all: the amount and its flat interest, rounded to the shilling.
int loanTotal(int amount, int interestBp) => amount + (amount * interestBp + 5000) ~/ 10000;

/// A payment on a balance: from a customer or an insurer (received), or to a supplier (paid).
class BalancePayment {
  const BalancePayment(this.number, this.at, this.name, this.kind, this.method, this.note, this.amount);
  final String number;
  final DateTime at;
  final String name;
  final String kind; // customer, insurer or supplier
  final String method;
  final String note;
  final int amount;
}

/// Someone the pharmacy is owed by or owes. amount > 0: they owe the pharmacy. amount < 0: the pharmacy owes them.
class DebtRow {
  const DebtRow(this.id, this.name, this.kind, this.phone, this.amount);
  final String id;
  final String name;
  final String kind; // customer, insurer or supplier
  final String phone;
  final int amount;
}

class StatementLine {
  const StatementLine(this.label, this.amount);
  final String label;
  final int amount;
}

class BalanceSheet {
  const BalanceSheet(this.day, this.assets, this.liabilities, this.expiredStock);
  final String day;
  final List<StatementLine> assets;
  final List<StatementLine> liabilities;
  final int expiredStock; // at cost, not counted as an asset
  int get totalAssets => assets.fold(0, (a, l) => a + l.amount);
  int get totalLiabilities => liabilities.fold(0, (a, l) => a + l.amount);
  int get equity => totalAssets - totalLiabilities;
}

class CashFlow {
  const CashFlow(this.from, this.to, this.opening, this.running, this.borrowing);
  final String from;
  final String to;
  final int opening;
  final List<StatementLine> running;
  final List<StatementLine> borrowing;
  int get netRunning => running.fold(0, (a, l) => a + l.amount);
  int get netBorrowing => borrowing.fold(0, (a, l) => a + l.amount);
  int get closing => opening + netRunning + netBorrowing;
}

class Money {
  Money(this.db);
  final AppDatabase db;

  // -------------------------------------------------------------------------------------------------------------------
  // Expense categories

  List<CategoryRow> categories({bool withRetired = false}) => [
        for (final r in db.select('''
          SELECT c.id, c.name, c.active, (SELECT COALESCE(SUM(amount), 0) FROM expense e WHERE e.category = c.name COLLATE NOCASE) AS spent
          FROM expense_category c WHERE ? OR c.active = 1 ORDER BY c.name COLLATE NOCASE''', [withRetired ? 1 : 0]))
          CategoryRow(r['id']! as String, r['name']! as String, r['active'] == 1, r['spent']! as int),
      ];

  /// The category's name as saved, or null when there is no active category of that name.
  String? categoryName(String name) {
    final r = db.select('SELECT name FROM expense_category WHERE name = ? COLLATE NOCASE AND active = 1', [name.trim()]);
    return r.isEmpty ? null : r.first['name']! as String;
  }

  /// Adds a category, or renames or retires one. Expenses already saved keep the name they had.
  String saveCategory(Session session, {String? id, required String name, bool active = true, DateTime? now}) {
    if (!session.can('money')) throw MoneyRefused('Your role may not change expense categories');
    final n = name.trim();
    if (n.isEmpty) throw MoneyRefused('Name the category');
    if (n.length > 40) throw MoneyRefused('Keep the name to 40 characters');
    final t = now ?? DateTime.now();
    final clash = db.select('SELECT id FROM expense_category WHERE name = ? COLLATE NOCASE AND id <> ?', [n, id ?? '']);
    if (clash.isNotEmpty) throw MoneyRefused('There is already a category called $n');
    if (id != null && !active && db.select("SELECT 1 FROM expense_category WHERE id = ? AND id IN ('cat-salaries', 'cat-other')", [id]).isNotEmpty) {
      throw MoneyRefused('Salaries and Other always stay');
    }
    return db.transaction(() {
      final key = id ?? newId();
      if (id == null) {
        db.execute('INSERT INTO expense_category (id, name, active, updated_at) VALUES (?, ?, ?, ?)', [key, n, active ? 1 : 0, t.millisecondsSinceEpoch]);
      } else {
        final old = db.select('SELECT name FROM expense_category WHERE id = ?', [id]);
        if (old.isEmpty) throw MoneyRefused('That category is gone');
        if (const ['cat-salaries', 'cat-other'].contains(id) && old.first['name'] != n) throw MoneyRefused('Salaries and Other keep their names');
        db.execute('UPDATE expense_category SET name = ?, active = ?, updated_at = ? WHERE id = ?', [n, active ? 1 : 0, t.millisecondsSinceEpoch, id]);
      }
      recordChange(db, t, session.tillCode, 'expense_category', key, {'id': key, 'name': n, 'active': active, 'updatedAt': t.millisecondsSinceEpoch});
      audit(db, userId: session.userId, action: 'expense_category', entity: 'expense_category', entityId: key, now: t,
          summary: id == null ? 'Added expense category $n' : (active ? 'Changed expense category $n' : 'Retired expense category $n'));
      return key;
    });
  }

  /// Every payment on a balance, newest first: received from customers and insurers ([received]), or paid to suppliers.
  List<BalancePayment> paymentHistory({required bool received, int limit = 2000}) {
    final sql = received
        ? '''SELECT p.number, p.at, c.name, 'customer' AS kind, p.method, p.note, p.amount FROM customer_payment p JOIN customer c ON c.id = p.customer_id
             UNION ALL
             SELECT p.number, p.at, i.name, 'insurer', p.method, p.note, p.amount FROM insurer_payment p JOIN insurer i ON i.id = p.insurer_id'''
        : '''SELECT p.number, p.at, s.name, 'supplier' AS kind, p.method, p.note, p.amount FROM supplier_payment p JOIN supplier s ON s.id = p.supplier_id''';
    return [
      for (final r in db.select('SELECT * FROM ($sql) ORDER BY at DESC LIMIT ?', [limit]))
        BalancePayment(r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['name']! as String,
            r['kind']! as String, r['method']! as String, r['note']! as String, r['amount']! as int),
    ];
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Accounts

  List<AccountRow> accounts({bool withRetired = false, String? asOf}) {
    final bal = balances(asOf: asOf);
    return [
      for (final r in db.select('SELECT * FROM money_account WHERE ? OR active = 1 '
          "ORDER BY CASE id WHEN '$cashAccount' THEN 0 WHEN '$momoAccount' THEN 1 WHEN '$bankAccount' THEN 2 ELSE 3 END, name COLLATE NOCASE",
          [withRetired ? 1 : 0]))
        AccountRow(r['id']! as String, r['name']! as String, r['kind']! as String, r['number']! as String, r['bank_branch']! as String,
            r['opening']! as int, r['active'] == 1, bal[r['id']] ?? r['opening']! as int),
    ];
  }

  AccountRow account(String id) => accounts(withRetired: true).firstWhere((a) => a.id == id, orElse: () => throw MoneyRefused('That account is gone'));

  /// Adds or changes an account. The three main accounts can be renamed but never retired.
  String saveAccount(Session session,
      {String? id, required String name, required String kind, String number = '', String bankBranch = '', int opening = 0, bool active = true,
      DateTime? now}) {
    if (!session.can('money')) throw MoneyRefused('Your role may not change accounts');
    final n = name.trim();
    if (n.isEmpty) throw MoneyRefused('Name the account');
    if (n.length > 60) throw MoneyRefused('Keep the name to 60 characters');
    if (!accountKinds.containsKey(kind)) throw MoneyRefused('Say what kind of account it is');
    if (kind == 'cash' && id != cashAccount) throw MoneyRefused('Cash at hand is the one cash account');
    if (number.trim().length > 40 || bankBranch.trim().length > 60) throw MoneyRefused('Keep the number and branch short');
    final t = now ?? DateTime.now();
    if (db.select('SELECT 1 FROM money_account WHERE name = ? COLLATE NOCASE AND id <> ?', [n, id ?? '']).isNotEmpty) {
      throw MoneyRefused('There is already an account called $n');
    }
    return db.transaction(() {
      final key = id ?? newId();
      if (id == null) {
        db.execute('INSERT INTO money_account (id, name, kind, number, bank_branch, opening, active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [key, n, kind, number.trim(), bankBranch.trim(), opening, active ? 1 : 0, t.millisecondsSinceEpoch]);
      } else {
        final old = db.select('SELECT kind FROM money_account WHERE id = ?', [id]);
        if (old.isEmpty) throw MoneyRefused('That account is gone');
        if (const [cashAccount, momoAccount, bankAccount].contains(id) && (!active || old.first['kind'] != kind)) {
          throw MoneyRefused('The three main accounts always stay as they are');
        }
        db.execute('UPDATE money_account SET name = ?, kind = ?, number = ?, bank_branch = ?, opening = ?, active = ?, updated_at = ? WHERE id = ?',
            [n, kind, number.trim(), bankBranch.trim(), opening, active ? 1 : 0, t.millisecondsSinceEpoch, id]);
      }
      recordChange(db, t, session.tillCode, 'money_account', key, {
        'id': key, 'name': n, 'kind': kind, 'number': number.trim(), 'bankBranch': bankBranch.trim(), 'opening': opening, 'active': active,
        'updatedAt': t.millisecondsSinceEpoch,
      });
      audit(db, userId: session.userId, action: 'money_account', entity: 'money_account', entityId: key, now: t,
          summary: '${id == null ? 'Added' : 'Changed'} account $n, opening UGX ${shillings(opening)}');
      return key;
    });
  }

  /// The account a payment by [method] goes to: the one named, if it is active and of the right kind, else the default.
  String resolveAccount(String method, String? accountId) {
    if (accountId == null || accountId.isEmpty) return accountForMethod(method);
    final r = db.select('SELECT kind, active FROM money_account WHERE id = ?', [accountId]);
    if (r.isEmpty || r.first['active'] != 1) throw MoneyRefused('Pick an account that is in use');
    final kind = r.first['kind']! as String;
    final fits = switch (method) { 'cash' => kind == 'cash', 'mobile_money' => kind == 'mobile_money', _ => kind == 'bank' };
    if (!fits) throw MoneyRefused('That account does not take ${method == 'mobile_money' ? 'mobile money' : method}');
    return accountId;
  }

  // -------------------------------------------------------------------------------------------------------------------
  // The ledger: every shilling into or out of an account, from the records that moved it
  // (and the takings of the pharmacy's other tills, from the cloud: migration 042)

  static final _ledgerSql = '''
    SELECT s.day, s.at, 'Sale ' || s.number || COALESCE(' · ' || c.name, '') AS what, 'Sales' AS kind, p.amount AS i, 0 AS o,
           ${_acct('p.method')} AS account
      FROM payment p JOIN sale s ON s.id = p.sale_id LEFT JOIN customer c ON c.id = s.customer_id WHERE p.method <> 'credit'
    UNION ALL
    SELECT r.day, r.at, 'Return ' || r.number || ' of ' || s.number, 'Refunds', 0, rp.amount, ${_acct('rp.method')}
      FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id JOIN sale s ON s.id = r.sale_id WHERE rp.method <> 'credit'
    UNION ALL
    SELECT x.day, x.at, x.what, x.kind, x.i, x.o, x.account FROM rxpos_takings x
      WHERE NOT EXISTS (SELECT 1 FROM sale WHERE id = x.sale_id) AND NOT EXISTS (SELECT 1 FROM sale_return WHERE id = x.sale_id)
    UNION ALL
    SELECT x.day, x.at, 'Payment from ' || c.name || ' (' || x.number || ')', 'Customers paid', x.amount, 0, ${_acct('x.method', 'x.account_id')}
      FROM customer_payment x JOIN customer c ON c.id = x.customer_id
    UNION ALL
    SELECT x.day, x.at, 'Payment from ' || i.name || ' (' || x.number || ')', 'Insurers paid', x.amount, 0, ${_acct('x.method', 'x.account_id')}
      FROM insurer_payment x JOIN insurer i ON i.id = x.insurer_id
    UNION ALL
    SELECT x.day, x.at, 'Delivery ' || x.number || ' · ' || s.name, 'Deliveries', 0, x.paid, ${_acct('x.paid_with')}
      FROM purchase x JOIN supplier s ON s.id = x.supplier_id WHERE x.paid > 0
    UNION ALL
    SELECT x.day, x.at, 'Payment to ' || s.name || ' (' || x.number || ')', 'Supplier payments', 0, x.amount, ${_acct('x.method', 'x.account_id')}
      FROM supplier_payment x JOIN supplier s ON s.id = x.supplier_id
    UNION ALL
    SELECT x.day, x.at, 'Refund from ' || s.name || ' for return ' || x.number, 'Supplier refunds', x.total, 0, ${_acct('x.refund_method')}
      FROM supplier_return x JOIN supplier s ON s.id = x.supplier_id WHERE x.settled = 'refund' AND x.total > 0
    UNION ALL
    SELECT x.day, x.at, x.category || CASE WHEN x.payee = '' THEN '' ELSE ': ' || x.payee END || ' (' || x.number || ')', 'Expenses', 0, x.amount,
           ${_acct('x.method', 'x.account_id')}
      FROM expense x
    UNION ALL
    SELECT m.day, m.at, CASE m.kind WHEN 'paid_in' THEN 'Cash paid into the till: ' ELSE 'Cash paid out of the till: ' END || m.reason || ' (' || u.name || ')',
           'Till cash', CASE m.kind WHEN 'paid_in' THEN m.amount ELSE 0 END, CASE m.kind WHEN 'paid_out' THEN m.amount ELSE 0 END, '$cashAccount'
      FROM cash_movement m JOIN app_user u ON u.id = m.user_id WHERE m.by_hand = 1
    UNION ALL
    SELECT x.day, x.at, 'Loan from ' || x.lender || ' (' || x.number || ')', 'Loans', x.amount, 0, x.account_id FROM loan x
    UNION ALL
    SELECT x.day, x.at, 'Loan repayment to ' || l.lender || ' (' || x.number || ')', 'Loan repayments', 0, x.amount, x.account_id
      FROM loan_payment x JOIN loan l ON l.id = x.loan_id
    UNION ALL
    SELECT x.day, x.at, CASE x.kind WHEN 'deposit' THEN 'Deposit to ' WHEN 'withdrawal' THEN 'Withdrawal to ' ELSE 'Transfer to ' END || a.name
           || ' (' || x.number || ')', 'Banking', 0, x.amount, x.from_account
      FROM bank_move x JOIN money_account a ON a.id = x.to_account
    UNION ALL
    SELECT x.day, x.at, CASE x.kind WHEN 'deposit' THEN 'Deposit from ' WHEN 'withdrawal' THEN 'Withdrawal from ' ELSE 'Transfer from ' END || a.name
           || ' (' || x.number || ')', 'Banking', x.amount, 0, x.to_account
      FROM bank_move x JOIN money_account a ON a.id = x.from_account''';

  /// Ledger entries, oldest first, for one account or all, up to and including [to].
  List<LedgerEntry> ledger({String? account, String? from, String? to}) => [
        for (final r in db.select('''
          SELECT * FROM ($_ledgerSql) WHERE (?1 IS NULL OR account = ?1) AND (?2 IS NULL OR day >= ?2) AND (?3 IS NULL OR day <= ?3)
          ORDER BY day, at''', [account, from, to]))
          LedgerEntry(r['day']! as String, r['at']! as int, r['what']! as String, r['kind']! as String, r['i']! as int, r['o']! as int,
              r['account']! as String),
      ];

  /// Each account's balance: its opening plus everything in less everything out, up to and including [asOf].
  Map<String, int> balances({String? asOf}) {
    final out = {for (final r in db.select('SELECT id, opening FROM money_account')) r['id']! as String: r['opening']! as int};
    for (final r in db.select('SELECT account, SUM(i) - SUM(o) AS net FROM ($_ledgerSql) WHERE (?1 IS NULL OR day <= ?1) GROUP BY account', [asOf])) {
      final a = r['account']! as String;
      out[a] = (out[a] ?? 0) + (r['net']! as int);
    }
    return out;
  }

  int totalCash({String? asOf}) => balances(asOf: asOf).values.fold(0, (a, b) => a + b);

  CashBook cashBook(String accountId, {required String from, required String to}) {
    final acct = account(accountId);
    final before = balances(asOf: dayBefore(from))[accountId] ?? acct.opening;
    var running = before;
    var ins = 0, outs = 0;
    final lines = <BookLine>[];
    for (final e in ledger(account: accountId, from: from, to: to)) {
      running += e.moneyIn - e.moneyOut;
      ins += e.moneyIn;
      outs += e.moneyOut;
      lines.add(BookLine(e, running));
    }
    return CashBook(acct, before, lines, ins, outs);
  }

  String cashBookCsv(CashBook b) {
    final out = StringBuffer('Date,Description,Type,Money in,Money out,Balance\n');
    out.writeln(',Opening balance,,,,${b.opening}');
    for (final l in b.lines) {
      out.writeln([l.entry.day, l.entry.description, l.entry.kind, l.entry.moneyIn, l.entry.moneyOut, l.balance].map(csvCell).join(','));
    }
    out.writeln(',Totals,,${b.moneyIn},${b.moneyOut},${b.closing}');
    return out.toString();
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Moving money between accounts

  /// Cash taken from or put into the drawer by a bank move or a loan: needs an open shift, and the cash must be there.
  String? _drawer(Session session, DateTime t, {required bool paidIn, required int amount, required String reason}) {
    final shiftId = openShiftId(db, session.tillCode);
    if (shiftId == null) throw MoneyRefused(paidIn ? 'Open a shift to put cash in the drawer' : 'Open a shift to take cash from the drawer');
    if (!paidIn) {
      final inDrawer = expectedCashIn(db, shiftId);
      if (amount > inDrawer) throw MoneyRefused('Only UGX ${shillings(inDrawer)} should be in the drawer');
    }
    final mid = newId();
    final at = t.millisecondsSinceEpoch;
    final kind = paidIn ? 'paid_in' : 'paid_out';
    db.execute('INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason, by_hand) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0)',
        [mid, shiftId, at, dayOf(t), session.userId, kind, amount, reason]);
    recordChange(db, t, session.tillCode, 'cash_movement', mid, {
      'id': mid, 'shiftId': shiftId, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'kind': kind, 'amount': amount, 'reason': reason,
      'byHand': false,
    });
    return shiftId;
  }

  /// A deposit (cash to a bank), a withdrawal (a bank to cash) or a transfer between any two accounts.
  String move(Session session,
      {required String kind, required String from, required String to, required int amount, String reference = '', String note = '', DateTime? now}) {
    if (!session.can('money')) throw MoneyRefused('Your role may not move money between accounts');
    if (amount <= 0) throw MoneyRefused('Enter an amount');
    final src = kind == 'deposit' ? cashAccount : from;
    final dst = kind == 'withdrawal' ? cashAccount : to;
    if (!const ['deposit', 'withdrawal', 'transfer'].contains(kind)) throw MoneyRefused('Say whether it is a deposit, withdrawal or transfer');
    if (src == dst) throw MoneyRefused('Pick two different accounts');
    for (final a in [src, dst]) {
      final r = db.select('SELECT active FROM money_account WHERE id = ?', [a]);
      if (r.isEmpty || r.first['active'] != 1) throw MoneyRefused('Pick accounts that are in use');
    }
    if (reference.trim().length > 60) throw MoneyRefused('Keep the slip number to 60 characters');
    if (note.trim().length > 200) throw MoneyRefused('Keep the note to 200 characters');
    final t = now ?? DateTime.now();
    final day = dayOf(t);
    if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) throw MoneyRefused('The day is closed');
    return db.transaction(() {
      final number = takeNumber(db, 'bank_move', session.tillCode, 'BK');
      final names = {for (final r in db.select('SELECT id, name FROM money_account WHERE id IN (?, ?)', [src, dst])) r['id']: r['name']};
      String? shiftId;
      if (src == cashAccount) shiftId = _drawer(session, t, paidIn: false, amount: amount, reason: 'Taken to ${names[dst]} ($number)');
      if (dst == cashAccount) shiftId = _drawer(session, t, paidIn: true, amount: amount, reason: 'Brought from ${names[src]} ($number)');
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO bank_move (id, number, kind, from_account, to_account, amount, reference, at, day, user_id, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [id, number, kind, src, dst, amount, reference.trim(), at, day, session.userId, shiftId, note.trim()]);
      recordChange(db, t, session.tillCode, 'bank_move', id, {
        'id': id, 'number': number, 'kind': kind, 'from': src, 'to': dst, 'amount': amount, 'reference': reference.trim(), 'at': at, 'day': day,
        'userId': session.userId, 'shiftId': shiftId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'bank_move', entity: 'bank_move', entityId: id, now: t,
          summary: '${_moveWord(kind)} UGX ${shillings(amount)} from ${names[src]} to ${names[dst]} ($number)');
      return number;
    });
  }

  static String _moveWord(String kind) => switch (kind) { 'deposit' => 'Deposited', 'withdrawal' => 'Withdrew', _ => 'Moved' };

  List<BankMoveRow> moves({required String from, required String to}) => [
        for (final r in db.select('''
          SELECT x.*, a.name AS from_name, b.name AS to_name, u.name AS user_name FROM bank_move x
          JOIN money_account a ON a.id = x.from_account JOIN money_account b ON b.id = x.to_account JOIN app_user u ON u.id = x.user_id
          WHERE x.day BETWEEN ? AND ? ORDER BY x.at DESC''', [from, to]))
          BankMoveRow(r['id']! as String, r['number']! as String, r['kind']! as String, r['from_name']! as String, r['to_name']! as String,
              r['amount']! as int, r['reference']! as String, r['day']! as String, r['user_name']! as String, r['note']! as String),
      ];

  // -------------------------------------------------------------------------------------------------------------------
  // Loans

  String takeLoan(Session session,
      {required String lender, required int amount, int interestBp = 0, String? dueDay, required String accountId, String purpose = '', DateTime? now}) {
    if (!session.can('money')) throw MoneyRefused('Your role may not record loans');
    final who = lender.trim();
    if (who.isEmpty) throw MoneyRefused('Say who lent the money');
    if (who.length > 80) throw MoneyRefused('Keep the lender\'s name to 80 characters');
    if (amount <= 0) throw MoneyRefused('Enter the amount received');
    if (interestBp < 0 || interestBp > 100000) throw MoneyRefused('Enter the interest as a percentage');
    if (purpose.trim().length > 200) throw MoneyRefused('Keep the purpose to 200 characters');
    final t = now ?? DateTime.now();
    final day = dayOf(t);
    if (dueDay != null && dueDay.compareTo(day) < 0) throw MoneyRefused('The due date is before today');
    final acct = db.select('SELECT name, active FROM money_account WHERE id = ?', [accountId]);
    if (acct.isEmpty || acct.first['active'] != 1) throw MoneyRefused('Pick the account the money went into');
    if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) throw MoneyRefused('The day is closed');
    return db.transaction(() {
      final number = takeNumber(db, 'loan', session.tillCode, 'LN');
      final shiftId = accountId == cashAccount ? _drawer(session, t, paidIn: true, amount: amount, reason: 'Loan from $who ($number)') : null;
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO loan (id, number, lender, amount, interest_bp, due_day, account_id, purpose, at, day, user_id, shift_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [id, number, who, amount, interestBp, dueDay, accountId, purpose.trim(), at, day, session.userId, shiftId]);
      recordChange(db, t, session.tillCode, 'loan', id, {
        'id': id, 'number': number, 'lender': who, 'amount': amount, 'interestBp': interestBp, 'dueDay': dueDay, 'accountId': accountId,
        'purpose': purpose.trim(), 'at': at, 'day': day, 'userId': session.userId, 'shiftId': shiftId,
      });
      audit(db, userId: session.userId, action: 'loan', entity: 'loan', entityId: id, now: t,
          summary: 'Loan of UGX ${shillings(amount)} from $who into ${acct.first['name']}, UGX ${shillings(loanTotal(amount, interestBp))} to repay ($number)');
      return number;
    });
  }

  List<LoanRow> loans() => [
        for (final r in db.select('''
          SELECT l.*, a.name AS account_name, (SELECT COALESCE(SUM(amount), 0) FROM loan_payment WHERE loan_id = l.id) AS repaid
          FROM loan l JOIN money_account a ON a.id = l.account_id ORDER BY l.at DESC'''))
          LoanRow(r['id']! as String, r['number']! as String, r['lender']! as String, r['amount']! as int, r['interest_bp']! as int,
              r['day']! as String, r['due_day'] as String?, r['account_name']! as String, r['purpose']! as String, r['repaid']! as int),
      ];

  String repay(Session session, String loanId, {required int amount, required String accountId, String reference = '', String note = '', DateTime? now}) {
    if (!session.can('money')) throw MoneyRefused('Your role may not repay loans');
    final loan = loans().where((l) => l.id == loanId).firstOrNull;
    if (loan == null) throw MoneyRefused('That loan is not on this till');
    if (amount <= 0) throw MoneyRefused('Enter the amount repaid');
    if (amount > loan.balance) {
      throw MoneyRefused(loan.balance <= 0 ? 'That loan is repaid' : 'Only UGX ${shillings(loan.balance)} is left to repay');
    }
    final acct = db.select('SELECT name, active FROM money_account WHERE id = ?', [accountId]);
    if (acct.isEmpty || acct.first['active'] != 1) throw MoneyRefused('Pick the account the money came from');
    if (reference.trim().length > 60 || note.trim().length > 200) throw MoneyRefused('Keep the reference and note short');
    final t = now ?? DateTime.now();
    final day = dayOf(t);
    if (db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty) throw MoneyRefused('The day is closed');
    return db.transaction(() {
      final number = takeNumber(db, 'loan_payment', session.tillCode, 'LR');
      final shiftId = accountId == cashAccount
          ? _drawer(session, t, paidIn: false, amount: amount, reason: 'Loan repayment to ${loan.lender} ($number)')
          : null;
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO loan_payment (id, number, loan_id, amount, account_id, reference, at, day, user_id, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', [id, number, loanId, amount, accountId, reference.trim(), at, day, session.userId, shiftId, note.trim()]);
      recordChange(db, t, session.tillCode, 'loan_payment', id, {
        'id': id, 'number': number, 'loanId': loanId, 'amount': amount, 'accountId': accountId, 'reference': reference.trim(), 'at': at,
        'day': day, 'userId': session.userId, 'shiftId': shiftId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'loan_payment', entity: 'loan', entityId: loanId, now: t,
          summary: 'Repaid UGX ${shillings(amount)} to ${loan.lender} from ${acct.first['name']}, '
              'UGX ${shillings(loan.balance - amount)} left ($number)');
      return number;
    });
  }

  // -------------------------------------------------------------------------------------------------------------------
  // Statements

  /// Every customer, insurer and supplier with money between them and the pharmacy, largest first.
  List<DebtRow> debts() {
    final rows = [
      for (final r in db.select('SELECT id, name, phone, $owedSql AS owed FROM customer c'))
        if (r['owed'] != 0) DebtRow(r['id']! as String, r['name']! as String, 'customer', r['phone']! as String, r['owed']! as int),
      for (final r in db.select('SELECT id, name, phone, $insurerOwedSql AS owed FROM insurer i'))
        if (r['owed'] != 0) DebtRow(r['id']! as String, r['name']! as String, 'insurer', r['phone']! as String, r['owed']! as int),
      for (final r in db.select('SELECT id, name, phone, ${Purchasing.owedSql} AS owed FROM supplier s'))
        if (r['owed'] != 0) DebtRow(r['id']! as String, r['name']! as String, 'supplier', r['phone']! as String, -(r['owed']! as int)),
    ];
    rows.sort((a, b) => b.amount.abs().compareTo(a.amount.abs()));
    return rows;
  }

  String debtsCsv(List<DebtRow> rows) {
    final out = StringBuffer('Name,Kind,Phone,They owe the pharmacy,The pharmacy owes them\n');
    for (final r in rows) {
      out.writeln([r.name, r.kind, r.phone, r.amount > 0 ? r.amount : '', r.amount < 0 ? -r.amount : ''].map(csvCell).join(','));
    }
    return out.toString();
  }

  BalanceSheet balanceSheet(String day) {
    final assets = <StatementLine>[
      for (final a in accounts(withRetired: true, asOf: day))
        if (a.balance != 0) StatementLine(a.name, a.balance),
    ];
    final stock = StockSheet(db).closingOn(day);
    if (stock != 0) assets.add(StatementLine('Stock at cost', stock));
    final customers = db.select('SELECT COALESCE(SUM(CASE WHEN o > 0 THEN o ELSE 0 END), 0) AS owe, '
        'COALESCE(SUM(CASE WHEN o < 0 THEN -o ELSE 0 END), 0) AS credit FROM (SELECT $owedSql AS o FROM customer c)').first;
    if ((customers['owe']! as int) > 0) assets.add(StatementLine('Customers owe', customers['owe']! as int));
    final insurers = db.select('SELECT COALESCE(SUM(CASE WHEN o > 0 THEN o ELSE 0 END), 0) AS owe FROM (SELECT $insurerOwedSql AS o FROM insurer i)')
        .first['owe']! as int;
    if (insurers > 0) assets.add(StatementLine('Insurers owe', insurers));

    final liabilities = <StatementLine>[];
    final suppliers = db.select('SELECT COALESCE(SUM(CASE WHEN o > 0 THEN o ELSE 0 END), 0) AS owe FROM (SELECT ${Purchasing.owedSql} AS o FROM supplier s)')
        .first['owe']! as int;
    if (suppliers > 0) liabilities.add(StatementLine('Suppliers we owe', suppliers));
    final loanLeft = loans().fold(0, (a, l) => a + (l.balance > 0 ? l.balance : 0));
    if (loanLeft > 0) liabilities.add(StatementLine('Loans still to repay', loanLeft));
    if ((customers['credit']! as int) > 0) liabilities.add(StatementLine('Credit held for customers', customers['credit']! as int));

    final expired = db.select('SELECT COALESCE(SUM(qty * cost), 0) AS v FROM batch WHERE qty > 0 AND expiry IS NOT NULL AND expiry < ?', [day])
        .first['v']! as int;
    return BalanceSheet(day, assets, liabilities, expired);
  }

  CashFlow cashFlow({required String from, required String to}) {
    final opening = totalCash(asOf: dayBefore(from));
    final sums = <String, int>{};
    for (final r in db.select('SELECT kind, SUM(i) - SUM(o) AS net FROM ($_ledgerSql) WHERE day BETWEEN ? AND ? GROUP BY kind', [from, to])) {
      sums[r['kind']! as String] = r['net']! as int;
    }
    int v(String k) => sums[k] ?? 0;
    final running = <StatementLine>[
      StatementLine('Sales received', v('Sales')),
      StatementLine('Refunds and returns paid back', v('Refunds')),
      StatementLine('Customers and insurers paying what they owed', v('Customers paid') + v('Insurers paid')),
      StatementLine('Paid for deliveries on the day', v('Deliveries')),
      StatementLine('Paid to suppliers on account', v('Supplier payments')),
      StatementLine('Refunds from suppliers for returns', v('Supplier refunds')),
      StatementLine('Expenses and pay', v('Expenses')),
      StatementLine('Till cash paid in and out', v('Till cash')),
    ].where((l) => l.amount != 0).toList();
    final borrowing = <StatementLine>[
      StatementLine('Loans received', v('Loans')),
      StatementLine('Loan repayments', v('Loan repayments')),
    ].where((l) => l.amount != 0).toList();
    return CashFlow(from, to, opening, running, borrowing);
  }
}

/// The day before [day] (YYYY-MM-DD).
String dayBefore(String day) {
  final d = DateTime.utc(int.parse(day.substring(0, 4)), int.parse(day.substring(5, 7)), int.parse(day.substring(8, 10)))
      .subtract(const Duration(days: 1));
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String csvCell(Object? v) {
  final s = '$v';
  return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}
