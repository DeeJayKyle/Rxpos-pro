import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/alerts.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/sales_lines.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock_sheet.dart';
import 'package:rxpos_pro/data/weekly.dart';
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

  test('a busy year of sales keeps the history, reports and the alerts bell quick', () {
    final db = AppDatabase.memory();
    final end = DateTime(2026, 12, 13, 18);
    final start = end.subtract(const Duration(days: 364));
    SampleData.install(db, now: start);
    SampleData.bulk(db, 3000);
    db.execute("UPDATE batch SET qty = qty + 1000000, expiry = '2030-12-01' WHERE qty > 0"); // enough stock for a year of selling
    final catalog = Catalog(db);
    final products = [for (final w in ['para', 'amox', 'cet', 'ibu', 'met', 'ors', 'cipro', 'azi']) ...catalog.search(w, dayOf(start)).where((p) => p.stock > 0).take(3)];
    final sales = Sales(db);
    final session = SampleData.firstSession(db);
    const perDay = 30; // about 11,000 sales in the year
    for (var d = 0; d < 365; d++) {
      for (var i = 0; i < perDay; i++) {
        var cart = const Cart();
        for (var k = 0; k < 1 + (i % 3); k++) {
          cart = cart.add(products[(d * 7 + i * 3 + k) % products.length], 1 + k);
        }
        final at = start.add(Duration(days: d, minutes: i * 17));
        sales.complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: session,
          settings: const Settings(),
          now: at,
        );
      }
    }
    final today = dayOf(end);
    final yearAgo = dayOf(start);
    final monthAgo = shiftDay(today, -30);

    double ms(void Function() f) {
      f(); // warm up
      final sw = Stopwatch()..start();
      f();
      return sw.elapsedMicroseconds / 1000;
    }

    final r = Reports(db);
    final timings = <String, (double, double)>{
      // what, (took, limit in ms)
      'Sales history, today': (ms(() => sales.recent(day: today)), 50),
      'Sales history, search': (ms(() => sales.recent(query: 'W1-0001')), 100),
      'Dashboard figures, today': (ms(() => r.totals(from: today, to: today)), 50),
      'Sales and profit, a year': (ms(() {
        r.totals(from: yearAgo, to: today);
        r.byItem(from: yearAgo, to: today);
        r.byDay(from: yearAgo, to: today);
      }), 600),
      'Sales and profit, a month': (ms(() {
        r.totals(from: monthAgo, to: today);
        r.byItem(from: monthAgo, to: today);
        r.byPerson(from: monthAgo, to: today);
        r.byMethod(from: monthAgo, to: today);
        r.byHour(from: monthAgo, to: today);
      }), 400),
      'Sales lines, a month': (ms(() => SalesLines(db).lines(from: monthAgo, to: today)), 200),
      'Weekly summary': (ms(() => Weekly(db).week('2026-12-07')), 200),
      'Daily stock sheet, a month': (ms(() => StockSheet(db).days(from: monthAgo, to: today)), 200),
      'Alerts bell': (ms(() => Alerts(db).today(session, now: end, settings: const Settings())), 100),
    };
    for (final e in timings.entries) {
      // ignore: avoid_print
      print('${e.key}: ${e.value.$1.toStringAsFixed(1)} ms (limit ${e.value.$2.round()})');
    }
    for (final e in timings.entries) {
      expect(e.value.$1, lessThan(e.value.$2), reason: e.key);
    }
    // The sheet rolls stock forward a day at a time; each day must match counting every movement from the start.
    final sheet = StockSheet(db);
    for (final d in sheet.days(from: monthAgo, to: today)) {
      expect(d.closing, sheet.closingOn(d.day), reason: d.day);
      expect(d.opening, sheet.closingOn(shiftDay(d.day, -1)), reason: d.day);
    }
    db.close();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
