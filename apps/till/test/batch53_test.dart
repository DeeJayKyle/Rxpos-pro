// Batch 53 (docs/HANDOFF.md): what RxPos Pro keeps that the cloud keeps too goes up to it in the cloud's own shapes
// (lib/sync/rxpos_out.dart). Each record made here comes into another till as that till's record from the cloud.

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase here; // this till
  late AppDatabase there; // another till of the pharmacy
  final now = DateTime(2026, 12, 15, 9);
  final at = now.millisecondsSinceEpoch;
  const day = '2026-12-15';
  late String owner;
  late String product;
  late String batch;

  // The same row on the other till (a medicine there under its own barcode and name, as the sample data has its own).
  void copy(String table, String id, [Map<String, Object?> change = const {}]) {
    final r = {...here.select('SELECT * FROM $table WHERE id = ?', [id]).single, ...change};
    there.execute('INSERT INTO $table (${r.keys.join(', ')}) VALUES (${List.filled(r.length, '?').join(', ')})', r.values.toList());
  }

  List<Map<String, Object?>> out(String entity, String id) => rxposChangesFor(here, 'r-$entity-$id', entity, id, 'main');
  Map<String, Object?> rec(String entity, String id, String t) => out(entity, id).lastWhere((c) => c['t'] == t)['rec']! as Map<String, Object?>;
  /// Sends what this till made to the other till, as the cloud would, and says whether each one was taken.
  List<bool> send(String entity, String id) => [for (final c in out(entity, id)) applyRxposChange(there, c, branch: 'main')];

  setUp(() {
    here = AppDatabase.memory();
    there = AppDatabase.memory();
    SampleData.install(here, now: now);
    SampleData.install(there, now: now);
    owner = here.select("SELECT id FROM app_user WHERE role = 'owner' LIMIT 1").single['id']! as String;
    final b = here.select('SELECT b.id, b.product_id FROM batch b JOIN product p ON p.id = b.product_id WHERE p.is_kit = 0 LIMIT 1').single;
    batch = b['id']! as String;
    product = b['product_id']! as String;
    here.execute("INSERT INTO supplier (id, name, updated_at) VALUES ('sup-1', 'Test Supplies', 0)");
    copy('supplier', 'sup-1');
    copy('product', product, {'barcode': null, 'name': 'Copied medicine'});
    copy('batch', batch);
  });
  tearDown(() {
    here.close();
    there.close();
  });

  test('a delivery goes up with its movements, lines, packs and what was paid, and comes into another till', () {
    here.execute('INSERT INTO purchase (id, number, supplier_id, invoice_no, invoice_date, at, day, user_id, total, paid, paid_with, note) '
        "VALUES ('grn-1', 'W1-GRN000001', 'sup-1', 'INV 9', ?, ?, ?, ?, 60000, 20000, 'mobile_money', 'Monday van')", [day, at, day, owner]);
    here.execute("INSERT INTO purchase_line (id, purchase_id, line_no, product_id, batch_id, packs, pack_size, qty, total, unit_cost) "
        "VALUES ('grn-1-1', 'grn-1', 1, ?, ?, 6, 10, 60, 60000, 1000)", [product, batch]);
    here.execute("INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id) "
        "VALUES ('mv-1', ?, ?, ?, ?, 60, 'receive', 'purchase', 'grn-1', ?)", [at, day, batch, product, owner]);
    final changes = out('purchase', 'grn-1');
    expect(changes.map((c) => c['t']), ['batches', 'movements', 'purchases']);
    final p = rec('purchase', 'grn-1', 'purchases');
    expect([p['number'], p['supplierName'], p['invoice'], p['total'], p['paid'], p['bankId'], p['branchId']],
        ['W1-GRN000001', 'Test Supplies', 'INV 9', 60000, 20000, 'acct-momo', 'main']);
    final line = (p['items']! as List).single as Map;
    expect([line['qty'], line['cost'], line['batchId'], (line['pack'] as Map)['count'], (line['pack'] as Map)['size']], [60, 1000, batch, 6, 10]);

    expect(send('purchase', 'grn-1').last, isTrue);
    expect(there.select("SELECT total, paid, paid_with FROM purchase WHERE id = 'grn-1'").single.values, [60000, 20000, 'mobile_money']);
    expect(there.select("SELECT packs, pack_size, qty FROM purchase_line WHERE purchase_id = 'grn-1'").single.values, [6, 10, 60]);
  });

  test('accounts, bank moves, loans and payments to suppliers, insurers and lenders', () {
    here.execute("INSERT INTO money_account (id, name, kind, number, opening, updated_at) VALUES ('acc-stanbic', 'Stanbic', 'bank', '9030', 500000, ?)", [at]);
    expect(out('money_account', 'acct-cash'), isEmpty, reason: 'the cash drawer is the cloud\'s own');
    expect(send('money_account', 'acc-stanbic'), [isTrue]);
    expect(there.select("SELECT name, kind, number, opening FROM money_account WHERE id = 'acc-stanbic'").single.values, ['Stanbic', 'bank', '9030', 500000]);

    void move(String id, String kind, String from, String to) => here.execute(
        "INSERT INTO bank_move (id, number, kind, from_account, to_account, amount, at, day, user_id) VALUES (?, ?, ?, ?, ?, 100000, ?, ?, ?)",
        [id, 'W1-BM-$id', kind, from, to, at, day, owner]);
    move('bm-1', 'deposit', 'acct-cash', 'acc-stanbic');
    move('bm-2', 'withdrawal', 'acc-stanbic', 'acct-cash');
    move('bm-3', 'transfer', 'acc-stanbic', 'acct-momo');
    expect([for (final id in ['bm-1', 'bm-2', 'bm-3']) rec('bank_move', id, 'bankTx')['type']], ['Deposit', 'Withdrawal', 'Transfer']);
    for (final id in ['bm-1', 'bm-2', 'bm-3']) {
      expect(send('bank_move', id), [isTrue]);
    }
    expect(there.select('SELECT kind, from_account, to_account FROM bank_move ORDER BY id').map((r) => r.values).toList(), [
      ['deposit', 'acct-cash', 'acc-stanbic'],
      ['withdrawal', 'acc-stanbic', 'acct-cash'],
      ['transfer', 'acc-stanbic', 'acct-momo'],
    ]);

    here.execute("INSERT INTO loan (id, number, lender, amount, interest_bp, due_day, account_id, purpose, at, day, user_id) "
        "VALUES ('loan-1', 'W1-LN1', 'Centenary Bank', 1000000, 1250, '2027-06-30', 'acc-stanbic', 'Stock', ?, ?, ?)", [at, day, owner]);
    expect(rec('loan', 'loan-1', 'loans')['interestRate'], 12.5);
    expect(send('loan', 'loan-1'), [isTrue]);
    here.execute("INSERT INTO loan_payment (id, number, loan_id, amount, account_id, at, day, user_id) VALUES ('lp-1', 'W1-LP1', 'loan-1', 50000, 'acct-cash', ?, ?, ?)",
        [at + 1, day, owner]);
    expect(rec('loan_payment', 'lp-1', 'payments')['bankId'], 'cash-drawer');
    expect(send('loan_payment', 'lp-1'), [isTrue]);
    expect(there.select("SELECT interest_bp, account_id FROM loan WHERE id = 'loan-1'").single.values, [1250, 'acc-stanbic']);
    expect(there.select("SELECT amount, account_id FROM loan_payment WHERE id = 'lp-1'").single.values, [50000, 'acct-cash']);

    // A supplier is paid only what the other till owes it, so the delivery goes first.
    here.execute("INSERT INTO purchase (id, number, supplier_id, invoice_date, at, day, user_id, total, paid) VALUES ('grn-2', 'W1-GRN2', 'sup-1', ?, ?, ?, ?, 30000, 0)",
        [day, at, day, owner]);
    here.execute("INSERT INTO purchase_line (id, purchase_id, line_no, product_id, batch_id, packs, pack_size, qty, total, unit_cost) "
        "VALUES ('grn-2-1', 'grn-2', 1, ?, ?, 30, 1, 30, 30000, 1000)", [product, batch]);
    here.execute("INSERT INTO supplier_payment (id, number, supplier_id, amount, method, at, day, user_id, account_id) "
        "VALUES ('sp-1', 'W1-SP1', 'sup-1', 30000, 'bank', ?, ?, ?, 'acc-stanbic')", [at + 2, day, owner]);
    expect(rec('supplier_payment', 'sp-1', 'payments'), containsPair('kind', 'supplier'));
    expect(send('purchase', 'grn-2').last, isTrue);
    expect(send('supplier_payment', 'sp-1'), [isTrue]);
    expect(there.select("SELECT amount, account_id FROM supplier_payment WHERE id = 'sp-1'").single.values, [30000, 'acc-stanbic']);

    here.execute("INSERT INTO insurer (id, name, created_at, updated_at) VALUES ('ins-1', 'Jubilee', ?, ?)", [at, at]);
    here.execute("INSERT INTO insurer_payment (id, number, insurer_id, amount, method, at, day, user_id) VALUES ('ip-1', 'W1-IP1', 'ins-1', 80000, 'bank', ?, ?, ?)",
        [at, day, owner]);
    final ip = rec('insurer_payment', 'ip-1', 'payments');
    expect([ip['kind'], ip['partyId'], ip['amount'], ip['bankId']], ['insurer', 'ins-1', 80000, 'acct-bank']);
  });

  test('a return to a supplier, a purchase order, an insurer, staff and attendance', () {
    here.execute("INSERT INTO supplier_return (id, number, supplier_id, at, day, user_id, settled, credit_note_no, total) "
        "VALUES ('rt-1', 'W1-RT1', 'sup-1', ?, ?, ?, 'credit', 'CN 4', 2000)", [at, day, owner]);
    here.execute("INSERT INTO supplier_return_line (id, return_id, line_no, product_id, batch_id, qty, unit_credit, total, reason) "
        "VALUES ('rt-1-1', 'rt-1', 1, ?, ?, 2, 1000, 2000, 'Damaged')", [product, batch]);
    final r = rec('supplier_return', 'rt-1', 'supplierReturns');
    expect([r['settle'], r['creditNote'], r['total'], ((r['items']! as List).single as Map)['reason']], ['credit', 'CN 4', 2000, 'Damaged']);
    expect(send('supplier_return', 'rt-1'), [isTrue]);
    expect(there.select("SELECT settled, credit_note_no, total FROM supplier_return WHERE id = 'rt-1'").single.values, ['credit', 'CN 4', 2000]);

    here.execute("INSERT INTO purchase_order (id, number, supplier_id, status, created_at, created_by, updated_at) VALUES ('po-1', 'W1-PO1', 'sup-1', 'draft', ?, ?, ?)",
        [at, owner, at]);
    here.execute("INSERT INTO purchase_order_line (id, order_id, line_no, product_id, qty, unit_cost) VALUES ('po-1-1', 'po-1', 1, ?, 40, 900)", [product]);
    expect(rec('purchase_order', 'po-1', 'purchaseOrders')['status'], 'Draft');
    expect(send('purchase_order', 'po-1'), [isTrue]);
    expect(there.select("SELECT status FROM purchase_order WHERE id = 'po-1'").single['status'], 'draft');
    here.execute("UPDATE purchase_order SET status = 'deleted', deleted_at = ?, deleted_by = ?, updated_at = ? WHERE id = 'po-1'", [at + 5, owner, at + 5]);
    expect(out('purchase_order', 'po-1').single['deleted'], isTrue);
    expect(send('purchase_order', 'po-1'), [isTrue]);
    expect(there.select("SELECT status FROM purchase_order WHERE id = 'po-1'").single['status'], 'deleted');

    here.execute("INSERT INTO insurer (id, name, email, created_at, updated_at) VALUES ('ins-2', 'AAR', 'claims@example.com', ?, ?)", [at, at]);
    here.execute("INSERT INTO insurer_scheme (id, insurer_id, name, copay_bp, copay_fixed, cover_limit, updated_at) VALUES ('sch-1', 'ins-2', 'Gold', 1000, 0, 500000, ?)", [at]);
    expect(((rec('insurer', 'ins-2', 'insurers')['schemes']! as List).single as Map)['copayPct'], 10);
    expect(send('insurer', 'ins-2'), [isTrue]);
    expect(there.select("SELECT copay_bp, cover_limit FROM insurer_scheme WHERE id = 'sch-1'").single.values, [1000, 500000]);

    here.execute("INSERT INTO staff_member (id, name, job, basic, paid_by, pay_to, updated_at) VALUES ('st-1', 'Joan', 'Dispenser', 900000, 'mobile_money', '0772 000 111', ?)", [at]);
    here.execute("INSERT INTO attendance (id, staff_id, day, status, overtime_hours, updated_at) VALUES ('att-x', 'st-1', ?, 'present', 2, ?)", [day, at]);
    expect(rec('staff_member', 'st-1', 'employees')['paymentMethod'], 'Mobile Money');
    expect(out('attendance', 'att-x').single['id'], 'st-1-$day', reason: 'the cloud names a day of attendance by the person and the day');
    expect(send('staff_member', 'st-1'), [isTrue]);
    expect(send('attendance', 'att-x'), [isTrue]);
    expect(there.select("SELECT paid_by, pay_to, basic FROM staff_member WHERE id = 'st-1'").single.values, ['mobile_money', '0772 000 111', 900000]);
    expect(there.select("SELECT status, overtime_hours FROM attendance WHERE staff_id = 'st-1'").single.values, ['present', 2.0]);
  });

  test('storage readings, calendar events, note pages and missed sales', () {
    here.execute("INSERT INTO storage_reading (id, branch_id, place, temp_tenths, humidity, in_range, at, day, user_id) VALUES ('sr-1', 'main', 'fridge', 45, 60, 1, ?, ?, ?)",
        [at, day, owner]);
    final t = rec('storage_reading', 'sr-1', 'tempLogs');
    expect([t['place'], t['temp'], t['humidity']], ['Fridge', 4.5, 60]);
    expect(send('storage_reading', 'sr-1'), [isTrue]);
    expect(there.select("SELECT place, temp_tenths FROM storage_reading WHERE id = 'sr-1'").single.values, ['fridge', 45]);

    here.execute("INSERT INTO calendar_event (id, title, day, start_time, end_time, notes, created_by, updated_at) VALUES ('ev-1', 'NDA visit', ?, '10:00', '11:00', 'Bring the register', ?, ?)",
        [day, owner, at]);
    expect(send('calendar_event', 'ev-1'), [isTrue]);
    expect(there.select("SELECT title, start_time, end_time FROM calendar_event WHERE id = 'ev-1'").single.values, ['NDA visit', '10:00', '11:00']);
    here.execute("UPDATE calendar_event SET deleted = 1, updated_at = ? WHERE id = 'ev-1'", [at + 9]);
    expect(out('calendar_event', 'ev-1').single['deleted'], isTrue);

    here.execute("INSERT INTO note_page (id, title, icon, blocks, created_by, updated_at) VALUES ('np-1', 'Opening checklist', 'checklist', ?, ?, ?)",
        ['[{"id":"b1","type":"todo","text":"Read the fridge","checked":false}]', owner, at]);
    expect(rec('note_page', 'np-1', 'notes')['icon'], '✅');
    expect(send('note_page', 'np-1'), [isTrue]);
    expect(there.select("SELECT title, icon FROM note_page WHERE id = 'np-1'").single.values, ['Opening checklist', 'checklist'],
        reason: 'the icon comes back as this till names it');

    here.execute("INSERT INTO missed_sale (id, at, day, user_id, product_id, name, qty, reason) VALUES ('ms-1', ?, ?, ?, ?, 'Panadol', 3, 'out')",
        [at, day, owner, product]);
    expect(send('missed_sale', 'ms-1'), [isTrue]);
    expect(there.select("SELECT qty, reason FROM missed_sale WHERE id = 'ms-1'").single.values, [3, 'out']);
  });

  test('the first send holds this till\'s own records, never what came from the cloud', () {
    applyRxposChange(here, {'t': 'banks', 'id': 'cloud-bank', 'at': now.toUtc().toIso8601String(), 'rec': {'id': 'cloud-bank', 'name': 'DFCU'}}, branch: 'main');
    here.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('banks', 'cloud-bank', '{}', 0)");
    here.execute("INSERT INTO money_account (id, name, kind, updated_at) VALUES ('own-bank', 'Stanbic', 'bank', ?)", [at]);
    final seed = rxposSeedItems(here);
    expect(seed, contains(('money_account', 'own-bank')));
    expect(seed, isNot(contains(('money_account', 'cloud-bank'))));
    expect(seed, isNot(contains(('money_account', 'acct-cash'))));
  });
}
