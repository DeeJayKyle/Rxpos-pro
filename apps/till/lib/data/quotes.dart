import 'dart:convert';

import '../core/clock.dart';
import '../core/money.dart';
import '../state/cart.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'sales.dart';

class QuoteSummary {
  const QuoteSummary({
    required this.id,
    required this.number,
    required this.at,
    required this.customer,
    required this.items,
    required this.total,
    required this.validUntil,
    required this.status,
    required this.saleNumber,
    required this.userName,
    this.elsewhere = false,
    this.lines = const [],
  });
  final String id;
  final String number;
  final DateTime at;
  final String? customer;
  final int items;
  final int total;
  final String validUntil;
  final String status; // open, sold, cancelled
  final String? saleNumber;
  final String userName;

  /// Made at another of the pharmacy's tills: kept in the cloud, read-only here.
  final bool elsewhere;

  /// For one made elsewhere: its lines as (name, quantity, price).
  final List<(String, num, int)> lines;

  bool expiredOn(String today) => status == 'open' && validUntil.compareTo(today) < 0;
}

class QuoteRefused implements Exception {
  QuoteRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Quotations: prices written down for a customer, touching no stock and no money until the quotation is sold.
class Quotes {
  Quotes(this.db);
  final AppDatabase db;

  static String formatNumber(String tillCode, int n) => '$tillCode-Q${n.toString().padLeft(6, '0')}';

  int get validDays {
    final v = db.setting('quote.valid_days');
    return v is int && v > 0 ? v : 7;
  }

  /// Saves [cart] as a quotation and returns its id and number.
  (String id, String number) save(Cart cart, Session session, {DateTime? now}) {
    if (cart.isEmpty) throw QuoteRefused('The proforma has no items');
    if (!session.can('quotes')) throw QuoteRefused('Your role may not make proformas');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);
    final validUntil = dayOf(t.add(Duration(days: validDays)));
    final f = cart.figures;
    return db.transaction(() {
      final id = newId();
      db.execute("INSERT INTO doc_counter (doc_type, till_code, next) VALUES ('quote', ?, 1) ON CONFLICT DO NOTHING", [session.tillCode]);
      final n = db.select("SELECT next FROM doc_counter WHERE doc_type = 'quote' AND till_code = ?", [session.tillCode]).first['next'] as int;
      db.execute("UPDATE doc_counter SET next = next + 1 WHERE doc_type = 'quote' AND till_code = ?", [session.tillCode]);
      final number = formatNumber(session.tillCode, n);
      final saved = Cart(lines: cart.lines, priceList: cart.priceList, customer: cart.customer, saleDiscount: cart.saleDiscount);
      db.execute(
        'INSERT INTO quote (id, number, at, day, user_id, customer_id, price_list, subtotal, discount, vat, total, valid_until, cart) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, at, day, session.userId, cart.customer?.id, cart.priceList.name, f.subtotal, f.discount, f.vat, f.total,
          validUntil, jsonEncode(saved.toJson())],
      );
      final lineJson = <Map<String, Object?>>[];
      for (var i = 0; i < cart.lines.length; i++) {
        final l = cart.lines[i];
        final lf = f.lines[i];
        final price = l.price(cart.priceList);
        final lid = newId();
        db.execute(
          'INSERT INTO quote_line (id, quote_id, line_no, product_id, name, unit, qty, unit_price, discount, vat_rate_bp, vat, total, pack_size) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [lid, id, i + 1, l.productId, l.name, l.unit, l.qty, price, lf.discount, l.vatRateBp, lf.vat, lf.total, l.packSize],
        );
        lineJson.add({'id': lid, 'lineNo': i + 1, 'productId': l.productId, 'qty': l.qty, 'packSize': l.packSize, 'unitPrice': price, 'discount': lf.discount, 'total': lf.total});
      }
      _record(at, session.tillCode, id, {
        'id': id, 'number': number, 'at': at, 'day': day, 'userId': session.userId, 'customerId': cart.customer?.id,
        'priceList': cart.priceList.name, 'subtotal': f.subtotal, 'discount': f.discount, 'vat': f.vat, 'total': f.total,
        'validUntil': validUntil, 'status': 'open', 'lines': lineJson,
      });
      audit(db, userId: session.userId, action: 'quote', summary: 'Proforma $number for UGX ${shillings(f.total)}', entity: 'quote', entityId: id, now: t);
      return (id, number);
    });
  }

  List<QuoteSummary> list({String query = '', int limit = 300}) {
    final q = query.trim();
    final here = [
      for (final r in db.select('''
        SELECT q.*, c.name AS customer, s.number AS sale_number, u.name AS user_name,
          (SELECT COUNT(*) FROM quote_line l WHERE l.quote_id = q.id) AS items
        FROM quote q JOIN app_user u ON u.id = q.user_id LEFT JOIN customer c ON c.id = q.customer_id
        LEFT JOIN sale s ON s.id = q.sale_id
        WHERE (?1 = '' OR q.number LIKE ?2 OR c.name LIKE ?2)
        ORDER BY q.at DESC LIMIT ?3''', [q, '%$q%', limit]))
        QuoteSummary(
          id: r['id'] as String,
          number: r['number'] as String,
          at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
          customer: r['customer'] as String?,
          items: r['items'] as int,
          total: r['total'] as int,
          validUntil: r['valid_until'] as String,
          status: r['status'] as String,
          saleNumber: r['sale_number'] as String?,
          userName: r['user_name'] as String,
        ),
    ];
    final other = otherTills(query: q);
    if (other.isEmpty) return here;
    return ([...here, ...other]..sort((a, b) => b.at.compareTo(a.at))).take(limit).toList();
  }

  /// The proformas made at the pharmacy's other tills, as the cloud last sent them (RxPOS keeps no validity date, so
  /// they never expire). Converted ones show the sale they became.
  List<QuoteSummary> otherTills({String query = ''}) {
    final q = query.trim().toLowerCase();
    final out = <QuoteSummary>[];
    for (final r in db.select("SELECT id, rec FROM rxpos_record WHERE t = 'proformas' AND deleted = 0")) {
      final id = r['id']! as String;
      if (db.select('SELECT 1 FROM quote WHERE id = ?', [id]).isNotEmpty) continue;
      final rec = jsonDecode(r['rec']! as String) as Map<String, Object?>;
      String str(Object? v) => v is String ? v : (v?.toString() ?? '');
      int money(Object? v) => v is num ? v.round() : (num.tryParse(str(v))?.round() ?? 0);
      final number = str(rec['number']);
      final customer = str(rec['customerName']).trim();
      final client = customer.isEmpty || customer == 'Walk-in Customer' ? null : customer;
      if (q.isNotEmpty && !'$number ${client ?? ''}'.toLowerCase().contains(q)) continue;
      final at = DateTime.tryParse(str(rec['date']))?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0);
      final items = rec['items'] is List ? (rec['items']! as List).whereType<Map<Object?, Object?>>().toList() : const <Map<Object?, Object?>>[];
      final converted = str(rec['status']).toLowerCase() == 'converted';
      out.add(QuoteSummary(
        id: id,
        number: number.isEmpty ? id : number,
        at: at,
        customer: client,
        items: items.length,
        total: money(rec['total']),
        validUntil: '9999-12-31',
        status: converted ? 'sold' : 'open',
        saleNumber: converted && str(rec['saleNumber']).isNotEmpty ? str(rec['saleNumber']) : null,
        userName: str(rec['createdBy']),
        elsewhere: true,
        lines: [for (final l in items) (str(l['name']), l['qty'] is num ? l['qty']! as num : (num.tryParse(str(l['qty'])) ?? 0), money(l['price']))],
      ));
    }
    return out;
  }

  /// The quotation as a cart for the till: the quoted prices while it is valid, today's prices after that.
  Cart toCart(String id, {required String today, required ProductHit? Function(String productId) current}) {
    final r = db.select('SELECT cart, status, valid_until FROM quote WHERE id = ?', [id]);
    if (r.isEmpty) throw QuoteRefused('That proforma was not found');
    final row = r.first;
    if (row['status'] != 'open') throw QuoteRefused('That proforma was already ${row['status']}');
    final quoted = Cart.fromJson(jsonDecode(row['cart'] as String) as Map<String, Object?>);
    if ((row['valid_until'] as String).compareTo(today) >= 0) return quoted.copyWith(quoteId: id);
    // Expired: same medicines and quantities at today's prices, without the old discount.
    var cart = Cart(priceList: quoted.priceList, customer: quoted.customer, quoteId: id);
    for (final l in quoted.lines) {
      final p = current(l.productId);
      if (p == null) continue;
      Pack? pack;
      for (final k in p.packs) {
        if (k.size == l.packSize) pack = k;
      }
      if (l.packSize > 1 && pack == null) {
        cart = cart.add(p, l.units); // that pack no longer exists: the same number of single units
      } else {
        cart = cart.add(p, l.qty, pack: pack);
      }
    }
    return cart;
  }

  void cancel(String id, Session session, {DateTime? now}) {
    final t = now ?? DateTime.now();
    db.transaction(() {
      final r = db.select('SELECT number, status FROM quote WHERE id = ?', [id]);
      if (r.isEmpty || r.first['status'] != 'open') throw QuoteRefused('Only an open proforma can be cancelled');
      db.execute("UPDATE quote SET status = 'cancelled' WHERE id = ?", [id]);
      _record(t.millisecondsSinceEpoch, session.tillCode, id, {'id': id, 'status': 'cancelled'});
      audit(db, userId: session.userId, action: 'quote', summary: 'Cancelled proforma ${r.first['number']}', entity: 'quote', entityId: id, now: t);
    });
  }

  void _record(int at, String till, String entityId, Map<String, Object?> data) {
    final id = newId();
    db.execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
      id, at, 'quote', entityId,
      jsonEncode({'id': id, 'at': at, 'till': till, 'entity': 'quote', 'entityId': entityId, 'schemaVersion': 1, 'data': data}),
    ]);
  }
}
