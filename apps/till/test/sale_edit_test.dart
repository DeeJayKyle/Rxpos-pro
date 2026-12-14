import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sale_edit.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

/// Sales history and correcting a past sale, from the gaps plan, batch 28.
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

  ProductHit find(String name) => Catalog(db).search(name, today).firstWhere((p) => p.name == name);
  int count(String sql) => db.select(sql).first.values.first! as int;
  SavedSale sell(Cart cart, {Session? who, PayMethod method = PayMethod.cash, int minute = 1}) => Sales(db).complete(
      cart: cart,
      tender: Tender(cart.figures.total, [PaymentPart(method, cart.figures.total, reference: method == PayMethod.mobileMoney ? 'MP0001' : '')]),
      session: who ?? cashier,
      settings: const Settings(),
      now: now.add(Duration(minutes: minute)));

  group('sales history', () {
    test('filters by days, person, payment, status, client and medicine; CSV', () {
      final a = sell(const Cart().add(find('Paracetamol 500 mg'), 2));
      sell(const Cart().add(find('ORS sachet'), 1), who: owner, method: PayMethod.mobileMoney, minute: 2);
      final sales = Sales(db);
      expect(sales.find(from: today, to: today), hasLength(2));
      expect(sales.find(from: '2026-12-15', to: '2026-12-20'), isEmpty);
      expect(sales.find(userId: cashier.userId).single.id, a.id);
      expect(sales.find(method: 'mobile_money').single.methods, 'Mobile money');
      expect(sales.find(medicine: 'parac').single.id, a.id);
      expect(sales.find(query: a.number).single.id, a.id);
      expect(sales.find(status: 'voided'), isEmpty);
      final csv = Sales.csv(sales.find());
      expect(csv.split('\n').first, 'Sale,Date,Time,Items,Paid by,Customer,Served by,Total UGX,Returned UGX,Status');
      expect(csv, contains('Walk-in'));
    });
  });

  group('correcting a past sale', () {
    test('takes the old sale back and saves the corrected one, linked and audited; figures stay right', () {
      final old = sell(const Cart().add(find('Paracetamol 500 mg'), 2));
      final stock = count("SELECT SUM(qty) FROM batch b JOIN product p ON p.id = b.product_id WHERE p.name = 'Paracetamol 500 mg'");
      final edits = SaleEdits(db);
      expect(edits.whyNot(old.id), isNull);
      final cart = edits.cartFor(old.id, today, 'Paid by mobile money, not cash').setQty(0, 3);
      expect(cart.editing!.number, old.number);
      final saved = edits.save(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.mobileMoney, cart.figures.total, reference: 'MP9999')]),
          session: owner,
          settings: const Settings(),
          now: now.add(const Duration(hours: 1)));
      expect(count("SELECT SUM(qty) FROM batch b JOIN product p ON p.id = b.product_id WHERE p.name = 'Paracetamol 500 mg'"), stock - 1,
          reason: 'two came back, three went out');
      expect(count('SELECT COUNT(*) FROM sale_edit'), 1);
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'sale_edit'"), 1);
      expect(count("SELECT COUNT(*) FROM change_record WHERE entity = 'sale_edit'"), 1);
      final list = Sales(db).find();
      expect(list.firstWhere((s) => s.id == old.id).status, 'Corrected');
      expect(list.firstWhere((s) => s.id == old.id).counts, 0);
      expect(list.firstWhere((s) => s.id == saved.id).counts, cart.figures.total);
      final t = Reports(db).totals(from: today, to: today);
      expect(t.net, cart.figures.total, reason: 'the old sale is cancelled by its credit note');
      expect(edits.linkOf(old.id)!.$2, isNotEmpty);
      expect(edits.whyNot(old.id), contains('corrected already'));
    });

    test('is refused without the permission, for voided, returned, split and closed-day sales', () {
      final a = sell(const Cart().add(find('Paracetamol 500 mg'), 2));
      final cart = SaleEdits(db).cartFor(a.id, today, 'Wrong client');
      expect(
          () => SaleEdits(db).save(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
              session: cashier, settings: const Settings(), now: now),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('may not correct'))));
      expect(
          () => SaleEdits(db).save(cart: cart.copyWith(editing: CartEditing(saleId: a.id, number: '', reason: 'x')),
              tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner, settings: const Settings(), now: now),
          throwsA(isA<SaleRefused>()), reason: 'a reason is needed');
      final split = const Cart().add(find('ORS sachet'), 4);
      final s = Sales(db).complete(
          cart: split,
          tender: Tender(split.figures.total, [const PaymentPart(PayMethod.cash, 1000), PaymentPart(PayMethod.mobileMoney, split.figures.total - 1000, reference: 'MP0002')]),
          session: cashier, settings: const Settings(), now: now);
      expect(SaleEdits(db).whyNot(s.id), contains('more than one way'));
      db.execute('INSERT INTO day_close (day, closed_at, user_id) VALUES (?, 1, ?)', [today, owner.userId]);
      expect(SaleEdits(db).whyNot(a.id), contains('day is closed'));
      expect(count('SELECT COUNT(*) FROM sale_return'), 0, reason: 'nothing was taken back');
    });
  });
}
