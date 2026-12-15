import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/sync/rxpos_momo.dart';

/// The RxPOS cloud's Mobile Money list as its worker keeps it (worker/payments.ts): payments received with no sale,
/// and one payment, one sale.
class _Pay implements CloudTransport {
  final rows = <Map<String, Object?>>[];
  final asked = <Map<String, Object?>>[];
  bool offline = false;

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    CloudReply reply(int status, Object json) => CloudReply(status, utf8.encode(jsonEncode(json)));
    if (offline) return reply(503, {'error': 'Cloud unreachable'});
    if (url.path == '/api/pay/open') {
      return reply(200, {
        'payments': [for (final r in rows) if (r['saleId'] == null && r['note'] == null) r],
        'pending': 0,
      });
    }
    if (url.path == '/api/pay/link') {
      final b = jsonDecode(utf8.decode(body!)) as Map<String, Object?>;
      asked.add(b);
      final row = rows.where((r) => r['ref'] == b['ref']).firstOrNull;
      if (row == null) return reply(404, {'error': 'No such Mobile Money payment in this pharmacy.'});
      if (b['saleId'] != null && row['saleId'] == b['saleId']) return reply(200, {'ok': true});
      if (row['saleId'] != null || row['note'] != null) {
        return reply(409, {'error': "This payment is already recorded (sale ${row['saleNumber'] ?? row['saleId']}). It can't be used for another sale."});
      }
      row['saleId'] = b['saleId'];
      row['saleNumber'] = b['saleNumber'];
      row['note'] = b['note'];
      return reply(200, {'ok': true});
    }
    return reply(404, {'error': 'Not found'});
  }
}

void main() {
  late AppDatabase db;
  late _Pay cloud;
  late MomoRecovery momo;
  final now = DateTime(2026, 12, 15, 10);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    const RxposAccount(url: 'https://rx.test', pharmacy: 'trial', token: 'u.link', name: 'Trial Pharmacy').save(db);
    cloud = _Pay();
    momo = MomoRecovery(db, cloud);
  });
  tearDown(() => db.close());

  Map<String, Object?> paid(String ref, int amount, {String txid = '', Map<String, Object?>? basket}) => {
        'provider': 'mtn', 'ref': ref, 'phone': '0772000111', 'amount': amount, 'currency': 'UGX', 'status': 'SUCCESSFUL',
        'txid': txid, 'cashier': 'Amina', 'createdAt': now.toUtc().toIso8601String(), 'basket': basket,
      };

  ProductHit find(String name) => Catalog(db).search(name, dayOf(now)).firstWhere((p) => p.name == name);

  test('the basket sent with a phone request comes back as the same sale', () {
    final cart = const Cart().add(find('Paracetamol 500 mg'), 2).add(find('ORS sachet'), 3);
    final basket = jsonDecode(jsonEncode(rxposBasket(cart, at: now))) as Map<String, Object?>;
    expect(basket['total'], cart.clientDue);
    final back = cartFromRxposBasket(db, basket, today: now)!;
    expect([for (final l in back.lines) (l.productId, l.qty)], [for (final l in cart.lines) (l.productId, l.qty)]);
    expect(back.clientDue, cart.clientDue);
  });

  test('payments with no sale are listed; one this till saved a sale for is linked to it, not listed', () async {
    final cart = const Cart().add(find('ORS sachet'), 2);
    final sale = Sales(db).complete(
        cart: cart,
        tender: Tender(cart.clientDue, [PaymentPart(PayMethod.mobileMoney, cart.clientDue, reference: 'TX-1')]),
        session: SampleData.firstSession(db),
        settings: const Settings(),
        now: now);
    cloud.rows
      ..add(paid('PP1', cart.clientDue, txid: 'TX-1'))
      ..add(paid('PP2', 7000));
    final rest = await momo.run();
    expect([for (final p in rest) p.ref], ['PP2']);
    expect(cloud.rows.first['saleId'], sale.id, reason: 'the sale saved here now holds the payment in the cloud');
    expect(cloud.rows.first['saleNumber'], sale.number);
  });

  test('one payment, one sale: a second till cannot record it again', () async {
    cloud.rows.add(paid('PP3', 5000));
    final p = (await momo.open()).single;
    await momo.settle(p.request, saleId: 'sale-a');
    await momo.settle(p.request, saleId: 'sale-a'); // the same till asking again is fine
    await expectLater(momo.settle(p.request, saleId: 'sale-b'), throwsA(isA<PaymentTaken>()));
    await expectLater(momo.settle(p.request, note: 'refunded'), throwsA(isA<PaymentTaken>()));
    expect(await momo.open(), isEmpty);
  });

  test('marked handled with a note, it leaves the list', () async {
    cloud.rows.add(paid('PP4', 3000));
    final p = (await momo.open()).single;
    await momo.settle(p.request, note: 'Refunded to the client');
    expect(cloud.rows.single['note'], 'Refunded to the client');
    expect(await momo.open(), isEmpty);
  });

  test('a link the cloud could not take is kept and sent with the next round', () async {
    cloud.rows.add(paid('PP5', 4000));
    final p = (await momo.open()).single;
    cloud.offline = true;
    await momo.link(p.request, saleId: 'sale-c', saleNumber: 'W1-000009');
    expect(cloud.rows.single['saleId'], isNull);
    await expectLater(momo.run(), throwsA(isA<CloudOffline>()));
    cloud.offline = false;
    expect(await momo.run(), isEmpty);
    expect(cloud.rows.single['saleId'], 'sale-c');
    expect(db.setting('rxpos.pay_links'), isNull, reason: 'nothing left to send');
  });

  test('a sale can be saved with the id its payment was claimed for', () {
    final cart = const Cart().add(find('ORS sachet'), 1);
    final saved = Sales(db).complete(
        cart: cart,
        tender: Tender(cart.clientDue, [PaymentPart(PayMethod.mobileMoney, cart.clientDue, reference: 'TX-9')]),
        session: SampleData.firstSession(db),
        settings: const Settings(),
        now: now,
        saleId: 'claimed-id');
    expect(saved.id, 'claimed-id');
    expect(db.select("SELECT reference FROM payment WHERE sale_id = 'claimed-id'").single['reference'], 'TX-9');
  });
}
