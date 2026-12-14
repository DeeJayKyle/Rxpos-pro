import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/device_prefs.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';

/// The till's own rules from the gaps plan, batch 25.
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
  List<String> names(String typed) => [for (final h in Catalog(db).search(typed, today)) h.name];
  int count(String sql) => db.select(sql).first.values.first! as int;
  SavedSale sell(Cart cart, Session who, List<PaymentPart> parts, {Settings settings = const Settings()}) =>
      Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, parts), session: who, settings: settings, now: now);

  group('search', () {
    test('spelling is forgiven: amoxycillin, 500 mg amoxicilin, ventolin', () {
      expect(names('amoxycillin'), contains('Amoxicillin 500 mg'));
      expect(names('500 mg amoxicilin'), contains('Amoxicillin 500 mg'));
      expect(names('ventolin'), contains('Salbutamol inhaler 100 mcg'));
      expect(Catalog.fold('Phenoxymethylpenicillin 250 mg'), 'fenoximethilpenicilin 250mg');
    });

    test('a barcode finds its medicine or nothing, never a guess', () {
      expect(names('6001234500011'), ['Paracetamol 500 mg']);
      expect(names('6001234599999'), isEmpty);
      expect(Catalog.isBarcode('600123'), isTrue);
      expect(Catalog.isBarcode('60012'), isFalse);
    });
  });

  group('held sales', () {
    test('throwing one away moves no stock or money and is kept in the audit log with who held it', () {
      final cart = const Cart().add(find('Paracetamol 500 mg'), 3);
      Sales(db).hold(cart, cashier, 'Lady in blue');
      final h = Sales(db).held().single;
      expect(h.by, isNotEmpty);
      expect(h.cart.lines.single.qty, 3);
      final moves = count('SELECT COUNT(*) FROM stock_movement');
      Sales(db).discardHeld(h.id, cashier, now: now);
      expect(Sales(db).heldCount, 0);
      expect(count('SELECT COUNT(*) FROM stock_movement'), moves);
      expect(count('SELECT COUNT(*) FROM sale'), 0);
      final a = db.select("SELECT summary FROM audit_log WHERE action = 'held_discard'").single['summary']! as String;
      expect(a, contains('Lady in blue'));
      expect(a, contains('1 item'));
      expect(() => Sales(db).discardHeld(h.id, cashier, now: now), throwsA(isA<SaleRefused>()));
    });
  });

  group('the open sale survives a restart', () {
    test('the cart is kept on this computer and comes back', () {
      final first = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      first.read(cartProvider.notifier).set(const Cart().add(find('ORS sachet'), 2));
      first.dispose();
      expect(jsonDecode(devicePref(db, 'open_cart')!), isA<Map<String, Object?>>());

      final second = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      addTearDown(second.dispose);
      final back = second.read(cartProvider);
      expect(back.lines.single.name, 'ORS sachet');
      expect(back.lines.single.qty, 2);
      expect(second.read(cartProvider.notifier).restored, isTrue);
      second.read(cartProvider.notifier).clear();
      expect(devicePref(db, 'open_cart'), '');
    });

    test('an unreadable saved cart is dropped, not a crash', () {
      setDevicePref(db, 'open_cart', '{not json');
      final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
      addTearDown(c.dispose);
      expect(c.read(cartProvider).isEmpty, isTrue);
    });
  });

  group('a typed price', () {
    test('needs the price_edit permission, and the owner sees it in the audit log', () {
      final p = find('Paracetamol 500 mg');
      final cart = const Cart().add(p, 2).setPrice(0, 150);
      expect(cart.lines.single.price(cart.priceList), 150);
      expect(cart.lines.single.listPrice(cart.priceList), p.retailPrice);
      expect(cart.figures.total, 300);
      expect(() => sell(cart, cashier, [const PaymentPart(PayMethod.cash, 300)]),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('may not change prices'))));
      sell(cart, owner, [const PaymentPart(PayMethod.cash, 300)]);
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'till_price'"), 1);
      expect(db.select('SELECT unit_price FROM sale_line').single['unit_price'], 150);
      expect(cart.setPrice(0, null).lines.single.priceOverride, isNull);
    });

    test('a typed price survives holding the sale', () {
      final cart = const Cart().add(find('Paracetamol 500 mg'), 1).setPrice(0, 120);
      expect(Cart.fromJson(jsonDecode(jsonEncode(cart.toJson())) as Map<String, Object?>).lines.single.priceOverride, 120);
    });
  });

  group('credit over the limit', () {
    setUp(() {
      db.execute('INSERT INTO customer (id, name, phone, credit_limit, note, active, insurance_no, allergies, updated_at) '
          "VALUES ('c9', 'Okello Peter', '', 1000, '', 1, '', '', 1)");
    });
    Cart onCredit() => const Cart().add(find('Paracetamol 500 mg'), 20).copyWith(customer: const Customer('c9', 'Okello Peter'));

    test('a cashier must say why, and the reason is kept', () {
      final cart = onCredit();
      final total = cart.figures.total;
      expect(total, greaterThan(1000));
      expect(() => sell(cart, cashier, [PaymentPart(PayMethod.credit, total)]), throwsA(isA<CreditLimitPassed>()));
      expect(count('SELECT COUNT(*) FROM sale'), 0);
      sell(cart.copyWith(creditReason: 'Regular client, pays Friday'), cashier, [PaymentPart(PayMethod.credit, total)]);
      final a = db.select("SELECT summary FROM audit_log WHERE action = 'credit_over_limit'").single['summary']! as String;
      expect(a, contains('Okello Peter'));
      expect(a, contains('pays Friday'));
    });

    test('someone who looks after the money may go on, and it is still logged', () {
      final cart = onCredit();
      sell(cart, owner, [PaymentPart(PayMethod.credit, cart.figures.total)]);
      expect(count("SELECT COUNT(*) FROM audit_log WHERE action = 'credit_over_limit'"), 1);
    });

    test('the reason is dropped when the client changes', () {
      final cart = onCredit().copyWith(creditReason: 'Known');
      expect(cart.copyWith(walkIn: true).creditReason, isNull);
    });
  });

  group('mobile money', () {
    test('needs the transaction ID from the message, and the receipt says staff recorded it', () {
      final cart = const Cart().add(find('ORS sachet'), 1);
      final t = cart.figures.total;
      expect(() => sell(cart, cashier, [PaymentPart(PayMethod.mobileMoney, t)]),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('transaction ID'))));
      expect(() => sell(cart, cashier, [PaymentPart(PayMethod.mobileMoney, t, reference: 'AB1')]), throwsA(isA<SaleRefused>()));
      final saved = sell(cart, cashier, [PaymentPart(PayMethod.mobileMoney, t, reference: 'QK12345')]);
      final text = plainText(layoutReceipt(ReceiptData.load(db, saved.id)!, const ReceiptStyle()), 48);
      expect(text, contains('QK12345'));
      expect(text, contains('Payment recorded by staff'));
    });
  });

  group('client on every sale', () {
    test('when the pharmacy asks for it, a walk-in sale is refused', () {
      db.setSetting('till.client_required', true);
      final settings = Settings.read(db);
      expect(settings.clientRequired, isTrue);
      final cart = const Cart().add(find('ORS sachet'), 1);
      final t = cart.figures.total;
      expect(() => sell(cart, cashier, [PaymentPart(PayMethod.cash, t)], settings: settings),
          throwsA(isA<SaleRefused>().having((e) => e.message, 'message', contains('client'))));
      final named = cart.copyWith(customer: Customer(db.select('SELECT id FROM customer LIMIT 1').single['id']! as String, 'x'));
      sell(named, cashier, [PaymentPart(PayMethod.cash, t)], settings: settings);
      expect(const Settings().clientRequired, isFalse);
    });
  });
}
