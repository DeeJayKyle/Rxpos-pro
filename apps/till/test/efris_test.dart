import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_efris.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// The RxPOS cloud's EFRIS routes as worker/efris.ts answers them: a sale that has not synced is 409 pending; an issued
/// receipt is kept as a 'fiscal' record under the sale's id; a credit note is pending until URA approves it.
class _Efris implements CloudTransport {
  final synced = <String>{};
  final asked = <(String, String)>[];
  bool offline = false;
  DateTime at = DateTime.now();

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    CloudReply reply(int status, Object json) => CloudReply(status, utf8.encode(jsonEncode(json)));
    if (offline) return reply(503, {'error': 'URA EFRIS cannot be reached', 'retry': true});
    final id = (jsonDecode(utf8.decode(body!)) as Map)['id'] as String;
    asked.add((url.path, id));
    if (!synced.contains(id)) {
      return reply(409, {'error': 'This sale has not reached the cloud yet. It is fiscalised once it has synced.', 'pending': true});
    }
    return switch (url.path) {
      '/api/efris/sale' => reply(200, {
          'fiscal': {'saleId': id, 'status': 'issued', 'fdn': '3240000$id', 'code': 'VC-$id', 'qr': 'https://efris.ura.go.ug/v/$id', 'deviceNo': 'TCS1'},
        }),
      '/api/efris/refund' => reply(200, {
          'fiscal': {'saleId': id, 'status': 'issued', 'fdn': '3240000$id', 'code': 'VC-$id', 'creditNote': {'status': 'pending', 'referenceNo': 'R1', 'at': at.toUtc().toIso8601String()}},
        }),
      _ => reply(404, {'error': 'Not found'}),
    };
  }
}

void main() {
  late AppDatabase db;
  late Session owner;
  late _Efris cloud;
  final now = DateTime(2026, 12, 15, 10, 30);
  final today = dayOf(now);

  void efris({bool on = true, DateTime? from}) => db.execute(
      "INSERT INTO rxpos_record (t, id, rec, at) VALUES ('settings', 'settings', ?, 1) ON CONFLICT (t, id) DO UPDATE SET rec = excluded.rec",
      [jsonEncode({'efrisOn': on, 'efrisFrom': ?from?.toUtc().toIso8601String()})]);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    const RxposAccount(url: 'https://rx.test', pharmacy: 'trial', token: 'u.link', name: 'Trial Pharmacy').save(db);
    cloud = _Efris()..at = now;
  });
  tearDown(() => db.close());

  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  SavedSale sell(Cart cart) => Sales(db).complete(
      cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner,
      settings: const Settings(), now: now);

  test('the receipt lines are RxPOS\'s own', () {
    expect(fiscalText(null), isEmpty);
    expect(fiscalText({'status': 'failed'}), ['Fiscal receipt pending (URA EFRIS)']);
    expect(fiscalText({'status': 'issued', 'fdn': '1', 'code': 'C', 'deviceNo': 'D', 'creditNote': {'fdn': '2'}}),
        ['FDN: 1', 'Verification code: C', 'Device no: D', 'Credit note FDN: 2']);
    expect(fiscalText({'kind': 'credit', 'oriFdn': '1', 'creditNote': {'status': 'pending'}}), ['Credit note for FDN 1', 'Waiting for URA approval']);
  });

  test('off, nothing is asked and the receipt says nothing about EFRIS', () async {
    final sale = sell(const Cart().add(find('ORS sachet'), 1));
    expect(await EfrisQueue(db, cloud).run(now: now), 0);
    expect(cloud.asked, isEmpty);
    expect(ReceiptData.load(db, sale.id)!.fiscal, isEmpty);
    efris(on: false);
    expect(await EfrisQueue(db, cloud).run(now: now), 0);
  });

  test('on, each sale is fiscalised once it has synced, and its receipt carries the FDN and QR code', () async {
    efris(on: true, from: now.subtract(const Duration(hours: 1)));
    final sale = sell(const Cart().add(find('ORS sachet'), 1));
    expect(ReceiptData.load(db, sale.id)!.fiscal, ['Fiscal receipt pending (URA EFRIS)']);
    final queue = EfrisQueue(db, cloud);
    expect(await queue.run(now: now), 0, reason: 'not synced yet: skipped, not an error');
    cloud.synced.add(sale.id);
    expect(await queue.run(now: now), 1);
    final r = ReceiptData.load(db, sale.id)!;
    expect(r.fiscal, ['FDN: 3240000${sale.id}', 'Verification code: VC-${sale.id}', 'Device no: TCS1']);
    expect(r.fiscalQr, 'https://efris.ura.go.ug/v/${sale.id}');
    final printed = layoutReceipt(r, const ReceiptStyle()).map((l) => l.text).toList();
    expect(printed, containsAll(['URA EFRIS e-receipt', 'FDN: 3240000${sale.id}']));
    cloud.asked.clear();
    expect(await queue.run(now: now), 0);
    expect(cloud.asked, isEmpty, reason: 'issued receipts are not asked for again');
  });

  test('sales from before EFRIS was switched on are left alone; offline, the queue stops and tries later', () async {
    final before = sell(const Cart().add(find('ORS sachet'), 1));
    efris(on: true, from: now.add(const Duration(minutes: 1)));
    expect(EfrisQueue(db, cloud).unfiscalised(now.add(const Duration(minutes: 2))), isNot(contains(before.id)));
    efris(on: true);
    cloud
      ..synced.add(before.id)
      ..offline = true;
    expect(await EfrisQueue(db, cloud).run(now: now), 0);
    expect(fiscalOf(db, before.id), isNull);
  });

  test('a return from a fiscalised sale asks for a credit note, then checks it with URA', () async {
    efris(on: true);
    final sale = sell(const Cart().add(find('Paracetamol 500 mg'), 3));
    final other = sell(const Cart().add(find('ORS sachet'), 2));
    cloud.synced.addAll([sale.id, other.id]);
    final queue = EfrisQueue(db, cloud);
    await queue.run(now: now);
    final load = SaleForReturn.load(db, sale.id)!;
    final back = Returns(db).save(
        saleId: sale.id, qty: {load.lines[0].saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: const Settings(), now: now);
    expect(queue.creditsToDo(now).apply, [back.id]);
    cloud.synced.add(back.id);
    await queue.run(now: now);
    expect(cloud.asked.last, ('/api/efris/refund', back.id));
    expect(queue.creditsToDo(now).apply, isEmpty, reason: 'pending with URA now');
    expect(queue.creditsToDo(now.add(const Duration(minutes: 20))).check, [back.id], reason: 'checked every 15 minutes');
  });

  // The cloud builds the EFRIS invoice from the synced sale with RxPOS's own code (src/efris.ts). Run it on what this
  // till sends, so VAT inside the price here comes out right there. Needs node and a checkout of RxPOS.
  final checkout = Platform.environment['RXPOS_CHECKOUT'] ?? '/home/user/deejaykyle/rxpos';
  final ready = File('$checkout/src/efris.ts').existsSync();
  test('a sale with VAT inside its prices makes the right EFRIS invoice in RxPOS\'s own code', () async {
    final sale = sell(const Cart().add(find('Diclofenac gel 30 g'), 2).add(find('Paracetamol 500 mg'), 3).withSaleDiscount(500));
    final s = db.select('SELECT total, vat FROM sale WHERE id = ?', [sale.id]).single;
    expect(s['vat'], greaterThan(0));
    final rec = rxposSale(db, sale.id, 'main')!;
    final dir = Directory.systemTemp.createTempSync('efris');
    addTearDown(() => dir.deleteSync(recursive: true));
    final script = File('${dir.path}/run.mjs')
      ..writeAsStringSync('''
import { invoiceFromSale } from ${jsonEncode('$checkout/src/efris.ts')};
const sale = JSON.parse(process.argv[2]);
const inv = invoiceFromSale(sale, { tin: '1000000000', deviceNo: 'T', legalName: 'Trial', settings: { taxRate: 18 }, products: new Map() });
console.log(JSON.stringify({ tax: inv.taxDetails, summary: inv.summary }));
''');
    final run = await Process.run('node', ['--no-warnings', '--experimental-strip-types', script.path, jsonEncode(rec)]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final out = jsonDecode(run.stdout as String) as Map<String, Object?>;
    final summary = out['summary']! as Map<String, Object?>;
    expect(double.parse(summary['grossAmount']! as String), (s['total']! as int).toDouble());
    expect(double.parse(summary['taxAmount']! as String), (s['vat']! as int).toDouble());
    final cats = {for (final t in (out['tax']! as List).cast<Map<String, Object?>>()) t['taxCategoryCode']: t};
    expect(cats.keys, unorderedEquals(['01', '03']), reason: 'the gel is standard-rated, paracetamol exempt');
    expect(double.parse((cats['03']! as Map)['taxAmount']! as String), 0);
  }, skip: ready ? false : 'needs a checkout of RxPOS (RXPOS_CHECKOUT)');
}
