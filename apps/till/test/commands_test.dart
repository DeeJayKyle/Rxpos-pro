import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/commands.dart';

void main() {
  late AppDatabase db;
  late Cart cart;
  final now = DateTime(2026, 12, 13, 10);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    final cat = Catalog(db);
    ProductHit hit(String n) => cat.search(n, dayOf(now)).firstWhere((p) => p.name == n);
    cart = const Cart().add(hit('Paracetamol 500 mg'), 2).add(hit('ORS sachet'), 3);
  });
  tearDown(() => db.close());

  CommandResult run(String t, {int maxPct = 20}) => runCommand(t, cart, maxPct: maxPct)!;

  test('text that is not a command searches instead', () {
    expect(runCommand('panadol', cart, maxPct: 20), isNull);
    expect(runCommand('', cart, maxPct: 20), isNull);
  });

  test('quantities change by line number, counting from 1', () {
    expect(run('+qty 1').cart!.lines[0].qty, 3);
    expect(run('+qty 2 4').cart!.lines[1].qty, 7);
    expect(run('-qty 2').cart!.lines[1].qty, 2);
    expect(run('qty 1 9').cart!.lines[0].qty, 9);
    final gone = run('-qty 1 2');
    expect(gone.cart!.lines.length, 1);
    expect(gone.message, 'Removed Paracetamol 500 mg');
    expect(run('void 2').cart!.lines.single.name, 'Paracetamol 500 mg');
  });

  test('wrong lines and wrong words say so and change nothing', () {
    final r = run('void 5');
    expect(r.ok, isFalse);
    expect(r.message, 'There is no line 5');
    expect(r.cart, isNull);
    expect(run('qty 1').ok, isFalse);
    expect(run('qty one two').message, startsWith('Not a command'));
  });

  test('discounts stay within what the role may give', () {
    expect(run('disc 1 10').cart!.lines[0].pctOff, 10);
    expect(run('disc 1 30').message, 'Your role can give up to 20% off');
    final sale = run('disc 10');
    expect(sale.cart!.saleDiscount, greaterThan(0));
    expect(run('disc 50').ok, isFalse);
  });

  test('hold and pay hand back to the till', () {
    expect(run('hold').action, CommandAction.hold);
    expect(run('charge').action, CommandAction.pay);
    expect(runCommand('pay', const Cart(), maxPct: 20)!.ok, isFalse);
  });
}
