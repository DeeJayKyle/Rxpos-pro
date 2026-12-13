// Bringing data over from today's RxPOS: its balance rules (checked against its own test cases), and a whole import
// of a made-up pharmacy whose every figure is known.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/import_rxpos.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';

/// A small pharmacy as RxPOS's backup file holds it. Every figure the import should give is worked out by hand below.
Map<String, Object?> backup({double taxRate = 0}) => {
      'settings': {'name': 'Mukono Family Pharmacy', 'phone': '0772 000111', 'address': 'Plot 4, Mukono', 'taxRate': taxRate,
        'receiptFooter': 'Get well soon'},
      'branches': [
        {'id': 'main', 'name': 'Main branch'},
        {'id': 'br2', 'name': 'Seeta'},
      ],
      'products': [
        // Sold by the tablet, the strip of 10 (own price) or the box of 100 (no price of its own: 100 x 50).
        {'id': 'p1', 'name': 'Paracetamol 500mg', 'generic': 'Paracetamol', 'form': 'Tablets', 'unit': 'Tablet', 'cost': 30,
          'price': 50, 'wholesale': 40, 'reorder': 200, 'barcode': '6200001', 'category': 'Pain', 'shelf': 'A1',
          'taxCategory': 'exempt',
          'packs': [{'name': 'Strip', 'size': 10, 'price': 450, 'wholesale': 400}, {'name': 'Box', 'size': 100}], 'sellAs': 'Strip'},
        // Only by the strip of 21.
        {'id': 'p2', 'name': 'Amoxicillin 500mg', 'form': 'Capsules', 'unit': 'Capsule', 'cost': 120, 'price': 200, 'rx': true,
          'loose': false, 'packs': [{'name': 'Strip', 'size': 21, 'price': 4000}], 'taxCategory': 'standard'},
        {'id': 'p3', 'name': 'ORS Sachet', 'form': 'Sachets', 'unit': 'Sachet', 'cost': 300, 'price': 500, 'barcode': '6200001'},
        {'id': 'p4', 'name': 'Morphine 10mg', 'form': 'Injection', 'unit': 'Ampoule', 'cost': 2000, 'price': 5000,
          'controlled': true},
        {'id': 'p5', 'name': '', 'price': 10},
      ],
      'batches': [
        {'id': 'b1', 'productId': 'p1', 'batch': 'PA-1', 'expiry': '2027-06-30', 'cost': 28},
        {'id': 'b2', 'productId': 'p1', 'batch': 'PA-2', 'expiry': '2028-01-31T00:00:00.000Z', 'cost': 32},
        {'id': 'b3', 'productId': 'p2', 'batch': 'AM-9', 'expiry': '2027-03-31', 'cost': 115},
        {'id': 'b4', 'productId': 'p4', 'batch': 'MO-1', 'expiry': '2027-01-31', 'cost': 2000},
        {'id': 'b5', 'productId': 'p1', 'batch': 'PA-S', 'expiry': '2027-09-30', 'cost': 30},
      ],
      'movements': [
        {'productId': 'p1', 'batchId': 'b1', 'qty': 500, 'date': '2026-10-01T08:00:00.000Z'},
        {'productId': 'p1', 'batchId': 'b1', 'qty': -120, 'date': '2026-10-05T08:00:00.000Z'},
        {'productId': 'p1', 'batchId': 'b2', 'qty': 300, 'date': '2026-11-01T08:00:00.000Z'},
        {'productId': 'p2', 'batchId': 'b3', 'qty': 84, 'date': '2026-11-01T08:00:00.000Z'},
        {'productId': 'p2', 'batchId': 'b3', 'qty': -21, 'date': '2026-11-03T08:00:00.000Z'},
        {'productId': 'p3', 'qty': 40, 'date': '2026-09-01T08:00:00.000Z'}, // no batch: loose stock
        {'productId': 'p4', 'batchId': 'b4', 'qty': 5, 'date': '2026-09-01T08:00:00.000Z'},
        {'productId': 'p4', 'batchId': 'b4', 'qty': -7, 'date': '2026-09-02T08:00:00.000Z'}, // below zero
        {'productId': 'p1', 'batchId': 'b5', 'qty': 60, 'branchId': 'br2', 'date': '2026-11-01T08:00:00.000Z'}, // other branch
        {'productId': 'p1', 'batchId': 'b1', 'qty': -80, 'date': '2026-11-05T08:00:00.000Z', 'deleted': true},
      ],
      'customers': [
        {'id': 'walk-in', 'name': 'Walk-in Customer'},
        {'id': 'c1', 'name': 'Nansubuga Ruth', 'phone': '0701 222333', 'creditLimit': 100000, 'allergies': 'Penicillin',
          'insurance': 'Jubilee', 'insuranceNo': 'J-77'},
        {'id': 'c2', 'name': 'Kampala Clinic', 'creditLimit': 0},
        {'id': 'c3', 'name': 'Opio Peter'},
      ],
      'suppliers': [
        {'id': 's1', 'name': 'Quality Chemicals', 'phone': '0414 000', 'tin': '1000123', 'contact': 'Grace'},
        {'id': 's2', 'name': 'quality chemicals', 'phone': '0414 111'},
        {'id': 's3', 'name': 'Abacus Pharma'},
      ],
      'users': [
        {'id': 'u1', 'name': 'Sarah', 'role': 'pharmacist'},
        {'id': 'u2', 'name': 'Moses', 'role': 'manager'},
        {'id': 'u3', 'name': 'Owner', 'role': 'admin'}, // already on this till: kept as it is
        {'id': 'u4', 'name': 'Left', 'role': 'cashier', 'disabled': true},
      ],
      'sales': [
        // c1: 30,000 on credit, 5,000 paid, so owes 25,000; then pays 10,000 below. Owes 15,000.
        {'id': 'x1', 'number': 'R-0001', 'date': '2026-11-02T09:15:00.000Z', 'customerId': 'c1', 'customerName': 'Nansubuga Ruth',
          'cashier': 'Sarah', 'total': 30000, 'paid': 5000, 'payment': 'credit', 'status': 'completed',
          'items': [
            {'id': 'p1', 'name': 'Paracetamol 500mg', 'price': 45, 'qty': 20, 'pack': {'name': 'Strip', 'size': 10, 'count': 2, 'price': 450}},
            {'id': 'p2', 'name': 'Amoxicillin 500mg', 'price': 200, 'qty': 145.5},
          ]},
        // c2: insurer pays 6,000 of 10,000, client paid 1,000: owes 3,000.
        {'id': 'x2', 'number': 'R-0002', 'date': '2026-11-03T10:00:00.000Z', 'customerId': 'c2', 'customerName': 'Kampala Clinic',
          'total': 10000, 'paid': 1000, 'status': 'completed', 'insurance': {'insurerId': 'i1', 'share': 6000}, 'items': []},
        // Refunded: owes nothing.
        {'id': 'x3', 'number': 'R-0003', 'date': '2026-11-04T10:00:00.000Z', 'customerId': 'c3', 'total': 8000, 'paid': 0,
          'status': 'refunded', 'items': []},
        // Walk-in with something unpaid: left out with a warning.
        {'id': 'x4', 'number': 'R-0004', 'date': '2026-11-04T11:00:00.000Z', 'customerId': 'walk-in', 'total': 2000, 'paid': 1500,
          'status': 'completed', 'payments': [{'method': 'cash', 'amount': 1500}], 'items': []},
        // Another branch: not in this till's archive.
        {'id': 'x5', 'number': 'S-0001', 'date': '2026-11-04T11:00:00.000Z', 'branchId': 'br2', 'total': 500, 'items': []},
      ],
      'payments': [
        {'kind': 'customer', 'partyId': 'c1', 'amount': 10000, 'date': '2026-11-10T09:00:00.000Z'},
        {'kind': 'supplier', 'partyId': 's1', 'amount': 200000, 'date': '2026-11-10T09:00:00.000Z'},
        {'kind': 'customer', 'partyId': 'gone', 'amount': 700, 'date': '2026-11-10T09:00:00.000Z'},
      ],
      // s1: owed 500,000 - 100,000 = 400,000; 50,000 back on credit; 200,000 paid: owes 150,000. s2: paid in full.
      'purchases': [
        {'id': 'g1', 'supplierId': 's1', 'total': 500000, 'paid': 100000, 'date': '2026-10-01T08:00:00.000Z'},
        {'id': 'g2', 'supplierId': 's2', 'total': 80000, 'date': '2026-10-02T08:00:00.000Z'},
        {'id': 'g3', 'supplierId': 's3', 'total': 60000, 'paid': 0, 'date': '2026-10-03T08:00:00.000Z'},
      ],
      'supplierReturns': [
        {'supplierId': 's1', 'settle': 'credit', 'total': 50000, 'date': '2026-10-15T08:00:00.000Z'},
        {'supplierId': 's3', 'settle': 'cash', 'total': 9000, 'date': '2026-10-15T08:00:00.000Z'},
      ],
    };

void main() {
  group('RxPOS balance rules', () {
    final cases = (jsonDecode(File('../../packages/test-cases/rxpos-balance-cases.json').readAsStringSync())
        as Map<String, Object?>)['cases']! as List<Object?>;

    test('give the same entries as RxPOS for all ${cases.length} of its own cases', () {
      const kinds = {'stock', 'customer', 'supplier', 'insurer'};
      var checked = 0;
      for (final c in cases.cast<Map<String, Object?>>()) {
        final expected = [
          for (final e in (c['entries']! as List<Object?>).cast<Map<String, Object?>>())
            if (kinds.contains(e['kind'])) e,
        ];
        final got = oldEntriesOf(c['t']! as String, (c['rec']! as Map<String, Object?>));
        final where = '${c['t']} ${jsonEncode(c['rec'])}';
        expect(got.length, expected.length, reason: where);
        for (var i = 0; i < got.length; i++) {
          final e = expected[i];
          expect(got[i].kind, e['kind'], reason: where);
          expect(got[i].key, e['key'], reason: where);
          expect(got[i].amount, closeTo((e['amount']! as num).toDouble(), 1e-9), reason: where);
          expect(got[i].date, e['date'], reason: where);
          if (e['kind'] == 'stock') {
            expect(got[i].product, e['product'], reason: where);
            expect(got[i].branch, e['branch'], reason: where);
          }
          checked++;
        }
      }
      expect(checked, greaterThan(60));
    });
  });

  group('Bringing data over', () {
    late AppDatabase current;
    late AppDatabase target;
    late Session owner;
    final now = DateTime(2026, 12, 13, 8, 0);
    final today = dayOf(now);

    setUp(() {
      current = AppDatabase.memory();
      SampleData.install(current, now: now);
      owner = SampleData.firstSession(current, role: 'owner');
      target = AppDatabase.memory();
    });
    tearDown(() {
      current.close();
      target.close();
    });

    int one(AppDatabase db, String sql, [List<Object?> args = const []]) => db.select(sql, args).first.values.first! as int;
    int stockOf(AppDatabase db, String id) => one(db, 'SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = ?', [id]);
    ImportResult run({Map<String, Object?>? data, String? branch}) => RxposImport.build(
        current: current, target: target, data: data ?? backup(), session: owner, fileName: 'rxpos-backup-2026-12-12.json',
        fileHash: 'abc123', branch: branch, now: now);

    test('shows what will come over, with every warning, before anything is written', () {
      final p = RxposImport.preview(backup());
      expect(p.pharmacy, 'Mukono Family Pharmacy');
      expect(p.branches.map((b) => b.$2), ['Main branch', 'Seeta']);
      expect(p.medicines, 4); // the one with no name is left out
      expect(p.packs, 3);
      expect(p.batches, 4); // b1, b2, b3 and the loose ORS; Morphine is below zero
      expect(p.units, 380 + 300 + 63 + 40);
      expect(p.stockValue, 380 * 28 + 300 * 32 + 63 * 115 + 40 * 300);
      expect(p.customers, 3);
      expect(p.customersOwing, 2);
      expect(p.customersOwe, 15000 + 3000);
      expect(p.suppliersOwed, 2);
      expect(p.oweSuppliers, 150000 + 60000);
      expect(p.people, 3);
      expect(p.oldSales, 4);
      expect(p.firstSale, '2026-11-02');
      final w = p.warnings.join('\n');
      expect(w, contains('1 batch shows less than zero'));
      expect(w, contains('1 barcode was on two medicines'));
      expect(w, contains('Two suppliers are called quality chemicals'));
      expect(w, contains('UGX 500 is owed on walk-in sales'));
      expect(w, contains('Insurers owe UGX 6,000'));
      expect(w, contains('1 balance belongs to a customer no longer in the backup'));
      expect(target.isEmpty, isTrue);
    });

    test('brings medicines, packs, stock, balances, staff and old sales over, and every figure agrees', () {
      final r = run();
      expect(r.preview.medicines, 4);

      // Medicines and packs.
      final para = Catalog(target).byId('p1', today)!;
      expect(para.retailPrice, 50);
      expect(para.wholesalePrice, 40);
      expect(para.unit, 'tablet');
      expect(para.packs.map((k) => '${k.name} ${k.size} ${k.retailPrice}'), ['Strip 10 450', 'Box 100 null']);
      expect(para.sellAs, 10);
      expect(para.packs[1].price(PriceList.retail, para.retailPrice, para.wholesalePrice), 5000);
      final amox = Catalog(target).byId('p2', today)!;
      expect(amox.loose, isFalse);
      expect(one(target, "SELECT rx_only FROM product WHERE id = 'p2'"), 1);
      expect(one(target, "SELECT controlled + rx_only FROM product WHERE id = 'p4'"), 2);
      expect(target.select("SELECT form FROM product WHERE id = 'p3'").first['form'], 'Sachet');
      expect(target.select("SELECT barcode FROM product WHERE id = 'p3'").first['barcode'], isNull);

      // Stock: the branch's batches only, as opening stock, and the running quantities match the movements.
      expect(stockOf(target, 'p1'), 680);
      expect(stockOf(target, 'p2'), 63);
      expect(stockOf(target, 'p3'), 40);
      expect(stockOf(target, 'p4'), 0);
      expect(target.select("SELECT expiry FROM batch WHERE batch_no = 'PA-2'").first['expiry'], '2028-01-31');
      expect(target.select("SELECT expiry FROM batch WHERE product_id = 'p3'").first['expiry'], isNull);
      expect(one(target, "SELECT COUNT(*) FROM stock_movement WHERE doc_type <> 'opening_stock'"), 0);
      expect(Sales(target).recheckStock(), isEmpty);

      // Balances.
      final customers = Customers(target);
      expect(customers.owed('c1'), 15000);
      expect(customers.owed('c2'), 3000);
      expect(customers.owed('c3'), 0);
      expect(customers.totalOwed(), 18000);
      expect(customers.statement('c1').single.document, 'Opening');
      expect(target.select("SELECT note FROM customer WHERE id = 'c1'").first['note'], contains('Allergies: Penicillin'));
      expect(target.select("SELECT credit_limit FROM customer WHERE id = 'c1'").first['credit_limit'], 100000);
      final buying = Purchasing(target);
      expect(buying.owedTo('s1'), 150000);
      expect(buying.owedTo('s2'), 0);
      expect(buying.owedTo('s3'), 60000);
      expect(target.select("SELECT name FROM supplier WHERE id = 's2'").first['name'], 'quality chemicals (2)');
      expect(target.select("SELECT address FROM supplier WHERE id = 's1'").first['address'], 'Contact: Grace · TIN 1000123');

      // People: this till's own keep their PINs; new ones come without.
      final ownerId = owner.userId;
      expect(People(target).check(ownerId, '2468', now: now), isA<PinOk>());
      expect(target.select("SELECT role FROM app_user WHERE name = 'Moses'").first['role'], 'admin');
      expect(target.select("SELECT pin_hash FROM app_user WHERE name = 'Sarah'").first['pin_hash'], isNull);
      expect(one(target, "SELECT COUNT(*) FROM app_user WHERE name IN ('Left', 'Owner')"), 1);

      // The pharmacy's details, without the sample data.
      expect(target.select('SELECT pharmacy FROM branch').first['pharmacy'], 'Mukono Family Pharmacy');
      expect(target.setting('receipt.phone'), '0772 000111');
      expect(target.setting('sample_data'), isNull);

      // Old sales, to look up; they count in no figure.
      expect(one(target, 'SELECT COUNT(*) FROM old_sale'), 4);
      final lines = jsonDecode(target.select("SELECT lines FROM old_sale WHERE number = 'R-0001'").first['lines']! as String) as List;
      expect(lines.first, {'name': 'Paracetamol 500mg', 'qty': 2.0, 'unit': 'Strip', 'price': 450, 'total': 900});
      expect(one(target, 'SELECT COUNT(*) FROM sale'), 0);

      // Everything shared goes to the cloud.
      expect(one(target, "SELECT COUNT(*) FROM change_record WHERE entity = 'product'"), 4);
      expect(one(target, "SELECT COUNT(*) FROM change_record WHERE entity = 'customer'"), 3);
      expect(one(target, "SELECT COUNT(*) FROM change_record WHERE entity = 'import'"), 1);
      final packs = (jsonDecode(target.select("SELECT payload FROM change_record WHERE entity_id = 'p1'").first['payload']! as String)
          as Map)['data']['packs'] as List;
      expect(packs.length, 2);

      // What came over can never be changed or removed.
      expect(() => target.execute('UPDATE opening_balance SET amount = 1'), throwsA(anything));
      expect(() => target.execute('DELETE FROM old_sale'), throwsA(anything));
      expect(() => target.execute('DELETE FROM import_run'), throwsA(anything));

      // The data came over unchanged on the old side: this till's database is as it was.
      expect(one(current, 'SELECT COUNT(*) FROM old_sale'), 0);
    });

    test('a pack sold and returned moves exactly its units of stock', () {
      run();
      final s = Session.forUser(target, owner.userId);
      final para = Catalog(target).byId('p1', today)!;
      final strip = para.startPack()!;
      expect(strip.size, 10);
      var cart = const Cart().add(para, 3, pack: strip); // 3 strips
      cart = cart.add(para, 5); // and 5 loose tablets: a line of its own
      expect(cart.lines.length, 2);
      expect(cart.figures.total, 3 * 450 + 5 * 50);
      final saved = Sales(target).complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: s,
          settings: const Settings(),
          now: now.add(const Duration(minutes: 5)));
      expect(stockOf(target, 'p1'), 680 - 35);
      expect(target.select('SELECT unit, qty, pack_size FROM sale_line ORDER BY line_no').map((r) => '${r['unit']} ${r['qty']} ${r['pack_size']}'),
          ['Strip 3 10', 'tablet 5 1']);
      // FEFO: the batch expiring first gave the stock.
      expect(one(target, "SELECT qty FROM batch WHERE batch_no = 'PA-1'"), 380 - 35);

      final line = target.select('SELECT id FROM sale_line WHERE pack_size = 10').first['id']! as String;
      Returns(target).save(saleId: saved.id, qty: {line: 1}, reason: 'Customer returned it', session: s, settings: const Settings(),
          now: now.add(const Duration(minutes: 9)));
      expect(stockOf(target, 'p1'), 680 - 25);
      expect(Sales(target).recheckStock(), isEmpty);

      final items = Reports(target).byItem(from: today, to: today);
      expect(items.single.qty, 25); // in tablets: 30 + 5 sold, 10 back
    });

    test('switching a line between tablets, strips and boxes keeps one line per way of selling', () {
      run();
      final para = Catalog(target).byId('p1', today)!;
      var cart = const Cart().add(para, 4); // tablets
      cart = cart.setPack(0, para.packs[0]);
      expect(cart.lines.single.unit, 'Strip');
      expect(cart.lines.single.qty, 1);
      expect(cart.lines.single.units, 10);
      cart = cart.add(para, 2); // tablets again: a new line
      cart = cart.setPack(1, para.packs[0]); // made a strip too: joins the strip line
      expect(cart.lines.length, 1);
      expect(cart.lines.single.qty, 2);
      cart = cart.withPriceList(PriceList.wholesale);
      expect(cart.figures.total, 2 * 400);
      final again = Cart.fromJson(jsonDecode(jsonEncode(cart.toJson())) as Map<String, Object?>);
      expect(again.lines.single.packSize, 10);
      expect(again.lines.single.choices.length, 3);
      final amox = Catalog(target).byId('p2', today)!;
      expect(amox.startPack()!.size, 21); // not sold loose
      expect(CartLine.of(amox, 1, pack: amox.startPack()).choices.length, 1);
    });

    test('raises standard-rated prices by the VAT RxPOS used to add on top, so customers pay the same', () {
      run(data: backup(taxRate: 18));
      expect(one(target, "SELECT retail_price FROM product WHERE id = 'p1'"), 50); // exempt
      expect(one(target, "SELECT retail_price FROM product WHERE id = 'p2'"), 236);
      expect(one(target, "SELECT retail_price FROM product_pack WHERE product_id = 'p2'"), 4720);
      expect(one(target, "SELECT vat_rate_bp FROM product WHERE id = 'p2'"), 1800);
      expect(one(target, "SELECT vat_rate_bp FROM product WHERE id = 'p1'"), 0);
      expect(RxposImport.preview(backup(taxRate: 18)).warnings.first, contains('3 medicines had their prices raised by 18%'));
    });

    test('takes another branch when asked', () {
      run(branch: 'br2');
      expect(stockOf(target, 'p1'), 60);
      expect(one(target, 'SELECT COUNT(*) FROM old_sale'), 1);
    });

    test('is refused on a till with sales of its own, for a cashier, and for a file that is not a backup', () {
      expect(() => RxposImport.parse('not json'), throwsA(isA<ImportRefused>()));
      expect(() => RxposImport.parse('{"sales": []}'), throwsA(isA<ImportRefused>()));
      expect(RxposImport.parse(jsonEncode(backup()))['products'], isA<List>());
      final cashier = SampleData.firstSession(current);
      expect(
          () => RxposImport.build(current: current, target: target, data: backup(), session: cashier, fileName: 'f', fileHash: 'h', now: now),
          throwsA(isA<ImportRefused>()));
      current.setSetting('sample_data', false);
      final p = Catalog(current).search('Paracetamol', today).first;
      final cart = const Cart().add(p, 1);
      Sales(current).complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner,
          settings: const Settings(),
          now: now);
      expect(RxposImport.blockedOn(current), contains('already has sales'));
      expect(() => run(), throwsA(isA<ImportRefused>()));
      expect(target.isEmpty, isTrue);
    });

    test('writes nothing at all when any part fails', () {
      final bad = backup();
      // Two customers with the same id would break the import half-way.
      (bad['customers']! as List).add({'id': 'c9', 'name': 'One'});
      (bad['customers']! as List).add({'id': 'c9', 'name': 'Two'});
      expect(() => run(data: bad), throwsA(anything));
      expect(target.isEmpty, isTrue);
      expect(one(target, 'SELECT COUNT(*) FROM product'), 0);
      expect(shillings(0), '0');
    });
  });
}
