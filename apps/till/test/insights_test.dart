import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insights.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  final now = DateTime(2026, 12, 13, 18); // a Sunday
  late AppDatabase db;
  late Session owner;
  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;

  void sell(String name, int qty, DateTime at) {
    final hit = Catalog(db).byId(idOf(name), dayOf(at))!;
    final cart = const Cart().add(hit, qty);
    Sales(db).complete(
        cart: cart,
        tender: Tender(cart.figures.total, [PaymentPart(PayMethod.mobileMoney, cart.figures.total, reference: 'R${at.millisecondsSinceEpoch}')]),
        session: owner,
        settings: const Settings(),
        now: at);
  }

  void deliver(String supplierId, String name, int units, int total, DateTime at) => Purchasing(db).receive(
      owner,
      Delivery(supplierId: supplierId, invoiceDate: dayOf(at), lines: [ReceiveLine(productId: idOf(name), packs: units, total: total, expiry: '2028-06-30')]),
      now: at);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 8, 1));
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  test('busy hours: sales by weekday and hour, voided sales left out', () {
    sell('Paracetamol 500 mg', 2, DateTime(2026, 12, 7, 9, 15)); // Monday 9
    sell('Paracetamol 500 mg', 1, DateTime(2026, 12, 7, 9, 40));
    sell('ORS sachet', 4, DateTime(2026, 12, 12, 17, 5)); // Saturday 17
    final b = busyHours(db, from: '2026-12-01', to: '2026-12-13');
    expect(b.cells[0][9].sales, 2);
    expect(b.cells[0][9].amount, 3000);
    expect(b.cells[5][17].amount, 2000);
    expect(b.peak, (0, 9));
    expect(b.hours, (9, 17));
    expect(busyHours(db, from: '2026-11-01', to: '2026-11-30').hours, (7, 21), reason: 'nothing sold: the usual day');
  });

  test('dead stock: in stock, no sale since the day given, the most money tied up first', () {
    sell('Paracetamol 500 mg', 1, DateTime(2026, 12, 1, 10));
    final dead = deadStock(db, since: daysAgo(dayOf(now), 90));
    final names = dead.map((d) => d.name).toList();
    expect(names, isNot(contains('Paracetamol 500 mg')));
    expect(names, contains('Amoxicillin 500 mg'));
    expect(names, isNot(contains('Amoxil 500 mg')), reason: 'none in stock: nothing tied up');
    expect(dead.first.value, greaterThanOrEqualTo(dead.last.value));
    final amox = dead.firstWhere((d) => d.name == 'Amoxicillin 500 mg');
    expect(amox.lastSold, isNull);
    expect(amox.value, db.select('SELECT SUM(qty * cost) v FROM batch WHERE product_id = ? AND qty > 0', [amox.productId]).first['v']);
  });

  test('margin watch: on the last delivery cost, below the level, with the margin the delivery before', () {
    final s1 = Purchasing(db).saveSupplier(owner, name: 'Quality Chemicals', now: now);
    final s2 = Purchasing(db).saveSupplier(owner, name: 'Abacus Pharma', now: now);
    deliver(s1, 'Paracetamol 500 mg', 10, 6000, DateTime(2026, 10, 1)); // 600 a strip: 40% on 1,000
    deliver(s2, 'Paracetamol 500 mg', 10, 8500, DateTime(2026, 11, 1)); // 850: 15%
    expect(marginBp(1000, 0, 850), 1500);
    expect(marginBp(1180, 1800, 850), 1500, reason: 'worked on the price without VAT');
    final watch = marginWatch(db, floorPct: 20);
    final para = watch.firstWhere((m) => m.name == 'Paracetamol 500 mg');
    expect((para.cost, para.marginBp, para.beforeBp, para.supplier), (850, 1500, 4000, 'Abacus Pharma'));
    expect(marginWatch(db, floorPct: 10).where((m) => m.name == 'Paracetamol 500 mg'), isEmpty);
  });

  test('ABC: A brings the first 80% of sales value, B the next 15%, C the rest', () {
    final day = DateTime(2026, 12, 10, 11);
    sell('Amoxiclav 625 mg', 4, day); // 72,000
    sell('Amoxicillin 500 mg', 4, day); // 12,000
    sell('Paracetamol 500 mg', 5, day); // 5,000
    sell('ORS sachet', 2, day); // 1,000
    final g = abc(db, from: '2026-12-01', to: '2026-12-13');
    expect([for (final l in g) '${l.item.name}:${l.group}'],
        ['Amoxiclav 625 mg:A', 'Amoxicillin 500 mg:B', 'Paracetamol 500 mg:B', 'ORS sachet:C'], reason: 'each group starts where the last ended: 0%, 80%, 93.3%, 98.9%');
    expect(g.last.runningPct, closeTo(100, 0.001));
    expect(g.fold<double>(0, (a, l) => a + l.sharePct), closeTo(100, 0.001));
  });

  test('supplier price trend: the unit cost of each delivery, the cheapest supplier and the change', () {
    final s1 = Purchasing(db).saveSupplier(owner, name: 'Quality Chemicals', now: now);
    final s2 = Purchasing(db).saveSupplier(owner, name: 'Abacus Pharma', now: now);
    deliver(s1, 'Cetirizine 10 mg', 20, 24000, DateTime(2026, 9, 1)); // 1,200
    deliver(s2, 'Cetirizine 10 mg', 20, 22000, DateTime(2026, 10, 1)); // 1,100
    deliver(s1, 'Cetirizine 10 mg', 20, 26000, DateTime(2026, 11, 1)); // 1,300
    final t = priceTrends(db, since: '2026-06-01').firstWhere((p) => p.name == 'Cetirizine 10 mg');
    expect([for (final p in t.points) p.unitCost], [1200, 1100, 1300]);
    expect((t.cheapest.supplier, t.cheapest.unitCost), ('Abacus Pharma', 1100));
    expect(t.changePct, closeTo(8.333, 0.01));
    expect(priceTrends(db, since: '2026-10-15').firstWhere((p) => p.name == 'Cetirizine 10 mg').changePct, isNull);
  });
}
