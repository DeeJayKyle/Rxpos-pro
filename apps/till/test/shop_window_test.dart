import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/shop_window.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/customer_display.dart';

void main() {
  test('the shop window shows only medicines a client may be offered, short expiry first', () {
    final now = DateTime(2026, 12, 14, 9);
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Sample Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: now);
    final owner = Session.forUser(db, db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    final meds = Medicines(db);
    void add(String name, {int price = 1000, int cost = 900, String expiry = '2029-01-31', int qty = 10, bool rx = false, bool controlled = false}) =>
        meds.save(owner,
            ProductInput(name: name, generic: name.toLowerCase(), form: 'Tablets', retailPrice: price, cost: cost, rxOnly: rx, controlled: controlled,
                opening: qty == 0 ? null : OpeningStock(qty: qty, batchNo: 'B-$name', expiry: expiry)),
            now: now);
    add('Vitamin C', price: 5000, cost: 2000); // a good margin
    add('Zinc', expiry: '2027-01-20'); // short expiry
    add('Amoxicillin', rx: true, expiry: '2027-01-10'); // prescription only: never shown
    add('Morphine', controlled: true); // controlled: never shown
    add('Ibuprofen', qty: 0); // nothing in stock
    add('Free leaflet', price: 0); // no price
    final shown = shopWindow(db, dayOf(now));
    expect([for (final f in shown) f.name], ['Zinc', 'Vitamin C']);
    expect(shown.first.why, 'In stock now');
    expect(shown.last.why, 'Good value');
    expect(shown.last.price, 5000);
    expect(shown.last.detail, 'Tablets');

    // The client screen gets them only while no sale is open.
    final featured = [for (final f in shown) (f.name, f.detail, f.price)];
    final idle = DisplayView.sale('Sample Pharmacy', const Cart(), featured: featured);
    expect(DisplayView.fromJson(idle.toJson()).featured, featured);
    db.close();
  });
}
