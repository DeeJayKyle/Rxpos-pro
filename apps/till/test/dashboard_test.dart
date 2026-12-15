// The dashboard with a year behind it: every tile, table and chart drawn with real figures, in light and dark, with
// nothing overflowing. Saves pictures to test/screens/ (90 to 92), which never fail the test.

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/look.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/ui/reports/report_pages.dart' show DashboardPage;
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/storage_page.dart' show weatherFetchProvider;

import 'support/fonts.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  autoUpdateGoldenFiles = true;

  testWidgets('the dashboard with a year of sales', (tester) async {
    await loadFonts();
    // Real soft shadows in the pictures, as Windows draws them (tests draw hard bands by default).
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(1366, 1480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 13, 16, 30);
    final start = DateTime(2026, 1, 1, 8);
    final backupDir = Directory.systemTemp.createTempSync('rxpos-dash');
    addTearDown(() => backupDir.deleteSync(recursive: true));
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: start);
    db.execute("UPDATE batch SET qty = qty + 100000, expiry = '2030-12-01' WHERE qty > 0");
    final catalog = Catalog(db);
    final products = [for (final w in ['para', 'amox', 'cet', 'ibu', 'met', 'ors', 'cipro', 'arte']) ...catalog.search(w, dayOf(start)).where((p) => p.stock > 0).take(2)];
    final cashier = SampleData.firstSession(db);
    final owner = SampleData.firstSession(db, role: 'owner');
    final days = now.difference(start).inDays;
    for (var d = 0; d <= days; d++) {
      // A busier middle of the year and busier weekends, so the lines have a shape.
      final n = 3 + (2 * sin(d / 58)).round() + (d % 7 >= 5 ? 2 : 0);
      for (var i = 0; i < n; i++) {
        var cart = const Cart();
        for (var k = 0; k < 1 + (i + d) % 3; k++) {
          cart = cart.add(products[(d * 5 + i * 3 + k) % products.length], 1 + (d + k) % 4);
        }
        Sales(db).complete(
          cart: cart,
          tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
          session: cashier,
          settings: const Settings(),
          now: start.add(Duration(days: d, minutes: 30 + i * 41)),
        );
      }
      if (d % 30 == 3) {
        Expenses(db).add(owner, category: 'Rent', amount: 150000, method: 'bank', now: start.add(Duration(days: d, hours: 9)));
      }
      if (d % 9 == 4) {
        Expenses(db).add(owner, category: 'Electricity and water', amount: 20000 + d * 50, method: 'bank', now: start.add(Duration(days: d, hours: 10)));
      }
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        backupFolderProvider.overrideWithValue(backupDir),
        weatherFetchProvider.overrideWithValue((_) async => throw const SocketException('offline in tests')),
      ],
      child: const RxPosApp(),
    ));
    await _settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    container.read(sessionProvider.notifier).switchTo(db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String);
    container.read(pageProvider.notifier).open('reports.dashboard');
    await _settle(tester);

    // The tiles say what the reports say.
    final t = Reports(db).totals(from: dayOf(now), to: dayOf(now));
    expect(find.text('UGX ${shillings(t.net)}'), findsNWidgets(2), reason: 'the tile and the period figure');
    final month = Reports(db).byMonth(from: '2026-11', to: '2026-11').single;
    expect(find.text('UGX ${shillings(month.net)}'), findsOneWidget, reason: 'November in the month table');

    var shot = 90;
    for (final (id, mode) in [('midnight-luxe', LookMode.light), ('midnight-luxe', LookMode.dark), ('cobalt-horizon', LookMode.light)]) {
      container.read(lookChoiceProvider.notifier).setMode(mode);
      container.read(lookChoiceProvider.notifier).pick(id);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: '$id ${mode.name}');
      await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/${shot++}-dashboard-year-$id-${mode.name}.png'));
    }
    container.read(lookChoiceProvider.notifier).setMode(LookMode.light);
    container.read(lookChoiceProvider.notifier).pick('midnight-luxe');
    // RxPOS's periods: every one draws its figures, top medicines and busy hours without a problem.
    for (final p in ['1M', '6M', '12M', 'YTD', 'Today']) {
      await tester.tap(find.descendant(of: find.byKey(const Key('dash-period')), matching: find.text(p)));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: p);
    }
    final dashScroll = find.descendant(of: find.byType(DashboardPage), matching: find.byType(Scrollable)).first;
    for (final card in ['Latest sales', 'Stock health', 'Stock controls', 'Sell these first']) {
      await tester.scrollUntilVisible(find.text(card), 300, scrollable: dashScroll);
      await _settle(tester);
      expect(find.text(card), findsOneWidget);
    }
    if (find.text('Last week at a glance').evaluate().isNotEmpty) {
      await tester.tap(find.text('Close'));
      await _settle(tester);
    }
    await tester.scrollUntilVisible(find.text('Stock health'), -300, scrollable: dashScroll);
    await _settle(tester);
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/93-dashboard-rxpos-cards.png'));
    debugDisableShadows = true; // as the test framework expects to find it
  });
}
