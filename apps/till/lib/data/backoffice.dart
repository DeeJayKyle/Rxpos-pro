import '../core/clock.dart';
import '../core/money.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'money.dart' show Money, csvCell;
import 'rxpos_records.dart';
import 'sales.dart';
import 'stock.dart' show StockRefused, expectedCashIn, methodWords;

const expenseCategories = ['Rent', 'Electricity and water', 'Wages', 'Transport', 'Airtime and internet', 'Cleaning',
  'Repairs', 'Licences and fees', 'Taxes', 'Bank charges', 'Meals', 'Other'];

class BackOfficeRefused extends StockRefused {
  BackOfficeRefused(super.message);
}

// ---------------------------------------------------------------------------------------------------------------------
// Expenses

class ExpenseRow {
  const ExpenseRow(this.id, this.number, this.category, this.payee, this.amount, this.method, this.at, this.user, this.note);
  final String id;
  final String number;
  final String category;
  final String payee;
  final int amount;
  final String method;
  final DateTime at;
  final String user;
  final String note;
}

class Expenses {
  Expenses(this.db);
  final AppDatabase db;

  /// Records money spent. Cash comes out of the drawer of the open shift, so the cash-up expects it gone.
  String add(Session session, {required String category, required int amount, required String method, String payee = '',
      String reference = '', String note = '', String? accountId, DateTime? now}) {
    if (!session.can('money')) throw BackOfficeRefused('Your role may not record expenses');
    final saved = Money(db).categoryName(category);
    if (saved == null) throw BackOfficeRefused('Pick what it was for');
    category = saved;
    if (amount <= 0) throw BackOfficeRefused('Enter an amount');
    if (!const ['cash', 'bank', 'mobile_money'].contains(method)) throw BackOfficeRefused('Say how it was paid');
    final account = method == 'cash' ? null : Money(db).resolveAccount(method, accountId);
    final n = note.trim();
    if (category == 'Other' && n.isEmpty) throw BackOfficeRefused('Say what the money was for');
    if (n.length > 200) throw BackOfficeRefused('Keep the note to 200 characters');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      String? shiftId;
      if (method == 'cash') {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw BackOfficeRefused('Open a shift to pay from the drawer');
        final inDrawer = expectedCashIn(db, shiftId);
        if (amount > inDrawer) throw BackOfficeRefused('Only UGX ${shillings(inDrawer)} should be in the drawer');
      }
      final id = newId();
      final number = takeNumber(db, 'expense', session.tillCode, 'EX');
      db.execute(
          'INSERT INTO expense (id, number, category, payee, amount, method, reference, at, day, user_id, shift_id, note, account_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, category, payee.trim(), amount, method, reference.trim(), at, dayOf(t), session.userId, shiftId, n, account]);
      if (shiftId != null) {
        final mid = newId();
        final why = 'Expense: $category${payee.trim().isEmpty ? '' : ', ${payee.trim()}'} ($number)';
        db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, ?, ?, ?, 'paid_out', ?, ?)",
            [mid, shiftId, at, dayOf(t), session.userId, amount, why]);
        recordChange(db, t, session.tillCode, 'cash_movement', mid, {
          'id': mid, 'shiftId': shiftId, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'kind': 'paid_out', 'amount': amount, 'reason': why,
        });
      }
      recordChange(db, t, session.tillCode, 'expense', id, {
        'id': id, 'number': number, 'category': category, 'payee': payee.trim(), 'amount': amount, 'method': method,
        'reference': reference.trim(), 'at': at, 'day': dayOf(t), 'userId': session.userId, 'shiftId': shiftId, 'note': n,
        'accountId': account,
      });
      audit(db, userId: session.userId, action: 'expense',
          summary: 'Expense $number: $category, UGX ${shillings(amount)} by ${methodWords(method)}', entity: 'expense', entityId: id, now: t);
      return number;
    });
  }

  List<ExpenseRow> list({required String from, required String to}) => [
        for (final r in db.select('''
          SELECT e.*, u.name AS user_name FROM expense e JOIN app_user u ON u.id = e.user_id
          WHERE e.day >= ? AND e.day <= ? ORDER BY e.at DESC''', [from, to]))
          ExpenseRow(r['id']! as String, r['number']! as String, r['category']! as String, r['payee']! as String, r['amount']! as int,
              r['method']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['user_name']! as String, r['note']! as String),
      ];

  Map<String, int> byCategory({required String from, required String to}) => {
        for (final r in db.select('SELECT category, SUM(amount) AS a FROM expense WHERE day >= ? AND day <= ? GROUP BY category ORDER BY a DESC',
            [from, to]))
          r['category']! as String: r['a']! as int,
      };
}

// ---------------------------------------------------------------------------------------------------------------------
// Customers and credit

class CustomerRow {
  const CustomerRow(this.id, this.name, this.phone, this.creditLimit, this.note, this.active, this.owed, this.lastSale,
      {this.insuranceNo = '', this.allergies = '', this.email = '', this.address = '', this.birthDate, this.kind = 'person',
      this.insurerId, this.insurer, this.bought = 0, this.clientType = ''});
  final String clientType; // retail, wholesale, clinic, insurance or '' (RxPOS's Type)
  String get typeLabel => clientTypes[clientType] ?? '';
  final String email;
  final String address;
  final String? birthDate; // YYYY-MM-DD
  final String kind; // person, business or facility
  final String? insurerId; // the insurer offered first at the till
  final String? insurer;
  final int bought; // what they have bought, after returns

  String get kindLabel => customerKinds[kind] ?? 'Person';
  final String allergies; // as recorded, for the safety check at the till
  final String insuranceNo; // the member number their insurer gave them
  final String id;
  final String name;
  final String phone;
  final int creditLimit;
  final String note;
  final bool active;
  final int owed;
  final DateTime? lastSale;
}

/// A sale or credit note of a client's, at this till or another of the pharmacy's.
class ClientPurchase {
  const ClientPurchase(this.at, this.number, this.total, this.items, {this.elsewhere = false, this.isReturn = false});
  final DateTime at;
  final String number;
  final int total; // with VAT; negative for a credit note
  final int items;
  final bool elsewhere; // made at another till
  final bool isReturn;
}

class StatementLine {
  const StatementLine(this.at, this.document, this.what, this.debit, this.credit, this.balance);
  final DateTime at;
  final String document;
  final String what;
  final int debit; // owed more
  final int credit; // owed less
  final int balance;
}

/// What a customer still owes, by how old it is on [asOf]: up to 30 days, 31 to 60, 61 to 90, and over 90.
/// Payments and returns clear the oldest sales first; anything paid ahead clears the next sale on credit.
List<int> ageing(List<StatementLine> oldestFirst, DateTime asOf) {
  final open = <(DateTime, int)>[];
  var ahead = 0;
  for (final l in oldestFirst) {
    if (l.debit > 0) {
      final used = l.debit < ahead ? l.debit : ahead;
      ahead -= used;
      if (l.debit > used) open.add((l.at, l.debit - used));
    }
    var c = l.credit;
    while (c > 0 && open.isNotEmpty) {
      final (at, left) = open.first;
      if (left <= c) {
        c -= left;
        open.removeAt(0);
      } else {
        open[0] = (at, left - c);
        c = 0;
      }
    }
    ahead += c;
  }
  final day = DateTime(asOf.year, asOf.month, asOf.day);
  final out = [0, 0, 0, 0];
  for (final (at, left) in open) {
    final days = day.difference(DateTime(at.year, at.month, at.day)).inDays;
    out[days <= 30 ? 0 : days <= 60 ? 1 : days <= 90 ? 2 : 3] += left;
  }
  return out;
}

const ageingLabels = ['Up to 30 days', '31 to 60 days', '61 to 90 days', 'Over 90 days'];

const customerKinds = {'person': 'Person', 'business': 'Business', 'facility': 'Clinic or hospital'};

/// RxPOS's client types, with the words it shows.
const clientTypes = {'retail': 'Retail', 'wholesale': 'Wholesale', 'clinic': 'Clinic / Hospital', 'insurance': 'Insurance'};

class Customers {
  Customers(this.db);
  final AppDatabase db;

  /// What each client bought at the pharmacy's other tills (after returns, refunds left out) and when they last bought.
  Map<String, (int, DateTime?)> boughtElsewhere() {
    final out = <String, (int, DateTime?)>{};
    for (final o in RxposRecords(db).sales(from: '0000-00-00', to: '9999-99-99')) {
      if (o.customerId.isEmpty || o.refunded) continue;
      final (v, last) = out[o.customerId] ?? (0, null);
      out[o.customerId] = (v + o.total, o.isReturn || (last != null && last.isAfter(o.at)) ? last : o.at);
    }
    return out;
  }

  /// A client's sales and credit notes, newest first. With [allTills], those at the pharmacy's other tills too.
  List<ClientPurchase> purchases(String customerId, {bool allTills = false, int limit = 200}) {
    final out = [
      for (final r in db.select('''
          SELECT s.at, s.number, s.total, (SELECT COUNT(*) FROM sale_line l WHERE l.sale_id = s.id) AS n FROM sale s
          WHERE s.customer_id = ? AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)''', [customerId]))
        ClientPurchase(DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['number']! as String, r['total']! as int, r['n']! as int),
      for (final r in db.select('''
          SELECT x.at, x.number, x.amount, (SELECT COUNT(*) FROM return_line l WHERE l.return_id = x.id) AS n FROM sale_return x
          JOIN sale s ON s.id = x.sale_id WHERE s.customer_id = ? AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)''',
          [customerId]))
        ClientPurchase(DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['number']! as String, -(r['amount']! as int), r['n']! as int,
            isReturn: true),
      if (allTills)
        for (final o in RxposRecords(db).sales(from: '0000-00-00', to: '9999-99-99'))
          if (o.customerId == customerId && !o.refunded)
            ClientPurchase(o.at, o.number, o.total, o.lines.length, elsewhere: true, isReturn: o.isReturn),
    ]..sort((a, b) => b.at.compareTo(a.at));
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// Customers by name. [owing] lists only those who owe something, most owed first. With [allTills], what they bought
  /// counts their purchases at the pharmacy's other tills too.
  List<CustomerRow> list({String query = '', bool owing = false, bool withInactive = false, bool allTills = false}) {
    final q = query.trim();
    final elsewhere = allTills ? boughtElsewhere() : const <String, (int, DateTime?)>{};
    return [
      for (final r in db.select('''
        SELECT c.*, $owedSql AS owed, (SELECT MAX(at) FROM sale WHERE customer_id = c.id) AS last, i.name AS insurer,
          (SELECT COALESCE(SUM(s.total), 0) FROM sale s WHERE s.customer_id = c.id AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id))
            - (SELECT COALESCE(SUM(x.amount), 0) FROM sale_return x JOIN sale s ON s.id = x.sale_id WHERE s.customer_id = c.id) AS bought
        FROM customer c LEFT JOIN insurer i ON i.id = c.insurer_id
        WHERE (? = '' OR c.name LIKE ? OR c.phone LIKE ?) AND (? OR c.active = 1)
        ${owing ? 'AND $owedSql > 0 ORDER BY owed DESC' : 'ORDER BY c.name COLLATE NOCASE'}''', [q, '%$q%', '%$q%', withInactive ? 1 : 0]))
        if ((r['last'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['last']! as int), elsewhere[r['id']]) case (final here, final other))
          CustomerRow(r['id']! as String, r['name']! as String, r['phone']! as String, r['credit_limit']! as int, r['note']! as String,
              r['active'] == 1, r['owed']! as int,
              other?.$2 != null && (here == null || other!.$2!.isAfter(here)) ? other!.$2 : here,
              insuranceNo: r['insurance_no']! as String, allergies: r['allergies']! as String, email: r['email']! as String,
              address: r['address']! as String, birthDate: r['birth_date'] as String?, kind: r['kind']! as String,
              insurerId: r['insurer_id'] as String?, insurer: r['insurer'] as String?, bought: (r['bought']! as int) + (other?.$1 ?? 0),
              clientType: r['client_type']! as String),
    ];
  }

  int owed(String customerId) => db.select('SELECT $owedSql AS owed FROM customer c WHERE c.id = ?', [customerId]).first['owed']! as int;

  int totalOwed() => db.select('SELECT COALESCE(SUM($owedSql), 0) AS t FROM customer c').first['t']! as int;

  String save(Session session, {String? id, required String name, String phone = '', int creditLimit = 0, String note = '',
      bool active = true, String insuranceNo = '', String allergies = '', String email = '', String address = '', String? birthDate,
      String kind = 'person', String? insurerId, String clientType = '', DateTime? now}) {
    if (!session.can('customers')) throw BackOfficeRefused('Your role may not change customers');
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.length < 2) throw BackOfficeRefused('Give the customer a name');
    final ph = phone.replaceAll(RegExp(r'[\s-]'), '');
    if (ph.isNotEmpty && !RegExp(r'^\+?[0-9]{9,15}$').hasMatch(ph)) throw BackOfficeRefused('That phone number does not look right');
    if (creditLimit < 0) throw BackOfficeRefused('The credit limit cannot be less than zero');
    final mail = email.trim();
    if (mail.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(mail)) throw BackOfficeRefused('That email address does not look right');
    if (!customerKinds.containsKey(kind)) throw BackOfficeRefused('Say what kind of client this is');
    if (clientType.isNotEmpty && !clientTypes.containsKey(clientType)) throw BackOfficeRefused('Pick the client\'s type from the list');
    final t = now ?? DateTime.now();
    final born = birthDate == null || birthDate.trim().isEmpty ? null : birthDate.trim();
    if (born != null && (DateTime.tryParse(born) == null || born.compareTo(dayOf(t)) > 0)) {
      throw BackOfficeRefused('The date of birth does not look right');
    }
    return db.transaction(() {
      if (ph.isNotEmpty) {
        final clash = db.select('SELECT name FROM customer WHERE phone = ? AND id <> ? AND active = 1', [ph, id ?? '']);
        if (clash.isNotEmpty) throw BackOfficeRefused('${clash.first['name']} already has that phone number');
      }
      final cid = id ?? newId();
      final before = id == null ? null : db.select('SELECT credit_limit FROM customer WHERE id = ?', [id]);
      db.execute(
          'INSERT INTO customer (id, name, phone, credit_limit, note, active, insurance_no, allergies, email, address, birth_date, kind, '
          'insurer_id, client_type, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET name = excluded.name, phone = excluded.phone, credit_limit = excluded.credit_limit, '
          'note = excluded.note, active = excluded.active, insurance_no = excluded.insurance_no, allergies = excluded.allergies, '
          'email = excluded.email, address = excluded.address, birth_date = excluded.birth_date, kind = excluded.kind, '
          'insurer_id = excluded.insurer_id, client_type = excluded.client_type, updated_at = excluded.updated_at',
          [cid, n, ph, creditLimit, note.trim(), active ? 1 : 0, insuranceNo.trim(), allergies.trim(), mail, address.trim(), born, kind,
            insurerId, clientType, t.millisecondsSinceEpoch]);
      if (id == null) {
        audit(db, userId: session.userId, action: 'customer_add', summary: 'Customer added: $n', entity: 'customer', entityId: cid, now: t);
      } else if (before != null && before.isNotEmpty && before.first['credit_limit'] != creditLimit) {
        audit(db, userId: session.userId, action: 'credit_limit',
            summary: 'Credit limit of $n set to ${creditLimit == 0 ? 'no limit' : 'UGX ${shillings(creditLimit)}'}',
            entity: 'customer', entityId: cid, now: t);
      }
      recordChange(db, t, session.tillCode, 'customer', cid, rowOf(db, 'customer', cid));
      return cid;
    });
  }

  /// A customer paying what they owe. Cash goes into the drawer of the open shift.
  String pay(Session session, {required String customerId, required int amount, required String method, String reference = '',
      String note = '', DateTime? now}) {
    if (!session.can('customers') && !session.can('money')) throw BackOfficeRefused('Your role may not take credit payments');
    if (amount <= 0) throw BackOfficeRefused('Enter an amount');
    if (!const ['cash', 'mobile_money', 'card', 'bank'].contains(method)) throw BackOfficeRefused('Say how they paid');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    return db.transaction(() {
      final c = db.select('SELECT name FROM customer WHERE id = ?', [customerId]);
      if (c.isEmpty) throw BackOfficeRefused('Pick the customer');
      final name = c.first['name']! as String;
      final due = owed(customerId);
      if (amount > due) throw BackOfficeRefused(due == 0 ? '$name owes nothing' : '$name owes only UGX ${shillings(due)}');
      String? shiftId;
      if (method == 'cash') {
        shiftId = openShiftId(db, session.tillCode);
        if (shiftId == null) throw BackOfficeRefused('Open a shift to take cash');
      }
      final id = newId();
      final number = takeNumber(db, 'customer_payment', session.tillCode, 'CP');
      db.execute(
          'INSERT INTO customer_payment (id, number, customer_id, amount, method, reference, at, day, user_id, shift_id, note) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, number, customerId, amount, method, reference.trim(), at, dayOf(t), session.userId, shiftId, note.trim()]);
      if (shiftId != null) {
        final mid = newId();
        final why = 'Credit paid by $name ($number)';
        db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES (?, ?, ?, ?, ?, 'paid_in', ?, ?)",
            [mid, shiftId, at, dayOf(t), session.userId, amount, why]);
        recordChange(db, t, session.tillCode, 'cash_movement', mid, {
          'id': mid, 'shiftId': shiftId, 'at': at, 'day': dayOf(t), 'userId': session.userId, 'kind': 'paid_in', 'amount': amount, 'reason': why,
        });
      }
      recordChange(db, t, session.tillCode, 'customer_payment', id, {
        'id': id, 'number': number, 'customerId': customerId, 'amount': amount, 'method': method, 'reference': reference.trim(),
        'at': at, 'day': dayOf(t), 'userId': session.userId, 'shiftId': shiftId, 'note': note.trim(),
      });
      audit(db, userId: session.userId, action: 'credit_payment',
          summary: '$name paid UGX ${shillings(amount)} of credit by ${methodWords(method)} ($number)', entity: 'customer', entityId: customerId, now: t);
      return number;
    });
  }

  /// Everything that changed what a customer owes, oldest first, with the balance after each.
  List<StatementLine> statement(String customerId) {
    final rows = db.select('''
      SELECT at, number, what, debit, credit FROM (
        SELECT s.at, s.number, 'Sale on credit' AS what, SUM(p.amount) AS debit, 0 AS credit FROM sale s JOIN payment p ON p.sale_id = s.id
          WHERE s.customer_id = ? AND p.method = 'credit' GROUP BY s.id
        UNION ALL
        SELECT r.at, r.number, 'Return', 0, SUM(rp.amount) FROM sale_return r JOIN refund_payment rp ON rp.return_id = r.id
          JOIN sale s ON s.id = r.sale_id WHERE s.customer_id = ? AND rp.method = 'credit' GROUP BY r.id
        UNION ALL
        SELECT at, number, 'Paid by ' || method, 0, amount FROM customer_payment WHERE customer_id = ?
      ) ORDER BY at''', [customerId, customerId, customerId]);
    var balance = 0;
    final out = <StatementLine>[];
    for (final r in rows) {
      final d = r['debit']! as int, c = r['credit']! as int;
      balance += d - c;
      out.add(StatementLine(DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['number']! as String,
          (r['what']! as String).replaceAll('mobile_money', 'mobile money'), d, c, balance));
    }
    return out;
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Prescriptions and the controlled-drug register

class PrescriptionRow {
  const PrescriptionRow(this.id, this.saleId, this.saleNumber, this.patient, this.prescriber, this.prescriberReg, this.facility,
      this.issuedOn, this.at, this.items);
  final String id;
  final String saleId;
  final String saleNumber;
  final String patient;
  final String prescriber;
  final String prescriberReg;
  final String facility;
  final String issuedOn;
  final DateTime at;
  final String items;
}

class RegisterLine {
  const RegisterLine(this.at, this.medicine, this.unit, this.document, this.kind, this.qty, this.balance, this.batch, this.who, this.patient, this.prescriber);
  final DateTime at;
  final String medicine;
  final String unit;
  final String document;
  final String kind;
  final int qty;
  final int balance;
  final String batch;
  final String who;
  final String patient;
  final String prescriber;
}

class Prescriptions {
  Prescriptions(this.db);
  final AppDatabase db;

  /// Records the prescription a sale was made against. A sale has at most one.
  String add(Session session, {required String saleId, required String patient, required String prescriber, String prescriberReg = '',
      String facility = '', required String issuedOn, String note = '', int? refillDays, String diagnosis = '', int refillsAllowed = 0,
      String rxNo = '', DateTime? now}) {
    if (!session.can('prescriptions') && !session.can('sell')) throw BackOfficeRefused('Your role may not record prescriptions');
    if (patient.trim().length < 2) throw BackOfficeRefused('Enter the patient\'s name');
    if (prescriber.trim().length < 2) throw BackOfficeRefused('Enter the prescriber\'s name');
    final t = now ?? DateTime.now();
    if (DateTime.tryParse(issuedOn) == null) throw BackOfficeRefused('Enter the date on the prescription');
    if (issuedOn.compareTo(dayOf(t)) > 0) throw BackOfficeRefused('The prescription date cannot be in the future');
    if (refillDays != null && (refillDays < 1 || refillDays > 365)) throw BackOfficeRefused('Refills are every 1 to 365 days');
    if (refillsAllowed < 0 || refillsAllowed > 12) throw BackOfficeRefused('Refills allowed: 0 to 12');
    return db.transaction(() {
      if (db.select('SELECT 1 FROM sale WHERE id = ?', [saleId]).isEmpty) throw BackOfficeRefused('That sale is not on this till');
      if (db.select('SELECT 1 FROM prescription WHERE sale_id = ?', [saleId]).isNotEmpty) {
        throw BackOfficeRefused('That sale already has its prescription');
      }
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      final values = [id, saleId, patient.trim(), prescriber.trim(), prescriberReg.trim(), facility.trim(), issuedOn, note.trim(), at, session.userId,
        refillDays, diagnosis.trim(), refillsAllowed, rxNo.trim()];
      db.execute(
          'INSERT INTO prescription (id, sale_id, patient, prescriber, prescriber_reg, facility, issued_on, note, at, user_id, refill_days, '
          'diagnosis, refills_allowed, rx_no) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', values);
      recordChange(db, t, session.tillCode, 'prescription', id, {
        'id': id, 'saleId': saleId, 'patient': patient.trim(), 'prescriber': prescriber.trim(), 'prescriberReg': prescriberReg.trim(),
        'facility': facility.trim(), 'issuedOn': issuedOn, 'note': note.trim(), 'at': at, 'userId': session.userId,
        'refillDays': refillDays, 'diagnosis': diagnosis.trim(), 'refillsAllowed': refillsAllowed, 'rxNo': rxNo.trim(),
      });
      return id;
    });
  }

  /// The prescription-only or controlled medicines in [saleId] while it has no prescription recorded, or null.
  String? needs(String saleId) {
    final r = db.select('''
      SELECT GROUP_CONCAT(l.name, ', ') AS items FROM sale_line l JOIN product p ON p.id = l.product_id
      WHERE l.sale_id = ? AND (p.rx_only = 1 OR p.controlled = 1 OR EXISTS (
        SELECT 1 FROM sale_kit_part k JOIN product q ON q.id = k.product_id WHERE k.sale_line_id = l.id AND (q.rx_only = 1 OR q.controlled = 1)))
      AND NOT EXISTS (SELECT 1 FROM prescription WHERE sale_id = ?)''', [saleId, saleId]);
    return r.isEmpty ? null : r.first['items'] as String?;
  }

  /// Sales of prescription-only medicines that have no prescription recorded yet, newest first. Voided and corrected
  /// sales are left out: nothing was given out on them.
  List<(String saleId, String number, DateTime at, String items)> missing({int limit = 100}) => [
        for (final r in db.select('''
          SELECT s.id, s.number, s.at, GROUP_CONCAT(l.name, ', ') AS items FROM sale s JOIN sale_line l ON l.sale_id = s.id
          JOIN product p ON p.id = l.product_id WHERE (p.rx_only = 1 OR p.controlled = 1 OR EXISTS (
            SELECT 1 FROM sale_kit_part k JOIN product q ON q.id = k.product_id WHERE k.sale_line_id = l.id AND (q.rx_only = 1 OR q.controlled = 1)))
          AND NOT EXISTS (SELECT 1 FROM prescription WHERE sale_id = s.id)
          AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)
          AND NOT EXISTS (SELECT 1 FROM sale_edit e WHERE e.old_sale_id = s.id)
          GROUP BY s.id ORDER BY s.at DESC LIMIT ?''', [limit]))
          (r['id']! as String, r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['items']! as String),
      ];

  List<PrescriptionRow> list({String query = '', int limit = 200}) {
    final q = query.trim();
    return [
      for (final r in db.select('''
        SELECT x.*, s.number, (SELECT GROUP_CONCAT(name || ' x' || qty || CASE WHEN pack_size > 1 THEN ' ' || unit ELSE '' END, ', ') FROM sale_line WHERE sale_id = s.id) AS items
        FROM prescription x JOIN sale s ON s.id = x.sale_id
        WHERE (? = '' OR x.patient LIKE ? OR x.prescriber LIKE ? OR s.number LIKE ?) ORDER BY x.at DESC LIMIT ?''',
          [q, '%$q%', '%$q%', '%$q%', limit]))
        PrescriptionRow(r['id']! as String, r['sale_id']! as String, r['number']! as String, r['patient']! as String,
            r['prescriber']! as String, r['prescriber_reg']! as String, r['facility']! as String, r['issued_on']! as String,
            DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['items'] as String? ?? ''),
    ];
  }

  /// Every movement of controlled medicines between two days, with each medicine's running balance.
  List<RegisterLine> register({required String from, required String to}) {
    final rows = db.select('''
      SELECT * FROM (
        SELECT m.at, m.day, p.name, p.unit, m.kind, m.qty, b.batch_no, u.name AS who,
          SUM(m.qty) OVER (PARTITION BY m.product_id ORDER BY m.at, m.rowid) AS balance,
          COALESCE(s.number, r.number, pu.number, a.number, c.number, '') AS doc,
          COALESCE(x.prescriber, '') AS prescriber, COALESCE(x.patient, '') AS patient
        FROM stock_movement m JOIN product p ON p.id = m.product_id JOIN batch b ON b.id = m.batch_id JOIN app_user u ON u.id = m.user_id
        LEFT JOIN sale s ON m.doc_type = 'sale' AND s.id = m.doc_id
        LEFT JOIN prescription x ON x.sale_id = s.id
        LEFT JOIN sale_return r ON m.doc_type = 'return' AND r.id = m.doc_id
        LEFT JOIN purchase pu ON m.doc_type = 'purchase' AND pu.id = m.doc_id
        LEFT JOIN stock_adjust a ON m.doc_type = 'adjust' AND a.id = m.doc_id
        LEFT JOIN stock_count c ON m.doc_type = 'count' AND c.id = m.doc_id
        WHERE p.controlled = 1
      ) WHERE day >= ? AND day <= ? ORDER BY name, at''', [from, to]);
    return [
      for (final r in rows)
        RegisterLine(DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['name']! as String, r['unit']! as String, r['doc']! as String,
            r['kind']! as String, r['qty']! as int, r['balance']! as int, r['batch_no']! as String, r['who']! as String,
            r['patient']! as String, r['prescriber']! as String),
    ];
  }
}

/// The controlled-drug register as a spreadsheet, for the inspector.
String registerCsv(List<RegisterLine> lines) {
  final out = StringBuffer()
    ..writeln(['When', 'Medicine', 'Unit', 'Document', 'What', 'Batch', 'In', 'Out', 'Balance', 'Patient', 'Prescriber', 'By'].map(csvCell).join(','));
  for (final l in lines) {
    out.writeln([l.at.toIso8601String().substring(0, 16).replaceFirst('T', ' '), l.medicine, l.unit, l.document, l.kind, l.batch,
      l.qty > 0 ? l.qty : '', l.qty < 0 ? -l.qty : '', l.balance, l.patient, l.prescriber, l.who].map(csvCell).join(','));
  }
  return out.toString();
}
