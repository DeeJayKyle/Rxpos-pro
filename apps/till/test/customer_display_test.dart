import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/customer_display.dart';
import 'package:rxpos_pro/ui/customer_display_app.dart';
import 'package:rxpos_pro/ui/theme.dart';

import 'support/fonts.dart';

void main() {
  autoUpdateGoldenFiles = true;
  final now = DateTime(2026, 12, 13, 10);

  Cart sampleCart() {
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    final cat = Catalog(db);
    ProductHit hit(String n) => cat.search(n, dayOf(now)).firstWhere((p) => p.name == n);
    final c = const Cart().add(hit('Paracetamol 500 mg'), 2).add(hit('ORS sachet'), 3);
    db.close();
    return c;
  }

  test('the client screen shows the lines, total, paid and change, and reads back the same', () {
    final cart = sampleCart();
    final v = DisplayView.sale('Sample Pharmacy', cart,
        tender: Tender(cart.clientDue, [PaymentPart(PayMethod.cash, cart.clientDue + 500)]));
    expect(v.kind, 'paying');
    expect(v.lines.length, 2);
    expect(v.total, cart.clientDue);
    expect(v.change, 500);
    final back = DisplayView.fromJson(v.toJson());
    expect(back.toJson(), v.toJson());
    expect(DisplayView.sale('Sample Pharmacy', const Cart()).kind, 'idle');
    // hours and logo travel only while no sale is open
    final idle = DisplayView.sale('Sample Pharmacy', const Cart(), hours: 'Mon to Sat 8:00 to 21:00', logo: 'x');
    expect(DisplayView.fromJson(idle.toJson()).hours, 'Mon to Sat 8:00 to 21:00');
    expect(DisplayView.sale('Sample Pharmacy', cart, hours: 'Mon to Sat', logo: 'x').toJson().containsKey('hours'), isFalse);
  });

  testWidgets('client screen pictures', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1024, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final cart = sampleCart();
    Future<void> shot(DisplayView v, String name) async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(), debugShowCheckedModeBanner: false, home: Scaffold(body: CustomerDisplayView(view: v))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(find.byType(CustomerDisplayView), matchesGoldenFile('screens/$name.png'));
    }

    await shot(
        DisplayView.sale('Sample Pharmacy', cart, tender: Tender(cart.clientDue, [const PaymentPart(PayMethod.cash, 10000)])),
        '46-customer-display');
    await shot(DisplayView(kind: 'done', pharmacy: 'Sample Pharmacy', total: cart.clientDue, paid: 10000, change: 10000 - cart.clientDue),
        '47-customer-display-thanks');
    await shot(const DisplayView.idle('Sample Pharmacy', hours: 'Mon to Sat 8:00 to 21:00 · Sun 10:00 to 18:00'), '48-customer-display-idle');
    // The shop window: a medicine in stock between the health tips
    await shot(
        const DisplayView.idle('Sample Pharmacy', hours: 'Mon to Sat 8:00 to 21:00 · Sun 10:00 to 18:00', featured: [
          ('Vitamin C 500 mg', 'ascorbic acid · Chewable tablets · Good value', 5000),
          ('ORS sachet', 'oral rehydration salts · Powder · In stock now', 500),
        ]),
        '48b-customer-display-shop-window');
  });
}
