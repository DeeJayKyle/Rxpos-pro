part of 'rxpos_link.dart';

// Batch 53 (docs/HANDOFF.md): what RxPos Pro keeps that the cloud keeps too goes up to it, in the cloud's own shapes,
// so the cloud and every other till see Pro's deliveries, payments to suppliers and insurers, money accounts and the
// moves between them, loans and their repayments, returns to suppliers, purchase orders, insurers and their schemes,
// staff and attendance, storage readings, calendar events, note pages and missed sales. Each is the reverse of the
// matching record that comes down (rxpos_money.dart, rxpos_more.dart). A record that came from the cloud is never
// sent back: it makes no change record here, and the first send leaves out what is kept from the cloud.

/// The cloud's name for a money account of this till: the cash drawer is the cloud's own.
String? _cloudBank(Object? accountId, Object? method) {
  final a = _str(accountId);
  if (a == 'acct-cash') return _cloudDrawer;
  if (a.isNotEmpty) return a;
  return switch (_str(method)) {
    'cash' => _cloudDrawer,
    'mobile_money' => 'acct-momo',
    'bank' || 'card' || 'cheque' => 'acct-bank',
    _ => null,
  };
}

const _noteEmoji = {
  'page': '📄', 'checklist': '✅', 'pill': '💊', 'fridge': '🧊', 'handover': '🤝', 'meeting': '🗓️', 'shield': '🛡️', 'cash': '💵',
  'truck': '🚚', 'clean': '🧹', 'phone': '📞', 'star': '⭐', 'warning': '⚠️', 'book': '📖', 'people': '👥', 'clock': '⏰',
  'calendar': '📅', 'idea': '💡',
};

/// A note page icon that came as the cloud's emoji, as this till names it.
String? _noteIconOf(Object? emoji) {
  for (final e in _noteEmoji.entries) {
    if (e.value == emoji) return e.key;
  }
  return null;
}

String _who(AppDatabase db, Object? userId) =>
    db.select('SELECT name FROM app_user WHERE id = ?', [userId]).firstOrNull?['name'] as String? ?? '';

const _poStatus = {'requested': 'Requested', 'draft': 'Draft', 'sent': 'Sent', 'received': 'Received'};
const _staffPay = {'cash': 'Cash', 'mobile_money': 'Mobile Money', 'bank': 'Bank Transfer', 'cheque': 'Cheque'};

/// The cloud records for one more kind of change record of this till. False: not one of these kinds.
bool _rxposOut(
  AppDatabase db,
  String entity,
  String id,
  String branch,
  void Function(String t, String id, Map<String, Object?> rec, int at) add,
  void Function(String t, String id, int at) gone,
  void Function(String where, List<Object?> args) movements,
) {
  switch (entity) {
    case 'purchase':
      movements('m.doc_type = ? AND m.doc_id = ?', ['purchase', id]);
      final r = db.select('SELECT * FROM purchase WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final supplier = db.select('SELECT name FROM supplier WHERE id = ?', [r['supplier_id']]).firstOrNull?['name'];
      final items = [
        for (final l in db.select(
            'SELECT l.*, p.name, b.batch_no, b.expiry, '
            '(SELECT name FROM product_pack k WHERE k.product_id = l.product_id AND k.size = l.pack_size LIMIT 1) AS pack_name '
            'FROM purchase_line l JOIN product p ON p.id = l.product_id JOIN batch b ON b.id = l.batch_id WHERE l.purchase_id = ? ORDER BY l.line_no',
            [id]))
          {
            'productId': l['product_id'], 'name': l['name'], 'qty': l['qty'], 'cost': l['unit_cost'], 'batch': l['batch_no'],
            'expiry': l['expiry'] ?? '', 'batchId': l['batch_id'],
            if ((l['pack_size']! as int) > 1)
              'pack': {'name': l['pack_name'] ?? 'Pack', 'size': l['pack_size'], 'count': l['packs'], 'cost': (l['total']! as int) ~/ (l['packs']! as int)},
          },
      ];
      final paid = r['paid']! as int;
      add('purchases', id, {
        'id': id, 'number': r['number'], 'supplierId': r['supplier_id'], 'supplierName': supplier ?? '—', 'invoice': r['invoice_no'],
        'notes': r['note'], 'date': r['invoice_date'], 'receivedAt': _iso(r['at']! as int), 'receivedBy': _who(db, r['user_id']),
        'total': r['total'], 'paid': paid, 'bankId': paid > 0 ? _cloudBank(null, r['paid_with']) : _cloudDrawer, 'branchId': branch,
        'items': items, 'source': 'RxPos Pro',
      }, r['at']! as int);
    case 'supplier_payment' || 'insurer_payment' || 'loan_payment':
      final (table, kind, party) = switch (entity) {
        'supplier_payment' => ('supplier_payment', 'supplier', 'supplier_id'),
        'insurer_payment' => ('insurer_payment', 'insurer', 'insurer_id'),
        _ => ('loan_payment', 'loan', 'loan_id'),
      };
      final r = db.select('SELECT * FROM $table WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final account = r['account_id'];
      final method = entity == 'loan_payment' ? _kindOf(db, account! as String) : r['method'];
      add('payments', id, {
        'id': id, 'kind': kind, 'partyId': r[party], 'amount': r['amount'], 'date': r['day'], 'method': _moneyName[method] ?? 'Cash',
        'bankId': _cloudBank(account, method), 'ref': r['reference'],
        'note': [r['number'], r['note']].where((x) => '$x'.isNotEmpty).join(' · '), 'by': _who(db, r['user_id']), 'source': 'RxPos Pro',
      }, r['at']! as int);
    case 'money_account':
      if (id == 'acct-cash') return true; // the cloud's own cash drawer
      final r = db.select('SELECT * FROM money_account WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      add('banks', id, {
        'id': id, 'name': r['name'], 'account': r['number'], 'branch': r['bank_branch'], 'opening': r['opening'],
        if (r['active'] == 0) 'archived': true, 'updatedAt': _iso(at),
      }, at);
    case 'bank_move':
      final r = db.select('SELECT * FROM bank_move WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final from = _cloudBank(r['from_account'], null)!;
      final to = _cloudBank(r['to_account'], null)!;
      final base = {
        'id': id, 'date': r['day'], 'amount': r['amount'], 'ref': r['reference'],
        'note': [r['number'], r['note']].where((x) => '$x'.isNotEmpty).join(' · '), 'by': _who(db, r['user_id']), 'source': 'RxPos Pro',
      };
      add('bankTx', id, {
        ...base,
        ...(from == _cloudDrawer
            ? {'type': 'Deposit', 'bankId': to}
            : to == _cloudDrawer
                ? {'type': 'Withdrawal', 'bankId': from}
                : {'type': 'Transfer', 'fromId': from, 'toId': to}),
      }, r['at']! as int);
    case 'loan':
      final r = db.select('SELECT * FROM loan WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      add('loans', id, {
        'id': id, 'lender': r['lender'], 'date': r['day'], 'amount': r['amount'], 'interestRate': (r['interest_bp']! as int) / 100,
        'dueDate': r['due_day'] ?? '', 'bankId': _cloudBank(r['account_id'], null), 'purpose': r['purpose'], 'ref': r['number'],
        'by': _who(db, r['user_id']), 'source': 'RxPos Pro',
      }, r['at']! as int);
    case 'supplier_return':
      movements('m.doc_type = ? AND m.doc_id = ?', ['supplier_return', id]);
      final r = db.select('SELECT * FROM supplier_return WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final supplier = db.select('SELECT name FROM supplier WHERE id = ?', [r['supplier_id']]).firstOrNull?['name'];
      final refund = r['settled'] == 'refund';
      add('supplierReturns', id, {
        'id': id, 'number': r['number'], 'date': r['day'], 'supplierId': r['supplier_id'], 'supplierName': supplier ?? '—',
        'creditNote': r['credit_note_no'], 'settle': refund ? 'cash' : 'credit',
        if (refund) 'bankId': _cloudBank(null, r['refund_method']), 'note': r['note'],
        'items': [
          for (final l in db.select(
              'SELECT l.*, p.name, b.batch_no, b.expiry FROM supplier_return_line l JOIN product p ON p.id = l.product_id '
              'JOIN batch b ON b.id = l.batch_id WHERE l.return_id = ? ORDER BY l.line_no',
              [id]))
            {
              'productId': l['product_id'], 'name': l['name'], 'batchId': l['batch_id'], 'batch': l['batch_no'], 'expiry': l['expiry'] ?? '',
              'qty': l['qty'], 'credit': l['unit_credit'], 'reason': l['reason'],
            },
        ],
        'total': r['total'], 'branchId': branch, 'by': _who(db, r['user_id']), 'at': _iso(r['at']! as int), 'source': 'RxPos Pro',
      }, r['at']! as int);
    case 'purchase_order':
      final r = db.select('SELECT * FROM purchase_order WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      if (r['status'] == 'deleted') {
        gone('purchaseOrders', id, at);
        return true;
      }
      final supplier = db.select('SELECT name FROM supplier WHERE id = ?', [r['supplier_id']]).firstOrNull?['name'];
      add('purchaseOrders', id, {
        'id': id, 'number': r['number'], 'date': _iso(r['created_at']! as int), 'status': _poStatus[r['status']] ?? 'Draft',
        'branchId': branch, 'supplierId': r['supplier_id'], 'supplierName': supplier ?? 'Any supplier', 'createdBy': _who(db, r['created_by']),
        if (r['status'] == 'requested') 'requestedBy': _who(db, r['created_by']),
        if (r['approved_by'] != null) ...{'approvedBy': _who(db, r['approved_by']), 'approvedAt': _iso(r['approved_at']! as int)},
        if (r['received_at'] != null) ...{'receivedAt': dayOf(DateTime.fromMillisecondsSinceEpoch(r['received_at']! as int)), 'purchaseId': r['purchase_id']},
        'note': r['note'],
        'items': [
          for (final l in db.select(
              'SELECT l.*, p.name FROM purchase_order_line l JOIN product p ON p.id = l.product_id WHERE l.order_id = ? ORDER BY l.line_no', [id]))
            {'productId': l['product_id'], 'name': l['name'], 'qty': l['qty'], 'cost': l['unit_cost'] ?? 0},
        ],
        'updatedAt': _iso(at), 'source': 'RxPos Pro',
      }, at);
    case 'insurer':
      final r = db.select('SELECT * FROM insurer WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      add('insurers', id, {
        'id': id, 'name': r['name'], 'phone': r['phone'], 'email': r['email'], if (r['archived'] == 1) 'archived': true,
        'schemes': [
          for (final s in db.select('SELECT * FROM insurer_scheme WHERE insurer_id = ? AND archived = 0 ORDER BY name', [id]))
            {'id': s['id'], 'name': s['name'], 'copayPct': (s['copay_bp']! as int) / 100, 'copayFixed': s['copay_fixed'], 'limit': s['cover_limit']},
        ],
        'updatedAt': _iso(at),
      }, at);
    case 'staff_member':
      final r = db.select('SELECT * FROM staff_member WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      add('employees', id, {
        'id': id, 'name': r['name'], 'jobTitle': r['job'], 'phone': r['phone'], 'startDate': r['started'] ?? '',
        'basicSalary': r['basic'], 'allowances': r['allowances'], 'overtimeRate': r['overtime_rate'], 'paye': r['paye'] == 1,
        'nssf': r['nssf'] == 1, 'nssfNo': r['nssf_no'], 'tin': r['tin'], 'paymentMethod': _staffPay[r['paid_by']] ?? 'Cash',
        'account': r['pay_to'], 'active': r['active'] == 1, 'updatedAt': _iso(at),
      }, at);
    case 'attendance':
      final r = db.select('SELECT * FROM attendance WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      // The cloud keeps one record a person a day, named by both.
      add('attendance', '${r['staff_id']}-${r['day']}', {
        'id': '${r['staff_id']}-${r['day']}', 'employeeId': r['staff_id'], 'date': r['day'], 'status': r['status'],
        'overtimeHours': r['overtime_hours'], 'note': '', 'source': 'RxPos Pro',
      }, r['updated_at']! as int);
    case 'storage_reading':
      final r = db.select('SELECT * FROM storage_reading WHERE id = ?', [id]).firstOrNull;
      // A reading is never rewritten in the cloud; one struck through here stays as it was first sent.
      if (r == null || r['struck_at'] != null) return true;
      final place = r['place']! as String;
      add('tempLogs', id, {
        'id': id, 'at': _iso(r['at']! as int), 'place': '${place[0].toUpperCase()}${place.substring(1)}', 'temp': (r['temp_tenths']! as int) / 10,
        'humidity': r['humidity'], 'note': r['note'], 'by': _who(db, r['user_id']), 'branchId': branch,
      }, r['at']! as int);
    case 'calendar_event':
      final r = db.select('SELECT * FROM calendar_event WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      if (r['deleted'] == 1) {
        gone('events', id, at);
        return true;
      }
      add('events', id, {
        'id': id, 'title': r['title'], 'date': r['day'], 'time': r['start_time'] ?? '', 'endTime': r['end_time'] ?? '',
        'repeat': r['repeat'], 'repeatUntil': r['repeat_until'] ?? '', 'notes': r['notes'], 'createdBy': _who(db, r['created_by']),
        'updatedAt': _iso(at),
      }, at);
    case 'note_page':
      final r = db.select('SELECT * FROM note_page WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      final at = r['updated_at']! as int;
      if (r['deleted'] == 1) {
        gone('notes', id, at);
        return true;
      }
      add('notes', id, {
        'id': id, 'title': r['title'], 'icon': _noteEmoji[r['icon']] ?? '📄', 'cover': r['cover'], 'parentId': r['parent_id'],
        'blocks': jsonDecode(r['blocks']! as String), 'position': r['position'], 'createdBy': _who(db, r['created_by']),
        'createdById': r['created_by'], 'updatedAt': _iso(at),
      }, at);
    case 'missed_sale':
      final r = db.select('SELECT * FROM missed_sale WHERE id = ?', [id]).firstOrNull;
      if (r == null) return true;
      add('missedSales', id, {
        'id': id, 'productId': r['product_id'], 'name': r['name'], 'qty': r['qty'], 'user': _who(db, r['user_id']), 'branchId': branch,
        'reason': 'out', 'date': _iso(r['at']! as int),
      }, r['at']! as int);
    default:
      return false;
  }
  return true;
}

/// What the first send adds of these kinds, oldest first: this till's own, never what was kept from the cloud. Deliveries
/// and returns to suppliers come with the stock documents.
List<(String, String)> _everythingMore(AppDatabase db) {
  List<(String, String)> rows(String entity, String sql) => [for (final r in db.select(sql)) (entity, r['id']! as String)];
  String mine(String t) => "id NOT IN (SELECT id FROM rxpos_record WHERE t = '$t')";
  const link = "'rxpos-link'";
  return [
    ...rows('money_account', "SELECT id FROM money_account WHERE id <> 'acct-cash' AND ${mine('banks')} ORDER BY rowid"),
    ...rows('insurer', 'SELECT id FROM insurer WHERE ${mine('insurers')} ORDER BY created_at'),
    ...rows('staff_member', 'SELECT id FROM staff_member WHERE ${mine('employees')} ORDER BY rowid'),
    ...rows('loan', 'SELECT id FROM loan WHERE user_id <> $link ORDER BY at'),
    ...rows('purchase_order', 'SELECT id FROM purchase_order WHERE created_by <> $link ORDER BY created_at'),
    ...rows('supplier_payment', 'SELECT id FROM supplier_payment WHERE user_id <> $link ORDER BY at'),
    ...rows('insurer_payment', 'SELECT id FROM insurer_payment WHERE user_id <> $link ORDER BY at'),
    ...rows('loan_payment', 'SELECT id FROM loan_payment WHERE user_id <> $link ORDER BY at'),
    ...rows('bank_move', 'SELECT id FROM bank_move WHERE user_id <> $link ORDER BY at'),
    ...rows('attendance', 'SELECT id FROM attendance a WHERE (a.staff_id || \'-\' || a.day) NOT IN '
        "(SELECT id FROM rxpos_record WHERE t = 'attendance') ORDER BY updated_at"),
    ...rows('storage_reading', 'SELECT id FROM storage_reading WHERE user_id <> $link ORDER BY at'),
    ...rows('calendar_event', 'SELECT id FROM calendar_event WHERE created_by <> $link ORDER BY updated_at'),
    ...rows('note_page', 'SELECT id FROM note_page WHERE created_by <> $link ORDER BY position, updated_at'),
    ...rows('missed_sale', 'SELECT id FROM missed_sale WHERE user_id <> $link ORDER BY at'),
  ];
}

/// The records of these kinds that the first send takes up (for the tests).
List<(String, String)> rxposSeedItems(AppDatabase db) => _everythingMore(db);
