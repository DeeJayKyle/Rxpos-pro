import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/backup.dart';
import 'package:rxpos_pro/sync/cloud.dart';

/// Part 4 of the gaps plan, against a local copy of the cloud (cloud/scripts/local.ts: the same Worker code, kept in
/// memory on this computer). Two tills of one pharmacy: the first runs a day of every kind of record, the second joins
/// through the cloud, receives what is shared, changes a price that comes back, and a backup goes up and comes down.
/// Never the live RxPOS cloud.
void main() {
  final cloudDir = Directory('../../cloud');
  final ready = cloudDir.existsSync() && Directory('../../cloud/node_modules/hono').existsSync();
  Process? server;
  late Uri base;
  late String admin;

  setUpAll(() async {
    if (!ready) return;
    server = await Process.start('node', ['--experimental-strip-types', '--no-warnings', 'scripts/local.ts', '0'],
        workingDirectory: cloudDir.path);
    final first = await server!.stdout.transform(utf8.decoder).transform(const LineSplitter()).first.timeout(const Duration(seconds: 30));
    final m = RegExp(r'^listening (\S+) admin (\S+)$').firstMatch(first)!;
    base = Uri.parse(m.group(1)!);
    admin = m.group(2)!;
  });
  tearDownAll(() => server?.kill());

  Future<Map<String, Object?>> call(String method, String path, {String? token, Object? body}) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(method, base.replace(path: path));
      req.headers.set('authorization', 'Bearer ${token ?? admin}');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      expect(res.statusCode, inInclusiveRange(200, 299), reason: text);
      return jsonDecode(text) as Map<String, Object?>;
    } finally {
      client.close();
    }
  }

  const pid = 'sample-pharmacy';
  Future<CloudSetup> connectTill(String code) async {
    final r = await call('POST', '/v1/admin/pharmacies/$pid/tills', body: {'till': code});
    return CloudSetup(url: base.toString(), pharmacy: pid, token: r['token']! as String);
  }

  test('two tills share one pharmacy through a local copy of the cloud', () async {
    final transport = HttpCloudTransport(timeout: const Duration(seconds: 20));
    final now = DateTime(2026, 12, 14, 8);
    final today = dayOf(now);
    DateTime at(int m) => now.add(Duration(minutes: m));
    const settings = Settings();

    // ---- Till K1: a new pharmacy, set up for real (not the sample, whose records never leave the PC).
    final a = AppDatabase.memory();
    startPharmacy(a, const SetupDetails(pharmacy: 'Sample Pharmacy', branch: 'Kampala Road', ownerName: 'Herbert', ownerPin: '2580'),
        now: now);
    final ownerId = a.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String;
    final owner = Session.forUser(a, ownerId);
    expect(owner.tillCode, 'K1');

    // The owner's records wait until the till is connected; the cloud refuses a token for a different till.
    final wrong = await connectTill('K9');
    expect(await tillOfToken(wrong, transport), 'K9');
    (await connectTill('K1')).save(a);
    expect(await tillOfToken(CloudSetup.read(a), transport), 'K1');

    // Shared lists: a medicine with opening stock, a client, a supplier, an insurer, a cashier, a setting.
    final medicines = Medicines(a);
    final amoxId = medicines.save(owner,
        const ProductInput(name: 'Amoxicillin 500 mg', generic: 'amoxicillin', form: 'Capsules', unit: 'strip', retailPrice: 3000,
            cost: 2100, opening: OpeningStock(qty: 100, batchNo: 'AMX-1', expiry: '2028-06-30')),
        now: at(1));
    medicines.save(owner,
        const ProductInput(name: 'Paracetamol 500 mg', generic: 'paracetamol', form: 'Tablets', unit: 'strip', retailPrice: 500,
            cost: 300, opening: OpeningStock(qty: 200, batchNo: 'PCM-1', expiry: '2029-01-31')),
        now: at(2));
    final graceId = Customers(a).save(owner, name: 'Nakato Grace', phone: '0772 000111', creditLimit: 50000, now: at(3));
    final supplierId = Purchasing(a).saveSupplier(owner, name: 'Quality Chemicals', phone: '0414 000111', now: at(4));
    Insurers(a).save(owner, name: 'Jubilee Health', schemes: const [SchemeInput(name: 'Corporate', copayBp: 1000)], now: at(5));
    final aminaId = People(a).save(name: 'Amina', role: 'cashier', maxDiscountPct: 10, active: true, byUserId: ownerId, now: at(6));
    People(a).setPin(aminaId, '1357', byUserId: ownerId, now: at(6));
    a.setSetting('quote.valid_days', 21);

    // A day of the till's own documents.
    final cashier = Session.forUser(a, aminaId);
    final catalog = Catalog(a);
    ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
    final shifts = Shifts(a);
    final shift = shifts.start(cashier, float: 50000, now: at(10));
    SavedSale sell(Cart cart, List<PaymentPart> parts, int m) =>
        Sales(a).complete(cart: cart, tender: Tender(cart.clientDue, parts), session: cashier, settings: settings, now: at(m));
    final c1 = const Cart().add(find('Paracetamol 500 mg'), 4).add(find('Amoxicillin 500 mg'), 1);
    final s1 = sell(c1, [PaymentPart(PayMethod.cash, c1.figures.total)], 20);
    final c2 = const Cart().add(find('Paracetamol 500 mg'), 2).copyWith(customer: Customer(graceId, 'Nakato Grace'));
    sell(c2, [PaymentPart(PayMethod.credit, c2.figures.total)], 30);
    final c3 = const Cart().add(find('Amoxicillin 500 mg'), 1);
    final s3 = sell(c3, [PaymentPart(PayMethod.mobileMoney, c3.figures.total, reference: 'TX5512')], 40);
    Returns(a).voidSale(saleId: s3.id, reason: 'Rang up by mistake', session: owner, settings: settings, now: at(41));
    final back = SaleForReturn.load(a, s1.id)!.lines.firstWhere((l) => l.name == 'Paracetamol 500 mg');
    Returns(a).save(saleId: s1.id, qty: {back.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: at(50));
    Customers(a).pay(owner, customerId: graceId, amount: 500, method: 'cash', now: at(60));
    shifts.cash(cashier, paidIn: false, amount: 2000, reason: 'Petty expense', note: 'Transport', now: at(70));
    Expenses(a).add(owner, category: 'Electricity and water', amount: 30000, method: 'bank', now: at(80));
    Purchasing(a).receive(owner,
        Delivery(supplierId: supplierId, invoiceNo: 'QC-1', invoiceDate: today, lines: [
          ReceiveLine(productId: amoxId, packs: 1, packSize: 10, total: 21000, batchNo: 'AMX-2', expiry: '2028-09-30'),
        ]),
        now: at(90));
    final batch = medicines.batches(find('Paracetamol 500 mg').id).first;
    StockControl(a).adjust(owner, reason: 'Damaged', lines: [AdjustLine(batch.id, -1)], note: 'Wet', now: at(100));
    final figures = shifts.figures(shift.id);
    shifts.close(cashier, shiftId: shift.id, counted: figures.expected - 1000, now: at(110));
    shifts.recount(owner, shiftId: shift.id, counted: figures.expected, reason: 'Counted again', now: at(115));

    final kinds = {for (final r in a.select('SELECT DISTINCT entity FROM change_record')) r['entity']! as String};
    expect(kinds, containsAll(['product', 'customer', 'supplier', 'insurer', 'user', 'setting', 'sale', 'sale_void', 'return',
        'customer_payment', 'cash_movement', 'expense', 'purchase', 'stock_adjust', 'shift', 'shift_recount', 'opening_stock']));

    // ---- K1 sends: every record is taken, none is refused or doubled.
    final syncA = CloudSync(a, transport);
    final total = syncA.waiting;
    final ra = await syncA.run(now: () => at(120));
    expect(ra.ok, isTrue, reason: ra.error);
    expect(ra.sent, total);
    expect(ra.conflicts, 0);
    expect(syncA.waiting, 0);
    final status = await call('GET', '/v1/p/$pid/status', token: CloudSetup.read(a).token);
    expect(status['till'], 'K1');
    expect(status['records'], total);
    // Sending again sends nothing.
    expect((await syncA.run(now: () => at(121))).sent, 0);

    // ---- Till K2 joins: before K2 is connected nothing can be taken, then everything shared arrives.
    final b = AppDatabase.memory();
    await expectLater(
        joinPharmacy(b, const CloudSetup(url: 'http://127.0.0.1:1', pharmacy: pid, token: 'xxxxxxxxxxxxxxxxxxxxxxxx'), transport,
            pharmacy: 'Sample Pharmacy', branch: 'Kampala Road'),
        throwsA(isA<JoinRefused>()));
    expect(b.isEmpty, isTrue);
    final code = await joinPharmacy(b, await connectTill('K2'), transport, pharmacy: 'Sample Pharmacy', branch: 'Kampala Road',
        now: () => at(130));
    expect(code, 'K2');
    expect(b.isEmpty, isFalse);
    expect(setupStage(b), SetupStage.live);
    String one(AppDatabase db, String sql) => db.select(sql).first.values.first.toString();
    expect(one(b, "SELECT retail_price FROM product WHERE name = 'Amoxicillin 500 mg'"), '3000');
    expect(one(b, "SELECT credit_limit FROM customer WHERE name = 'Nakato Grace'"), '50000');
    expect(one(b, "SELECT COUNT(*) FROM supplier WHERE name = 'Quality Chemicals'"), '1');
    expect(one(b, "SELECT COUNT(*) FROM insurer_scheme WHERE name = 'Corporate'"), '1');
    expect(b.setting('quote.valid_days'), 21);
    // People sign in on the new till with the PINs they already have; their stock is K2's own (none yet).
    expect(People(b).check(aminaId, '1357', now: at(131)), isA<PinOk>());
    expect(one(b, 'SELECT COUNT(*) FROM stock_movement'), '0');
    // Settings that belong to K1 alone did not come.
    expect(CloudSetup.read(b).token, isNot(CloudSetup.read(a).token));

    // ---- K2 changes a price; K1 takes it on its next round. K2's own sale goes up as K2's.
    final ownerB = Session.forUser(b, ownerId);
    expect(ownerB.tillCode, 'K2');
    final amoxB = Medicines(b).byId(amoxId)!;
    Medicines(b).save(ownerB,
        ProductInput(id: amoxId, name: amoxB.name, generic: amoxB.generic, form: amoxB.form, unit: amoxB.unit, retailPrice: 3200),
        now: at(140));
    final syncB = CloudSync(b, transport);
    final rb = await syncB.run(now: () => at(141));
    expect(rb.ok, isTrue, reason: rb.error);
    expect(rb.sent, greaterThan(0));
    final ra2 = await syncA.run(now: () => at(150));
    expect(ra2.ok, isTrue, reason: ra2.error);
    expect(ra2.applied, greaterThan(0));
    expect(one(a, "SELECT retail_price FROM product WHERE id = '$amoxId'"), '3200');
    // K1's stock is untouched by K2.
    // 100 opening, 1 sold, 1 sold and voided (back again), 10 delivered.
    expect(one(a, "SELECT COALESCE(SUM(qty), 0) FROM stock_movement WHERE product_id = '$amoxId'"), '109');

    // ---- A backup goes up from K1, and K2 can see it and bring it down, checked.
    final dir = Directory.systemTemp.createTempSync('rxpos-cloud-local');
    addTearDown(() => dir.deleteSync(recursive: true));
    final backupsA = Backups(a, Directory('${dir.path}/a'));
    final made = backupsA.make(now: at(160));
    final key = await backupsA.upload(made, transport);
    expect(key, startsWith('K1/'));
    final backupsB = Backups(b, Directory('${dir.path}/b'));
    final list = await backupsB.inCloud(transport);
    expect(list.single.till, 'K1');
    final got = await backupsB.download(list.single, transport);
    expect(got.readAsBytesSync(), made.file.readAsBytesSync());
    backupsB.stageRestore(got, '${dir.path}/b.db');
    expect(File('${dir.path}/b.db.restore').existsSync(), isTrue);

    a.close();
    b.close();
  }, skip: ready ? false : 'The cloud is not installed here (run npm ci in cloud/)', timeout: const Timeout(Duration(minutes: 2)));
}
