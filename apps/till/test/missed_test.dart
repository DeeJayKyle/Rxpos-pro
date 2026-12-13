import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/missed.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late MissedSales missed;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    missed = MissedSales(db);
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  String idOf(String name) => catalog.search(name, today).firstWhere((p) => p.name == name).id;

  test('an out-of-stock medicine offers the in-stock ones with the same active ingredient, most in stock first', () {
    final alt = missed.alternatives(idOf('Amoxil 500 mg'), today);
    expect(alt.map((p) => p.name), ['Amoxicillin 500 mg', 'Amoxicillin 250 mg/5 ml']);
    expect(alt.every((p) => p.stock > 0), isTrue);
    expect(missed.alternatives(idOf('Metformin 500 mg'), today), isEmpty);
  });

  test('a note that a client asked goes into the reorder list as demand, and is never changed', () {
    final amoxil = idOf('Amoxil 500 mg');
    expect(StockControl(db).reorder(today: today).where((r) => r.productId == amoxil && r.missed > 0), isEmpty);
    expect(missed.note(cashier, productId: amoxil, now: now), 'Noted: a customer asked for Amoxil 500 mg. The reorder list shows it.');
    missed.note(cashier, productId: amoxil, now: now);
    final row = StockControl(db).reorder(today: today).firstWhere((r) => r.productId == amoxil);
    expect(row.missed, 2);
    expect(row.qty, greaterThan(0));
    expect(row.perDay, closeTo(2 / 30, 0.0001));
    expect(() => db.execute('UPDATE missed_sale SET qty = 9'), throwsA(anything));
    expect(() => db.execute('DELETE FROM missed_sale'), throwsA(anything));
    expect(db.select("SELECT COUNT(*) AS n FROM change_record WHERE entity = 'missed_sale'").first['n'], 2);
  });

  test('a name not on the list is kept as typed and grouped whatever its capitals', () {
    expect(() => missed.note(cashier, name: '   ', now: now), throwsA(isA<SaleRefused>()));
    missed.note(cashier, name: 'Panadol  Extra', now: now);
    missed.note(cashier, name: 'panadol extra', now: now);
    missed.note(cashier, productId: idOf('Amoxil 500 mg'), now: now);
    final notStocked = missed.asked(from: today, to: today, notStockedOnly: true);
    expect(notStocked.single.name, 'Panadol Extra');
    expect(notStocked.single.times, 2);
    expect(notStocked.single.stockedNow, isFalse);
    expect(missed.asked(from: today, to: today).length, 2);
    final long = 'x' * 200;
    missed.note(cashier, name: long, now: now);
    expect(db.select('SELECT MAX(length(name)) AS n FROM missed_sale').first['n'], 120);
  });
}
