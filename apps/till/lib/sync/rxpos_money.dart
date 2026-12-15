part of 'rxpos_link.dart';

// Batch 50 (docs/HANDOFF.md): the money the pharmacy's other tills keep in the cloud comes into RxPos Pro's money
// pages: bank and mobile money accounts and the moves between them, loans and their repayments, deliveries from
// suppliers, payments to suppliers and returns to them. Money records here are never changed, so each comes in once,
// as it was first saved; a later edit at another till stays in "Everything in the cloud". Stock is not touched: the
// other tills' stock movements come in on their own. Shifts, cash in and out of a drawer and closed days stay each
// till's own, as its cash-up does.

const _cloudDrawer = 'cash-drawer'; // the cash drawer, as the cloud names it

/// Applies a money record from another till. Null: not a money record.
bool? _applyRxposMoney(AppDatabase db, String t, String id, Map<String, Object?> rec, int at, String branch) => switch (t) {
      'banks' => _moneyAccount(db, id, rec, at),
      'bankTx' => _bankMove(db, id, rec, at),
      'loans' => _loan(db, id, rec, at),
      'purchases' => _delivery(db, id, rec, at, branch),
      'supplierReturns' => _supplierReturn(db, id, rec, at, branch),
      _ => null,
    };

/// A payment of a kind other than a client's: to a supplier, from an insurer, or a loan repayment. Null: none of them.
bool? _otherPayment(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  final kind = _str(rec['kind']);
  if (kind != 'supplier' && kind != 'loan' && kind != 'insurer') return null;
  final amount = _int(rec['amount']);
  final when = _ms(rec['date'], at);
  final day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
  if (amount <= 0 || _dayClosed(db, day)) return false;
  final party = _str(rec['partyId']);
  final number = 'CLOUD-${_cut(id, 12)}';
  final note = _cut('Paid at another till${_byWho(rec, 'by')}${_str(rec['note']).trim().isEmpty ? '' : ': ${_str(rec['note']).trim()}'}', 200);
  final account = _accountFor(db, rec['bankId'], rec['method']);
  _ensureLinkUser(db);
  if (kind == 'supplier') {
    if (db.select('SELECT 1 FROM supplier_payment WHERE id = ?', [id]).isNotEmpty) return false;
    if (db.select('SELECT 1 FROM supplier WHERE id = ?', [party]).isEmpty) return false;
    // Never more than is owed here: a delivery this till has not got yet would make the supplier's balance wrong.
    if (amount > _owedTo(db, party)) return false;
    db.execute(
        'INSERT INTO supplier_payment (id, number, supplier_id, amount, method, reference, at, day, user_id, note, account_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, party, amount, _kindOf(db, account), _cut(_str(rec['ref']), 60), when, day, rxposUserId, note, account]);
    return true;
  }
  if (kind == 'insurer') {
    // An insurer paying what it owes, taken at another till.
    if (db.select('SELECT 1 FROM insurer_payment WHERE id = ?', [id]).isNotEmpty) return false;
    if (db.select('SELECT 1 FROM insurer WHERE id = ?', [party]).isEmpty) return false;
    final method = _kindOf(db, account);
    db.execute(
        'INSERT INTO insurer_payment (id, number, insurer_id, amount, method, reference, at, day, user_id, note, account_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, party, amount, const {'cash', 'mobile_money', 'card', 'bank'}.contains(method) ? method : 'bank',
          _cut(_str(rec['ref']), 60), when, day, rxposUserId, note, account]);
    return true;
  }
  if (db.select('SELECT 1 FROM loan_payment WHERE id = ?', [id]).isNotEmpty) return false;
  if (db.select('SELECT 1 FROM loan WHERE id = ?', [party]).isEmpty) return false;
  db.execute(
      'INSERT INTO loan_payment (id, number, loan_id, amount, account_id, reference, at, day, user_id, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, number, party, amount, account, _cut(_str(rec['ref']), 60), when, day, rxposUserId, note]);
  return true;
}

bool _dayClosed(AppDatabase db, String day) => db.select('SELECT 1 FROM day_close WHERE day = ?', [day]).isNotEmpty;

int _owedTo(AppDatabase db, String supplier) =>
    db.select(
          'SELECT (SELECT COALESCE(SUM(total - paid), 0) FROM purchase WHERE supplier_id = ?1) '
          '+ (SELECT COALESCE(SUM(total_change), 0) FROM purchase_correction WHERE supplier_id = ?1) '
          '- (SELECT COALESCE(SUM(amount), 0) FROM supplier_payment WHERE supplier_id = ?1) '
          "- (SELECT COALESCE(SUM(total), 0) FROM supplier_return WHERE supplier_id = ?1 AND settled = 'credit') AS owed",
          [supplier]).first['owed']! as int;

/// The account here for the cloud's account id; without one, the account for the payment method.
String _accountFor(AppDatabase db, Object? bankId, Object? method) {
  final b = _str(bankId);
  if (b == _cloudDrawer) return 'acct-cash';
  if (b.isNotEmpty && db.select('SELECT 1 FROM money_account WHERE id = ?', [b]).isNotEmpty) return b;
  return switch (_moneyMethod(method)) {
    'cash' => 'acct-cash',
    'mobile_money' => 'acct-momo',
    _ => 'acct-bank',
  };
}

String _kindOf(AppDatabase db, String account) =>
    db.select('SELECT kind FROM money_account WHERE id = ?', [account]).firstOrNull?['kind'] as String? ?? 'cash';

/// A bank or mobile money account kept on another till. Its opening balance is set once, when it first comes.
bool _moneyAccount(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (id == _cloudDrawer) return false; // the drawer is Cash at hand here
  final name = _cut(_str(rec['name']).trim(), 60);
  if (name.isEmpty || !_newer(db, 'money_account', id, at)) return false;
  if (db.select('SELECT 1 FROM money_account WHERE name = ? COLLATE NOCASE AND id <> ?', [name, id]).isNotEmpty) return false;
  final kind = RegExp(r'mobile|momo|airtel|mtn', caseSensitive: false).hasMatch(name) ? 'mobile_money' : 'bank';
  db.execute(
      'INSERT INTO money_account (id, name, kind, number, bank_branch, opening, active, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT (id) DO UPDATE SET name = excluded.name, number = excluded.number, bank_branch = excluded.bank_branch, '
      'active = excluded.active, updated_at = excluded.updated_at',
      [id, name, kind, _cut(_str(rec['account']), 40), _cut(_str(rec['branch']), 60), _int(rec['opening']), rec['archived'] == true ? 0 : 1, at]);
  return true;
}

/// A deposit, withdrawal or transfer made at another till.
bool _bankMove(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (db.select('SELECT 1 FROM bank_move WHERE id = ?', [id]).isNotEmpty) return false;
  final amount = _int(rec['amount']);
  final when = _ms(rec['date'], at);
  final day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
  if (amount <= 0 || _dayClosed(db, day)) return false;
  final type = _str(rec['type']).toLowerCase();
  final bank = _accountFor(db, rec['bankId'], 'bank');
  final (kind, from, to) = switch (type) {
    'deposit' => ('deposit', 'acct-cash', bank),
    'withdrawal' => ('withdrawal', bank, 'acct-cash'),
    _ => ('transfer', _accountFor(db, rec['fromId'], 'bank'), _accountFor(db, rec['toId'], 'bank')),
  };
  if (from == to) return false;
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO bank_move (id, number, kind, from_account, to_account, amount, reference, at, day, user_id, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, 'CLOUD-${_cut(id, 12)}', kind, from, to, amount, _cut(_str(rec['ref']), 60), when, day, rxposUserId,
        _cut('At another till${_byWho(rec, 'by')}${_str(rec['note']).trim().isEmpty ? '' : ': ${_str(rec['note']).trim()}'}', 200)]);
  return true;
}

/// A loan recorded at another till.
bool _loan(AppDatabase db, String id, Map<String, Object?> rec, int at) {
  if (db.select('SELECT 1 FROM loan WHERE id = ?', [id]).isNotEmpty) return false;
  final amount = _int(rec['amount']);
  final lender = _cut(_str(rec['lender']).trim(), 80);
  final when = _ms(rec['date'], at);
  final day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
  if (amount <= 0 || lender.isEmpty || _dayClosed(db, day)) return false;
  final rate = rec['interestRate'] is num ? (rec['interestRate']! as num).toDouble() : double.tryParse(_str(rec['interestRate'])) ?? 0;
  final due = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(_str(rec['dueDate']))?.group(0);
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO loan (id, number, lender, amount, interest_bp, due_day, account_id, purpose, at, day, user_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, 'CLOUD-${_cut(id, 12)}', lender, amount, (rate * 100).round().clamp(0, 100000), due, _accountFor(db, rec['bankId'], 'bank'),
        _cut(_str(rec['purpose']), 200), when, day, rxposUserId]);
  return true;
}

/// A delivery received at another till of this branch: what the supplier is owed, and its lines as received. The
/// stock itself comes with that till's stock movements.
bool _delivery(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if (_str(rec['branchId']).isNotEmpty && _str(rec['branchId']) != branch) return false;
  if (db.select('SELECT 1 FROM purchase WHERE id = ?', [id]).isNotEmpty) return false;
  final supplier = _str(rec['supplierId']);
  if (db.select('SELECT 1 FROM supplier WHERE id = ?', [supplier]).isEmpty) return false;
  final when = _ms(rec['receivedAt'] ?? rec['at'], at);
  final day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
  if (_dayClosed(db, day)) return false;
  final lines = <List<Object?>>[];
  for (final l in rec['items'] is List ? rec['items']! as List : const []) {
    if (l is! Map) continue;
    final pid = _str(l['productId']);
    final batch = _str(l['batchId']);
    final qty = _int(l['qty']);
    final cost = l['cost'] is num ? (l['cost']! as num).round() : 0;
    if (qty <= 0 || cost < 0 || !_hasProduct(db, pid, {'productName': l['name']})) return false;
    if (db.select('SELECT 1 FROM batch WHERE id = ? AND product_id = ?', [batch, pid]).isEmpty) return false;
    final pack = l['pack'] is Map ? l['pack']! as Map : const {};
    final size = _int(pack['size']);
    final count = _int(pack['count']);
    final byPack = size > 1 && count > 0 && size * count == qty;
    lines.add([pid, batch, byPack ? count : qty, byPack ? size : 1, qty, qty * cost, cost]);
  }
  if (lines.isEmpty) return false;
  final total = lines.fold<int>(0, (a, l) => a + (l[5]! as int));
  final paid = _int(rec['paid']).clamp(0, total);
  final account = _accountFor(db, rec['bankId'], rec['method']);
  final kind = _kindOf(db, account);
  final invoiceDay = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(_str(rec['date']))?.group(0) ?? day;
  var number = _cut(_str(rec['number']).isEmpty ? 'CLOUD-${_cut(id, 12)}' : _str(rec['number']), 40);
  if (db.select('SELECT 1 FROM purchase WHERE number = ?', [number]).isNotEmpty) number = 'CLOUD-${_cut(id, 12)}';
  _ensureLinkUser(db);
  db.execute(
      'INSERT INTO purchase (id, number, supplier_id, invoice_no, invoice_date, at, day, user_id, total, paid, paid_with, note) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, number, supplier, _cut(_str(rec['invoice']), 60), invoiceDay.compareTo(day) > 0 ? day : invoiceDay, when, day, rxposUserId, total, paid,
        paid > 0 ? (kind == 'cash' ? 'cash' : kind) : '',
        _cut('Received at another till${_byWho(rec, 'receivedBy')}${_str(rec['notes']).trim().isEmpty ? '' : ': ${_str(rec['notes']).trim()}'}', 200)]);
  for (var i = 0; i < lines.length; i++) {
    db.execute('INSERT INTO purchase_line (id, purchase_id, line_no, product_id, batch_id, packs, pack_size, qty, total, unit_cost) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', ['$id-${i + 1}', id, i + 1, ...lines[i]]);
  }
  return true;
}

const _returnReasons = ['Expired', 'Short expiry', 'Damaged', 'Wrong item delivered', 'Recall', 'Other'];

/// Stock sent back to a supplier from another till of this branch: a credit note, or money back.
bool _supplierReturn(AppDatabase db, String id, Map<String, Object?> rec, int at, String branch) {
  if (_str(rec['branchId']).isNotEmpty && _str(rec['branchId']) != branch) return false;
  if (db.select('SELECT 1 FROM supplier_return WHERE id = ?', [id]).isNotEmpty) return false;
  final supplier = _str(rec['supplierId']);
  if (db.select('SELECT 1 FROM supplier WHERE id = ?', [supplier]).isEmpty) return false;
  final when = _ms(rec['at'] ?? rec['date'], at);
  final day = dayOf(DateTime.fromMillisecondsSinceEpoch(when));
  if (_dayClosed(db, day)) return false;
  final lines = <List<Object?>>[];
  for (final l in rec['items'] is List ? rec['items']! as List : const []) {
    if (l is! Map) continue;
    final pid = _str(l['productId']);
    final batch = _str(l['batchId']);
    final qty = _int(l['qty']);
    final credit = l['credit'] is num ? (l['credit']! as num).round() : 0;
    if (qty <= 0 || credit < 0 || db.select('SELECT 1 FROM batch WHERE id = ? AND product_id = ?', [batch, pid]).isEmpty) return false;
    final reason = _returnReasons.firstWhere((r) => r.toLowerCase() == _str(l['reason']).trim().toLowerCase(), orElse: () => 'Other');
    lines.add([pid, batch, qty, credit, qty * credit, reason]);
  }
  if (lines.isEmpty) return false;
  final refund = _str(rec['settle']) == 'cash';
  _ensureLinkUser(db);
  var number = _cut(_str(rec['number']).isEmpty ? 'CLOUD-${_cut(id, 12)}' : _str(rec['number']), 40);
  if (db.select('SELECT 1 FROM supplier_return WHERE number = ?', [number]).isNotEmpty) number = 'CLOUD-${_cut(id, 12)}';
  db.execute(
      'INSERT INTO supplier_return (id, number, supplier_id, at, day, user_id, settled, credit_note_no, refund_method, total, note) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [id, number, supplier, when, day, rxposUserId, refund ? 'refund' : 'credit', refund ? '' : _cut(_str(rec['creditNote']), 60),
        refund ? _kindOf(db, _accountFor(db, rec['bankId'], 'cash')) : '', lines.fold<int>(0, (a, l) => a + (l[4]! as int)),
        _cut('At another till${_byWho(rec, 'by')}${_str(rec['note']).trim().isEmpty ? '' : ': ${_str(rec['note']).trim()}'}', 200)]);
  for (var i = 0; i < lines.length; i++) {
    db.execute('INSERT INTO supplier_return_line (id, return_id, line_no, product_id, batch_id, qty, unit_credit, total, reason) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)', ['$id-${i + 1}', id, i + 1, ...lines[i]]);
  }
  return true;
}
