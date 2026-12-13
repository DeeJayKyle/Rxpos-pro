import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/docs.dart' show openShiftId;
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/supplier_returns.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Purchasing buying;
  late SupplierReturns returns;
  late Session owner;
  late Session cashier;
  late String sid;
  late String batchId;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    buying = Purchasing(db);
    returns = SupplierReturns(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
    sid = buying.saveSupplier(owner, name: 'Abacus Pharma', now: now);
    final amox = catalog.search('Amoxicillin 500 mg', today).firstWhere((p) => p.name == 'Amoxicillin 500 mg').id;
    final (pid, _) = buying.receive(
        owner,
        Delivery(supplierId: sid, invoiceDate: today, lines: [
          ReceiveLine(productId: amox, packs: 5, packSize: 10, total: 100000, batchNo: 'AX1', expiry: '2028-06-30'),
        ]),
        now: now);
    batchId = db.select('SELECT batch_id FROM purchase_line WHERE purchase_id = ?', [pid]).first['batch_id']! as String;
  });
  tearDown(() => db.close());

  int qtyOf(String batch) => db.select('SELECT qty FROM batch WHERE id = ?', [batch]).first['qty']! as int;

  test('the batch knows the supplier it came from, and a new line starts with the whole batch at its cost', () {
    final b = returns.batch(batchId)!;
    expect(b.supplierId, sid);
    expect(b.qty, 50);
    expect(b.cost, 2000);
    expect(SupplierReturns.defaultReason(b, today), 'Damaged');
    expect(returns.batches(query: 'AX1').single.batchId, batchId);
  });

  test('the checks: a supplier, lines, a batch with enough in it, a reason, and someone who may do it', () {
    SupplierReturnLine line(int qty, {String reason = 'Damaged'}) => SupplierReturnLine(batchId: batchId, qty: qty, unitCredit: 2000, reason: reason);
    expect(() => returns.save(owner, supplierId: null, lines: [line(1)], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: const [], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: [line(0)], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: [line(51)], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: [line(30), line(30)], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: [line(1, reason: 'Bored')], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(owner, supplierId: sid, lines: [line(1)], settled: 'refund', refundMethod: 'gold', now: now), throwsA(isA<StockRefused>()));
    expect(() => returns.save(cashier, supplierId: sid, lines: [line(1)], settled: 'credit', now: now), throwsA(isA<StockRefused>()));
    expect(qtyOf(batchId), 50);
    expect(db.select('SELECT COUNT(*) AS n FROM supplier_return').first['n'], 0);
  });

  test('a credit note takes the stock out of its batch and off what is owed, and is never changed', () {
    expect(buying.owedTo(sid), 100000);
    final number = returns.save(owner,
        supplierId: sid,
        lines: [SupplierReturnLine(batchId: batchId, qty: 20, unitCredit: 2000, reason: 'Damaged')],
        settled: 'credit',
        creditNoteNo: 'CN-881',
        now: now);
    expect(number, contains('RT'));
    expect(qtyOf(batchId), 30);
    expect(buying.owedTo(sid), 60000);
    expect(Sales(db).recheckStock(), isEmpty);
    final row = returns.list().single;
    expect(row.total, 40000);
    expect(row.settledWords, 'Credit note CN-881');
    expect(returns.doneWords(number), contains('off what you owe Abacus Pharma'));
    // The stock card and the movements report name it.
    final amox = db.select('SELECT product_id FROM batch WHERE id = ?', [batchId]).first['product_id']! as String;
    final card = Medicines(db).card(amox);
    expect(card.first.kindLabel, 'Back to supplier');
    expect(card.first.document, number);
    expect(Reports(db).movements(from: today, to: today).any((m) => m.kind == 'supplier_return' && m.units == -20), isTrue);
    // Paying more than is now owed is refused, by the code and by the database.
    expect(() => buying.pay(owner, supplierId: sid, amount: 60001, method: 'bank', now: now), throwsA(isA<StockRefused>()));
    buying.pay(owner, supplierId: sid, amount: 60000, method: 'bank', now: now);
    expect(buying.owedTo(sid), 0);
    // Never changed, and shared with the cloud as one record with its lines.
    expect(() => db.execute('UPDATE supplier_return SET total = 0'), throwsA(anything));
    expect(() => db.execute('DELETE FROM supplier_return_line'), throwsA(anything));
    final rec = db.select("SELECT payload FROM change_record WHERE entity = 'supplier_return'").single['payload']! as String;
    final data = (jsonDecode(rec) as Map<String, Object?>)['data']! as Map<String, Object?>;
    expect((data['lines']! as List).length, 1);
    expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE action = 'supplier_return'").first['n'], 1);
    // A credit can leave the supplier owing the pharmacy.
    returns.save(owner, supplierId: sid, lines: [SupplierReturnLine(batchId: batchId, qty: 5, unitCredit: 2000, reason: 'Recall')], settled: 'credit', now: now);
    expect(buying.owedTo(sid), -10000);
  });

  test('money back in cash goes into the drawer of the open shift and leaves what is owed alone', () {
    final shiftId = openShiftId(db, owner.tillCode) ?? Shifts(db).start(owner, float: 10000, now: now).id;
    final before = expectedCashIn(db, shiftId);
    returns.save(owner,
        supplierId: sid,
        lines: [SupplierReturnLine(batchId: batchId, qty: 10, unitCredit: 1500, reason: 'Wrong item delivered')],
        settled: 'refund',
        refundMethod: 'cash',
        now: now);
    expect(expectedCashIn(db, shiftId), before + 15000);
    expect(buying.owedTo(sid), 100000);
    expect(qtyOf(batchId), 40);
    expect(returns.csv(), contains('Wrong item delivered'));
  });

  test('a closed day takes no return', () {
    db.execute('INSERT INTO day_close (day, closed_at, user_id) VALUES (?, 0, ?)', [today, owner.userId]);
    expect(
        () => returns.save(owner,
            supplierId: sid, lines: [SupplierReturnLine(batchId: batchId, qty: 1, unitCredit: 2000, reason: 'Damaged')], settled: 'credit', now: now),
        throwsA(anything));
    expect(qtyOf(batchId), 50);
  });
}
