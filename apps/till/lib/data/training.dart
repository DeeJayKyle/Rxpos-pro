import 'dart:convert';

import '../core/money.dart';
import '../print/receipt.dart';
import '../state/cart.dart';
import 'database.dart';
import 'sales.dart';

/// Training mode: a practice sale runs every check a real sale runs, then nothing is kept. No sale, stock,
/// money, audit or cloud record is written. Only the receipt stays on this till, and only the last 20.
class PracticeSale {
  const PracticeSale(this.sale, this.receipt);
  final SavedSale sale;
  final ReceiptData receipt;
}

class _Undo implements Exception {
  const _Undo();
}

class Training {
  Training(this.db);
  final AppDatabase db;

  static const keep = 20;

  PracticeSale practise({
    required Cart cart,
    required Tender tender,
    required Session session,
    required Settings settings,
    DateTime? now,
  }) {
    SavedSale? saved;
    ReceiptData? receipt;
    try {
      db.transaction(() {
        saved = Sales(db).complete(cart: cart, tender: tender, session: session, settings: settings, now: now);
        receipt = ReceiptData.load(db, saved!.id);
        throw const _Undo(); // undoes the whole sale: number, lines, stock, money, audit and change record
      });
    } on _Undo {
      // nothing was kept
    }
    final n = (db.select('SELECT COALESCE(MAX(n), 0) + 1 AS n FROM practice_sale').first['n']! as int);
    final number = 'TRAINING-$n';
    final r = receipt!.asPractice(number);
    final s = saved!;
    db.transaction(() {
      db.execute('INSERT INTO practice_sale (n, at, user_id, total, receipt) VALUES (?, ?, ?, ?, ?)',
          [n, r.at.millisecondsSinceEpoch, session.userId, r.total, jsonEncode(r.toJson())]);
      db.execute('DELETE FROM practice_sale WHERE n <= ?', [n - keep]);
    });
    return PracticeSale(
      SavedSale(
        id: '',
        number: number,
        total: s.total,
        change: s.change,
        received: s.received,
        methods: s.methods,
        short: s.short,
        insurerShare: s.insurerShare,
        insurerName: s.insurerName,
      ),
      r,
    );
  }

  /// The practice sales kept on this till, newest first.
  List<ReceiptData> recent() => [
        for (final row in db.select('SELECT receipt FROM practice_sale ORDER BY n DESC LIMIT $keep'))
          ReceiptData.fromJson((jsonDecode(row['receipt']! as String) as Map).cast<String, Object?>()),
      ];
}
