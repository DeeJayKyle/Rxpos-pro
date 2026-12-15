import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reorder_levels.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/settings_restore.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/settings/receipt_page.dart';
import 'package:rxpos_pro/ui/settings/settings_home.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/till/pay_panel.dart';

import 'support/fonts.dart';

/// Batch 46: RxPOS's settings for payment methods by name, the till's units, client details, weekly reorder levels
/// and restoring the defaults; the Reorder page's figures and "Set levels from sales".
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

  ProductHit hit(String name) => Catalog(db).search(name, today).firstWhere((x) => x.name == name);
  int one(String sql, [List<Object?> a = const []]) => db.select(sql, a).first.values.first! as int;

  group('Payment methods by name and type', () {
    test('read from the setting: cash always there, names kept once, RxPOS types understood', () {
      expect(readPayNames(null), isNull);
      final l = readPayNames([
        {'name': 'MTN MoMo', 'type': 'momo'},
        {'name': 'Airtel Money', 'type': 'momo'},
        {'name': 'mtn momo', 'type': 'momo'},
        {'name': 'Bank transfer', 'type': 'other'},
        {'name': 'Pay later', 'type': 'credit'},
        {'name': 'Bitcoin', 'type': 'crypto'},
      ])!;
      expect(l.map((o) => o.label), ['Cash', 'MTN MoMo', 'Airtel Money', 'Bank transfer', 'Pay later']);
      expect(l.map((o) => o.method), [PayMethod.cash, PayMethod.mobileMoney, PayMethod.mobileMoney, PayMethod.card, PayMethod.credit]);

      db.setSetting('pay.list', [for (final o in l) o.toJson()]);
      final s = Settings.read(db);
      expect(s.payOptions.map((o) => o.label), contains('Airtel Money'));
      expect(s.payMethods, ['cash', 'mobile_money', 'card', 'credit']);
      // without names, one a method under its own name
      expect(const Settings().payOptions.map((o) => o.label), ['Cash', 'Mobile money', 'Card', 'Credit']);
    });

    test('the name goes on the payment, the receipt, the report and to RxPOS', () {
      final cart = const Cart().add(hit('Paracetamol 500 mg'), 4);
      final total = cart.figures.total;
      final sale = Sales(db).complete(
          cart: cart,
          tender: Tender(total, [
            const PaymentPart(PayMethod.mobileMoney, 1000, reference: 'TX12345', name: 'Airtel Money'),
            PaymentPart(PayMethod.cash, total - 1000),
          ]),
          session: owner,
          settings: const Settings(),
          now: now);
      expect(db.select("SELECT label FROM payment WHERE sale_id = ? AND method = 'mobile_money'", [sale.id]).first['label'], 'Airtel Money');
      expect(db.select("SELECT label FROM payment WHERE sale_id = ? AND method = 'cash'", [sale.id]).first['label'], '');

      final r = ReceiptData.load(db, sale.id)!;
      final text = layoutReceipt(r, readReceiptStyle(db, width: 32)).map((l) => l.text).join('\n');
      expect(text, contains('Airtel Money'));
      expect(text, contains('Cash received'));
      expect(ReceiptData.fromJson(r.toJson()).payments.first.label, 'Airtel Money');

      final named = Reports(db).byMethod(from: today, to: today, named: true);
      expect(named['Airtel Money'], 1000);
      expect(Reports(db).byMethod(from: today, to: today)['mobile_money'], greaterThanOrEqualTo(1000));

      final up = rxposSale(db, sale.id, 'main')!;
      final pays = (up['payments']! as List).cast<Map<String, Object?>>();
      expect(pays.map((p) => p['method']), containsAll(['Airtel Money', 'Cash']));
      expect(pays.firstWhere((p) => p['method'] == 'Airtel Money')['type'], 'momo');
    });

    test('RxPOS settings bring their payment methods and client details', () {
      final changed = applyRxposChange(db, {
        't': 'settings',
        'id': 'settings',
        'rec': {
          'taxRate': 18,
          'paymentMethods': [
            {'id': 'a', 'name': 'Cash', 'type': 'cash'},
            {'id': 'b', 'name': 'MTN MoMo', 'type': 'momo'},
          ],
          'clientCapture': 'required',
        },
      });
      expect(changed, isTrue);
      final s = Settings.read(db);
      expect(s.payOptions.map((o) => o.label), ['Cash', 'MTN MoMo']);
      expect(s.payMethods, ['cash', 'mobile_money']);
      expect(s.clientRequired, isTrue);
      expect(s.clientCapture, 'required');
    });
  });

  test('Client details off, optional or required; the till units', () {
    expect(const Settings().clientCapture, 'optional');
    db.setSetting('till.client_capture', 'off');
    expect(Settings.read(db).clientOff, isTrue);
    expect(Settings.read(db).clientRequired, isFalse);
    db.setSetting('till.client_capture', 'required');
    expect(Settings.read(db).clientRequired, isTrue);
    // an older till that only had the switch
    db.execute("DELETE FROM setting WHERE key = 'till.client_capture'");
    db.setSetting('till.client_required', true);
    expect(Settings.read(db).clientCapture, 'required');

    expect(const Settings().retailInPacks, isFalse);
    expect(const Settings().wholesaleInPacks, isTrue);
    db.setSetting('sell.retail', 'pack');
    db.setSetting('sell.wholesale', 'unit');
    expect(Settings.read(db).retailInPacks, isTrue);
    expect(Settings.read(db).wholesaleInPacks, isFalse);
  });

  group('Reorder levels from sales', () {
    test('level = sold a day × (lead + safety days), only medicines that sold, applied and shared', () {
      final p = hit('Paracetamol 500 mg');
      final cart = const Cart().add(p, 60);
      Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: owner, settings: const Settings(), now: now);
      const rule = LevelRule(days: 30, lead: 3, safety: 7);
      final from = dayOf(now.subtract(const Duration(days: 29)));
      final sold = one("SELECT COALESCE(SUM(-qty), 0) FROM stock_movement WHERE kind IN ('sale', 'sale_return') AND product_id = ? "
          'AND day >= ? AND day <= ?', [p.id, from, today]);
      final want = (sold / 30 * 10).ceil();
      final changes = levelsFromSales(db, now: now, rule: rule);
      final mine = changes.where((c) => c.id == p.id);
      final current = one('SELECT reorder_level FROM product WHERE id = ?', [p.id]);
      if (want == current) {
        expect(mine, isEmpty);
      } else {
        expect(mine.single.level, want);
        expect(mine.single.sold, sold);
      }
      expect(changes.every((c) => c.sold > 0 && c.level >= 1 && c.level != c.current), isTrue);
      for (var i = 1; i < changes.length; i++) {
        expect(changes[i - 1].perDay >= changes[i].perDay, isTrue, reason: 'fastest sellers first');
      }

      final sent = one('SELECT COUNT(*) FROM change_record');
      final n = applyLevels(db, owner, changes, now: now);
      expect(n, changes.length);
      expect(one('SELECT COUNT(*) FROM change_record') - sent, greaterThanOrEqualTo(n), reason: 'each medicine goes to the other tills');
      expect(levelsFromSales(db, now: now, rule: rule), isEmpty, reason: 'nothing left to change');
      expect(one("SELECT COUNT(*) FROM audit_log WHERE summary LIKE 'Reorder levels updated from sales%'"), n > 0 ? 1 : 0);
    });

    test('the weekly run: on by default, once in 7 days, off when switched off', () {
      expect(levelsDue(db, now), isTrue);
      autoLevels(db, owner, now);
      expect(levelsDue(db, now.add(const Duration(days: 6))), isFalse);
      expect(levelsDue(db, now.add(const Duration(days: 7))), isTrue);
      db.setSetting('order.auto_levels', false);
      expect(levelsDue(db, now.add(const Duration(days: 30))), isFalse);
      final cashier = SampleData.firstSession(db, role: 'cashier');
      db.setSetting('order.auto_levels', true);
      expect(autoLevels(db, cashier, now.add(const Duration(days: 30))), 0, reason: 'only someone who may change medicines');
    });
  });

  test('Restore default settings keeps the pharmacy details and this till\'s own', () {
    db.setSetting('receipt.address', 'Plot 4 Kampala Road');
    db.setSetting('receipt.tin', '1000123456');
    db.setSetting('receipt.footer', 'Get well soon');
    db.setSetting('price.retail_markup', 55);
    db.setSetting('pay.list', [{'name': 'MTN MoMo', 'type': 'mobile_money'}]);
    db.setSetting('stock.sell_below_zero', false);
    db.setSetting('printer.width', 58);
    db.setSetting('vat.standard_bp', 1800);
    final n = restoreDefaultSettings(db, userId: owner.userId, now: now);
    expect(n, greaterThanOrEqualTo(4));
    expect(db.setting('receipt.address'), 'Plot 4 Kampala Road');
    expect(db.setting('receipt.tin'), '1000123456');
    expect(db.setting('printer.width'), 58);
    expect(db.setting('vat.standard_bp'), 1800);
    expect(db.setting('receipt.footer'), isNull);
    final s = Settings.read(db);
    expect(s.retailMarkupPct, const Settings().retailMarkupPct);
    expect(s.payOptions.map((o) => o.label), const Settings().payOptions.map((o) => o.label));
    expect(s.allowNegativeStock, const Settings().allowNegativeStock);
    expect(one("SELECT COUNT(*) FROM audit_log WHERE summary LIKE 'Settings restored to defaults%'"), 1);
    expect(restoreDefaultSettings(db, userId: owner.userId, now: now), 0, reason: 'nothing left to restore');
  });

  testWidgets('The till shows the named methods; Settings edits them; Reorder sets levels from sales', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    db.setSetting('pay.list', [
      {'name': 'Cash', 'type': 'cash'},
      {'name': 'MTN MoMo', 'type': 'mobile_money'},
      {'name': 'Airtel Money', 'type': 'mobile_money'},
    ]);
    final p = hit('Paracetamol 500 mg');
    final cart = const Cart().add(p, 40);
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

    // Settings: the methods by name and type
    c.read(pageProvider.notifier).open('settings.receipt');
    await settle();
    Future<void> show(Finder f) async {
      await tester.scrollUntilVisible(f, 250,
          scrollable: find.descendant(of: find.byType(ReceiptSettingsPage), matching: find.byType(Scrollable)).first);
      await settle();
    }

    final name = find.byKey(const ValueKey('pay-name-2'));
    await show(name);
    expect(find.descendant(of: name, matching: find.text('Airtel Money')), findsOneWidget);
    await show(find.text('Add payment method'));
    await tester.tap(find.text('Add payment method'));
    await settle();
    await tester.enterText(find.byKey(const ValueKey('pay-name-3')), 'Bank transfer');
    await settle();
    await tester.ensureVisible(find.byKey(const ValueKey('pay-name-0')));
    await settle();
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/115-settings-payment-names.png'));
    autoUpdateGoldenFiles = false;
    await show(find.byKey(const Key('client-capture')));
    await tester.tap(find.descendant(of: find.byKey(const Key('client-capture')), matching: find.text('Required')));
    await settle();
    await show(find.byKey(const Key('sell-retail')));
    await tester.tap(find.descendant(of: find.byKey(const Key('sell-retail')), matching: find.text('Packs')));
    await settle();
    await tester.tap(find.text('Save changes'));
    await settle();
    final s = Settings.read(db);
    expect(s.payOptions.map((o) => o.label), ['Cash', 'MTN MoMo', 'Airtel Money', 'Bank transfer']);
    expect(s.payOptions.last.method, PayMethod.card);
    expect(s.clientRequired, isTrue);
    expect(s.retailInPacks, isTrue);

    // Reorder: the figures and the review
    c.read(pageProvider.notifier).open('stock.reorder');
    await settle();
    expect(find.text('Need reordering'), findsOneWidget);
    expect(find.text('Order value'), findsOneWidget);
    expect(find.text('Reorder levels to update'), findsOneWidget);
    final changes = levelsFromSales(db, now: now.add(const Duration(hours: 1)));
    await tester.tap(find.byKey(const Key('levels-from-sales')));
    await settle();
    if (changes.isNotEmpty) {
      expect(find.text('New level'), findsOneWidget);
      autoUpdateGoldenFiles = true;
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/114-reorder-levels-review.png'));
      autoUpdateGoldenFiles = false;
      await tester.tap(find.byKey(const Key('apply-levels')));
      await settle();
      expect(levelsFromSales(db, now: now.add(const Duration(hours: 1))), isEmpty);
    }

    // Settings home: the quick switch and the danger zone
    c.read(pageProvider.notifier).open('settings.home');
    await settle();
    expect(find.byType(SettingsHomePage), findsOneWidget);
    expect(find.text('Automatic reorder levels'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('restore-settings')), 300,
        scrollable: find.descendant(of: find.byType(SettingsHomePage), matching: find.byType(Scrollable)).first);
    await settle();
    await tester.tap(find.byKey(const Key('restore-settings')));
    await settle();
    await tester.tap(find.byKey(const Key('restore-settings-yes')));
    await settle();
    expect(Settings.read(db).payOptions.map((o) => o.label), const Settings().payOptions.map((o) => o.label));

  });

  testWidgets('The pay screen shows the methods by name; M moves between the mobile money ones', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    db.setSetting('pay.list', [
      {'name': 'Cash', 'type': 'cash'},
      {'name': 'MTN MoMo', 'type': 'mobile_money'},
      {'name': 'Airtel Money', 'type': 'mobile_money'},
      {'name': 'Bank transfer', 'type': 'card'},
    ]);
    Tender? saved;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PayPanel(
          number: 'W1-000001',
          total: 12000,
          hasCustomer: false,
          settings: Settings.read(db),
          onBack: () {},
          onComplete: (t, {required print, required drawer}) {
            saved = t;
            return null;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    for (final n in ['Cash', 'MTN MoMo', 'Airtel Money', 'Bank transfer']) {
      expect(find.text(n), findsWidgets);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(find.text('MTN MoMo amount'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(find.text('Airtel Money amount'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(saved!.parts.single.label, 'Airtel Money');
    expect(saved!.parts.single.method, PayMethod.mobileMoney);
    expect(saved!.parts.single.tendered, 12000);
  });
}
