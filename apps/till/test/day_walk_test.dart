import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/reports.dart';
import 'package:rxpos_pro/data/returns.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/sales_lines.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/data/weekly.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

/// Part 3 of the gaps plan: one whole trading day done the way the till does it (a shift, sales paid every way, a
/// credit sale, an insured sale, a return, a void, a credit payment, an expense, a delivery and a correction), then every
/// figure the pages show is checked against the receipts: reports, dashboard, sales lines, the week, the shift, the day
/// close, the income statement, client and supplier balances, and the stock ledger.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 14, 8);
  final today = dayOf(now);
  const settings = Settings();

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  DateTime at(int minutes) => now.add(Duration(minutes: minutes));
  int one(String sql, [List<Object?> args = const []]) => (db.select(sql, args).first.values.first as int?) ?? 0;

  test('a whole day: every page adds up to the receipts', () {
    final catalog = Catalog(db);
    final sales = Sales(db);
    final shifts = Shifts(db);
    final reports = Reports(db);
    final customers = Customers(db);
    ProductHit find(String name) => catalog.search(name, today).firstWhere((p) => p.name == name);
    final g = db.select("SELECT id, name FROM customer WHERE name = 'Nakato Grace'").first;
    final grace = Customer(g['id']! as String, g['name']! as String);

    // What was there before the day began (the sample pharmacy may have sold today already).
    final t0 = reports.totals(from: today, to: today);
    final owed0 = customers.owed(grace.id);
    final totalOwed0 = customers.totalOwed();
    final lines0 = SalesLines(db).lines(from: today, to: today);

    final shift = shifts.start(cashier, float: 100000, now: at(0));
    final receipts = <SavedSale>[];
    SavedSale sell(Cart cart, List<PaymentPart> parts, int minute, {Session? by}) {
      final s = sales.complete(cart: cart, tender: Tender(cart.clientDue, parts), session: by ?? cashier, settings: settings, now: at(minute));
      receipts.add(s);
      return s;
    }

    final para = find('Paracetamol 500 mg'), amox = find('Amoxicillin 500 mg'), cet = find('Cetirizine 10 mg');
    // 1. Cash, with change.
    final c1 = const Cart().add(para, 3).add(amox, 2);
    final s1 = sell(c1, [PaymentPart(PayMethod.cash, c1.figures.total + 1000)], 10);
    expect(s1.change, 1000);
    // 2. Mobile money.
    final c2 = const Cart().add(cet, 1);
    sell(c2, [PaymentPart(PayMethod.mobileMoney, c2.figures.total, reference: 'TX55120')], 20);
    // 3. Part cash, part card.
    final c3 = const Cart().add(para, 5);
    sell(c3, [const PaymentPart(PayMethod.cash, 1500), PaymentPart(PayMethod.card, c3.figures.total - 1500)], 30);
    // 4. On credit, to Grace.
    final c4 = const Cart().add(para, 4).copyWith(customer: grace);
    final s4 = sell(c4, [PaymentPart(PayMethod.credit, c4.figures.total)], 40);
    // 5. Insured: the client pays the co-pay in cash, the insurer is billed the rest.
    final insurers = Insurers(db);
    final jub = insurers.save(owner, name: 'Jubilee Health', schemes: const [SchemeInput(name: 'Corporate', copayBp: 1000)], now: at(41));
    final c5 = const Cart()
        .add(cet, 2)
        .add(para, 2)
        .copyWith(customer: grace)
        .copyWith(insurance: insurers.forTill().firstWhere((s) => s.insurerId == jub).withMemberNo('JUB-9'));
    sell(c5, [PaymentPart(PayMethod.cash, c5.clientDue)], 50);
    final insurerPart = c5.insurerShare;
    expect(insurerPart, greaterThan(0));
    // 6. A sale that is voided.
    final c6 = const Cart().add(amox, 1);
    final s6 = sell(c6, [PaymentPart(PayMethod.cash, c6.figures.total)], 60);
    Returns(db).voidSale(saleId: s6.id, reason: 'Rang up by mistake', session: owner, settings: settings, now: at(61));
    // 7. One amoxicillin of the first sale comes back.
    final back = SaleForReturn.load(db, s1.id)!.lines.firstWhere((l) => l.name == 'Amoxicillin 500 mg');
    final r7 = Returns(db).save(saleId: s1.id, qty: {back.saleLineId: 1}, reason: 'Customer returned it', session: owner, settings: settings, now: at(70));
    // 8. Grace pays part of what she owes, in cash.
    customers.pay(owner, customerId: grace.id, amount: 2000, method: 'cash', now: at(80));
    // 9. Cash paid out of the drawer, and an expense from the bank.
    shifts.cash(cashier, paidIn: false, amount: 3000, reason: 'Petty expense', note: 'Transport', now: at(90));
    Expenses(db).add(owner, category: 'Electricity and water', amount: 45000, method: 'bank', now: at(95));
    // 10. A delivery, on credit, and a damaged strip taken off.
    final buying = Purchasing(db);
    final sid = buying.saveSupplier(owner, name: 'Quality Chemicals', phone: '0414 000111', now: at(99));
    final (_, grn) = buying.receive(owner,
        Delivery(supplierId: sid, invoiceNo: 'QC-1', invoiceDate: today, lines: [
          ReceiveLine(productId: amox.id, packs: 2, packSize: 10, total: 42000, batchNo: 'AMX-26', expiry: '2028-09-30'),
        ]),
        now: at(100));
    expect(grn, contains('GRN'));
    final batch = Medicines(db).batches(para.id).first;
    StockControl(db).adjust(owner, reason: 'Damaged', lines: [AdjustLine(batch.id, -1)], note: 'Wet', now: at(110));

    // ---- The receipts, added by hand.
    final sold = receipts.fold(0, (a, s) => a + s.total);
    final returned = r7.figures.amount + c6.figures.total;
    final t = reports.totals(from: today, to: today);
    expect(t.sales - t0.sales, 6);
    expect(t.salesValue - t0.salesValue, sold);
    expect(t.returns - t0.returns, 2, reason: 'the return and the void credit note');
    expect(t.returnsValue - t0.returnsValue, returned);
    expect(t.profit, t.netWithoutVat - t.cost);

    // Every receipt as printed totals what was saved.
    for (final s in receipts) {
      final r = ReceiptData.load(db, s.id)!;
      expect(r.total, s.total, reason: s.number);
      final printed = layoutReceipt(r, const ReceiptStyle()).map((l) => l.text).join('\n');
      expect(printed, contains(shillings(s.total)), reason: 'receipt ${s.number} shows its total');
      expect(printed, contains(s.number));
    }
    expect(ReceiptData.load(db, s4.id)!.owedAfter, owed0 + c4.figures.total, reason: 'credit receipt shows the balance after');

    // Money in by method adds up to what was sold less what went back; the insurer's part shows on its own.
    final methods = reports.byMethod(from: today, to: today);
    expect(methods.values.fold(0, (a, v) => a + v), t.net);
    expect(methods['insurance'], insurerPart);
    expect(methods['credit'], greaterThanOrEqualTo(c4.figures.total));

    // By day, by medicine, by person and the sales lines all agree with the totals.
    final day = reports.byDay(from: today, to: today).single;
    expect(day.net, t.netWithoutVat);
    expect(day.profit, t.profit);
    final items = reports.byItem(from: today, to: today);
    expect(items.fold(0, (a, i) => a + i.net), t.netWithoutVat);
    expect(items.fold(0, (a, i) => a + i.cost), t.cost);
    final people = reports.byPerson(from: today, to: today);
    expect(people.fold(0, (a, p) => a + p.sales), t.sales);
    expect(people.fold(0, (a, p) => a + p.net), t.salesValue);
    final lines = SalesLines(db).lines(from: today, to: today);
    final linesNew = lines.length - lines0.length;
    expect(linesNew, greaterThanOrEqualTo(8));
    expect(lines.fold(0, (a, l) => a + l.amount), t.net, reason: 'sales lines less returned lines is the net');

    // The week the dashboard and weekly page show.
    final w = Weekly(db).week(mondayOf(now));
    expect(w.now.totals.net, reports.totals(from: w.monday, to: w.sunday).net);

    // The shift: the drawer should hold the float, cash taken, less cash given back and paid out, plus the credit payment.
    final f = shifts.figures(shift.id);
    final cashIn = (c1.figures.total) + 1500 + c5.clientDue + c6.figures.total;
    expect(f.salesCount, 6);
    expect(f.cashSales, cashIn, reason: 'change is not counted: only what stayed in the drawer');
    expect(f.cashRefunds, r7.figures.amount + c6.figures.total);
    final closed = shifts.close(cashier, shiftId: shift.id, counted: f.expected, now: at(600));
    expect(closed.difference, 0);
    expect(f.expected, 100000 + cashIn - f.cashRefunds + f.paidIn - f.paidOut);
    expect(f.paidIn, 2000, reason: "Grace's cash payment went into the drawer");
    expect(f.paidOut, 3000);

    // The day close keeps the same figures.
    final snap = DayClose(db).close(owner, today, now: at(610));
    expect(snap.salesTotal, t.salesValue);
    expect(snap.returnsTotal, t.returnsValue);
    expect(snap.salesCount, t.sales);

    // Income statement.
    final inc = reports.incomeStatement(from: today, to: today);
    expect(inc.sales, t.netWithoutVat);
    expect(inc.gross, t.profit);
    expect(inc.totalExpenses, greaterThanOrEqualTo(45000));
    expect(inc.vat, t.salesVat - t.returnsVat);
    expect(inc.otherLoss, greaterThanOrEqualTo(batch.cost), reason: 'the damaged strip');

    // Clients and suppliers.
    expect(customers.owed(grace.id), owed0 + c4.figures.total - 2000);
    expect(customers.totalOwed(), totalOwed0 + c4.figures.total - 2000);
    expect(buying.owedTo(sid), 42000);

    // The stock ledger: each batch holds the sum of its movements, never less than nothing.
    expect(one('SELECT COUNT(*) FROM batch b WHERE b.qty <> (SELECT COALESCE(SUM(m.qty), 0) FROM stock_movement m WHERE m.batch_id = b.id)'), 0);
    expect(one('SELECT COUNT(*) FROM batch WHERE qty < 0'), 0);
    // The amoxicillin batch that came in today holds the 20 strips received.
    expect(one("SELECT qty FROM batch WHERE batch_no = 'AMX-26'"), 20);
    // The void put its amoxicillin back; the return put one back: sold today net is 2 - 1 strips from sale one.
    expect(one("SELECT -SUM(qty) FROM stock_movement WHERE product_id = ? AND day = ? AND kind IN ('sale', 'sale_return')", [amox.id, today]),
        2 - 1);
    // Every sale, return and payment went to the cloud queue.
    for (final s in receipts) {
      expect(one("SELECT COUNT(*) FROM change_record WHERE entity = 'sale' AND entity_id = ?", [s.id]), 1, reason: s.number);
    }
  });
}
