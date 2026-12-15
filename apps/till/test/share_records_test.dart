// What RxPos Pro did not send to RxPOS before goes up now, in RxPOS's own shapes (lib/sync/rxpos_share.dart): shifts and
// cash paid in or out by hand, closed and reopened days, prescriptions (waiting, dispensed, refilled, closed), the
// controlled-drug register on the sale, posted stock counts with their lines, and transfers between branches.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/rx.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/transfers.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 13, 8);
  final today = dayOf(now);
  const settings = Settings();
  DateTime at(int minutes) => now.add(Duration(minutes: minutes));

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  /// What the link sends for the newest change record of [entity], and the record of RxPOS table [t] in it.
  List<Map<String, Object?>> sent(String entity) {
    final r = db.select('SELECT id, entity_id FROM change_record WHERE entity = ? ORDER BY seq DESC LIMIT 1', [entity]).single;
    return rxposChangesFor(db, r['id']! as String, entity, r['entity_id']! as String, 'br-kla');
  }
  Map<String, Object?> rec(String entity, String t) => sent(entity).lastWhere((c) => c['t'] == t)['rec']! as Map<String, Object?>;
  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart, int minute) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner, settings: settings,
      now: at(minute));

  test('a shift goes up when it opens and when it closes, and a recount changes its count', () {
    final shifts = Shifts(db);
    final s = shifts.start(owner, float: 20000, now: at(0));
    var r = rec('shift', 'shifts');
    expect([r['id'], r['userId'], r['user'], r['branchId'], r['float'], r['date'], r.containsKey('closedAt')],
        [s.id, owner.userId, owner.userName, 'br-kla', 20000, today, false]);

    shifts.cash(owner, paidIn: false, amount: 5000, reason: 'Other', note: 'Boda to the bank', now: at(5));
    final m = rec('cash_movement', 'cashMoves');
    expect([m['kind'], m['amount'], m['reason'], m['note'], m['shiftId'], m['user']], ['out', 5000, 'Other', 'Boda to the bank', s.id, owner.userName]);

    shifts.close(owner, shiftId: s.id, counted: 14000, now: at(60));
    r = rec('shift', 'shifts');
    expect([r['expected'], r['counted'], r['variance'], r['closedBy']], [15000, 14000, -1000, owner.userName]);
    shifts.recount(owner, shiftId: s.id, counted: 15000, reason: 'Found a note under the tray', now: at(70));
    r = rec('shift_recount', 'shifts');
    expect([r['id'], r['counted'], r['variance']], [s.id, 15000, 0]);
  });

  test('cash that is only the drawer side of an expense or payment is not sent as a pay-out', () {
    final s = Shifts(db).start(owner, float: 20000, now: at(0));
    db.execute("INSERT INTO cash_movement (id, shift_id, at, day, user_id, kind, amount, reason) VALUES ('cm-x', ?, ?, ?, ?, 'paid_out', 100, 'Expense')",
        [s.id, at(1).millisecondsSinceEpoch, today, owner.userId]);
    expect(rxposChangesFor(db, 'r1', 'cash_movement', 'cm-x', 'br-kla'), isEmpty);
  });

  test('a closed day closes it for the branch in RxPOS, and a reopen opens it with the reason', () {
    DayClose(db).close(owner, today, now: at(600));
    final c = rec('day_close', 'dayCloses');
    expect([c['id'], c['branchId'], c['day'], c['open'], c['closedBy']], ['br-kla:$today', 'br-kla', today, false, owner.userName]);
    expect(((c['snapshot']! as Map)['cash'] as Map).containsKey('net'), isTrue, reason: 'RxPOS shows the cash of a closed day');
    DayClose(db).reopen(owner, today, reason: 'A delivery was missed', now: at(620));
    final o = rec('day_reopen', 'dayCloses');
    expect([o['id'], o['open'], o['reason'], o['reopenedBy']], ['br-kla:$today', true, 'A delivery was missed', owner.userName]);
  });

  test('a controlled sale carries the register; its prescription goes up with its refills', () {
    final amox = find('Amoxicillin 500 mg');
    db.execute('UPDATE product SET controlled = 1, rx_only = 1 WHERE id = ?', [amox.id]);
    final cart = const Cart().add(amox, 2).copyWith(
        register: CartRegister(patient: 'Achieng Mary', patientId: '0772000111', prescriber: 'Dr Ssali', prescriberReg: 'UMDPC 42', rxNo: 'RX-88',
            issuedOn: today));
    final sale = sell(cart, 10);
    final s = rxposChangesFor(db, 'r1', 'sale', sale.id, 'br-kla').lastWhere((c) => c['t'] == 'sales')['rec']! as Map;
    expect(s['controlled'], {'patient': 'Achieng Mary', 'idNo': '0772000111', 'prescriber': 'Dr Ssali', 'prescriberReg': 'UMDPC 42', 'rxNo': 'RX-88'});

    final p = rec('prescription', 'prescriptions');
    expect([p['doctor'], p['status'], p['date'], p['rxNo'], p['refillsUsed'], p['dispensedOn'], p['saleId']],
        ['Dr Ssali', 'Dispensed', today, 'RX-88', 0, today, sale.id]);
    expect(p['medications'], contains('Amoxicillin 500 mg'));

    final plain = sell(const Cart().add(find('Paracetamol 500 mg'), 1), 12);
    expect(rxposChangesFor(db, 'r2', 'sale', plain.id, 'br-kla').lastWhere((c) => c['t'] == 'sales')['rec']! as Map,
        isNot(contains('controlled')));
  });

  test('a waiting prescription, dispensed later, is one RxPOS prescription; closing it marks it', () {
    final para = find('Paracetamol 500 mg');
    final book = RxBook(db);
    final id = book.addPending(owner, patient: 'Okello John', prescriber: 'Dr Nambi', issuedOn: today, refillsAllowed: 2, refillDays: 30,
        items: [RxItem(productId: para.id, qty: 10, directions: '2 tablets three times a day')], now: at(5));
    var p = rec('rx_pending', 'prescriptions');
    expect([p['id'], p['status'], p['refillsAllowed'], p['refillDays']], [id, 'Pending', 2, 30]);
    expect(p['medications'], contains('three times a day'));

    final sale = sell(book.dispenseCart(id, today), 20);
    p = rec('prescription', 'prescriptions');
    expect([p['id'], p['status'], p['saleId']], [id, 'Dispensed', sale.id]);
    p = rec('rx_status', 'prescriptions');
    expect([p['id'], p['status']], [id, 'Dispensed']);

    final dispensedId = db.select('SELECT id FROM prescription WHERE pending_id = ?', [id]).single['id']! as String;
    sell(book.refillCart(dispensedId, today), 30);
    p = rec('prescription', 'prescriptions');
    expect([p['id'], p['refillsUsed'], p['refillDates']], [id, 1, [today]]);

    book.close(owner, dispensedId, cancel: false, reason: 'Course finished', now: at(40));
    expect(rec('rx_status', 'prescriptions')['status'], 'Completed');
  });

  test('a posted count goes up with one counted line per medicine, as RxPOS keeps it', () {
    final control = StockControl(db);
    final id = control.startCount(owner, name: 'Shelf A', now: at(0));
    final b = db.select('SELECT id, product_id, qty FROM batch WHERE qty > 2 LIMIT 1').single;
    control.enter(owner, id, b['id']! as String, (b['qty']! as int) - 2, now: at(5));
    control.post(owner, id, now: at(10));
    final out = sent('stock_count');
    expect(out.map((c) => c['t']).toSet(), containsAll(['stockCounts', 'countItems', 'movements']));
    final c = out.lastWhere((x) => x['t'] == 'stockCounts')['rec']! as Map;
    expect([c['status'], c['postedOn'], (c['summary'] as Map)['short'], c['branchId']], ['posted', today, 1, 'br-kla']);
    final item = out.firstWhere((x) => x['t'] == 'countItems')['rec']! as Map;
    expect([item['id'], item['countId'], item['productId'], item['total']], ['$id:${b['product_id']}', id, b['product_id'], (b['qty']! as int) - 2]);
    final line = (item['lines']! as List).single as Map;
    expect([line['batchId'], line['sys'], line['qty']], [b['id'], b['qty'], (b['qty']! as int) - 2]);
  });

  group('transfers', () {
    late AppDatabase there;
    late Session ownerThere;
    setUp(() {
      there = AppDatabase.memory();
      SampleData.install(there, now: now);
      there.execute("UPDATE branch SET id = 'br-ntinda', name = 'Ntinda', till_code = 'N1'");
      ownerThere = SampleData.firstSession(there, role: 'owner');
      db.execute("INSERT INTO other_branch (id, name, till_code, updated_at) VALUES ('br-ntinda', 'Ntinda', 'N1', 0)");
    });
    tearDown(() => there.close());

    /// The record the cloud hands the other till. The two sample lists have their own ids, so medicines go by name.
    Map<String, Object?> handOver(Map<String, Object?> payload) {
      final data = payload['data']! as Map<String, Object?>;
      return {
        ...data,
        'lines': [
          for (final l in (data['lines']! as List).cast<Map<String, Object?>>())
            {...l, 'productId': there.select('SELECT id FROM product WHERE name = ?', [l['name']]).first['id']},
        ],
      };
    }

    test('a transfer goes up in transit with the batches it left, and as received from the other till', () {
      final para = find('Paracetamol 500 mg');
      final number = Transfers(db).send(owner, toBranch: 'br-ntinda', lines: [SendLine(para.id, 5)], now: at(0));
      final t = rec('stock_transfer', 'transfers');
      expect([t['number'], t['fromId'], t['toId'], t['status']], [number, 'br-kla', 'br-ntinda', 'In transit']);
      final item = (t['items']! as List).single as Map;
      expect([item['productId'], item['qty'], (item['alloc'] as List).fold<int>(0, (a, x) => a + ((x as Map)['qty']! as int))], [para.id, 5, 5]);

      // The other till takes it in, with the same medicine ids, as one shared list makes them.
      final payload = jsonDecode(db.select("SELECT payload FROM change_record WHERE entity = 'stock_transfer'").single['payload']! as String) as Map<String, Object?>;
      final data = handOver(payload);
      expect(Transfers(there).accept(data), isTrue);
      // RxPOS holds the transfer as the sender sent it.
      there.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('transfers', ?, ?, 1)", [t['id'], jsonEncode(t)]);
      Transfers(there).receive(ownerThere, t['id']! as String, now: at(60));
      final r = there.select("SELECT id, entity_id FROM change_record WHERE entity = 'transfer_receipt'").single;
      final out = rxposChangesFor(there, r['id']! as String, 'transfer_receipt', r['entity_id']! as String, 'br-ntinda');
      final got = out.lastWhere((c) => c['t'] == 'transfers')['rec']! as Map;
      expect([got['status'], got['receivedBy'], got['fromId'], got['receivedQty']], ['Received', ownerThere.userName, 'br-kla', {'0': 5}]);
      final moves = [for (final c in out) if (c['t'] == 'movements') c['rec']! as Map];
      expect(moves.map((m) => [m['type'], m['qty']]), [['Transfer in', 5]], reason: 'the stock that came in goes up too');
    });

    test('a transfer already received at an RxPOS till is not received here again', () {
      final para = find('Paracetamol 500 mg');
      Transfers(db).send(owner, toBranch: 'br-ntinda', lines: [SendLine(para.id, 3)], now: at(0));
      final payload = jsonDecode(db.select("SELECT payload FROM change_record WHERE entity = 'stock_transfer'").single['payload']! as String) as Map<String, Object?>;
      final data = handOver(payload);
      Transfers(there).accept(data);
      there.execute("INSERT INTO rxpos_record (t, id, rec, at) VALUES ('transfers', ?, ?, 1)",
          [data['id'], jsonEncode({'id': data['id'], 'status': 'Received', 'receivedBy': 'Sarah'})]);
      expect(() => Transfers(there).receive(ownerThere, data['id']! as String, now: at(60)),
          throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('already received at another till by Sarah'))));
    });
  });
}
