import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/training.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 13, 10);

  int count(String table) => db.select('SELECT COUNT(*) AS n FROM $table').first['n']! as int;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  Cart paracetamol(int qty) {
    final hit = Catalog(db).search('Paracetamol 500 mg', dayOf(now)).firstWhere((p) => p.name == 'Paracetamol 500 mg');
    return const Cart().add(hit, qty);
  }

  test('a practice sale writes nothing but its own practice receipt', () {
    final tables = ['sale', 'sale_line', 'payment', 'stock_movement', 'change_record', 'audit_log', 'cash_movement'];
    final before = {for (final t in tables) t: count(t)};
    final nextReal = Sales(db).peekNumber(owner.tillCode);
    final cart = paracetamol(2);
    final total = cart.figures.total;
    final p = Training(db).practise(
      cart: cart,
      tender: Tender(total, [PaymentPart(PayMethod.cash, total + 1000)]),
      session: owner,
      settings: const Settings(),
      now: now,
    );
    for (final t in tables) {
      expect(count(t), before[t], reason: '$t must not change in training');
    }
    expect(p.sale.number, 'TRAINING-1');
    expect(p.sale.change, 1000);
    expect(p.receipt.training, isTrue);
    expect(p.receipt.number, 'TRAINING-1');
    expect(count('practice_sale'), 1);
    // The next real sale still takes the same number: practice used none.
    expect(Sales(db).peekNumber(owner.tillCode), nextReal);
  });

  test('a practice sale is refused for the same reasons as a real one', () {
    final cart = paracetamol(1);
    expect(
      () => Training(db).practise(
          cart: cart, tender: Tender(cart.figures.total, [const PaymentPart(PayMethod.cash, 1)]), session: owner, settings: const Settings(), now: now),
      throwsA(isA<SaleRefused>()),
    );
    expect(count('practice_sale'), 0);
  });

  test('only the last 20 practice sales are kept, and they read back as printed', () {
    for (var i = 0; i < 23; i++) {
      final cart = paracetamol(1);
      Training(db).practise(
          cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]), session: owner, settings: const Settings(), now: now);
    }
    final recent = Training(db).recent();
    expect(recent.length, 20);
    expect(recent.first.number, 'TRAINING-23');
    expect(recent.last.number, 'TRAINING-4');
    final lines = layoutReceipt(recent.first, const ReceiptStyle(width: 42));
    expect(lines.any((l) => l.text == 'TRAINING - NOT A SALE'), isTrue);
  });
}
