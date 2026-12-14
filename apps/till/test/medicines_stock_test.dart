import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/pricing.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';

/// Medicines and stock from the gaps plan, batch 26.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
  int count(String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;

  group('prices from costs', () {
    test('markup rounds up, never down; margin and the price for a margin', () {
      expect(priceFromCost(1234, 40, roundTo: 100), 1800);
      expect(priceFromCost(1000, 40, roundTo: 100), 1400);
      expect(priceFromCost(1000, 33), 1330);
      expect(priceFromCost(0, 40), 0);
      expect(marginOf(1400, 1000), 29);
      expect(marginOf(0, 1000), isNull);
      expect(priceForMargin(1000, 25), 1334);
      expect(priceForMargin(1000, 25, roundTo: 50), 1350);
      expect(marginOf(priceForMargin(777, 30), 777)! >= 30, isTrue);
    });

    test('the settings have sensible defaults and are read back', () {
      const d = Settings();
      expect((d.retailMarkupPct, d.wholesaleMarkupPct, d.priceRoundTo, d.targetMarginPct), (40, 20, 100, 25));
      expect((d.orderLeadDays, d.orderWindowDays, d.orderCoverDays, d.orderWholePacks), (3, 30, 14, true));
      db.setSetting('price.retail_markup', 0);
      db.setSetting('order.window_days', 90);
      db.setSetting('order.window_days_bad', 45);
      final s = Settings.read(db);
      expect(s.retailMarkupPct, 0, reason: 'no markup is allowed');
      expect(s.orderWindowDays, 90);
      db.setSetting('order.window_days', 45);
      expect(Settings.read(db).orderWindowDays, 30, reason: 'only 30, 60 or 90');
    });
  });

  group('a new medicine', () {
    test('comes with its cost and the stock already on the shelf', () {
      final id = Medicines(db).save(
          owner,
          const ProductInput(name: 'Zinc 20 mg', form: 'Tablets', unit: 'tablet', retailPrice: 200, cost: 120,
              opening: OpeningStock(qty: 60, batchNo: 'Z1', expiry: '2028-06-30')),
          now: now);
      final p = Medicines(db).byId(id)!;
      expect(p.cost, 120);
      expect(p.stock, 60);
      expect(Medicines(db).batches(id).single.cost, 120);
      expect(Medicines(db).card(id).single.kindLabel, 'Opening stock');
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'opening_stock'"), 1);
      expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'opening_stock'"), 1);
      expect(Sales(db).recheckStock(), isEmpty);
    });

    test('opening stock needs an expiry in the future; an edit never adds opening stock', () {
      expect(
          () => Medicines(db).save(owner,
              const ProductInput(name: 'Zinc 20 mg', retailPrice: 200, opening: OpeningStock(qty: 5, expiry: '2026-01-31')), now: now),
          throwsA(isA<StockRefused>()));
      expect(() => Medicines(db).save(owner, const ProductInput(name: 'Zinc 20 mg', retailPrice: 200, opening: OpeningStock(qty: 5, expiry: null)), now: now),
          throwsA(isA<StockRefused>()));
      final para = Medicines(db).byId(idOf('Paracetamol 500 mg'))!;
      final before = para.stock;
      Medicines(db).save(owner, ProductInput.from(para), now: now);
      final edited = ProductInput.from(para);
      Medicines(db).save(
          owner,
          ProductInput(id: edited.id, name: edited.name, form: edited.form, unit: edited.unit, retailPrice: edited.retailPrice, cost: para.cost + 10,
              opening: const OpeningStock(qty: 99, expiry: '2028-01-31')),
          now: now);
      expect(Medicines(db).byId(para.id)!.stock, before);
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'cost_change'"), 1);
    });

    test('only those who may change medicines add one', () {
      expect(() => Medicines(db).save(cashier, const ProductInput(name: 'Zinc 20 mg', retailPrice: 200), now: now), throwsA(isA<StockRefused>()));
    });
  });

  group('changing the unit', () {
    late String id;
    setUp(() {
      id = Medicines(db).save(
          owner,
          const ProductInput(name: 'Metformin 500 mg', unit: 'box', retailPrice: 5000, wholesalePrice: 4500, cost: 3000, reorderLevel: 2,
              opening: OpeningStock(qty: 10, batchNo: 'M1', expiry: '2028-03-31')),
          now: now);
    });

    test('a box of 100 becomes 100 tablets: stock, prices, packs and the till start', () {
      Medicines(db).changeUnit(owner, id, newUnit: 'Tablet', perOld: 100, now: now);
      final p = Medicines(db).byId(id)!;
      expect(p.unit, 'tablet');
      expect(p.stock, 1000);
      expect((p.retailPrice, p.wholesalePrice, p.cost), (50, 45, 30));
      expect(p.reorderLevel, 200);
      expect(p.sellAs, 100, reason: 'the till still starts on a whole box');
      expect(p.loose, isTrue);
      final packs = packsOf(db, [id])[id]!;
      expect(packs.single.name, 'Box');
      expect(packs.single.size, 100);
      expect(packs.single.retailPrice, 5000, reason: 'a box sells for what it did');
      expect(Medicines(db).batches(id).single.cost, 30);
      expect(Medicines(db).card(id).first.kindLabel, 'Unit changed');
      expect(Sales(db).recheckStock(), isEmpty, reason: 'batch quantities still match their movements');
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'unit_change'"), 1);
      expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'unit_change'"), 1);
    });

    test('is refused when it makes no sense or something is in the middle', () {
      expect(() => Medicines(db).changeUnit(owner, id, newUnit: 'tablet', perOld: 1, now: now), throwsA(isA<StockRefused>()));
      expect(() => Medicines(db).changeUnit(owner, id, newUnit: 'Box', perOld: 10, now: now), throwsA(isA<StockRefused>()));
      expect(() => Medicines(db).changeUnit(cashier, id, newUnit: 'tablet', perOld: 10, now: now), throwsA(isA<StockRefused>()));
      StockControl(db).startCount(owner, name: 'Shelf A', now: now);
      expect(() => Medicines(db).changeUnit(owner, id, newUnit: 'tablet', perOld: 10, now: now),
          throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('count'))));
      expect(Medicines(db).byId(id)!.unit, 'box', reason: 'nothing changed');
    });
  });

  group('deliveries', () {
    late String qc;
    late String para;
    setUp(() {
      qc = Purchasing(db).saveSupplier(owner, name: 'QC', now: now);
      para = idOf('Paracetamol 500 mg');
    });

    test('the lines must add up to the invoice total when it is typed', () {
      final lines = [ReceiveLine(productId: para, packs: 5, total: 250, expiry: '2028-02-28')];
      expect(() => Purchasing(db).receive(owner, Delivery(supplierId: qc, invoiceDate: today, lines: lines, invoiceTotal: 300), now: now),
          throwsA(isA<StockRefused>().having((e) => e.message, 'message', contains('invoice says UGX 300'))));
      Purchasing(db).receive(owner, Delivery(supplierId: qc, invoiceDate: today, lines: lines, invoiceTotal: 250), now: now);
    });

    test('the cost of one pack typed as the line total is pointed out', () {
      final cost = Medicines(db).byId(para)!.cost;
      final w = Purchasing(db).warnings(
          Delivery(supplierId: qc, invoiceDate: today, lines: [
            ReceiveLine(productId: para, packs: 10, packSize: 10, total: cost * 10, expiry: '2028-02-28'),
          ]),
          now: now);
      expect(w.any((x) => x.contains('looks like the cost of one pack')), isTrue, reason: '$w');
    });

    test('a thin margin shows the price that keeps the target', () {
      final p = Medicines(db).byId(para)!;
      final unitCost = (p.retailPrice * 0.9).round();
      final w = Purchasing(db).warnings(
          Delivery(supplierId: qc, invoiceDate: today, lines: [
            ReceiveLine(productId: para, packs: 1, packSize: 1, total: unitCost, expiry: '2028-02-28'),
          ]),
          now: now);
      final want = priceForMargin(unitCost, 25, roundTo: 100);
      expect(w.any((x) => x.contains('to keep 25%') && x.contains(want.toString().length > 3 ? '' : '$want')), isTrue, reason: '$w');
    });
  });

  group('reorder', () {
    test('rounds up to the pack it was last bought in, and can use a longer window', () {
      final qc = Purchasing(db).saveSupplier(owner, name: 'QC', now: now);
      final id = Medicines(db).save(owner, const ProductInput(name: 'Folic acid 5 mg', unit: 'tablet', retailPrice: 50, reorderLevel: 30), now: now);
      Purchasing(db).receive(owner,
          Delivery(supplierId: qc, invoiceDate: today, lines: [ReceiveLine(productId: id, packs: 1, packSize: 28, total: 700, expiry: '2028-01-31')]),
          now: now);
      final loose = StockControl(db).reorder(today: today).firstWhere((r) => r.productId == id);
      final packed = StockControl(db).reorder(today: today, wholePacks: true).firstWhere((r) => r.productId == id);
      expect(loose.qty, 32, reason: 'to twice the level of 30 from 28');
      expect(packed.packSize, 28);
      expect(packed.qty, 56, reason: 'two packs of 28');
      expect(StockControl(db).reorder(today: today, days: 90).any((r) => r.productId == id), isTrue);
    });
  });
}
