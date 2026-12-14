import '../core/money.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'returns.dart';
import 'sales.dart';
import '../state/cart.dart';

/// Correcting a past sale. A sale is never changed: the whole of it comes back on a credit note (stock back to its
/// batches, money back the way it was paid) and the corrected sale is saved as a new one, all in one transaction, with a
/// row linking the three. Every report then stays right without knowing about corrections.
class SaleEdits {
  SaleEdits(this.db);
  final AppDatabase db;

  /// Why [saleId] cannot be corrected, or null when it can.
  String? whyNot(String saleId) {
    final sale = SaleForReturn.load(db, saleId);
    if (sale == null) return 'That sale was not found';
    if (sale.voided) return 'This sale was voided';
    if (db.select('SELECT 1 FROM sale_edit WHERE old_sale_id = ?', [saleId]).isNotEmpty) return 'This sale was corrected already';
    if (sale.earlier.isNotEmpty) return 'Part of this sale came back already. Take the rest back as a return instead';
    if (db.select('SELECT 1 FROM day_close WHERE day = ?', [sale.day]).isNotEmpty) return 'Its day is closed, so it stays as it is';
    if (sale.insurerName != null) return 'Part of it was billed to an insurer';
    if ({for (final (m, _) in sale.paid) m}.length > 1) return 'It was paid in more than one way';
    if (db.select('SELECT 1 FROM sale_reward WHERE sale_id = ?', [saleId]).isNotEmpty) return 'A voucher or points were used on it';
    if (db.select('SELECT 1 FROM sale_kit_part k JOIN sale_line l ON l.id = k.sale_line_id WHERE l.sale_id = ?', [saleId]).isNotEmpty) {
      return 'It has a kit on it';
    }
    return null;
  }

  /// The sale as a cart to correct on the till: its medicines and quantities at the prices charged, and its client.
  /// Discounts are not carried over: give them again with F4.
  Cart cartFor(String saleId, String today, String reason) {
    final s = db.select('''
      SELECT s.number, s.price_list, s.customer_id, c.name AS customer FROM sale s LEFT JOIN customer c ON c.id = s.customer_id
      WHERE s.id = ?''', [saleId]).first;
    final list = s['price_list'] == 'wholesale' ? PriceList.wholesale : PriceList.retail;
    var cart = Cart(
      priceList: list,
      customer: s['customer_id'] == null ? null : Customer(s['customer_id']! as String, (s['customer'] as String?) ?? ''),
      editing: CartEditing(saleId: saleId, number: s['number']! as String, reason: reason),
    );
    final catalog = Catalog(db);
    for (final l in db.select('SELECT product_id, unit, qty, unit_price FROM sale_line WHERE sale_id = ? ORDER BY line_no', [saleId])) {
      final p = catalog.byId(l['product_id']! as String, today);
      if (p == null) continue;
      final pack = p.packs.where((k) => k.name == l['unit']).firstOrNull;
      cart = cart.add(p, l['qty']! as int, pack: pack);
      final i = cart.lastAdded ?? cart.lines.length - 1;
      if (cart.lines[i].price(list) != l['unit_price']) cart = cart.setPrice(i, l['unit_price']! as int);
    }
    return cart.copyWith(clearLast: true);
  }

  /// Takes the old sale back and saves [cart] in its place. Returns the new sale.
  SavedSale save({required Cart cart, required Tender tender, required Session session, required Settings settings, DateTime? now}) {
    final e = cart.editing;
    if (e == null) throw SaleRefused('This is not a correction');
    if (!session.can('sales_edit')) throw SaleRefused('Your role may not correct past sales');
    if (!session.can('refund')) throw SaleRefused('Correcting a sale takes it back first: your role may not do that');
    final why = e.reason.trim();
    if (why.length < 3) throw SaleRefused('Say why the sale is being corrected');
    if (why.length > 200) throw SaleRefused('Keep the reason under 200 characters');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final no = whyNot(e.saleId);
      if (no != null) throw SaleRefused(no);
      final old = SaleForReturn.load(db, e.saleId)!;
      final SavedReturn back;
      try {
        back = Returns(db).save(
        saleId: e.saleId,
        qty: {for (final l in old.lines) l.saleLineId: l.left},
        reason: 'Other',
        note: 'Corrected: $why',
        session: session,
        settings: settings,
        approvedBy: session.userId, // correcting is a manager's permission of its own
        now: t,
      );
      } on ReturnRefused catch (x) {
        throw SaleRefused(x.message);
      }
      final saved = Sales(db).complete(cart: cart.copyWith(noEditing: true), tender: tender, session: session, settings: settings, now: t);
      final id = newId();
      db.execute('INSERT INTO sale_edit (id, old_sale_id, return_id, new_sale_id, at, user_id, reason) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [id, e.saleId, back.id, saved.id, t.millisecondsSinceEpoch, session.userId, why]);
      final number = db.select('SELECT number FROM sale WHERE id = ?', [saved.id]).first['number']! as String;
      audit(db,
          userId: session.userId,
          action: 'sale_edit',
          summary: 'Sale ${old.number} (UGX ${shillings(old.total)}) corrected as $number (UGX ${shillings(cart.figures.total)}) '
              'through ${back.number}: $why',
          entity: 'sale',
          entityId: saved.id,
          now: t);
      recordChange(db, t, session.tillCode, 'sale_edit', id, {
        'id': id, 'oldSaleId': e.saleId, 'returnId': back.id, 'newSaleId': saved.id, 'at': t.millisecondsSinceEpoch,
        'userId': session.userId, 'reason': why,
      });
      return saved;
    });
  }

  /// The correction a sale took part in: (old number, new number, reason), as the old or the new sale.
  (String oldNumber, String newNumber, String reason)? linkOf(String saleId) {
    final r = db.select('''
      SELECT o.number AS o, n.number AS n, e.reason FROM sale_edit e JOIN sale o ON o.id = e.old_sale_id JOIN sale n ON n.id = e.new_sale_id
      WHERE e.old_sale_id = ?1 OR e.new_sale_id = ?1''', [saleId]);
    return r.isEmpty ? null : (r.first['o']! as String, r.first['n']! as String, r.first['reason']! as String);
  }
}
