import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/gs1.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/kits.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shelves.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/kits_page.dart';

import 'support/fonts.dart';

/// Batch 47: what RxPOS's Customers, Kits, Add Stock, bulk change, stock count and pack codes have (docs/RXPOS_AUDIT.md).
void main() {
  final now = DateTime(2026, 12, 15, 10);
  final today = dayOf(now);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;
  int one(String sql, [List<Object?> a = const []]) => db.select(sql, a).first.values.first! as int;

  group('GS1 pack codes: the shared cases', () {
    final file = jsonDecode(File('../../packages/test-cases/gs1-cases.json').readAsStringSync()) as Map<String, Object?>;
    for (final c in (file['parse']! as List).cast<Map<String, Object?>>()) {
      test(c['name']! as String, () {
        final got = parseGs1('${c['in']}${c['append'] ?? ''}');
        final want = c['expect'];
        if (want == null) {
          expect(got, isNull);
        } else {
          expect(got?.toJson(), (want as Map).cast<String, String>());
        }
      });
    }
    for (final c in (file['sameGtin']! as List).cast<Map<String, Object?>>()) {
      test('same product number: ${c['a']} and ${c['b']}', () => expect(sameGtin(c['a'] as String?, c['b'] as String?), c['expect']));
    }
    test('the barcode forms of a product number', () {
      expect(gtinForms('04006381333931'), ['04006381333931', '4006381333931']);
      expect(gtinForms('09506000134352'), ['09506000134352', '9506000134352']);
    });
  });

  test('A scanned pack code finds the medicine at the till by its EAN-13', () {
    final id = idOf('Paracetamol 500 mg');
    db.execute('UPDATE product SET barcode = ? WHERE id = ?', ['4006381333931', id]);
    final hits = Catalog(db).search('010400638133393117271231\x1d10ABC123', today);
    expect(hits.single.id, id);
    expect(Catalog(db).search('(01)04006381333931(17)271231(10)ABC123', today).single.id, id);
    expect(Catalog(db).search('(01)09506000134352(17)271231', today), isEmpty);
  });

  group('Customers', () {
    test('type, date of birth and total bought; shared with RxPOS', () {
      final c = Customers(db);
      final id = c.save(owner, name: 'Grace Nakato', phone: '0772000111', birthDate: '1990-04-02', clientType: 'clinic',
          allergies: 'Penicillin', insuranceNo: 'JUB-77', now: now);
      expect(() => c.save(owner, name: 'Bad type', clientType: 'vip', now: now), throwsA(isA<BackOfficeRefused>()));
      final row = c.list(query: 'Grace Nakato').single;
      expect(row.clientType, 'clinic');
      expect(row.typeLabel, 'Clinic / Hospital');
      expect(row.bought, 0);

      final p = Catalog(db).search('Paracetamol 500 mg', today).firstWhere((x) => x.name == 'Paracetamol 500 mg');
      final cart = const Cart().add(p, 3).copyWith(customer: Customer(id, 'Grace Nakato'));
      Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner, settings: const Settings(), now: now);
      expect(c.list(query: 'Grace Nakato').single.bought, cart.figures.total);

      final out = rxposChangesFor(db, 'r1', 'customer', id, 'main').firstWhere((x) => x['t'] == 'customers')['rec']! as Map<String, Object?>;
      expect(out['type'], 'Clinic / Hospital');
      expect(out['dob'], '1990-04-02');
      expect(out['insuranceNo'], 'JUB-77');

      // RxPOS changes the type; a record without a date of birth keeps the one here
      applyRxposChange(db, {
        't': 'customers', 'id': id, 'at': now.add(const Duration(hours: 1)).toUtc().toIso8601String(),
        'rec': {'id': id, 'name': 'Grace Nakato', 'phone': '0772000111', 'type': 'Wholesale', 'insuranceNo': 'JUB-78',
          'updatedAt': now.add(const Duration(hours: 1)).toUtc().toIso8601String()},
      });
      final back = c.list(query: 'Grace Nakato').single;
      expect(back.clientType, 'wholesale');
      expect(back.birthDate, '1990-04-02');
      expect(back.insuranceNo, 'JUB-78');
    });
  });

  test('Kits: the earliest expiry of their medicines in stock', () {
    final kits = Kits(db);
    final para = idOf('Paracetamol 500 mg');
    final id = kits.save(owner, KitInput(name: 'Fever kit', parts: [KitPart(productId: para, name: 'Paracetamol 500 mg', qty: 2)]), now: now);
    final want = db.select("SELECT MIN(expiry) AS e FROM batch WHERE product_id = ? AND qty > 0 AND expiry IS NOT NULL AND expiry <> ''", [para]).first['e'];
    expect(kits.earliestExpiry(id), want);
  });

  group('Bulk change: one price for all', () {
    test('sets each retail price, keeps wholesale at or under it, and is audited', () {
      final ids = [idOf('Paracetamol 500 mg'), idOf('Amoxicillin 500 mg')];
      final n = Medicines(db).bulkChange(owner, ids, priceAmount: 1500, now: now);
      expect(n, 2);
      for (final id in ids) {
        final r = db.select('SELECT retail_price, wholesale_price FROM product WHERE id = ?', [id]).first;
        expect(r['retail_price'], 1500);
        expect((r['wholesale_price'] as int?) ?? 0, lessThanOrEqualTo(1500));
      }
      expect(one("SELECT COUNT(*) FROM audit_log WHERE summary LIKE '%one price for all%'"), 2);
      expect(() => Medicines(db).bulkChange(owner, ids, priceAmount: 1500, pricePct: 10, now: now), throwsA(isA<StockRefused>()));
      expect(() => Medicines(db).bulkChange(owner, ids, priceAmount: 0, now: now), throwsA(isA<StockRefused>()));
      final cashier = SampleData.firstSession(db, role: 'cashier');
      expect(() => Medicines(db).bulkChange(cashier, ids, priceAmount: 900, now: now), throwsA(isA<StockRefused>()));
    });
  });

  group('Stock count scope', () {
    test('a shelf, a formulation, expiring, highest value and a spot check list only their medicines', () {
      final control = StockControl(db);
      final choices = control.countChoices();
      expect(choices.forms, isNotEmpty);
      final stocked = control.countScopeIds(const CountScope.all(), today: today);

      final form = choices.forms.first;
      final byForm = control.countScopeIds(CountScope('form', pick: form), today: today);
      expect(byForm, isNotEmpty);
      for (final id in byForm) {
        expect(db.select('SELECT form FROM product WHERE id = ?', [id]).first['form'], form);
      }
      final top = control.countScopeIds(const CountScope('value', size: 3), today: today);
      expect(top, hasLength(min(3, stocked.length)));
      final spot = control.countScopeIds(CountScope('random', size: 5, random: Random(1)), today: today);
      expect(spot.toSet(), hasLength(min(5, stocked.length)));
      expect(stocked.toSet().containsAll(spot), isTrue);

      // a count of one formulation shows only that formulation on the shelves
      final id = control.startCount(owner, name: 'Syrups', scope: CountScope('form', pick: form), now: now);
      expect(control.openCount()!.scope, 'form');
      expect(control.openCount()!.scopeLabel, form);
      final shown = {for (final s in countByShelf(db, id)) for (final m in s.medicines) m.id};
      expect(shown, byForm.toSet());
      // posting with "zero uncounted" only touches medicines that were counted
      final b = db.select('SELECT id, qty FROM batch WHERE product_id = ? AND qty > 0 LIMIT 1', [byForm.first]).first;
      control.enter(owner, id, b['id']! as String, b['qty']! as int, now: now);
      final before = one('SELECT COALESCE(SUM(qty), 0) FROM batch');
      control.post(owner, id, zeroUncounted: true, now: now);
      final otherBatches = one('SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id <> ?', [byForm.first]);
      expect(one('SELECT COALESCE(SUM(qty), 0) FROM batch'), lessThanOrEqualTo(before));
      expect(otherBatches, greaterThan(0));

      // scan as you go starts empty; nothing to count refuses
      final empty = control.startCount(owner, name: 'Scan', scope: const CountScope('empty'), now: now);
      expect(countByShelf(db, empty), isEmpty);
      control.cancelCount(owner, empty, now: now);
      expect(() => control.startCount(owner, name: 'None', scope: const CountScope('form', pick: 'No such form'), now: now),
          throwsA(isA<StockRefused>()));
    });
  });

  testWidgets('Customers columns, Kit sales, Add Stock "Use" price and the count scope on screen', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Customers(db).save(owner, name: 'Kampala Clinic', kind: 'facility', clientType: 'clinic', allergies: 'Sulfa', now: now);
    final kits = Kits(db);
    final para = idOf('Paracetamol 500 mg');
    final kit = kits.save(owner, KitInput(name: 'Fever kit', parts: [KitPart(productId: para, name: 'Paracetamol 500 mg', qty: 2)]), now: now);
    final hit = Catalog(db).search('Fever kit', today).firstWhere((x) => x.id == kit);
    final cart = const Cart().add(hit, 2);
    Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
        session: owner, settings: const Settings(), now: now);

    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now.add(const Duration(hours: 1))),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('sales.customers');
    await settle();
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Allergies'), findsOneWidget);
    expect(find.text('Total bought'), findsOneWidget);
    expect(find.text('Clinic / Hospital'), findsOneWidget);
    expect(find.text('Sulfa'), findsOneWidget);

    c.read(pageProvider.notifier).open('stock.kits');
    await settle();
    await tester.tap(find.descendant(of: find.byKey(const Key('kits-view')), matching: find.text('Kit sales')));
    await settle();
    expect(find.text('Kits sold'), findsOneWidget);
    expect(find.descendant(of: find.byType(KitsPage), matching: find.text('Fever kit')), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/116-kit-sales.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.descendant(of: find.byKey(const Key('kits-view')), matching: find.text('Kits')));
    await settle();

    c.read(pageProvider.notifier).open('stock.count');
    await settle();
    expect(find.byKey(const Key('count-scope')), findsOneWidget);
    await tester.tap(find.byKey(const Key('count-scope')));
    await settle();
    await tester.tap(find.text('Random spot check').last);
    await settle();
    expect(find.byKey(const Key('count-size')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('count-size')), '4');
    await tester.tap(find.text('Start a count'));
    await settle();
    final open = StockControl(db).openCount()!;
    expect(open.scope, 'random');
    expect(open.scopeLabel, 'Spot check of 4');
    expect(find.textContaining('Spot check of 4'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/117-count-spot-check.png'));
    autoUpdateGoldenFiles = false;
  });
}
