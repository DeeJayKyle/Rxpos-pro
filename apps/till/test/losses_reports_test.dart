import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/alerts.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insights.dart';
import 'package:rxpos_pro/data/losses.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

/// Reports and the loss watch from the gaps plan, batch 27.
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 14, 9); // a Monday
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
  BatchRow batchOf(String name) => Medicines(db).batches(idOf(name)).firstWhere((b) => b.qty > 5 && (b.expiry ?? '9').compareTo(today) > 0);
  void adjust(String name, int qty, {String reason = 'Damaged', DateTime? at}) =>
      StockControl(db).adjust(owner, reason: reason, lines: [AdjustLine(batchOf(name).id, qty)], now: at ?? now);
  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);

  group('stock losses', () {
    test('taken off and found by reason and person; unit changes and supplier returns are not losses', () {
      final b = batchOf('Paracetamol 500 mg');
      adjust('Paracetamol 500 mg', -3);
      adjust('Paracetamol 500 mg', 1, reason: 'Found');
      final id = Medicines(db).save(owner, const ProductInput(name: 'Zinc 20 mg', unit: 'box', retailPrice: 2000, cost: 1000,
          opening: OpeningStock(qty: 4, expiry: '2028-01-31')), now: now);
      Medicines(db).changeUnit(owner, id, newUnit: 'tablet', perOld: 10, now: now);
      final r = stockLosses(db, from: today, to: today);
      expect(r.lines, hasLength(2), reason: 'opening stock and the unit change are left out');
      expect(r.takenOff, 3 * b.cost);
      expect(r.found, b.cost);
      expect(r.net, 2 * b.cost);
      expect(r.byReason.first.$1, 'Damaged');
      expect(r.byPerson.single.$1, owner.userName);
      expect(r.csv(), startsWith('Day,Medicine,Reason,By,Approved by,Quantity,Value at cost UGX,Document\n'));
      expect(r.csv().split('\n').where((l) => l.isNotEmpty), hasLength(3));
      expect(r.shrinkagePct, isNull, reason: 'nothing sold yet');
    });

    test('shrinkage is the net loss against what the stock sold cost', () {
      final cart = const Cart().add(find('Paracetamol 500 mg'), 10);
      Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner, settings: const Settings(), now: now);
      adjust('Paracetamol 500 mg', -1);
      final r = stockLosses(db, from: today, to: today);
      expect(r.costOfSales, greaterThan(0));
      expect(r.shrinkagePct, closeTo(r.net * 100 / r.costOfSales, 0.001));
    });
  });

  group('loss watch', () {
    test('a day over the limit, and ten adjustments in one hour', () {
      expect(lossWatch(db, now: now, dailyLimit: 100000).clear, isTrue);
      final b = batchOf('Paracetamol 500 mg');
      adjust('Paracetamol 500 mg', -5);
      final w = lossWatch(db, now: now, dailyLimit: b.cost * 4);
      expect(w.overLimit, isTrue);
      expect(lossWatch(db, now: now, dailyLimit: 0).overLimit, isFalse, reason: '0 turns it off');
      for (var i = 0; i < 9; i++) {
        adjust('Paracetamol 500 mg', 1, reason: 'Found', at: now.add(Duration(minutes: 3 * i + 1)));
      }
      final busy = lossWatch(db, now: now, dailyLimit: 0);
      expect(busy.busiest, (owner.userName, 10));
      expect(busy.words, contains('10 stock adjustments within one hour'));
    });

    test('the owner\'s bell rings for it; a cashier\'s does not', () {
      adjust('Paracetamol 500 mg', -5);
      db.setSetting('stock.daily_loss_limit', 1);
      final settings = Settings.read(db);
      expect(Alerts(db).today(owner, now: now, settings: settings).map((a) => a.kind), contains('loss'));
      final cashier = SampleData.firstSession(db);
      expect(Alerts(db).today(cashier, now: now, settings: settings).map((a) => a.kind), isNot(contains('loss')));
    });
  });

  group('stock reminders', () {
    test('no delivery in seven days, and the order day', () {
      final qc = Purchasing(db).saveSupplier(owner, name: 'QC', now: now);
      final weekAgo = now.subtract(const Duration(days: 8));
      Purchasing(db).receive(owner,
          Delivery(supplierId: qc, invoiceDate: dayOf(weekAgo), lines: [ReceiveLine(productId: idOf('ORS sachet'), packs: 5, total: 1000, expiry: '2028-01-31')]),
          now: weekAgo);
      var kinds = Alerts(db).today(owner, now: now, settings: const Settings()).map((a) => a.kind);
      expect(kinds, contains('no_delivery'));
      expect(kinds, isNot(contains('order_day')));
      db.setSetting('order.day', now.weekday);
      kinds = Alerts(db).today(owner, now: now, settings: Settings.read(db)).map((a) => a.kind);
      expect(kinds, contains('order_day'));
      final a = Alerts(db).today(owner, now: now, settings: Settings.read(db)).firstWhere((a) => a.kind == 'order_day');
      expect(a.page, 'stock.reorder');
      expect(a.group, AlertGroup.stock);
    });
  });

  group('accounts', () {
    test('income statement: gross profit less expenses, expired and other losses; VAT on its own', () {
      final cart = const Cart().add(find('Paracetamol 500 mg'), 4);
      Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner, settings: const Settings(), now: now);
      Expenses(db).add(owner, category: 'Transport', amount: 7000, method: 'bank', now: now);
      adjust('Paracetamol 500 mg', -2);
      final i = Reports(db).incomeStatement(from: today, to: today);
      final t = Reports(db).totals(from: today, to: today);
      expect(i.sales, t.netWithoutVat);
      expect(i.costOfSales, t.cost);
      expect(i.gross, t.profit);
      expect(i.expenses.single, ('Transport', 7000));
      expect(i.otherLoss, 2 * batchOf('Paracetamol 500 mg').cost);
      expect(i.net, i.gross - 7000 - i.expired - i.otherLoss);
    });

    test('purchases by supplier: paid on delivery and on credit', () {
      final qc = Purchasing(db).saveSupplier(owner, name: 'QC', now: now);
      Purchasing(db).receive(owner,
          Delivery(supplierId: qc, invoiceDate: today, paid: 400, paidWith: 'bank',
              lines: [ReceiveLine(productId: idOf('ORS sachet'), packs: 5, total: 1000, expiry: '2028-01-31')]),
          now: now);
      final p = Reports(db).purchasesBySupplier(from: today, to: today);
      expect(p.single.supplier, 'QC');
      expect((p.single.total, p.single.paidOnDelivery, p.single.onCredit), (1000, 400, 600));
    });
  });

  group('price check', () {
    test('a medicine with only a typed cost is checked too, with the price that keeps the margin', () {
      Medicines(db).save(owner, const ProductInput(name: 'Zinc 20 mg', retailPrice: 110, cost: 100), now: now);
      final line = marginWatch(db, floorPct: 25).firstWhere((l) => l.name == 'Zinc 20 mg');
      expect(line.supplier, '');
      expect(line.priceFor(25), 134);
      expect(line.priceFor(25, roundTo: 50), 150);
      expect(marginBp(line.priceFor(25), 0, 100), greaterThanOrEqualTo(2500));
    });
  });
}
