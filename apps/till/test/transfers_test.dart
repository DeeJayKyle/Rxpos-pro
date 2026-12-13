import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/transfers.dart';

// Two tills, two branches. What one sends leaves its stock at once; the other receives it once, into the same batches.
// The record handed between them is the one the sender wrote for the cloud, as the cloud would pass it on.
void main() {
  final now = DateTime(2026, 12, 13, 10);
  final today = dayOf(now);
  late AppDatabase a, b;
  late Session ownerA, ownerB;
  late String branchA, branchB;

  String idOf(AppDatabase db, String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int stock(AppDatabase db, String name) =>
      db.select('SELECT COALESCE(SUM(b.qty), 0) n FROM batch b JOIN product p ON p.id = b.product_id WHERE p.name = ?', [name]).first['n']! as int;
  int moved(AppDatabase db, String name) => db.select(
      'SELECT COALESCE(SUM(m.qty), 0) n FROM stock_movement m JOIN product p ON p.id = m.product_id WHERE p.name = ?', [name]).first['n']! as int;

  /// The cloud hands the record across. The two sample lists have their own ids, so the medicines are matched by name,
  /// as one shared list would make them the same.
  Map<String, Object?> handOver(String entity) {
    final rec = jsonDecode(a.select('SELECT payload FROM change_record WHERE entity = ? ORDER BY seq DESC LIMIT 1', [entity]).first['payload']!
        as String) as Map<String, Object?>;
    final data = (rec['data'] ?? rec) as Map<String, Object?>;
    final lines = [
      for (final l in (data['lines']! as List).cast<Map<String, Object?>>()) {...l, 'productId': idOf(b, l['name']! as String)},
    ];
    return {...data, 'lines': lines};
  }

  setUp(() {
    a = AppDatabase.memory();
    b = AppDatabase.memory();
    SampleData.install(a, now: now);
    SampleData.install(b, now: now);
    b.execute("UPDATE branch SET name = 'Ntinda', till_code = 'N1'");
    ownerA = SampleData.firstSession(a, role: 'owner');
    ownerB = SampleData.firstSession(b, role: 'owner');
    branchA = ownerA.branchId;
    branchB = ownerB.branchId;
    a.execute('INSERT INTO other_branch (id, name, till_code, updated_at) VALUES (?, ?, ?, 0)', [branchB, 'Ntinda', 'N1']);
    b.execute('INSERT INTO other_branch (id, name, till_code, updated_at) VALUES (?, ?, ?, 0)', [branchA, ownerA.branch, ownerA.tillCode]);
  });
  tearDown(() {
    a.close();
    b.close();
  });

  test('sending takes the stock off at once, by expiry, and never sends expired stock', () {
    final before = stock(a, 'Prednisolone 5 mg');
    final sellable = Transfers(a).sellable(idOf(a, 'Prednisolone 5 mg'), today);
    expect(before, greaterThan(sellable), reason: 'the sample list has an expired batch of prednisolone');
    expect(() => Transfers(a).send(ownerA, toBranch: branchB, lines: [SendLine(idOf(a, 'Prednisolone 5 mg'), sellable + 1)], now: now),
        throwsA(isA<StockRefused>()));

    final number = Transfers(a).send(ownerA, toBranch: branchB, lines: [SendLine(idOf(a, 'Prednisolone 5 mg'), 10), SendLine(idOf(a, 'ORS sachet'), 5)],
        note: 'For the weekend', now: now);
    expect(number, startsWith('${ownerA.tillCode}-TR'));
    expect(stock(a, 'Prednisolone 5 mg'), before - 10);
    expect(moved(a, 'Prednisolone 5 mg'), stock(a, 'Prednisolone 5 mg'), reason: 'batches still equal their movements');
    final sent = Transfers(a).sent().single;
    expect(sent.state, TransferState.inTransit);
    expect(sent.units, 15);
    expect(sent.toName, 'Ntinda');
    final lines = Transfers(a).lines(sent.id);
    expect(lines.every((l) => l.expiry == null || l.expiry!.compareTo(today) >= 0), isTrue);
    expect(a.select("SELECT COUNT(*) n FROM audit_log WHERE action = 'transfer_sent'").first['n'], 1);
    expect(() => a.execute('UPDATE stock_transfer_line SET qty = 1'), throwsA(anything));
  });

  test('the other branch receives it once, into the same batch number, expiry and cost', () {
    Transfers(a).send(ownerA, toBranch: branchB, lines: [SendLine(idOf(a, 'ORS sachet'), 6)], now: now);
    expect(Transfers(b).accept(handOver('stock_transfer')), isTrue);
    expect(Transfers(b).accept(handOver('stock_transfer')), isFalse, reason: 'the same record twice adds nothing');
    expect(Transfers(b).inTransitHere(), 1);
    final incoming = Transfers(b).incoming().single;
    expect(incoming.fromName, ownerA.branch);

    final before = stock(b, 'ORS sachet');
    expect(Transfers(b).receive(ownerB, incoming.id, now: now), isTrue);
    expect(stock(b, 'ORS sachet'), before + 6);
    expect(moved(b, 'ORS sachet'), stock(b, 'ORS sachet'));
    final line = Transfers(b).lines(incoming.id).single;
    final batch = b.select('SELECT batch_no, expiry, cost FROM batch WHERE product_id = ? AND batch_no = ?', [idOf(b, 'ORS sachet'), line.batchNo]).first;
    expect(batch['expiry'], line.expiry);
    expect(batch['cost'], line.cost);
    expect(Transfers(b).incoming().single.state, TransferState.received);
    expect(Transfers(b).inTransitHere(), 0);
    expect(() => Transfers(b).receive(ownerB, incoming.id, now: now), throwsA(isA<StockRefused>()), reason: 'received once only');
    expect(stock(b, 'ORS sachet'), before + 6);

    // the receipt goes back, and the sender sees it arrived
    final receipt = jsonDecode(b.select("SELECT payload FROM change_record WHERE entity = 'transfer_receipt'").first['payload']! as String)
        as Map<String, Object?>;
    expect(Transfers(a).acceptReceipt((receipt['data'] ?? receipt) as Map<String, Object?>), isTrue);
    expect(Transfers(a).sent().single.state, TransferState.received);
  });

  test('a short delivery takes in only what arrived and is marked short', () {
    Transfers(a).send(ownerA, toBranch: branchB, lines: [SendLine(idOf(a, 'Paracetamol 500 mg'), 20)], now: now);
    Transfers(b).accept(handOver('stock_transfer'));
    final t = Transfers(b).incoming().single;
    final lines = Transfers(b).lines(t.id);
    final before = stock(b, 'Paracetamol 500 mg');
    expect(() => Transfers(b).receive(ownerB, t.id, arrived: {lines.first.id: lines.first.qty + 1}, now: now), throwsA(isA<StockRefused>()));
    final arrived = {for (final l in lines) l.id: l == lines.first ? l.qty - 3 : l.qty};
    expect(Transfers(b).receive(ownerB, t.id, arrived: arrived, now: now), isFalse);
    expect(stock(b, 'Paracetamol 500 mg'), before + 17);
    expect(Transfers(b).incoming().single.state, TransferState.short);
    expect(b.select("SELECT summary FROM audit_log WHERE action = 'transfer_received'").single['summary'], contains('3 short'));
  });

  test('the wrong branch, a cashier and an empty transfer are refused', () {
    final cashier = SampleData.firstSession(a, role: 'cashier');
    expect(() => Transfers(a).send(cashier, toBranch: branchB, lines: [SendLine(idOf(a, 'ORS sachet'), 1)], now: now), throwsA(isA<StockRefused>()));
    expect(() => Transfers(a).send(ownerA, toBranch: 'nowhere', lines: [SendLine(idOf(a, 'ORS sachet'), 1)], now: now), throwsA(isA<StockRefused>()));
    expect(() => Transfers(a).send(ownerA, toBranch: branchB, lines: const [], now: now), throwsA(isA<StockRefused>()));
    Transfers(a).send(ownerA, toBranch: branchB, lines: [SendLine(idOf(a, 'ORS sachet'), 1)], now: now);
    expect(() => Transfers(a).accept(handOver('stock_transfer')), returnsNormally, reason: 'already on the sending till: nothing added');
    expect(Transfers(a).accept(handOver('stock_transfer')), isFalse);
    expect(() => Transfers(a).receive(ownerA, Transfers(a).sent().single.id, now: now), throwsA(isA<StockRefused>()),
        reason: 'the sender cannot receive its own transfer');
    expect(Transfers(b).branches().single.name, ownerA.branch);
  });
}
