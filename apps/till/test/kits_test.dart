import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/kits.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Catalog catalog;
  late Kits kits;
  late Sales sales;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 10, 30);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    catalog = Catalog(db);
    kits = Kits(db);
    sales = Sales(db);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
  int stockOf(String name) => find(name).stock;
  String idOf(String name) => find(name).id;

  String addKit({String name = 'Diarrhoea kit', String warning = '', bool ack = false, int? fixed, bool belowCostOk = false}) => kits.save(
      owner,
      KitInput(name: name, warning: warning, ack: ack, fixedPrice: fixed, parts: [
        KitPart(productId: idOf('Paracetamol 500 mg'), name: 'Paracetamol 500 mg', qty: 2),
        KitPart(productId: idOf('ORS sachet'), name: 'ORS sachet', qty: 3),
        const KitPart(name: 'Consultation', price: 2000),
      ]),
      belowCostOk: belowCostOk,
      now: now);

  SavedSale sell(Cart cart, {Settings using = settings}) =>
      sales.complete(cart: cart, tender: Tender(cart.clientDue, [PaymentPart(PayMethod.cash, cart.clientDue)]), session: cashier, settings: using, now: now);

  String kitLineOf(String saleId) => db.select('SELECT id FROM sale_line WHERE sale_id = ? ORDER BY line_no LIMIT 1', [saleId]).first['id']! as String;

  int moved(String saleLineId, String productName) =>
      db.select('SELECT COALESCE(SUM(qty), 0) AS n FROM stock_movement WHERE line_id = ? AND product_id = ?', [saleLineId, idOf(productName)]).first['n']!
          as int;

  test('a kit needs a name, a medicine and sensible parts; only someone who may edit stock can save it', () {
    final para = idOf('Paracetamol 500 mg');
    KitInput input(String name, List<KitPart> parts) => KitInput(name: name, parts: parts);
    expect(() => kits.save(cashier, input('Kit', [KitPart(productId: para, name: 'P', qty: 1)]), now: now), throwsA(isA<StockRefused>()));
    expect(() => kits.save(owner, input(' ', [KitPart(productId: para, name: 'P', qty: 1)]), now: now), throwsA(isA<StockRefused>()));
    expect(() => kits.save(owner, input('Kit', [const KitPart(name: 'Consultation', price: 1000)]), now: now), throwsA(isA<StockRefused>()));
    expect(() => kits.save(owner, input('Kit', [KitPart(productId: para, name: 'P', qty: 0)]), now: now), throwsA(isA<StockRefused>()));
    expect(
        () => kits.save(owner, input('Kit', [KitPart(productId: para, name: 'P', qty: 1), KitPart(productId: para, name: 'P', qty: 2)]), now: now),
        throwsA(isA<StockRefused>()));
    final id = addKit();
    expect(() => kits.save(owner, input('Kit in a kit', [KitPart(productId: id, name: 'Diarrhoea kit', qty: 1)]), now: now),
        throwsA(isA<StockRefused>()));
    expect(() => addKit(name: 'diarrhoea KIT '), throwsA(isA<StockRefused>()));
  });

  test('a kit can make as many as its scarcest medicine allows and is priced from its parts unless fixed', () {
    final id = addKit();
    final k = kits.byId(id, today)!;
    expect(k.info.canMake, 50); // ORS: 150 / 3
    expect(k.info.runsOutFirst, 'ORS sachet');
    expect(k.price, 2 * 1000 + 3 * 500 + 2000);
    expect(k.info.services.single.name, 'Consultation');
    expect(k.info.cost, greaterThan(0));
    final hit = find('Diarrhoea kit');
    expect(hit.kit, isNotNull);
    expect(hit.stock, 50);
    expect(hit.retailPrice, 5500);
    // Kits never show in the medicine list or the reorder list.
    expect(Medicines(db).list().where((m) => m.id == id), isEmpty);
    // A fixed price below what the medicines cost needs a second yes.
    expect(() => addKit(name: 'Cheap kit', fixed: 1), throwsA(isA<KitBelowCost>()));
    final cheap = addKit(name: 'Cheap kit', fixed: 1, belowCostOk: true);
    expect(kits.byId(cheap, today)!.price, 1);
    // No batch can ever be made for a kit.
    expect(() => db.execute("INSERT INTO batch (id, product_id, created_at) VALUES ('x', ?, 0)", [id]), throwsA(anything));
  });

  test('selling a kit takes its medicines from their own batches, tied to the kit line, and returns put them back', () {
    addKit();
    final paraBefore = stockOf('Paracetamol 500 mg');
    final orsBefore = stockOf('ORS sachet');
    final sale = sell(const Cart().add(find('Diarrhoea kit'), 2));
    final line = kitLineOf(sale.id);
    expect(moved(line, 'Paracetamol 500 mg'), -4);
    expect(moved(line, 'ORS sachet'), -6);
    expect(stockOf('Paracetamol 500 mg'), paraBefore - 4);
    expect(stockOf('ORS sachet'), orsBefore - 6);
    expect(db.select('SELECT COUNT(*) AS n FROM sale_kit_part WHERE sale_line_id = ?', [line]).first['n'], 3);
    expect(find('Diarrhoea kit').stock, 48);
    expect(sales.recheckStock(), isEmpty);
    expect(kitContents(db, line), contains('2 x Paracetamol 500 mg'));
    // Profit on the kit counts what its medicines cost.
    final item = Reports(db).byItem(from: today, to: today).firstWhere((i) => i.name == 'Diarrhoea kit');
    final cost = db.select('''SELECT COALESCE(SUM(-m.qty * b.cost), 0) AS c FROM stock_movement m JOIN batch b ON b.id = m.batch_id
                              WHERE m.line_id = ?''', [line]).first['c']! as int;
    expect(item.cost, cost);
    expect(item.qty, 2);
    // Sale parts can never be changed.
    expect(() => db.execute('UPDATE sale_kit_part SET qty_per_kit = 9'), throwsA(anything));
    Returns(db).save(saleId: sale.id, qty: {line: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: now);
    expect(stockOf('Paracetamol 500 mg'), paraBefore - 2);
    expect(stockOf('ORS sachet'), orsBefore - 3);
    expect(sales.recheckStock(), isEmpty);
  });

  test('the whole basket counts: a kit and loose strips of the same medicine cannot sell more than there is', () {
    addKit();
    final para = stockOf('Paracetamol 500 mg');
    final cart = const Cart().add(find('Paracetamol 500 mg'), para - 3).add(find('Diarrhoea kit'), 2);
    expect(cart.unitsOf(idOf('Paracetamol 500 mg')), para + 1);
    // With selling below zero turned off, the sale is refused whole.
    expect(() => sell(cart, using: const Settings(allowNegativeStock: false)), throwsA(isA<SaleRefused>()));
    expect(db.select('SELECT COUNT(*) AS n FROM sale').first['n'], 0);
    expect(sales.recheckStock(), isEmpty);
    // Off is the default, as in RxPOS.
    expect(() => sell(cart), throwsA(isA<SaleRefused>()));
    // With it switched on, the sale goes through and names what went short.
    expect(sell(cart, using: const Settings(allowNegativeStock: true)).short, contains('Paracetamol 500 mg'));
  });

  test('a part swapped at the till is what leaves the shelf, and the receipt says so', () {
    addKit();
    final cetBefore = stockOf('Cetirizine 10 mg');
    final orsBefore = stockOf('ORS sachet');
    var cart = const Cart().add(find('Diarrhoea kit'), 1);
    cart = cart.swapKitPart(0, 1, find('Cetirizine 10 mg'));
    expect(cart.lines.single.kit!.swapped, isTrue);
    final sale = sell(cart);
    final line = kitLineOf(sale.id);
    expect(stockOf('Cetirizine 10 mg'), cetBefore - 3);
    expect(stockOf('ORS sachet'), orsBefore);
    expect(kitContents(db, line), contains('Cetirizine 10 mg instead of ORS sachet'));
    // The kit itself stays as it was.
    expect(find('Diarrhoea kit').kit!.parts[1].name, 'ORS sachet');
    // Swapping back to the original clears the swap.
    final back = const Cart().add(find('Diarrhoea kit'), 1).swapKitPart(0, 1, find('Cetirizine 10 mg')).swapKitPart(0, 1, find('ORS sachet'));
    expect(back.lines.single.kit!.swapped, isFalse);
  });

  test('a kit whose warning must be given cannot be charged until the cashier ticks it', () {
    addKit(warning: 'Finish all the sachets', ack: true);
    final cart = const Cart().add(find('Diarrhoea kit'), 1);
    expect(() => sell(cart), throwsA(isA<SaleRefused>()));
    final sale = sell(cart.setTold(0, true));
    expect(sale.number, isNotEmpty);
    expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE action = 'kit_warning'").first['n'], 1);
  });
}
