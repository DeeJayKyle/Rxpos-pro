// Batch 50 (docs/HANDOFF.md): the money the pharmacy's other tills keep in the cloud comes into RxPos Pro's money
// pages (lib/sync/rxpos_money.dart). Money records are never changed here, so each comes in once.

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 15, 9);
  String iso(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
  bool put(String t, String id, Map<String, Object?> rec, {int at = 0}) =>
      applyRxposChange(db, {'t': t, 'id': id, 'at': iso(at), 'rec': {'id': id, ...rec}});
  int one(String sql, [List<Object?> args = const []]) => db.select(sql, args).single.values.first! as int;

  late String product;
  late String batch;
  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    db.execute("INSERT INTO supplier (id, name, updated_at) VALUES ('sup-1', 'Test Supplies', 0)");
    final b = db.select('SELECT b.id, b.product_id FROM batch b JOIN product p ON p.id = b.product_id WHERE p.is_kit = 0 LIMIT 1').single;
    batch = b['id']! as String;
    product = b['product_id']! as String;
  });
  tearDown(() => db.close());

  test('accounts, deposits and transfers: the cloud drawer is Cash at hand; each move comes in once', () {
    expect(put('banks', 'bank-stanbic', {'name': 'Stanbic', 'account': '9030', 'opening': 500000}), isTrue);
    expect(put('banks', 'cash-drawer', {'name': 'Cash drawer'}), isFalse);
    expect(db.select("SELECT kind, number, opening FROM money_account WHERE id = 'bank-stanbic'").single.values, ['bank', '9030', 500000]);
    expect(put('bankTx', 'tx-1', {'date': iso(0), 'type': 'Deposit', 'bankId': 'bank-stanbic', 'amount': 200000, 'ref': 'SLIP 4', 'by': 'Amina'}), isTrue);
    expect(put('bankTx', 'tx-1', {'date': iso(0), 'type': 'Deposit', 'bankId': 'bank-stanbic', 'amount': 999}, at: 5), isFalse,
        reason: 'money records are never changed');
    expect(put('bankTx', 'tx-2', {'date': iso(1), 'type': 'Transfer', 'fromId': 'bank-stanbic', 'toId': 'cash-drawer', 'amount': 50000}), isTrue);
    expect(db.select('SELECT kind, from_account, to_account, amount, note FROM bank_move ORDER BY at').map((r) => r.values).toList(), [
      ['deposit', 'acct-cash', 'bank-stanbic', 200000, 'At another till by Amina'],
      ['transfer', 'bank-stanbic', 'acct-cash', 50000, 'At another till'],
    ]);
  });

  test('a loan and its repayment', () {
    expect(put('loans', 'loan-1', {'lender': 'Centenary Bank', 'date': iso(0), 'amount': 1000000, 'interestRate': 12.5, 'dueDate': '2027-06-30'}), isTrue);
    expect(db.select("SELECT interest_bp, due_day, account_id FROM loan WHERE id = 'loan-1'").single.values, [1250, '2027-06-30', 'acct-bank']);
    expect(put('payments', 'pay-l1', {'kind': 'loan', 'partyId': 'loan-1', 'date': iso(2), 'amount': 100000, 'method': 'Cash', 'bankId': 'cash-drawer'}), isTrue);
    expect(put('payments', 'pay-l2', {'kind': 'loan', 'partyId': 'no-such-loan', 'date': iso(2), 'amount': 100000}), isFalse);
    expect(one("SELECT amount FROM loan_payment WHERE loan_id = 'loan-1'"), 100000);
  });

  test('a delivery, a payment to the supplier and a return: what is owed follows, and stock is not touched', () {
    final stock = one('SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE batch_id = ?', [batch]);
    expect(put('purchases', 'grn-1', {'number': 'GRN-0007', 'supplierId': 'sup-1', 'invoice': 'INV 55', 'date': '2026-12-15', 'receivedBy': 'Amina',
      'total': 60000, 'paid': 10000, 'bankId': 'cash-drawer', 'branchId': 'main',
      'items': [{'productId': product, 'batchId': batch, 'qty': 60, 'cost': 1000, 'pack': {'name': 'Box', 'size': 10, 'count': 6}}]}), isTrue);
    expect(put('purchases', 'grn-2', {'supplierId': 'sup-1', 'branchId': 'br-2', 'items': [{'productId': product, 'batchId': batch, 'qty': 1, 'cost': 1}]}), isFalse,
        reason: 'another branch\'s delivery');
    expect(db.select("SELECT number, total, paid, paid_with, note FROM purchase WHERE id = 'grn-1'").single.values,
        ['GRN-0007', 60000, 10000, 'cash', 'Received at another till by Amina']);
    expect(db.select("SELECT packs, pack_size, qty, unit_cost FROM purchase_line WHERE purchase_id = 'grn-1'").single.values, [6, 10, 60, 1000]);
    expect(one('SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE batch_id = ?', [batch]), stock, reason: 'the other till\'s movement brings the stock');

    expect(put('payments', 'pay-s1', {'kind': 'supplier', 'partyId': 'sup-1', 'date': iso(3), 'amount': 20000, 'method': 'Mobile Money'}), isTrue);
    expect(db.select("SELECT method, account_id FROM supplier_payment WHERE id = 'pay-s1'").single.values, ['mobile_money', 'acct-momo']);
    expect(put('supplierReturns', 'rt-1', {'number': 'RT-0002', 'supplierId': 'sup-1', 'settle': 'credit', 'creditNote': 'CN 9', 'branchId': 'main', 'at': iso(4),
      'items': [{'productId': product, 'batchId': batch, 'qty': 5, 'credit': 1000, 'reason': 'Damaged'}]}), isTrue);
    expect(put('payments', 'pay-s2', {'kind': 'supplier', 'partyId': 'sup-1', 'date': iso(5), 'amount': 30000}), isFalse,
        reason: 'more than is owed here: 60,000 - 10,000 - 20,000 - 5,000 = 25,000');
    expect(put('payments', 'pay-s3', {'kind': 'supplier', 'partyId': 'sup-1', 'date': iso(5), 'amount': 25000}), isTrue);
  });

  test('nothing lands on a day this till has closed', () {
    db.execute("INSERT INTO day_close (day, closed_at, user_id) SELECT '2026-12-15', 0, id FROM app_user LIMIT 1");
    expect(put('bankTx', 'tx-9', {'date': iso(0), 'type': 'Deposit', 'amount': 1000}), isFalse);
  });
}
