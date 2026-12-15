// Batch 54 (docs/HANDOFF.md): the sales made at the pharmacy's other tills count where rxpos.com counts them: what a
// client or insurer owes (rxpos_owed, migration 041), Sales History and the dashboard. Insurers' payments taken at other
// tills come in too.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/dashboard.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/docs.dart' show owedSql;
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/money.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 15, 9);
  final today = '2026-12-15';
  String iso(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
  // As the pull does it: kept as it came, then applied.
  void pull(String t, String id, Map<String, Object?> rec, {int at = 0, bool deleted = false}) {
    final c = {'t': t, 'id': id, 'at': iso(at), if (deleted) 'deleted': true else 'rec': {'id': id, 'updatedAt': iso(at), ...rec}};
    keepRxposRecord(db, c);
    applyRxposChange(db, c);
  }

  Map<String, Object?> sale(String number, {required int total, int? paid, String payment = 'Cash', String customer = 'cust-1',
          Map<String, Object?>? insurance, String? status, String? returnOf, int minute = 0}) =>
      {
        'number': number, 'date': iso(minute), 'branchId': 'main', 'cashier': 'Grace', 'customerId': customer,
        'customerName': customer == 'walk-in' ? 'Walk-in Customer' : 'Kato John', 'total': total, 'subtotal': total, 'tax': 0,
        'discount': 0, 'paid': ?paid, 'payment': payment, 'insurance': ?insurance, 'status': ?status, 'returnOf': ?returnOf,
        'items': [{'id': 'p-x', 'name': 'Panadol 500mg', 'price': total, 'qty': 1}],
      };

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    db.execute("INSERT INTO customer (id, name, phone, updated_at) VALUES ('cust-1', 'Kato John', '', 0)");
    db.execute("INSERT INTO insurer (id, name, created_at, updated_at) VALUES ('ins-1', 'Jubilee', 0, 0)");
  });
  tearDown(() => db.close());

  int owed() => Customers(db).owed('cust-1');

  test('a credit sale at another till is owed here, as rxpos.com counts it, and its payment takes it off', () {
    pull('sales', 's-1', sale('S-0101', total: 30000, paid: 10000, payment: 'Cash'));
    expect(owed(), 20000);
    pull('payments', 'pay-1', {'kind': 'customer', 'partyId': 'cust-1', 'amount': 15000, 'date': today, 'method': 'Cash'});
    expect(owed(), 5000);
    // A return of part of it (a credit note with negative amounts) takes what it gave back on credit off.
    pull('sales', 'cn-1', sale('CN-0004', total: -5000, paid: -2000, returnOf: 's-1'));
    expect(owed(), 2000);
    // Refunded whole there: it is owed nothing.
    pull('sales', 's-1', {...sale('S-0101', total: 30000, paid: 10000), 'status': 'refunded'}, at: 5);
    expect(owed(), -3000 - 15000, reason: 'only the credit note and the payment are left');
  });

  test('a client payment taken at another till always comes in, even before its sale has', () {
    pull('payments', 'pay-0', {'kind': 'customer', 'partyId': 'cust-1', 'amount': 8000, 'date': today, 'method': 'Cash'});
    expect(owed(), -8000);
    pull('sales', 's-0', sale('S-0100', total: 8000, payment: 'Credit', paid: 0));
    expect(owed(), 0);
    // At this till the check still holds: nobody pays back more than they owe.
    expect(() => db.execute('INSERT INTO customer_payment (id, number, customer_id, amount, method, reference, at, day, user_id) '
        "SELECT 'here-1', 'W1-CP1', 'cust-1', 1, 'cash', '', 0, ?, id FROM app_user WHERE id <> 'rxpos-link' LIMIT 1", [today]),
        throwsA(anything));
  });

  test('a sale made all on credit, a deleted one, and a walk-in', () {
    pull('sales', 's-2', sale('S-0102', total: 12000, payment: 'Credit', paid: 0));
    pull('sales', 's-3', sale('S-0103', total: 9000, payment: 'Credit', paid: 0));
    pull('sales', 's-4', sale('S-0104', total: 7000, paid: 0, customer: 'walk-in'));
    expect(owed(), 21000);
    pull('sales', 's-3', const {}, deleted: true, at: 4);
    expect(owed(), 12000);
    expect(db.select('SELECT customer_id FROM rxpos_owed WHERE id = ?', ['s-4']).single['customer_id'], isNull);
  });

  test('an insurer\'s share is the insurer\'s, not the client\'s; its payment at another till comes in', () {
    pull('sales', 's-5', sale('S-0105', total: 50000, paid: 10000,
        insurance: {'insurerId': 'ins-1', 'insurer': 'Jubilee', 'schemeId': 'sch', 'scheme': 'Gold', 'memberNo': 'J-9', 'share': 40000}));
    expect(owed(), 0);
    expect(Insurers(db).owed('ins-1'), 40000);
    pull('payments', 'pay-i1', {'kind': 'insurer', 'partyId': 'ins-1', 'amount': 25000, 'date': today, 'method': 'Bank Transfer', 'ref': 'EFT 7'});
    expect(Insurers(db).owed('ins-1'), 15000);
    expect(db.select("SELECT number, method, reference FROM insurer_payment WHERE id = 'pay-i1'").single.values, ['CLOUD-pay-i1', 'bank', 'EFT 7']);
  });

  test('this till\'s own sale coming back from the cloud is not counted twice', () {
    final branch = db.select('SELECT id FROM branch LIMIT 1').single['id']! as String;
    final user = db.select('SELECT id FROM app_user LIMIT 1').single['id']! as String;
    const own = 'own-sale';
    db.execute('INSERT INTO sale (id, number, at, day, branch_id, user_id, price_list, subtotal, discount, vat, total) '
        "VALUES (?, 'W1-000001', ?, ?, ?, ?, 'retail', 1000, 0, 0, 1000)", [own, now.millisecondsSinceEpoch, today, branch, user]);
    pull('sales', own, sale('W1-1', total: 99999, payment: 'Credit', paid: 0));
    expect(db.select('SELECT client FROM rxpos_owed WHERE id = ?', [own]).single['client'], 99999);
    expect(owed(), 0);
    expect(Sales(db).find(allTills: true).where((s) => s.id == own).single.elsewhere, isFalse);
  });

  test('the credit limit at the till counts what is owed at other tills', () {
    db.execute("UPDATE customer SET credit_limit = 25000 WHERE id = 'cust-1'");
    pull('sales', 's-6', sale('S-0106', total: 20000, payment: 'Credit', paid: 0));
    expect(db.select('SELECT $owedSql AS o FROM customer c WHERE c.id = ?', ['cust-1']).single['o'], 20000);
  });

  test('Sales History lists the other tills\' sales, with their returns and refunds, and filters them', () {
    pull('sales', 's-7', sale('S-0107', total: 30000, payment: 'MTN MoMo', paid: 30000, minute: 10));
    pull('sales', 'cn-7', sale('CN-0007', total: -10000, paid: -10000, returnOf: 's-7', minute: 20));
    pull('sales', 's-8', {...sale('S-0108', total: 8000, minute: 30), 'status': 'refunded'});
    final sales = Sales(db);
    final here = sales.find(from: today, to: today);
    final all = sales.find(from: today, to: today, allTills: true);
    expect(all.length, here.length + 2, reason: 'the credit note is not a sale of its own');
    final s7 = all.firstWhere((s) => s.id == 's-7');
    expect([s7.elsewhere, s7.number, s7.methods, s7.returned, s7.status, s7.counts, s7.userName], [true, 'S-0107', 'MTN MoMo', 10000, 'Part returned', 20000, 'Grace']);
    final s8 = all.firstWhere((s) => s.id == 's-8');
    expect([s8.status, s8.counts], ['Refunded', 0]);
    expect(sales.find(from: today, to: today, allTills: true, method: 'mobile_money').where((s) => s.elsewhere).map((s) => s.id), ['s-7']);
    expect(sales.find(from: today, to: today, allTills: true, medicine: 'panadol').where((s) => s.elsewhere).length, 2);
    expect(sales.find(from: today, to: today, allTills: true, status: 'voided').where((s) => s.elsewhere).map((s) => s.id), ['s-8']);
    final (one, notes) = sales.otherTillSale('s-7')!;
    expect([one.number, notes.single.number], ['S-0107', 'CN-0007']);
  });

  test('the dashboard counts the other tills when all tills are picked', () {
    final alone = periodSums(db, from: today, to: today);
    pull('sales', 's-9', sale('S-0109', total: 40000, payment: 'Credit', paid: 0, minute: 600));
    final both = periodSums(db, from: today, to: today, allTills: true);
    expect([both.receipts - alone.receipts, both.sales - alone.sales], [1, 40000]);
    final recent = latestSales(db, allTills: true);
    expect([recent.first.id, recent.first.elsewhere, recent.first.status], ['s-9', true, 'Owing']);
    expect(latestSales(db).any((r) => r.elsewhere), isFalse);
  });

  test('the cash book takes the money other tills took and paid back, each into its account', () {
    int cash() => Money(db).balances()[cashAccount]!;
    int momo() => Money(db).balances()[momoAccount]!;
    final cash0 = cash(), momo0 = momo();
    pull('sales', 't-1', sale('S-0201', total: 4000));
    pull('sales', 't-2', {...sale('S-0202', total: 10000, paid: 10000, payment: 'Split'), 'payments': [
      {'method': 'Cash', 'type': 'cash', 'amount': 3000},
      {'method': 'MTN MoMo', 'type': 'momo', 'amount': 7000},
    ]});
    pull('sales', 't-3', sale('S-0203', total: 6000, paid: 1000, payment: 'Credit'));
    expect(cash(), cash0 + 4000 + 3000 + 1000);
    expect(momo(), momo0 + 7000);
    // A credit note paid back in cash, and a sale refunded whole.
    pull('sales', 'cn-2', sale('CN-0005', total: -2000, returnOf: 't-1'));
    pull('sales', 't-2', {...sale('S-0202', total: 10000, paid: 10000, payment: 'Split'), 'status': 'refunded', 'payments': [
      {'method': 'Cash', 'type': 'cash', 'amount': 3000},
      {'method': 'MTN MoMo', 'type': 'momo', 'amount': 7000},
    ]}, at: 3);
    expect(cash(), cash0 + 4000 + 1000 - 2000);
    expect(momo(), momo0);
    final book = Money(db).cashBook(cashAccount, from: today, to: today);
    expect(book.lines.map((l) => l.entry.description), containsAll(['Sale S-0201 · Kato John (another till)', 'Return CN-0005 of a sale (another till)']));
    // Copied from an old system: its money was handled there.
    pull('sales', 't-4', {...sale('S-0204', total: 9000), 'imported': true});
    expect(cash(), cash0 + 3000);
  });

  test('migration 041 counts what was kept before it, as the pull does', () {
    final old = AppDatabase.memoryAt(40);
    addTearDown(old.close);
    old.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('sales', 'a', ?, 1)",
        [jsonEncode({'customerId': 'c', 'total': 30000, 'paid': 10000.4, 'insurance': {'insurerId': 'i', 'share': 5000}})]);
    old.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('sales', 'b', ?, 1)",
        [jsonEncode({'customerId': 'walk-in', 'total': 100, 'status': 'refunded'})]);
    old.execute("INSERT INTO rxpos_record (t, id, rec, at, deleted) VALUES ('sales', 'c', ?, 1, 1)", [jsonEncode({'customerId': 'c', 'total': 1})]);
    old.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('sales', 'd', ?, 1)",
        [jsonEncode({'customerId': 'c', 'total': -6000, 'paid': -1000, 'returnOf': 'a', 'insurance': {'insurerId': 'i', 'share': 3000}})]);
    old.upgrade();
    final rows = {for (final r in old.select('SELECT * FROM rxpos_owed')) r['id']: [r['customer_id'], r['client'], r['insurer_id'], r['insurer']]};
    expect(rows, {
      'a': ['c', 15000, 'i', 5000],
      'b': [null, 0, null, 0],
      'd': ['c', -5000, 'i', 0],
    });
  });
}
