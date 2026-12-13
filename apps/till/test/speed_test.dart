import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';

/// The plan's speed targets, checked on every build: search 13,000 medicines in under 50 ms, save a sale fast.
void main() {
  test('search across 13,000 medicines and saving a sale stay fast', () {
    final db = AppDatabase.memory();
    final now = DateTime(2026, 12, 13, 10);
    SampleData.install(db, now: now);
    SampleData.bulk(db, 13000);
    final catalog = Catalog(db);
    final today = dayOf(now);
    expect(catalog.productCount, greaterThan(13000));

    catalog.search('amox', today); // warm up
    final words = ['a', 'am', 'amo', 'amox', 'cefu', 'para 5', 'metro', 'zzz', 'doxy 1', 'azithro'];
    final sw = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      for (final w in words) {
        catalog.search(w, today);
      }
    }
    final perSearch = sw.elapsedMicroseconds / (5 * words.length) / 1000;
    // ignore: avoid_print
    print('Search, 13,000 medicines: ${perSearch.toStringAsFixed(2)} ms on average');
    expect(perSearch, lessThan(50));

    final sales = Sales(db);
    final session = SampleData.firstSession(db);
    final p = catalog.search('Paracetamol 500', today).first;
    final cart = const Cart().add(p, 1);
    final t = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      sales.complete(
        cart: cart,
        tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
        session: session,
        settings: const Settings(),
        now: now,
      );
    }
    final perSale = t.elapsedMicroseconds / 50 / 1000;
    // ignore: avoid_print
    print('Saving a sale: ${perSale.toStringAsFixed(2)} ms on average');
    expect(perSale, lessThan(100));
    db.close();
  });
}
