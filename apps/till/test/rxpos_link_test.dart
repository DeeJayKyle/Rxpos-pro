import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/loyalty.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/rxpos_records.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/standard_catalogue.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/team_chat.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_accounts.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// RxPos Pro and the RxPOS apps on one pharmacy, through the RxPOS cloud, against a local copy of it: RxPOS's own hub
/// (server/hub.mjs runs the RxPOS cloud's code on this computer). RxPOS is only read and run, never changed. The RxPOS
/// side is driven exactly as an RxPOS app does it: sign in, then POST /api/sync (protocol 2).
/// Needs a checkout of RxPOS with its packages (RXPOS_CHECKOUT, or /home/user/deejaykyle/rxpos); skipped without one.
void main() {
  final checkout = Platform.environment['RXPOS_CHECKOUT'] ?? '/home/user/deejaykyle/rxpos';
  final ready = File('$checkout/server/hub.mjs').existsSync() && Directory('$checkout/node_modules/@libsql').existsSync();
  const ownerKey = 'local-owner-key-for-tests-0123456789';
  Process? hub;
  Directory? data;
  late Uri base;

  setUpAll(() async {
    if (!ready) return;
    data = Directory.systemTemp.createTempSync('rxpos-hub');
    final port = 18000 + DateTime.now().millisecond;
    hub = await Process.start('node', ['--no-warnings', 'server/hub.mjs', '--port', '$port', '--data', data!.path],
        workingDirectory: checkout,
        environment: {'RXPOS_SYNC_KEY': 'local-test-key-1234', 'RXPOS_OWNER_KEY': ownerKey, 'PBKDF2_ITER': '1000'});
    await hub!.stdout.transform(utf8.decoder).firstWhere((l) => l.contains('running')).timeout(const Duration(seconds: 60));
    base = Uri.parse('http://127.0.0.1:$port');
  });
  tearDownAll(() {
    hub?.kill();
    data?.deleteSync(recursive: true);
  });

  Future<Map<String, Object?>> post(String path, Object body, {String? token}) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(base.replace(path: path));
      req.headers.contentType = ContentType.json;
      if (token != null) req.headers.set('authorization', 'Bearer $token');
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      expect(res.statusCode, inInclusiveRange(200, 299), reason: '$path: $text');
      return jsonDecode(text) as Map<String, Object?>;
    } finally {
      client.close();
    }
  }

  test('RxPos Pro and the RxPOS apps share one pharmacy through the RxPOS cloud', () async {
    // ---- The pharmacy in RxPOS, made as the RxPOS owner console makes one.
    final made = await post('/api/owner/tenants',
        {'name': 'Sample Pharmacy', 'admin': {'name': 'Pat Admin', 'email': 'pat@sample.rx', 'password': 'pat-pass-12345'}},
        token: ownerKey);
    final slug = (made['tenant']! as Map)['slug']! as String;
    // An RxPOS app (Windows or Android) of the same pharmacy, signed in as the RxPOS apps do.
    final rx = (await post('/api/login', {'email': 'pat@sample.rx', 'password': 'pat-pass-12345', 'tenant': slug}))['token']! as String;
    var rxCursor = 0;
    final rxSeen = <String, Map<String, Map<String, Object?>>>{}; // what the RxPOS app holds, table → id → record
    Future<void> rxSync([List<Map<String, Object?>> changes = const []]) async {
      // The app keeps what it sends (the cloud does not send a device its own records back).
      for (final c in changes) {
        if (c['deleted'] == true) {
          rxSeen[c['t']! as String]?.remove(c['id']! as String);
        } else {
          (rxSeen[c['t']! as String] ??= {})[c['id']! as String] = (c['rec']! as Map).cast<String, Object?>();
        }
      }
      var more = true;
      while (more) {
        final r = await post('/api/sync', {'v': 2, 'deviceId': 'rxpos-windows-1', 'since': rxCursor, 'changes': changes}, token: rx);
        changes = const [];
        for (final c in (r['changes']! as List).cast<Map<String, Object?>>()) {
          if (c['deleted'] == true) {
            rxSeen[c['t']! as String]?.remove(c['id']! as String);
            continue;
          }
          (rxSeen[c['t']! as String] ??= {})[c['id']! as String] = (c['rec']! as Map).cast<String, Object?>();
        }
        rxCursor = r['cursor']! as int;
        more = r['more'] == true;
      }
    }

    int rxStock(String productId) => (rxSeen['movements'] ?? const {})
        .values
        .where((m) => m['productId'] == productId && (m['branchId'] ?? 'main') == 'main')
        .fold(0, (a, m) => a + (m['qty']! as num).toInt());

    // ---- RxPos Pro, already selling before it is linked.
    final now = DateTime(2026, 12, 14, 9);
    final today = dayOf(now);
    DateTime at(int m) => now.add(Duration(minutes: m));
    const settings = Settings();
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Sample Pharmacy', branch: 'Kampala Road', ownerName: 'Herbert', ownerPin: '2580'),
        now: now);
    final owner = Session.forUser(db, db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    final meds = Medicines(db);
    final amox = meds.save(owner,
        const ProductInput(name: 'Amoxicillin 500 mg', generic: 'amoxicillin', form: 'Capsules', unit: 'strip', retailPrice: 3000,
            cost: 2100, barcode: '6001234500011', opening: OpeningStock(qty: 100, batchNo: 'AMX-1', expiry: '2028-06-30')),
        now: at(1));
    final para = meds.save(owner,
        const ProductInput(name: 'Paracetamol 500 mg', generic: 'paracetamol', form: 'Tablets', unit: 'strip', retailPrice: 500,
            cost: 300, opening: OpeningStock(qty: 200, batchNo: 'PCM-1', expiry: '2029-01-31')),
        now: at(2));
    final grace = Customers(db).save(owner, name: 'Nakato Grace', phone: '0772000111', creditLimit: 50000, now: at(3));
    final catalog = Catalog(db);
    ProductHit find(String id) => catalog.search(id == amox ? 'Amoxicillin' : 'Paracetamol', today).firstWhere((p) => p.id == id);
    SavedSale sell(Cart cart, List<PaymentPart> parts, int m) =>
        Sales(db).complete(cart: cart, tender: Tender(cart.clientDue, parts), session: owner, settings: settings, now: at(m));
    final c1 = const Cart().add(find(para), 4).add(find(amox), 2);
    final s1 = sell(c1, [PaymentPart(PayMethod.cash, c1.figures.total + 500)], 10);

    // ---- Linked: wrong password refused, then everything this till holds goes up.
    final transport = HttpCloudTransport(timeout: const Duration(seconds: 30));
    await expectLater(
        rxposSignIn(transport, url: base.toString(), pharmacy: slug, email: 'pat@sample.rx', password: 'wrong-pass-123'),
        throwsA(isA<CloudOffline>()));
    final account = await rxposSignIn(transport, url: base.toString(), pharmacy: slug, email: 'pat@sample.rx', password: 'pat-pass-12345');
    expect(account.name, 'Sample Pharmacy');
    account.save(db);
    final link = RxposSync(db, transport);
    final r1 = await link.run(now: () => at(20));
    expect(r1.ok, isTrue, reason: r1.error);
    expect(r1.refused, 0, reason: '${db.setting('rxpos.refused')}');
    expect(r1.sent, greaterThan(5));

    await rxSync();
    expect(rxSeen['products']![amox]!['name'], 'Amoxicillin 500 mg');
    expect(rxSeen['products']![amox]!['price'], 3000);
    expect(rxSeen['products']![amox]!['barcode'], '6001234500011');
    expect(rxSeen['customers']![grace]!['creditLimit'], 50000);
    expect(rxSeen['batches']!.values.any((b) => b['batch'] == 'AMX-1' && b['expiry'] == '2028-06-30'), isTrue);
    final sale1 = rxSeen['sales']![s1.id]!;
    expect(sale1['number'], s1.number);
    expect(sale1['total'], c1.figures.total);
    expect(sale1['payment'], 'Cash');
    expect((sale1['items']! as List).length, 2);
    // Stock in the RxPOS app is what RxPos Pro has: the opening stock less the sale.
    expect(rxStock(amox), 98);
    expect(rxStock(para), 196);

    // ---- More work at RxPos Pro: a credit sale to Grace, a mobile money sale, a return and a void.
    final c2 = const Cart().add(find(para), 2).copyWith(customer: Customer(grace, 'Nakato Grace'));
    final s2 = sell(c2, [PaymentPart(PayMethod.credit, c2.figures.total)], 30);
    final c3 = const Cart().add(find(amox), 1);
    final s3 = sell(c3, [PaymentPart(PayMethod.mobileMoney, c3.figures.total, reference: 'MP2612140001')], 40);
    final back = SaleForReturn.load(db, s1.id)!.lines.firstWhere((l) => l.name == 'Paracetamol 500 mg');
    final ret = Returns(db).save(saleId: s1.id, qty: {back.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings,
        now: at(50));
    Returns(db).voidSale(saleId: s3.id, reason: 'Rang up by mistake', session: owner, settings: settings, now: at(60));
    final r2 = await link.run(now: () => at(70));
    expect(r2.ok, isTrue, reason: r2.error);
    expect(r2.refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    expect(rxSeen['sales']![s2.id]!['payment'], 'Credit');
    expect(rxSeen['sales']![s2.id]!['paid'], 0);
    expect(rxSeen['sales']![s2.id]!['customerId'], grace);
    expect(rxSeen['sales']![s3.id]!['status'], 'refunded');
    expect(rxSeen['sales']![s3.id]!['paymentRef'], 'MP2612140001');
    final cn = rxSeen['sales']![ret.id]!;
    expect(cn['returnOf'], s1.id);
    expect(cn['total'], -ret.figures.amount);
    // 100 - 2 - 1 (voided, back again) = 98; 200 - 4 - 2 + 1 returned = 195
    expect(rxStock(amox), 98);
    expect(rxStock(para), 195);

    // ---- Work in the RxPOS app comes to RxPos Pro: a new medicine delivered, a sale, a price change, a client.
    String iso(int m) => at(m).toUtc().toIso8601String();
    const cet = 'rx-cetirizine', cetBatch = 'rx-cet-b1';
    final amoxRec = rxSeen['products']![amox]!;
    final amoxBatch = rxSeen['batches']!.values.firstWhere((b) => b['productId'] == amox)['id'];
    await rxSync([
      {'t': 'products', 'id': cet, 'op': 'op-1', 'at': iso(80),
        'rec': {'id': cet, 'name': 'Cetirizine 10 mg', 'generic': 'cetirizine', 'form': 'Tablets', 'price': 2000, 'wholesale': 1800, 'cost': 1200,
          'barcode': '6009876500022', 'unit': 'strip', 'reorder': 5, 'updatedAt': iso(80)}},
      {'t': 'batches', 'id': cetBatch, 'op': 'op-2', 'at': iso(80),
        'rec': {'id': cetBatch, 'productId': cet, 'batch': 'CET-9', 'expiry': '2028-03-31', 'cost': 1200, 'received': today}},
      {'t': 'movements', 'id': 'rx-m1', 'op': 'op-3', 'at': iso(80),
        'rec': {'id': 'rx-m1', 'productId': cet, 'qty': 20, 'type': 'Purchase', 'ref': 'GRN-77', 'user': 'Pat Admin', 'batchId': cetBatch,
          'branchId': 'main', 'date': iso(80)}},
      {'t': 'sales', 'id': 'rx-s1', 'op': 'op-4s', 'at': iso(85),
        'rec': {'id': 'rx-s1', 'number': 'R000101', 'date': iso(85), 'type': 'retail', 'branchId': 'main', 'subtotal': 9000, 'discount': 0,
          'tax': 0, 'total': 9000, 'payment': 'Cash', 'paid': 9000, 'tendered': 9000, 'customerId': 'walk-in', 'customerName': 'Walk-in Customer',
          'cashier': 'Pat Admin', 'status': 'completed',
          'items': [{'id': amox, 'name': 'Amoxicillin 500 mg', 'price': 3000, 'cost': 2100, 'qty': 3,
            'alloc': [{'batchId': amoxBatch, 'qty': 3, 'batch': 'AMX-1', 'expiry': '2028-06-30'}]}]}},
      {'t': 'movements', 'id': 'rx-m2', 'op': 'op-4', 'at': iso(85),
        'rec': {'id': 'rx-m2', 'productId': amox, 'qty': -3, 'type': 'Sale', 'ref': 'R000101', 'user': 'Pat Admin', 'batchId': amoxBatch,
          'branchId': 'main', 'date': iso(85)}},
      {'t': 'movements', 'id': 'rx-m3', 'op': 'op-5', 'at': iso(85),
        'rec': {'id': 'rx-m3', 'productId': amox, 'qty': 50, 'type': 'Purchase', 'ref': 'GRN-80', 'user': 'Pat Admin', 'batchId': amoxBatch,
          'branchId': 'other-branch', 'date': iso(85)}},
      {'t': 'products', 'id': amox, 'op': 'op-6', 'at': iso(90), 'rec': {...amoxRec, 'price': 3500, 'updatedAt': iso(90)}},
      {'t': 'customers', 'id': 'rx-c1', 'op': 'op-7', 'at': iso(90),
        'rec': {'id': 'rx-c1', 'name': 'Okello James', 'phone': '0701000222', 'creditLimit': 20000, 'updatedAt': iso(90)}},
    ]);
    final r3 = await link.run(now: () => at(100));
    expect(r3.ok, isTrue, reason: r3.error);
    expect(r3.received, greaterThanOrEqualTo(7));
    int proStock(String pid) => db.select('SELECT COALESCE(SUM(qty), 0) AS q FROM stock_movement WHERE product_id = ?', [pid]).first['q']! as int;
    expect(db.select("SELECT retail_price FROM product WHERE id = '$cet'").first['retail_price'], 2000);
    expect(db.select("SELECT barcode FROM product WHERE id = '$cet'").first['barcode'], '6009876500022');
    expect(db.select("SELECT retail_price FROM product WHERE id = '$amox'").first['retail_price'], 3500);
    expect(db.select("SELECT name FROM customer WHERE id = 'rx-c1'").first['name'], 'Okello James');
    expect(proStock(cet), 20);
    // The other branch's delivery stays there.
    expect(proStock(amox), 95);
    // Both apps hold the same stock, medicine by medicine.
    await rxSync();
    for (final pid in [amox, para, cet]) {
      expect(proStock(pid), rxStock(pid), reason: pid);
    }
    // The new medicine sells at RxPos Pro straight away, and that sale is in RxPOS too.
    final c4 = const Cart().add(Catalog(db).search('Cetirizine', today).first, 2);
    final s4 = sell(c4, [PaymentPart(PayMethod.cash, c4.figures.total)], 110);
    expect((await link.run(now: () => at(120))).refused, 0);
    await rxSync();
    expect(rxSeen['sales']![s4.id]!['total'], 4000);
    expect(rxStock(cet), 18);
    expect(proStock(cet), 18);
    // The RxPOS cloud checks every sale and stock movement it is given: nothing from RxPos Pro is out of place.
    expect(rxSeen['anomalies'] ?? const {}, isEmpty, reason: jsonEncode(rxSeen['anomalies']));
    // ---- Money: a client paying what they owe and an expense, both ways.
    final owedBefore = Customers(db).owed(grace);
    final paidHere = Customers(db).pay(owner, customerId: grace, amount: 400, method: 'mobile_money', reference: 'MP400', now: at(115));
    final spent = Expenses(db).add(owner, category: 'Transport', amount: 7000, method: 'bank', payee: 'Boda', now: at(116));
    await rxSync([
      {'t': 'payments', 'id': 'rx-pay-1', 'op': 'op-p1', 'at': iso(117),
        'rec': {'id': 'rx-pay-1', 'kind': 'customer', 'partyId': grace, 'amount': 300, 'date': today, 'method': 'Cash', 'bankId': 'cash-drawer',
          'by': 'Pat Admin'}},
      {'t': 'expenses', 'id': 'rx-exp-1', 'op': 'op-e1', 'at': iso(117),
        'rec': {'id': 'rx-exp-1', 'date': today, 'categoryId': 'expcat-electricity', 'description': 'Yaka tokens', 'amount': 20000,
          'method': 'Mobile Money', 'payee': 'Umeme', 'recordedBy': 'Pat Admin'}},
    ]);
    expect((await link.run(now: () => at(118))).refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    final payHere = rxSeen['payments']!.values.firstWhere((x) => '${x['note']}'.contains(paidHere));
    expect(payHere['amount'], 400);
    expect(payHere['partyId'], grace);
    expect(payHere['method'], 'Mobile Money');
    final spentThere = rxSeen['expenses']!.values.firstWhere((x) => x['ref'] == spent || x['id'] == spent);
    expect(spentThere['amount'], 7000);
    expect(spentThere['method'], 'Bank Transfer');
    expect(spentThere['payee'], 'Boda');
    // What Grace owes is the same in both: her credit sale, less 400 paid here and 300 paid in RxPOS.
    expect(Customers(db).owed(grace), owedBefore - 700);
    final rxOwed = rxSeen['sales']!.values.where((x) => x['customerId'] == grace).fold<int>(
            0, (a, x) => a + ((x['total']! as num) - (x['paid']! as num)).toInt()) -
        rxSeen['payments']!.values.where((x) => x['partyId'] == grace).fold<int>(0, (a, x) => a + (x['amount']! as num).toInt());
    expect(rxOwed, Customers(db).owed(grace));
    final rxExpense = db.select("SELECT * FROM expense WHERE id = 'rx-exp-1'").first;
    expect(rxExpense['amount'], 20000);
    expect(rxExpense['category'], 'Electricity');
    expect(rxExpense['method'], 'mobile_money');

    // ---- The team chat: one conversation in both apps.
    final chat = TeamChat(db);
    final hello = chat.send(owner, 'Amoxicillin delivery is in, shelf B1', now: at(121));
    await rxSync([
      {'t': 'messages', 'id': 'rx-msg-1', 'op': 'op-m1', 'at': iso(122),
        'rec': {'id': 'rx-msg-1', 'date': iso(122), 'fromId': 'pat', 'fromName': 'Pat Admin', 'conv': 'team', 'channel': 'team',
          'branchId': 'main', 'text': 'Thanks, I will count it', 'updatedAt': iso(122)}},
      {'t': 'messages', 'id': 'rx-dm-1', 'op': 'op-m2', 'at': iso(122),
        'rec': {'id': 'rx-dm-1', 'date': iso(122), 'fromId': 'pat', 'fromName': 'Pat Admin', 'conv': 'dm:pat:x', 'text': 'private'}},
    ]);
    expect((await link.run(now: () => at(123))).ok, isTrue);
    await rxSync();
    expect(rxSeen['messages']![hello]!['text'], 'Amoxicillin delivery is in, shelf B1');
    expect(rxSeen['messages']![hello]!['conv'], 'team');
    expect(rxSeen['messages']![hello]!['fromName'], 'Herbert');
    expect([for (final m in chat.latest()) m.text], ['Amoxicillin delivery is in, shelf B1', 'Thanks, I will count it']);
    chat.change(owner, hello, delete: true, now: at(124));
    expect((await link.run(now: () => at(125))).ok, isTrue);
    await rxSync();
    expect(rxSeen['messages']![hello]!['deleted'], isTrue);
    expect(rxSeen['messages']![hello]!['text'], '');

    // ---- SMS goes through the RxPOS cloud's SMS account. This local copy has none, and says so.
    await expectLater(rxposSendSms(db, transport, phone: '256772000111', message: 'Your refill is due'),
        throwsA(isA<CloudOffline>().having((e) => e.message, 'message', contains('SMS is not set up'))));

    // ---- Loyalty: a voucher issued in each app and used in the other; points earned at RxPOS spent at RxPos Pro.
    final loyalty = Loyalty(db);
    final proCode = loyalty.issue(session: owner, worth: 1000, count: 1, note: 'Thank you', now: at(131)).single;
    final proVoucher = db.select('SELECT id FROM voucher WHERE code = ?', [proCode]).first['id']! as String;
    expect(loyalty.balance(grace), 1); // her credit sale of 1000
    expect((await link.run(now: () => at(132))).refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    expect(rxSeen['vouchers']![proVoucher]!['code'], proCode);
    expect(rxSeen['vouchers']![proVoucher]!['value'], 1000);
    // At the RxPOS till: Grace buys 50 Amoxicillin with RxPos Pro's voucher and earns 149 points; a voucher is issued there.
    await rxSync([
      {'t': 'vouchers', 'id': 'rx-v-1', 'op': 'op-v1', 'at': iso(133),
        'rec': {'id': 'rx-v-1', 'code': 'V-KAMP22', 'value': 2000, 'expiry': '2027-06-30', 'created': iso(133)}},
      {'t': 'vouchers', 'id': proVoucher, 'op': 'op-v2', 'at': iso(134),
        'rec': {...rxSeen['vouchers']![proVoucher]!, 'usedAt': iso(134), 'usedSaleId': 'rx-s9', 'usedNumber': 'R000109'}},
      {'t': 'sales', 'id': 'rx-s9', 'op': 'op-s9', 'at': iso(134),
        'rec': {'id': 'rx-s9', 'number': 'R000109', 'date': iso(134), 'type': 'retail', 'branchId': 'main', 'subtotal': 175000, 'discount': 0,
          'tax': 0, 'total': 174000, 'payment': 'Cash', 'paid': 174000, 'tendered': 174000, 'customerId': grace, 'customerName': 'Nakato Grace',
          'cashier': 'Pat Admin', 'status': 'completed', 'pointsEarned': 174,
          'rewards': {'voucherId': proVoucher, 'voucherCode': proCode, 'voucherValue': 1000},
          'items': [{'id': amox, 'name': 'Amoxicillin 500 mg', 'price': 3500, 'cost': 2100, 'qty': 50,
            'alloc': [{'batchId': amoxBatch, 'qty': 50, 'batch': 'AMX-1', 'expiry': '2028-06-30'}]}]}},
      {'t': 'movements', 'id': 'rx-m9', 'op': 'op-m9', 'at': iso(134),
        'rec': {'id': 'rx-m9', 'productId': amox, 'qty': -50, 'type': 'Sale', 'ref': 'R000109', 'user': 'Pat Admin', 'batchId': amoxBatch,
          'branchId': 'main', 'date': iso(134)}},
    ]);
    expect((await link.run(now: () => at(135))).ok, isTrue);
    expect(loyalty.balance(grace), 175);
    final usedThere = loyalty.vouchers(today: today).firstWhere((v) => v.id == proVoucher);
    expect(usedThere.state, VoucherState.used);
    expect(usedThere.saleNumber, 'at another till R000109');
    expect(() => loyalty.check(proCode, customer: Customer(grace, 'Nakato Grace'), today: today), throwsA(isA<LoyaltyRefused>()));
    // Back at RxPos Pro: Grace uses RxPOS's voucher and spends 100 of her points.
    final rxVoucher = loyalty.check('v kamp22', customer: Customer(grace, 'Nakato Grace'), today: today);
    expect(rxVoucher.worth, 2000);
    final c5 = const Cart().add(find(amox), 2).copyWith(customer: Customer(grace, 'Nakato Grace')).withVoucher(rxVoucher).withPoints(100, 10);
    expect(c5.figures.total, 4000); // 7000 - 2000 voucher - 1000 for 100 points
    final s5 = sell(c5, [const PaymentPart(PayMethod.cash, 4000)], 136);
    expect(loyalty.balance(grace), 175 - 100 + 4);
    expect((await link.run(now: () => at(137))).refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    final s5There = rxSeen['sales']![s5.id]!;
    expect(s5There['discount'], 0);
    expect(s5There['rewards'], {'points': 100, 'pointsValue': 1000, 'voucherId': 'rx-v-1', 'voucherCode': 'V-KAMP22', 'voucherValue': 2000});
    expect(s5There['pointsEarned'], 4);
    expect(rxSeen['vouchers']!['rx-v-1']!['usedSaleId'], s5.id);
    // Grace's points as the RxPOS apps count them (earned less spent on each of her sales) are what RxPos Pro says.
    final rxPoints = rxSeen['sales']!.values.where((x) => x['customerId'] == grace && x['returnOf'] == null && x['status'] != 'refunded').fold<int>(
        0, (a, x) => a + ((x['pointsEarned'] as num?) ?? 0).toInt() - (((x['rewards'] as Map?)?['points'] as num?) ?? 0).toInt());
    expect(rxPoints, loyalty.balance(grace));
    expect(rxSeen['anomalies'] ?? const {}, isEmpty, reason: jsonEncode(rxSeen['anomalies']));
    // A refund at RxPOS takes back what that sale earned.
    await rxSync([
      {'t': 'sales', 'id': 'rx-s9', 'op': 'op-s9r', 'at': iso(138),
        'rec': {...rxSeen['sales']!['rx-s9']!, 'status': 'refunded', 'refundedAt': iso(138), 'refundedBy': 'Pat Admin'}},
    ]);
    expect((await link.run(now: () => at(139))).ok, isTrue);
    expect(loyalty.balance(grace), 1 - 100 + 4);
    // A return of part of a sale at RxPos Pro: the points still agree in both apps afterwards.
    final s5Line = SaleForReturn.load(db, s5.id)!.lines.first;
    final pointsBeforeReturn = loyalty.balance(grace);
    Returns(db).save(saleId: s5.id, qty: {s5Line.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: at(139));
    expect((await link.run(now: () => at(139))).refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    int rxPointsNow() => rxSeen['sales']!.values.where((x) => x['customerId'] == grace && x['returnOf'] == null && x['status'] != 'refunded').fold<int>(
        0, (a, x) => a + ((x['pointsEarned'] as num?) ?? 0).toInt() - (((x['rewards'] as Map?)?['points'] as num?) ?? 0).toInt());
    expect(loyalty.balance(grace), lessThan(pointsBeforeReturn)); // the returned box's points went back
    expect(rxPointsNow(), loyalty.balance(grace));
    expect(rxSeen['anomalies'] ?? const {}, isEmpty, reason: jsonEncode(rxSeen['anomalies']));
    // Another RxPos Pro till of the pharmacy shares through RxPOS too: its sale's points and its held sale arrive here.
    final before = loyalty.balance(grace);
    applyRxposChange(db, {'t': 'sales', 'id': 'pro2-s1', 'at': iso(139), 'rec': {'id': 'pro2-s1', 'number': 'K2-000001', 'date': iso(139),
      'customerId': grace, 'status': 'completed', 'pointsEarned': 7, 'source': 'RxPos Pro'}});
    expect(loyalty.balance(grace), before + 7);
    applyRxposChange(db, {'t': 'drafts', 'id': 'pro2-h1', 'at': iso(139), 'rec': {'id': 'pro2-h1', 'kind': 'sale', 'branchId': 'main',
      'userName': 'Amina', 'title': 'Boda man', 'source': 'RxPos Pro', 'data': {'cart': [{'id': para, 'name': 'Paracetamol 500 mg', 'price': 500, 'qty': 1}]}}});
    expect(Sales(db).bySlip(slipCode('pro2-h1'))?.by, 'Amina at another till');
    Sales(db).discardHeld('pro2-h1', owner, now: at(139));

    // ---- Sales slips: a sale held in either app is charged at a till of the other by its slip code.
    final sales = Sales(db);
    final heldHere = sales.hold(const Cart().add(find(para), 2), owner, 'Lady in blue');
    expect((await link.run(now: () => at(140))).refused, 0, reason: '${db.setting('rxpos.refused')}');
    await rxSync();
    final draft = rxSeen['drafts']![heldHere.id]!;
    expect(draft['kind'], 'sale');
    expect(draft['branchId'], 'main');
    expect(draft['total'], 1000);
    expect((draft['data']! as Map)['cart'], [{'id': para, 'name': 'Paracetamol 500 mg', 'price': 500, 'qty': 2}]);
    // The RxPOS till charges it (its draft goes) and holds one of its own for Grace.
    await rxSync([
      // (held sales are stamped with the computer's clock, so the charge is too)
      {'t': 'drafts', 'id': heldHere.id, 'deleted': true, 'op': 'op-d1', 'at': DateTime.now().toUtc().toIso8601String()},
      {'t': 'drafts', 'id': 'rx-d-1', 'op': 'op-d2', 'at': iso(142),
        'rec': {'id': 'rx-d-1', 'kind': 'sale', 'branchId': 'main', 'mode': 'retail', 'userId': 'pat', 'userName': 'Pat Admin',
          'order': 1, 'startedAt': iso(142), 'title': 'Nakato Grace', 'count': 1, 'total': 1500,
          'data': {'id': 'rx-d-1', 'at': iso(142), 'customerId': grace, 'discount': 0,
            'cart': [{'id': para, 'name': 'Paracetamol 500 mg', 'price': 500, 'qty': 3}]}}},
    ]);
    expect((await link.run(now: () => at(143))).ok, isTrue);
    expect(sales.held().where((h) => h.id == heldHere.id), isEmpty);
    final slipThere = sales.bySlip(slipCode('rx-d-1'))!;
    expect(slipThere.by, 'Pat Admin at another till');
    expect(slipThere.atRxpos, isTrue);
    final charged = sales.resume(slipThere.id);
    expect(charged.customer?.id, grace);
    expect([for (final l in charged.lines) (l.productId, l.qty)], [(para, 3)]);
    expect(charged.figures.total, 1500);
    // Taken back here: it leaves the RxPOS apps' held sales too.
    expect(link.waiting, 1);
    expect((await link.run(now: () => at(144))).ok, isTrue);
    await rxSync();
    expect(rxSeen['drafts']!.containsKey('rx-d-1'), isFalse);

    // ---- Mobile Money asked of the client's phone through the RxPOS cloud's MTN account. This local copy has none.
    await expectLater(rxposAskPhone(db, transport, phone: '0772000111', amount: 4000, reference: 'PPTEST1', note: 'Sample Pharmacy payment'),
        throwsA(isA<CloudOffline>().having((e) => e.message, 'message', contains('MTN MoMo is not set up'))));

    // Nothing comes back twice, and nothing goes up twice.
    final r5 = await link.run(now: () => at(160));
    expect(r5.sent, 0);
    expect(r5.received, 0);
    expect(link.waiting, 0);
    db.close();
  }, skip: ready ? false : 'No RxPOS checkout with its packages here', timeout: const Timeout(Duration(minutes: 3)));

  test('A new computer signs in with RxPOS accounts: the pharmacy and its people come down; offline after that', () async {
    final made = await post('/api/owner/tenants',
        {'name': 'Herbert Pharmacy', 'admin': {'name': 'Grace Admin', 'email': 'grace@herbert.rx', 'password': 'grace-pass-12345'}},
        token: ownerKey);
    final tenant = made['tenant']! as Map;
    final slug = tenant['slug']! as String;
    // The RxPOS owner adds a cashier; an RxPOS app adds a medicine.
    await post('/api/owner/tenants/${tenant['id'] ?? slug}/users',
        {'user': {'name': 'Sam Cashier', 'email': 'sam@herbert.rx', 'role': 'cashier', 'password': 'sam-pass-12345'}}, token: ownerKey);
    final grace = (await post('/api/login', {'email': 'grace@herbert.rx', 'password': 'grace-pass-12345', 'tenant': slug}))['token']! as String;
    final at = DateTime.now().toUtc().toIso8601String();
    await post('/api/sync', {'v': 2, 'deviceId': 'rxpos-windows-9', 'since': 0, 'changes': [
      {'t': 'products', 'id': 'med-1', 'op': 'op-med-1', 'at': at, 'rec': {'name': 'Panadol 500 mg', 'price': 500, 'unit': 'tablet', 'updatedAt': at}},
    ]}, token: grace);

    final db = AppDatabase.memory();
    final transport = HttpCloudTransport();
    final url = base.toString();
    // A wrong password is RxPOS's no; the right one signs in.
    await expectLater(rxposLogin(transport, url: url, login: 'grace@herbert.rx', password: 'nope-nope-nope'), throwsA(isA<RxposRefused>()));
    final login = await rxposLogin(transport, url: url, login: 'GRACE@herbert.rx', password: 'grace-pass-12345');
    expect(login, isA<RxposSignedIn>());
    final s = login as RxposSignedIn;
    expect(s.pharmacy, 'Herbert Pharmacy');
    expect(s.role, 'admin');
    expect(rxposStartOf(db), RxposStart.empty);
    final id = rxposSignedIn(db, s, url: url, login: 'grace@herbert.rx', password: 'grace-pass-12345');
    expect(rxposLinked(db), isTrue);
    final r = await RxposSync(db, transport).run();
    expect(r.error, isNull);
    // The pharmacy came down: its medicine and both accounts (without any password or hash).
    expect(db.select("SELECT name FROM product WHERE id = 'med-1'").single['name'], 'Panadol 500 mg');
    final people = {for (final u in db.select("SELECT name, role, email, pass_hash FROM app_user WHERE id <> 'rxpos-link'")) u['email']: u};
    expect(people['grace@herbert.rx']!['role'], 'owner');
    expect(people['sam@herbert.rx']!['role'], 'cashier');
    expect(people['sam@herbert.rx']!['pass_hash'], isNull, reason: 'RxPOS never sends passwords: Sam signs in online here once');
    expect(people['grace@herbert.rx']!['pass_hash'], isNotNull);
    // Offline: Grace again with her password; Sam not until he has signed in here online.
    expect(rxposSignInOffline(db, 'grace@herbert.rx', 'grace-pass-12345'), id);
    expect(() => rxposSignInOffline(db, 'grace@herbert.rx', 'wrong'), throwsA(isA<RxposRefused>()));
    expect(() => rxposSignInOffline(db, 'sam@herbert.rx', 'sam-pass-12345'), throwsA(isA<RxposRefused>()));
    // Sam online: his account, this pharmacy; the link keeps the administrator's pass.
    final sam = await rxposLogin(transport, url: url, login: 'sam@herbert.rx', password: 'sam-pass-12345', pharmacy: slug) as RxposSignedIn;
    rxposSignedIn(db, sam, url: url, login: 'sam@herbert.rx', password: 'sam-pass-12345');
    expect(RxposAccount.read(db).token, s.token);
    expect(rxposSignInOffline(db, 'sam@herbert.rx', 'sam-pass-12345'), sam.userId);
    // An account of another pharmacy cannot sign in on this computer.
    await post('/api/owner/tenants', {'name': 'Other Pharmacy', 'admin': {'name': 'Ola', 'email': 'ola@other.rx', 'password': 'ola-pass-12345'}},
        token: ownerKey);
    final ola = await rxposLogin(transport, url: url, login: 'ola@other.rx', password: 'ola-pass-12345') as RxposSignedIn;
    expect(() => rxposSignedIn(db, ola, url: url, login: 'ola@other.rx', password: 'ola-pass-12345'), throwsA(isA<RxposRefused>()));
    db.close();
  }, skip: ready ? false : 'No RxPOS checkout with its packages here', timeout: const Timeout(Duration(minutes: 3)));

  test('Everything made in the RxPOS apps comes to RxPos Pro and is kept: sales, shifts, banks, payroll and the rest', () async {
    final made = await post('/api/owner/tenants',
        {'name': 'Kept Pharmacy', 'admin': {'name': 'Ann Admin', 'email': 'ann@kept.rx', 'password': 'ann-pass-12345'}}, token: ownerKey);
    final slug = (made['tenant']! as Map)['slug']! as String;
    final rx = (await post('/api/login', {'email': 'ann@kept.rx', 'password': 'ann-pass-12345', 'tenant': slug}))['token']! as String;
    final now = DateTime.now();
    String iso(int m) => now.subtract(Duration(minutes: 200 - m)).toUtc().toIso8601String();
    // An RxPOS app's day: a medicine, a cash sale and a credit sale with their costs, a return of part of the first,
    // a refunded sale, a shift, a bank and its entry, an employee and a calendar event.
    Map<String, Object?> sale(String id, String number, int m, {required int total, required String payment, required int paid,
            List<Map<String, Object?>> items = const [], Map<String, Object?> extra = const {}}) =>
        {'t': 'sales', 'id': id, 'op': 'op-$id', 'at': iso(m), 'rec': {'id': id, 'number': number, 'date': iso(m), 'type': 'retail', 'branchId': 'main',
          'subtotal': total, 'discount': 0, 'tax': 0, 'total': total, 'payment': payment, 'paid': paid, 'tendered': paid, 'customerId': 'walk-in',
          'customerName': 'Walk-in Customer', 'cashier': 'Ann Admin', 'status': 'completed', 'items': items, 'updatedAt': iso(m), ...extra}};
    await post('/api/sync', {'v': 2, 'deviceId': 'rxpos-android-1', 'since': 0, 'changes': [
      {'t': 'products', 'id': 'k-med', 'op': 'op-k-med', 'at': iso(1), 'rec': {'id': 'k-med', 'name': 'Ibuprofen 400 mg', 'price': 1000, 'cost': 600, 'unit': 'strip', 'updatedAt': iso(1)}},
      sale('k-s1', 'R000201', 10, total: 5000, payment: 'Cash', paid: 5000,
          items: [{'id': 'k-med', 'name': 'Ibuprofen 400 mg', 'price': 1000, 'cost': 600, 'qty': 5}]),
      sale('k-s2', 'R000202', 20, total: 3000, payment: 'Credit', paid: 0,
          items: [{'id': 'k-med', 'name': 'Ibuprofen 400 mg', 'price': 1000, 'cost': 600, 'qty': 3}]),
      sale('k-r1', 'CN00001', 30, total: -1000, payment: 'Cash', paid: -1000,
          items: [{'id': 'k-med', 'name': 'Ibuprofen 400 mg', 'price': 1000, 'cost': 600, 'qty': -1}], extra: {'returnOf': 'k-s1'}),
      sale('k-s3', 'R000203', 40, total: 2000, payment: 'Cash', paid: 2000,
          items: [{'id': 'k-med', 'name': 'Ibuprofen 400 mg', 'price': 1000, 'cost': 600, 'qty': 2}], extra: {'status': 'refunded'}),
      {'t': 'shifts', 'id': 'k-shift', 'op': 'op-k-shift', 'at': iso(50),
        'rec': {'id': 'k-shift', 'user': 'Ann Admin', 'openedAt': iso(5), 'closedAt': iso(50), 'float': 20000, 'counted': 26000, 'updatedAt': iso(50)}},
      {'t': 'banks', 'id': 'k-bank', 'op': 'op-k-bank', 'at': iso(51), 'rec': {'id': 'k-bank', 'name': 'Stanbic current', 'balance': 0, 'updatedAt': iso(51)}},
      {'t': 'bankTx', 'id': 'k-btx', 'op': 'op-k-btx', 'at': iso(52),
        'rec': {'id': 'k-btx', 'bankId': 'k-bank', 'type': 'deposit', 'amount': 20000, 'date': iso(52), 'description': 'Banking the day', 'updatedAt': iso(52)}},
      {'t': 'employees', 'id': 'k-emp', 'op': 'op-k-emp', 'at': iso(53), 'rec': {'id': 'k-emp', 'name': 'Moses Dispenser', 'salary': 600000, 'updatedAt': iso(53)}},
      {'t': 'events', 'id': 'k-ev', 'op': 'op-k-ev', 'at': iso(54), 'rec': {'id': 'k-ev', 'title': 'NDA inspection', 'date': iso(54), 'updatedAt': iso(54)}},
    ]}, token: rx);

    // RxPos Pro, with a sale of its own before it is linked.
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Kept Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: now);
    final owner = Session.forUser(db, db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    final para = Medicines(db).save(owner,
        const ProductInput(name: 'Paracetamol 500 mg', form: 'Tablets', unit: 'strip', retailPrice: 500, cost: 300,
            opening: OpeningStock(qty: 50, batchNo: 'P-1', expiry: '2029-01-31')),
        now: now.subtract(const Duration(hours: 4)));
    final hit = Catalog(db).search('Paracetamol', dayOf(now)).firstWhere((p) => p.id == para);
    final cart = const Cart().add(hit, 2);
    final own = Sales(db).complete(cart: cart, tender: Tender(cart.clientDue, const [PaymentPart(PayMethod.cash, 1000)]), session: owner,
        settings: const Settings(), now: now.subtract(const Duration(hours: 3)));

    final transport = HttpCloudTransport(timeout: const Duration(seconds: 30));
    final account = await rxposSignIn(transport, url: base.toString(), pharmacy: slug, email: 'ann@kept.rx', password: 'ann-pass-12345');
    account.save(db);
    final link = RxposSync(db, transport);
    final r1 = await link.run();
    expect(r1.ok, isTrue, reason: r1.error);
    expect(db.setting('rxpos.kept_all'), isTrue, reason: 'a new link downloads everything from the start already');

    // Every kind the RxPOS app made is kept, not only those RxPos Pro has pages for.
    final records = RxposRecords(db);
    final kinds = {for (final k in records.kinds()) k.t: k.count};
    for (final t in ['products', 'sales', 'shifts', 'banks', 'bankTx', 'employees', 'events', 'users']) {
      expect(kinds[t], greaterThan(0), reason: '$t from RxPOS is kept');
    }
    expect(records.item('shifts', 'k-shift')!.rec['counted'], 26000);
    expect(records.item('bankTx', 'k-btx')!.title, 'Banking the day');
    expect(records.item('events', 'k-ev')!.title, 'NDA inspection');
    // No password, PIN or hash is kept from any record.
    final secret = RegExp(r'"[A-Za-z]*(password|hash|salt|pin|secret|token)"\s*:', caseSensitive: false);
    for (final r in db.select('SELECT t, rec FROM rxpos_record')) {
      expect(secret.hasMatch(r['rec']! as String), isFalse, reason: '${r['t']}: ${r['rec']}');
    }

    // RxPOS app sales, analysed; this till's own sale is not among them.
    final today = dayOf(now);
    final from = dayOf(now.subtract(const Duration(days: 1)));
    final sales = records.sales(from: from, to: today);
    expect(sales.map((s) => s.id), isNot(contains(own.id)));
    expect(sales.map((s) => s.id).toSet(), {'k-s1', 'k-s2', 'k-r1', 'k-s3'});
    final sum = records.summary(from: from, to: today);
    expect(sum.sales, 2, reason: 'the refunded sale and the credit note are not counted as sales');
    expect(sum.returns, 1);
    expect(sum.refunds, 1);
    expect(sum.takings, 5000 + 3000 - 1000);
    expect(sum.cost, (5 + 3 - 1) * 600);
    expect(sum.profit, 7000 - 7 * 600);
    final pays = {for (final p in sum.payments) p.name: p.takings};
    expect(pays, {'Cash': 4000, 'Credit': 3000});
    expect(sum.medicines.single.qty, 7);
    expect(sum.medicines.single.takings, 7000);
    expect(sum.cashiers.single.name, 'Ann Admin');

    // A till linked before this version: what it never kept comes on the next run, once, and nothing is taken twice.
    final stock = db.select('SELECT COUNT(*) AS n FROM stock_movement').first['n'];
    db.execute("DELETE FROM rxpos_record WHERE t <> 'products'");
    db.setSetting('rxpos.kept_all', null);
    final r2 = await link.run();
    expect(r2.ok, isTrue, reason: r2.error);
    expect(db.setting('rxpos.kept_all'), isTrue);
    expect(records.item('shifts', 'k-shift'), isNotNull);
    expect(records.sales(from: from, to: today), hasLength(4));
    expect(db.select('SELECT COUNT(*) AS n FROM stock_movement').first['n'], stock);
    // A record changed later in RxPOS replaces what is kept; one deleted there is marked, not lost.
    await post('/api/sync', {'v': 2, 'deviceId': 'rxpos-android-1', 'since': 0, 'changes': [
      {'t': 'events', 'id': 'k-ev', 'op': 'op-k-ev2', 'at': iso(150), 'rec': {'id': 'k-ev', 'title': 'NDA inspection moved', 'date': iso(54), 'updatedAt': iso(150)}},
      {'t': 'employees', 'id': 'k-emp', 'op': 'op-k-emp2', 'at': iso(151), 'deleted': true},
    ]}, token: rx);
    await link.run();
    expect(records.item('events', 'k-ev')!.title, 'NDA inspection moved');
    expect(records.item('employees', 'k-emp')!.deleted, isTrue);
    expect(records.item('employees', 'k-emp')!.title, 'Moses Dispenser');
    db.close();
  }, skip: ready ? false : 'No RxPOS checkout with its packages here', timeout: const Timeout(Duration(minutes: 3)));

  test('Standard medicines: one sold at another till comes in from the list; untouched ones never go up; one added here does', () async {
    final list = await StandardCatalogue.load();
    final made = await post('/api/owner/tenants',
        {'name': 'List Pharmacy', 'admin': {'name': 'Lia Admin', 'email': 'lia@list.rx', 'password': 'lia-pass-12345'}}, token: ownerKey);
    final slug = (made['tenant']! as Map)['slug']! as String;
    final rx = (await post('/api/login', {'email': 'lia@list.rx', 'password': 'lia-pass-12345', 'tenant': slug}))['token']! as String;
    final at = DateTime.now().toUtc().toIso8601String();
    final e3 = list.byId('cat-3')!;
    // Another till receives and sells a standard medicine it never changed: the cloud gets its movements and the sale.
    await post('/api/sync', {'v': 2, 'deviceId': 'other-till-1', 'since': 0, 'changes': [
      {'t': 'movements', 'id': 'l-m1', 'op': 'op-l-m1', 'at': at,
        'rec': {'id': 'l-m1', 'productId': 'cat-3', 'qty': 10, 'type': 'Purchase', 'ref': 'GRN-1', 'branchId': 'main', 'date': at}},
      {'t': 'sales', 'id': 'l-s1', 'op': 'op-l-s1', 'at': at,
        'rec': {'id': 'l-s1', 'number': 'R1', 'date': at, 'type': 'retail', 'branchId': 'main', 'total': e3.price * 2, 'tax': 0, 'discount': 0,
          'payment': 'Cash', 'paid': e3.price * 2, 'customerId': 'walk-in', 'cashier': 'Lia Admin', 'status': 'completed',
          'items': [{'id': 'cat-3', 'name': e3.name, 'price': e3.price, 'qty': 2, 'cost': e3.cost}], 'updatedAt': at}},
      {'t': 'movements', 'id': 'l-m2', 'op': 'op-l-m2', 'at': at,
        'rec': {'id': 'l-m2', 'productId': 'cat-3', 'qty': -2, 'type': 'Sale', 'ref': 'R1', 'branchId': 'main', 'date': at}},
    ]}, token: rx);

    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'List Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: DateTime.now());
    final owner = Session.forUser(db, db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    final transport = HttpCloudTransport(timeout: const Duration(seconds: 30));
    (await rxposSignIn(transport, url: base.toString(), pharmacy: slug, email: 'lia@list.rx', password: 'lia-pass-12345')).save(db);
    final link = RxposSync(db, transport);
    expect((await link.run()).ok, isTrue);
    final p = db.select("SELECT * FROM product WHERE id = 'cat-3'").single;
    expect(p['name'], e3.name);
    expect(p['retail_price'], e3.price);
    expect(p['cost'], e3.cost);
    expect(db.select("SELECT SUM(qty) AS q FROM stock_movement WHERE product_id = 'cat-3'").single['q'], 8);

    // Added here from the list: it goes up under the list's id; the untouched one never went up.
    final e10 = list.byId('cat-10')!;
    Medicines(db).save(owner, ProductInput(name: e10.name, form: e10.form, retailPrice: e10.price, standardId: e10.id), now: DateTime.now());
    expect((await link.run()).ok, isTrue);
    final cloud = await post('/api/sync', {'v': 2, 'deviceId': 'other-till-2', 'since': 0, 'changes': <Object>[]}, token: rx);
    final products = {
      for (final c in (cloud['changes']! as List).cast<Map<String, Object?>>())
        if (c['t'] == 'products') c['id']: c['rec'],
    };
    expect(products.keys, contains('cat-10'));
    expect((products['cat-10']! as Map)['name'], e10.name);
    expect(products.keys, isNot(contains('cat-3')), reason: 'an untouched standard medicine stays off the cloud');
    db.close();
  }, skip: ready ? false : 'No RxPOS checkout with its packages here', timeout: const Timeout(Duration(minutes: 3)));
}
