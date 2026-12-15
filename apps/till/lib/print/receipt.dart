import 'dart:typed_data';

import '../core/directions.dart';
import '../core/money.dart';
import '../data/database.dart';
import '../data/shifts.dart';
import '../sync/rxpos_efris.dart' show EfrisSettings, fiscalOf, fiscalText;
import 'escpos.dart';
import 'logo.dart';

/// Everything printed on one receipt, read back from the saved sale so a reprint is always identical.
class ReceiptData {
  const ReceiptData({
    required this.pharmacy,
    required this.branch,
    required this.number,
    required this.at,
    required this.cashier,
    required this.customer,
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.vat,
    required this.total,
    required this.payments,
    required this.voided,
    this.insurer,
    this.memberNo = '',
    this.insurerShare = 0,
    this.training = false,
    this.rewards = const [],
    this.pointsEarned = 0,
    this.pointsBalance,
    this.owedAfter,
    this.returns = const [],
    this.refunded = false,
    this.fiscal = const [],
    this.fiscalQr = '',
  });

  /// URA EFRIS lines (FDN, verification code, device number), or that the fiscal receipt is pending; none when EFRIS
  /// is off. [fiscalQr] is URA's verification code, printed as a QR code.
  final List<String> fiscal;
  final String fiscalQr;

  /// What the client owed on account once this sale was saved; null when no credit was used.
  final int? owedAfter;

  /// Returns made against the sale since: (credit note, when, value). Shown on a reprint.
  final List<(String, DateTime, int)> returns;

  /// Everything on the sale has come back.
  final bool refunded;

  /// Loyalty points and vouchers taken off, each with its own line: ("Voucher V-7K2M9P", 5000).
  final List<(String, int)> rewards;
  final int pointsEarned;
  final int? pointsBalance; // null: no points line

  /// A practice sale in training mode: printed as "TRAINING – NOT A SALE".
  final bool training;
  final String? insurer; // "<Insurer> (<Scheme>)" when insured
  final String memberNo;
  final int insurerShare;
  final String pharmacy;
  final String branch;
  final String number;
  final DateTime at;
  final String cashier;
  final String? customer;
  final List<ReceiptItem> lines;
  final int subtotal;
  final int discount;
  final int vat;
  final int total;
  final List<ReceiptPayment> payments;
  final bool voided;

  int get received => payments.fold(0, (a, p) => a + p.tendered);
  int get clientPart => total - insurerShare;
  int get change => received - clientPart;

  /// The same receipt as a practice sale with its own TRAINING-n number.
  ReceiptData asPractice(String practiceNumber) => ReceiptData(
        pharmacy: pharmacy, branch: branch, number: practiceNumber, at: at, cashier: cashier, customer: customer,
        lines: lines, subtotal: subtotal, discount: discount, vat: vat, total: total, payments: payments,
        voided: false, insurer: insurer, memberNo: memberNo, insurerShare: insurerShare, training: true,
        rewards: rewards, pointsEarned: pointsEarned, pointsBalance: pointsBalance, owedAfter: owedAfter);

  Map<String, Object?> toJson() => {
        'pharmacy': pharmacy, 'branch': branch, 'number': number, 'at': at.millisecondsSinceEpoch, 'cashier': cashier,
        'customer': customer, 'subtotal': subtotal, 'discount': discount, 'vat': vat, 'total': total,
        'insurer': insurer, 'member_no': memberNo, 'insurer_share': insurerShare, 'training': training,
        'rewards': [for (final (l, a) in rewards) {'label': l, 'amount': a}],
        'points_earned': pointsEarned, 'points_balance': pointsBalance, 'owed_after': owedAfter,
        'lines': [
          for (final l in lines)
            {'name': l.name, 'unit': l.unit, 'qty': l.qty, 'unit_price': l.unitPrice, 'discount': l.discount, 'total': l.total, 'contains': l.contains,
              'batches': l.batches, 'vat_bp': l.vatBp,
              if (l.directions != null) 'directions': l.directions!.toJson()},
        ],
        'payments': [
          for (final p in payments)
            {'method': p.method.code, 'amount': p.amount, 'tendered': p.tendered, 'reference': p.reference, if (p.name.isNotEmpty) 'label': p.name},
        ],
      };

  static ReceiptData fromJson(Map<String, Object?> j) => ReceiptData(
        pharmacy: j['pharmacy']! as String,
        branch: j['branch']! as String,
        number: j['number']! as String,
        at: DateTime.fromMillisecondsSinceEpoch(j['at']! as int),
        cashier: j['cashier']! as String,
        customer: j['customer'] as String?,
        subtotal: j['subtotal']! as int,
        discount: j['discount']! as int,
        vat: j['vat']! as int,
        total: j['total']! as int,
        insurer: j['insurer'] as String?,
        memberNo: j['member_no']! as String,
        insurerShare: j['insurer_share']! as int,
        training: j['training']! as bool,
        voided: false,
        rewards: [
          for (final r in (j['rewards'] as List<Object?>? ?? const []).cast<Map<String, Object?>>())
            (r['label']! as String, r['amount']! as int),
        ],
        pointsEarned: (j['points_earned'] as int?) ?? 0,
        pointsBalance: j['points_balance'] as int?,
        owedAfter: j['owed_after'] as int?,
        lines: [
          for (final l in (j['lines']! as List<Object?>).cast<Map<String, Object?>>())
            ReceiptItem(
              name: l['name']! as String, unit: l['unit']! as String, qty: l['qty']! as int, unitPrice: l['unit_price']! as int,
              discount: l['discount']! as int, total: l['total']! as int, contains: l['contains']! as String,
              batches: (l['batches'] as String?) ?? '', vatBp: (l['vat_bp'] as int?) ?? 0,
              directions: l['directions'] is Map ? Directions.fromJson((l['directions']! as Map<Object?, Object?>).cast<String, Object?>()) : null),
        ],
        payments: [
          for (final p in (j['payments']! as List<Object?>).cast<Map<String, Object?>>())
            ReceiptPayment(PayMethod.values.firstWhere((m) => m.code == p['method']), p['amount']! as int,
                p['tendered']! as int, p['reference']! as String, name: (p['label'] as String?) ?? ''),
        ],
      );

  static ReceiptData? load(AppDatabase db, String saleId) {
    final s = db.select('''
      SELECT s.*, b.name AS branch, b.pharmacy, u.name AS cashier, c.name AS customer,
             EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id) AS voided
      FROM sale s JOIN branch b ON b.id = s.branch_id JOIN app_user u ON u.id = s.user_id
      LEFT JOIN customer c ON c.id = s.customer_id WHERE s.id = ?''', [saleId]);
    if (s.isEmpty) return null;
    final r = s.first;
    final lines = db.select('SELECT * FROM sale_line WHERE sale_id = ? ORDER BY line_no', [saleId]);
    final pays = db.select('SELECT * FROM payment WHERE sale_id = ? ORDER BY rowid', [saleId]);
    final ins = db.select('SELECT insurer_name, scheme_name, member_no, share FROM sale_insurance WHERE sale_id = ?', [saleId]);
    final rewards = [
      for (final w in db.select("SELECT kind, amount, points, code FROM sale_reward WHERE sale_id = ? ORDER BY kind = 'points'", [saleId]))
        (w['kind'] == 'voucher' ? 'Voucher ${w['code']}' : 'Loyalty points (${w['points']})', w['amount']! as int),
    ];
    final own = db.select('SELECT kind, points FROM loyalty_entry WHERE sale_id = ? AND return_id IS NULL', [saleId]);
    int? balance;
    if (own.isNotEmpty && r['customer_id'] != null) {
      // The balance as it stood once this sale was saved: every entry of theirs made up to it.
      balance = db.select('SELECT COALESCE(SUM(points), 0) AS p FROM loyalty_entry WHERE customer_id = ? '
          'AND rowid <= (SELECT MAX(rowid) FROM loyalty_entry WHERE sale_id = ? AND return_id IS NULL)',
          [r['customer_id'], saleId]).first['p']! as int;
      // and those earned and spent at RxPOS tills by then
      balance += db.select('SELECT COALESCE(SUM(points), 0) AS p FROM outside_points WHERE customer_id = ? AND at <= ?',
          [r['customer_id'], r['at']]).first['p']! as int;
    }
    int? owedAfter;
    final cid = r['customer_id'] as String?;
    if (cid != null && pays.any((p) => p['method'] == 'credit')) {
      // What they owed once this sale was saved: credit taken up to it, less credit returned and payments made by then.
      final at = r['at'] as int;
      owedAfter = db.select('''
        SELECT (SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale s ON s.id = p.sale_id
                 WHERE s.customer_id = ?1 AND p.method = 'credit' AND (s.at < ?2 OR (s.at = ?2 AND s.rowid <= ?3)))
             - (SELECT COALESCE(SUM(rp.amount), 0) FROM refund_payment rp JOIN sale_return x ON x.id = rp.return_id
                 JOIN sale s ON s.id = x.sale_id WHERE s.customer_id = ?1 AND rp.method = 'credit' AND x.at <= ?2)
             - (SELECT COALESCE(SUM(amount), 0) FROM customer_payment WHERE customer_id = ?1 AND at <= ?2) AS owed''',
          [cid, at, db.select('SELECT rowid FROM sale WHERE id = ?', [saleId]).first['rowid']]).first['owed']! as int;
    }
    final returns = [
      for (final x in db.select('SELECT number, at, amount FROM sale_return WHERE sale_id = ? ORDER BY at', [saleId]))
        (x['number']! as String, DateTime.fromMillisecondsSinceEpoch(x['at']! as int), x['amount']! as int),
    ];
    final left = db.select('''
      SELECT COALESCE(SUM(l.qty), 0) - COALESCE((SELECT SUM(rl.qty) FROM return_line rl JOIN sale_line l2 ON l2.id = rl.sale_line_id
        WHERE l2.sale_id = ?1), 0) AS left FROM sale_line l WHERE l.sale_id = ?1''', [saleId]).first['left']! as int;
    final efris = fiscalOf(db, saleId);
    final fiscal = efris != null
        ? fiscalText(efris)
        : EfrisSettings.read(db).on
            ? const ['Fiscal receipt pending (URA EFRIS)']
            : const <String>[];
    return ReceiptData(
      fiscal: fiscal,
      fiscalQr: efris?['status'] == 'issued' ? '${efris?['qr'] ?? ''}' : '',
      owedAfter: owedAfter,
      returns: returns,
      refunded: returns.isNotEmpty && left <= 0,
      rewards: rewards,
      pointsEarned: own.where((e) => e['kind'] == 'earn').fold(0, (a, e) => a + (e['points']! as int)),
      pointsBalance: balance,
      insurer: ins.isEmpty ? null : '${ins.first['insurer_name']} (${ins.first['scheme_name']})',
      memberNo: ins.isEmpty ? '' : ins.first['member_no'] as String,
      insurerShare: ins.isEmpty ? 0 : ins.first['share'] as int,
      pharmacy: r['pharmacy'] as String,
      branch: r['branch'] as String,
      number: r['number'] as String,
      at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
      cashier: r['cashier'] as String,
      customer: r['customer'] as String?,
      lines: [
        for (final l in lines)
          ReceiptItem(
            name: l['name'] as String,
            unit: l['unit'] as String,
            qty: l['qty'] as int,
            unitPrice: l['unit_price'] as int,
            discount: l['discount'] as int,
            total: l['total'] as int,
            contains: kitContents(db, l['id'] as String),
            directions: directionsOf(db, l['id'] as String),
            batches: batchesOf(db, l['id'] as String),
            vatBp: l['vat_rate_bp'] as int,
          ),
      ],
      subtotal: r['subtotal'] as int,
      discount: r['discount'] as int,
      vat: r['vat'] as int,
      total: r['total'] as int,
      payments: [
        for (final p in pays)
          ReceiptPayment(
            PayMethod.values.firstWhere((m) => m.code == p['method']),
            p['amount'] as int,
            p['tendered'] as int,
            p['reference'] as String,
            name: (p['label'] as String?) ?? '',
          ),
      ],
      voided: (r['voided'] as int) == 1,
    );
  }
}

class ReceiptItem {
  const ReceiptItem({
    required this.name,
    required this.unit,
    required this.qty,
    required this.unitPrice,
    required this.discount,
    required this.total,
    this.contains = '',
    this.directions,
    this.batches = '',
    this.vatBp = 0,
  });

  /// The batches it came from: "B123 exp 02/28".
  final String batches;

  /// The VAT rate on the line, in basis points (1800 = 18%); 0 when exempt.
  final int vatBp;
  final String name;
  final String unit;
  final int qty;
  final int unitPrice;
  final int discount;
  final int total;
  final String contains; // a kit's contents, as sold: "2 x A, 1 x B · A instead of C"
  final Directions? directions;
}

/// The batches a sale line was taken from, with their expiry: "B123 exp 02/28, B124 exp 05/28".
String batchesOf(AppDatabase db, String saleLineId) => [
      for (final b in db.select('''
        SELECT b.batch_no, b.expiry FROM stock_movement m JOIN batch b ON b.id = m.batch_id
        WHERE m.line_id = ? AND m.kind = 'sale' GROUP BY b.id ORDER BY MIN(m.rowid)''', [saleLineId]))
        [
          if ((b['batch_no']! as String).isNotEmpty) b['batch_no']! as String,
          if (b['expiry'] case final String e) 'exp ${e.substring(5, 7)}/${e.substring(2, 4)}',
        ].join(' '),
    ].where((x) => x.isNotEmpty).join(', ');

/// The directions written for a sale line, if any.
Directions? directionsOf(AppDatabase db, String saleLineId) {
  final r = db.select('SELECT * FROM sale_line_directions WHERE sale_line_id = ?', [saleLineId]);
  if (r.isEmpty) return null;
  final d = r.first;
  return Directions(
    dose: d['dose']! as String,
    often: d['often']! as String,
    days: d['days'] as int?,
    patient: d['patient']! as String,
    warnings: [for (final w in (d['warnings']! as String).split(';')) if (w.isNotEmpty) w],
    note: d['note']! as String,
  );
}

/// What a kit line was made of, as sold, for the receipt.
String kitContents(AppDatabase db, String saleLineId) {
  final parts = db.select('SELECT product_id, name, qty_per_kit, swapped_from FROM sale_kit_part WHERE sale_line_id = ? ORDER BY rowid', [saleLineId]);
  if (parts.isEmpty) return '';
  final items = [for (final p in parts) p['product_id'] == null ? p['name']! as String : '${p['qty_per_kit']} x ${p['name']}'];
  final swaps = [for (final p in parts) if ((p['swapped_from']! as String).isNotEmpty) '${p['name']} instead of ${p['swapped_from']}'];
  return 'Contains ${items.join(', ')}${swaps.isEmpty ? '' : ' · ${swaps.join(', ')}'}';
}

class ReceiptPayment {
  const ReceiptPayment(this.method, this.amount, this.tendered, this.reference, {this.name = ''});
  final PayMethod method;
  final String name; // the pharmacy's name for the method; '' for the type's own
  String get label => name.isEmpty ? method.label : name;
  final int amount;
  final int tendered;
  final String reference;
}

/// One printed line: the same list feeds the paper and the on-screen preview, so they can't disagree.
class PrintLine {
  const PrintLine(this.text, {this.align = Align.left, this.bold = false, this.big = false, this.qr, this.logo});
  final String text;
  final Align align;
  final bool bold;
  final bool big;

  /// Printed as a QR code holding this, in place of text.
  final String? qr;

  /// Printed as this picture, in place of text.
  final ReceiptLogo? logo;
}

/// What the administrator sets for every receipt.
class ReceiptStyle {
  const ReceiptStyle({
    this.width = 48,
    this.address = '',
    this.phone = '',
    this.tin = '',
    this.footer = 'Thank you. Get well soon.',
    this.showCashier = true,
    this.logo,
    this.qr = true,
    this.batches = true,
  });

  /// Each line shows the batch number and expiry it was taken from.
  final bool batches;

  /// Characters per line: 32 for 58 mm paper, 48 for 80 mm paper.
  final int width;
  final String address;
  final String phone;
  final String tin;
  final String footer;
  final bool showCashier;

  /// The pharmacy's black-and-white logo at the top, if it has one.
  final ReceiptLogo? logo;

  /// A QR code with the sale number at the foot, so a return finds the sale by scanning it.
  final bool qr;
}

String _two(int n) => n.toString().padLeft(2, '0');
String receiptTime(DateTime t) => '${_two(t.day)}/${_two(t.month)}/${t.year} ${_two(t.hour)}:${_two(t.minute)}';

/// Left text and right text on one line, the left cut short with '..' when both don't fit.
String spread(String left, String right, int width) {
  final room = width - right.length - 1;
  if (room < 1) return right.length > width ? right.substring(0, width) : right.padLeft(width);
  final l = left.length > room ? '${left.substring(0, (room - 2).clamp(0, room))}..' : left;
  return l + ' ' * (width - l.length - right.length) + right;
}

/// Splits text into lines of at most [width] characters, breaking between words where it can.
List<String> wrap(String text, int width) {
  final out = <String>[];
  var line = '';
  for (final word in text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
    var w = word;
    while (w.length > width) {
      if (line.isNotEmpty) {
        out.add(line);
        line = '';
      }
      out.add(w.substring(0, width));
      w = w.substring(width);
    }
    if (line.isEmpty) {
      line = w;
    } else if (line.length + 1 + w.length <= width) {
      line = '$line $w';
    } else {
      out.add(line);
      line = w;
    }
  }
  if (line.isNotEmpty) out.add(line);
  return out;
}

List<PrintLine> layoutReceipt(ReceiptData r, ReceiptStyle st, {bool copy = false}) {
  final w = st.width;
  final rule = PrintLine('-' * w);
  final out = <PrintLine>[
    if (st.logo != null) PrintLine('', align: Align.center, logo: st.logo),
    for (final l in wrap(r.pharmacy, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(r.branch, w)) PrintLine(l, align: Align.center),
    for (final l in wrap(st.address, w)) PrintLine(l, align: Align.center),
    if (st.phone.isNotEmpty) PrintLine('Tel ${st.phone}', align: Align.center),
    if (st.tin.isNotEmpty) PrintLine('TIN ${st.tin}', align: Align.center),
    if (copy) const PrintLine('COPY', align: Align.center, bold: true),
    if (r.voided) const PrintLine('VOIDED', align: Align.center, bold: true),
    if (r.training) const PrintLine('TRAINING - NOT A SALE', align: Align.center, bold: true),
    if (r.refunded && !r.voided) const PrintLine('REFUNDED', align: Align.center, bold: true),
    rule,
    PrintLine(spread('Sale ${r.number}', receiptTime(r.at), w)),
    if (st.showCashier) PrintLine('Served by ${r.cashier}'),
    if (r.customer != null) PrintLine('Customer ${r.customer}'),
    rule,
  ];
  for (final l in r.lines) {
    out.addAll([for (final t in wrap(l.contains.isEmpty ? l.name : 'KIT ${l.name}', w)) PrintLine(t)]);
    if (l.contains.isNotEmpty) out.addAll([for (final t in wrap(l.contains, w - 2)) PrintLine('  $t')]);
    // A letter after each amount says how it is taxed, when the sale carries VAT: A at the standard rate, E exempt.
    final letter = r.vat > 0 ? (l.vatBp > 0 ? ' A' : ' E') : '';
    out.add(PrintLine(spread('  ${l.qty} ${l.unit} x ${shillings(l.unitPrice)}', '${shillings(l.qty * l.unitPrice)}$letter', w)));
    if (st.batches && l.batches.isNotEmpty) out.addAll([for (final t in wrap('Batch ${l.batches}', w - 4)) PrintLine('    $t')]);
    if (l.directions case final d?) {
      for (final t in [...d.lines, if (d.patient.isNotEmpty) 'For ${d.patient}']) {
        out.addAll([for (final x in wrap(t, w - 4)) PrintLine('    $x')]);
      }
    }
  }
  out.add(rule);
  // Line discounts already include each line's share of a whole-sale discount, so the sum is the whole discount.
  final gross = r.lines.fold(0, (a, l) => a + l.qty * l.unitPrice);
  final discount = gross - r.total;
  final rewarded = r.rewards.fold(0, (a, x) => a + x.$2);
  if (discount > 0) {
    out.add(PrintLine(spread('Subtotal', shillings(gross), w)));
    if (discount > rewarded) out.add(PrintLine(spread('Discount', shillings(-(discount - rewarded)), w)));
    for (final (label, amount) in r.rewards) {
      out.add(PrintLine(spread(label, shillings(-amount), w)));
    }
  }
  final totalText = 'UGX ${shillings(r.total)}';
  out.add(totalText.length * 2 + 6 <= w
      ? PrintLine(spread('TOTAL', totalText, w ~/ 2), bold: true, big: true)
      : PrintLine(spread('TOTAL', totalText, w), bold: true));
  out.add(PrintLine(spread(r.vat > 0 ? 'VAT included' : 'VAT', r.vat > 0 ? shillings(r.vat) : 'Exempt', w)));
  if (r.vat > 0) {
    final rates = {for (final l in r.lines) if (l.vatBp > 0) l.vatBp};
    final rate = rates.length == 1 ? ' ${rates.first ~/ 100}%' : '';
    out.add(PrintLine(r.lines.any((l) => l.vatBp == 0) ? 'A = VAT$rate  E = Exempt' : 'A = VAT$rate'));
  }
  if (r.insurer != null) {
    out.addAll([for (final t in wrap(r.insurer!, w - 12)) PrintLine(t)]);
    out.add(PrintLine(spread('  Insurer pays', shillings(r.insurerShare), w)));
    out.add(PrintLine(spread('  Member no.', r.memberNo, w)));
    out.add(PrintLine(spread('Client pays', 'UGX ${shillings(r.clientPart)}', w), bold: true));
  }
  out.add(rule);
  for (final p in r.payments) {
    final label = p.method == PayMethod.cash ? (p.name.isEmpty ? 'Cash received' : '${p.name} received') : p.label;
    out.add(PrintLine(spread(label, shillings(p.method == PayMethod.cash ? p.tendered : p.amount), w)));
    if (p.reference.isNotEmpty) out.add(PrintLine('  Ref ${p.reference}'));
    if (p.method == PayMethod.mobileMoney) {
      out.addAll([for (final t in wrap('Payment recorded by staff (not confirmed by the network)', w - 2)) PrintLine('  $t')]);
    }
  }
  if (r.change > 0) out.add(PrintLine(spread('Change', shillings(r.change), w), bold: true));
  if (r.owedAfter case final o?) out.add(PrintLine(spread('Balance on account', 'UGX ${shillings(o)}', w), bold: true));
  if (r.returns.isNotEmpty) {
    out.add(rule);
    if (r.refunded) out.add(const PrintLine('REFUNDED IN FULL', align: Align.center, bold: true));
    for (final (number, at, amount) in r.returns) {
      out.add(PrintLine(spread('Returned $number ${receiptTime(at).substring(0, 10)}', shillings(-amount), w)));
    }
    final back = r.returns.fold(0, (a, x) => a + x.$3);
    out.add(PrintLine(spread('Kept after returns', 'UGX ${shillings(r.total - back)}', w), bold: true));
  }
  if (r.pointsBalance != null) {
    out.add(rule);
    out.addAll([for (final t in wrap('Points earned: ${r.pointsEarned} · Points balance: ${r.pointsBalance}', w)) PrintLine(t)]);
  }
  if (r.fiscal.isNotEmpty && !r.training) {
    out.add(rule);
    if (r.fiscalQr.isNotEmpty) out.add(const PrintLine('URA EFRIS e-receipt', align: Align.center, bold: true));
    for (final f in r.fiscal) {
      out.addAll([for (final t in wrap(f, w)) PrintLine(t, align: Align.center)]);
    }
    if (r.fiscalQr.isNotEmpty) out.add(PrintLine('', align: Align.center, qr: r.fiscalQr));
  }
  out.add(rule);
  out.addAll([for (final l in wrap(st.footer, w)) PrintLine(l, align: Align.center)]);
  // A practice sale cannot be returned, so it gets no code.
  if (st.qr && !r.training) {
    out.add(PrintLine('', align: Align.center, qr: r.number));
    out.add(PrintLine('Scan for returns · ${r.number}', align: Align.center));
  }
  return out;
}

/// A credit note for a return, read back from what was saved.
class CreditNoteData {
  const CreditNoteData({
    required this.pharmacy,
    required this.branch,
    required this.number,
    required this.saleNumber,
    required this.at,
    required this.cashier,
    required this.approver,
    required this.customer,
    required this.reason,
    required this.lines,
    required this.amount,
    required this.vat,
    required this.refunds,
    this.insurer,
    this.insurerOff = 0,
  });
  final String? insurer;
  final int insurerOff;
  final String pharmacy;
  final String branch;
  final String number;
  final String saleNumber;
  final DateTime at;
  final String cashier;
  final String? approver;
  final String? customer;
  final String reason;
  final List<(String name, String unit, int qty, int amount)> lines;
  final int amount;
  final int vat;
  final List<(PayMethod, int)> refunds;

  static CreditNoteData? load(AppDatabase db, String returnId) {
    final rows = db.select('''
      SELECT r.*, s.number AS sale_number, b.name AS branch, b.pharmacy, u.name AS cashier, a.name AS approver, c.name AS customer
      FROM sale_return r JOIN sale s ON s.id = r.sale_id JOIN branch b ON b.id = s.branch_id JOIN app_user u ON u.id = r.user_id
      LEFT JOIN app_user a ON a.id = r.approver_id LEFT JOIN customer c ON c.id = s.customer_id WHERE r.id = ?''', [returnId]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    final note = r['note'] as String;
    final ins = db.select('''
      SELECT si.insurer_name, ri.amount FROM return_insurance ri JOIN sale_return x ON x.id = ri.return_id
      JOIN sale_insurance si ON si.sale_id = x.sale_id WHERE ri.return_id = ?''', [returnId]);
    return CreditNoteData(
      insurer: ins.isEmpty ? null : ins.first['insurer_name'] as String,
      insurerOff: ins.isEmpty ? 0 : ins.first['amount'] as int,
      pharmacy: r['pharmacy'] as String,
      branch: r['branch'] as String,
      number: r['number'] as String,
      saleNumber: r['sale_number'] as String,
      at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
      cashier: r['cashier'] as String,
      approver: r['approver'] as String?,
      customer: r['customer'] as String?,
      reason: note.isEmpty ? r['reason'] as String : '${r['reason']}: $note',
      lines: [
        for (final l in db.select('''
          SELECT sl.name, sl.unit, rl.qty, rl.amount FROM return_line rl JOIN sale_line sl ON sl.id = rl.sale_line_id
          WHERE rl.return_id = ? ORDER BY sl.line_no''', [returnId]))
          (l['name'] as String, l['unit'] as String, l['qty'] as int, l['amount'] as int),
      ],
      amount: r['amount'] as int,
      vat: r['vat'] as int,
      refunds: [
        for (final p in db.select('SELECT method, amount FROM refund_payment WHERE return_id = ? ORDER BY rowid', [returnId]))
          (PayMethod.values.firstWhere((m) => m.code == p['method']), p['amount'] as int),
      ],
    );
  }
}

List<PrintLine> layoutCreditNote(CreditNoteData r, ReceiptStyle st, {bool copy = false}) {
  final w = st.width;
  final rule = PrintLine('-' * w);
  return [
    for (final l in wrap(r.pharmacy, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(r.branch, w)) PrintLine(l, align: Align.center),
    if (st.phone.isNotEmpty) PrintLine('Tel ${st.phone}', align: Align.center),
    if (st.tin.isNotEmpty) PrintLine('TIN ${st.tin}', align: Align.center),
    const PrintLine('CREDIT NOTE', align: Align.center, bold: true),
    if (copy) const PrintLine('COPY', align: Align.center, bold: true),
    rule,
    PrintLine(spread(r.number, receiptTime(r.at), w)),
    PrintLine('For sale ${r.saleNumber}'),
    if (st.showCashier) PrintLine('By ${r.cashier}'),
    if (r.approver != null) PrintLine('Approved by ${r.approver}'),
    if (r.customer != null) PrintLine('Customer ${r.customer}'),
    for (final l in wrap('Reason: ${r.reason}', w)) PrintLine(l),
    rule,
    for (final (name, unit, qty, amount) in r.lines) ...[
      for (final t in wrap(name, w)) PrintLine(t),
      PrintLine(spread('  $qty $unit back', shillings(amount), w)),
    ],
    rule,
    PrintLine(spread('RETURNED', 'UGX ${shillings(r.amount)}', w), bold: true),
    PrintLine(spread(r.vat > 0 ? 'VAT included' : 'VAT', r.vat > 0 ? shillings(r.vat) : 'Exempt', w)),
    if (r.insurer != null && r.insurerOff > 0) PrintLine(spread('Off ${r.insurer} bill', shillings(r.insurerOff), w)),
    for (final (m, a) in r.refunds)
      PrintLine(spread(m == PayMethod.credit ? 'Credit cancelled' : '${m.label} back', shillings(a), w)),
    rule,
    const PrintLine('Items returned to stock.', align: Align.center),
  ];
}

/// A quotation, printed for the customer to take away.
List<PrintLine>? layoutQuote(AppDatabase db, String quoteId, ReceiptStyle st) {
  final rows = db.select('''
    SELECT q.*, b.name AS branch, b.pharmacy, u.name AS by_name, c.name AS customer
    FROM quote q JOIN app_user u ON u.id = q.user_id LEFT JOIN customer c ON c.id = q.customer_id
    CROSS JOIN (SELECT name, pharmacy FROM branch LIMIT 1) b WHERE q.id = ?''', [quoteId]);
  if (rows.isEmpty) return null;
  final q = rows.first;
  final w = st.width;
  final rule = PrintLine('-' * w);
  final lines = db.select('SELECT * FROM quote_line WHERE quote_id = ? ORDER BY line_no', [quoteId]);
  final gross = lines.fold(0, (a, l) => a + (l['qty'] as int) * (l['unit_price'] as int));
  final total = q['total'] as int;
  final vu = q['valid_until'] as String; // YYYY-MM-DD
  return [
    for (final l in wrap(q['pharmacy'] as String, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(q['branch'] as String, w)) PrintLine(l, align: Align.center),
    for (final l in wrap(st.address, w)) PrintLine(l, align: Align.center),
    if (st.phone.isNotEmpty) PrintLine('Tel ${st.phone}', align: Align.center),
    if (st.tin.isNotEmpty) PrintLine('TIN ${st.tin}', align: Align.center),
    const PrintLine('PROFORMA INVOICE', align: Align.center, bold: true),
    rule,
    PrintLine(spread(q['number'] as String, receiptTime(DateTime.fromMillisecondsSinceEpoch(q['at'] as int)), w)),
    PrintLine('Prepared by ${q['by_name']}'),
    if (q['customer'] != null) PrintLine('For ${q['customer']}'),
    rule,
    for (final l in lines) ...[
      for (final t in wrap(l['name'] as String, w)) PrintLine(t),
      PrintLine(spread('  ${l['qty']} ${l['unit']} x ${shillings(l['unit_price'] as int)}', shillings((l['qty'] as int) * (l['unit_price'] as int)), w)),
    ],
    rule,
    if (gross > total) ...[
      PrintLine(spread('Subtotal', shillings(gross), w)),
      PrintLine(spread('Discount', shillings(total - gross), w)),
    ],
    PrintLine(spread('TOTAL', 'UGX ${shillings(total)}', w), bold: true),
    PrintLine(spread((q['vat'] as int) > 0 ? 'VAT included' : 'VAT', (q['vat'] as int) > 0 ? shillings(q['vat'] as int) : 'Exempt', w)),
    rule,
    PrintLine('Prices hold until ${vu.substring(8, 10)}/${vu.substring(5, 7)}/${vu.substring(0, 4)}.', align: Align.center),
    const PrintLine('This is not a receipt.', align: Align.center),
  ];
}

const _methodNames = {'cash': 'Cash', 'mobile_money': 'Mobile money', 'card': 'Card', 'credit': 'On credit', 'insurance': 'Billed to insurers'};

/// The shift report (Z). With [money] false (a blind count) it leaves out what was expected.
List<PrintLine>? layoutShiftReport(AppDatabase db, String shiftId, ReceiptStyle st, {bool money = true}) {
  final shifts = Shifts(db);
  final s = shifts.byId(shiftId);
  if (s == null) return null;
  final b = db.select('SELECT name, pharmacy FROM branch LIMIT 1').first;
  final f = shifts.figures(shiftId);
  final w = st.width;
  final rule = PrintLine('-' * w);
  PrintLine row(String l, int v) => PrintLine(spread(l, shillings(v), w));
  final diff = s.difference;
  return [
    for (final l in wrap(b['pharmacy'] as String, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(b['name'] as String, w)) PrintLine(l, align: Align.center),
    PrintLine(s.open ? 'SHIFT REPORT (X)' : 'SHIFT REPORT (Z)', align: Align.center, bold: true),
    rule,
    PrintLine('Till ${s.tillCode} · ${s.userName}'),
    PrintLine('Opened ${receiptTime(s.openedAt)}'),
    PrintLine(s.closedAt == null ? 'Still open' : 'Closed ${receiptTime(s.closedAt!)}${s.closedBy == null ? '' : ' by ${s.closedBy}'}'),
    rule,
    if (money) ...[
      PrintLine(spread('Sales (${f.salesCount})', shillings(f.salesTotal), w), bold: true),
      for (final m in const ['cash', 'mobile_money', 'card', 'credit', 'insurance'])
        if ((f.byMethod[m] ?? 0) > 0) row('  ${_methodNames[m]}', f.byMethod[m]!),
      if (f.discounts > 0) row('Discounts given', f.discounts),
      if (f.refundsCount > 0) row('Returns (${f.refundsCount})', f.refundsTotal),
      rule,
      const PrintLine('CASH IN THE DRAWER', bold: true),
      row('Opening float', f.float),
      row('Cash sales', f.cashSales),
      if (f.cashRefunds > 0) row('Cash given back', -f.cashRefunds),
      if (f.paidIn > 0) row('Paid in', f.paidIn),
      if (f.paidOut > 0) row('Paid out', -f.paidOut),
      PrintLine(spread('Expected', shillings(s.expected ?? f.expected), w), bold: true),
    ] else ...[
      PrintLine(spread('Sales', '${f.salesCount}', w)),
      row('Opening float', f.float),
    ],
    if (s.counted != null) PrintLine(spread('Counted', shillings(s.counted!), w), bold: true),
    if (money && diff != null)
      PrintLine(diff == 0 ? 'BALANCED' : diff > 0 ? 'OVER BY ${shillings(diff)}' : 'SHORT BY ${shillings(-diff)}',
          align: Align.center, bold: true),
    if (s.note.isNotEmpty) ...[rule, for (final l in wrap('Note: ${s.note}', w)) PrintLine(l)],
    rule,
    const PrintLine(''),
    PrintLine(spread('Cashier ________', 'Supervisor ________', w)),
  ];
}

/// The day report, from what the day kept when it was closed (or as it stands while it is open).
List<PrintLine> layoutDayReport(AppDatabase db, DayState d, ReceiptStyle st) {
  final b = db.select('SELECT name, pharmacy FROM branch LIMIT 1').first;
  final s = d.snapshot;
  final w = st.width;
  final rule = PrintLine('-' * w);
  PrintLine row(String l, int v) => PrintLine(spread(l, shillings(v), w));
  final day = '${d.day.substring(8, 10)}/${d.day.substring(5, 7)}/${d.day.substring(0, 4)}';
  return [
    for (final l in wrap(b['pharmacy'] as String, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(b['name'] as String, w)) PrintLine(l, align: Align.center),
    PrintLine('DAY REPORT $day', align: Align.center, bold: true),
    PrintLine(d.closed ? 'Closed ${receiptTime(d.closedAt!)}${d.closedBy == null ? '' : ' by ${d.closedBy}'}' : 'Day still open',
        align: Align.center),
    rule,
    PrintLine(spread('Sales (${s.salesCount})', shillings(s.salesTotal), w), bold: true),
    for (final m in const ['cash', 'mobile_money', 'card', 'credit', 'insurance'])
      if ((s.byMethod[m] ?? 0) > 0) row('  ${_methodNames[m]}', s.byMethod[m]!),
    if (s.returnsCount > 0) row('Returns (${s.returnsCount})', -s.returnsTotal),
    PrintLine(spread('After returns', shillings(s.net), w), bold: true),
    rule,
    row('Cash sales', s.cashSales),
    if (s.cashRefunds > 0) row('Cash given back', -s.cashRefunds),
    if (s.paidIn > 0) row('Paid in', s.paidIn),
    if (s.paidOut > 0) row('Paid out', -s.paidOut),
    PrintLine(spread('Cash for the day', shillings(s.cashNet), w), bold: true),
  ];
}

String plainText(List<PrintLine> lines, int width) {
  final b = StringBuffer();
  for (final l in lines) {
    if (l.logo != null || l.qr != null) {
      final t = l.logo != null ? '[ logo ]' : '[ QR code: ${l.qr} ]';
      b.writeln((' ' * ((width - t.length) ~/ 2).clamp(0, width) + t).trimRight());
      continue;
    }
    final room = l.big ? width ~/ 2 : width;
    final t = l.text.length > room ? l.text.substring(0, room) : l.text;
    final padded = switch (l.align) {
      Align.left => t,
      Align.center => ' ' * ((room - t.length) ~/ 2) + t,
      Align.right => t.padLeft(room),
    };
    b.writeln(padded.trimRight());
  }
  return b.toString();
}

Uint8List receiptBytes(List<PrintLine> lines, {required bool cut, required bool drawer, int pin = 2}) {
  final p = EscPos();
  if (drawer) p.openDrawer(pin: pin); // first, so the drawer is open while the receipt prints
  for (final l in lines) {
    if (l.logo case final logo?) {
      p.align(Align.center).raster(logo.width ~/ 8, logo.height, logo.bits);
    } else if (l.qr case final data?) {
      p.align(Align.center).qr(data);
    } else {
      p.align(l.align).bold(l.bold).big(l.big).text(l.text);
    }
  }
  p.bold(false).big(false).align(Align.left).feed(4);
  if (cut) p.cut();
  return p.bytes();
}

/// A held sale's slip: the customer carries it to any counter, where its code opens the sale to charge it. Nothing is
/// charged and no stock moves until then.
List<PrintLine> layoutSlip({required String pharmacy, required String code, required DateTime at, required String by,
    required List<(String, int, int)> lines, required int total, required int width}) {
  final w = width;
  return [
    for (final l in wrap(pharmacy, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    const PrintLine('SALES SLIP - NOT A RECEIPT', align: Align.center, bold: true),
    PrintLine(code, align: Align.center, bold: true, big: true),
    const PrintLine('Pay at any counter', align: Align.center),
    PrintLine('${receiptTime(at)}${by.isEmpty ? '' : ' · $by'}', align: Align.center),
    PrintLine('-' * w),
    for (final (name, qty, amount) in lines) ...[
      for (final t in wrap(name, w)) PrintLine(t),
      PrintLine(spread('  x $qty', shillings(amount), w)),
    ],
    PrintLine('-' * w),
    PrintLine(spread('TOTAL UGX', shillings(total), w), bold: true),
    PrintLine('-' * w),
    const PrintLine('Prices and stock are checked again when it is paid.', align: Align.center),
    PrintLine(code, qr: code),
  ];
}

Uint8List drawerOnlyBytes({int pin = 2}) => (EscPos()..openDrawer(pin: pin)).bytes();

Uint8List testPageBytes(String printerName, int width, {required bool cut}) {
  final lines = [
    const PrintLine('RxPos Pro', align: Align.center, bold: true, big: true),
    const PrintLine('Test print', align: Align.center),
    PrintLine('-' * width),
    PrintLine(spread('Printer', printerName, width)),
    PrintLine(spread('Paper width', width == 32 ? '58 mm' : '80 mm', width)),
    PrintLine('1234567890' * (width ~/ 10) + '1234567890'.substring(0, width % 10)),
    PrintLine('-' * width),
    const PrintLine('If this line is centred, the printer works.', align: Align.center),
  ];
  return receiptBytes(lines, cut: cut, drawer: false);
}

ReceiptStyle readReceiptStyle(AppDatabase db, {required int width}) {
  const d = ReceiptStyle();
  String text(String key, String fallback) {
    final v = db.setting(key);
    return v is String ? v : fallback;
  }

  final cashier = db.setting('receipt.show_cashier');
  final qr = db.setting('receipt.qr');
  final batches = db.setting('receipt.batches');
  return ReceiptStyle(
    batches: batches is bool ? batches : d.batches,
    logo: ReceiptLogo.decode(db.setting('receipt.logo')),
    qr: qr is bool ? qr : d.qr,
    width: width,
    address: text('receipt.address', d.address),
    phone: text('receipt.phone', d.phone),
    tin: text('receipt.tin', d.tin),
    footer: text('receipt.footer', d.footer),
    showCashier: cashier is bool ? cashier : d.showCashier,
  );
}

void saveReceiptStyle(AppDatabase db, ReceiptStyle s) {
  db.setSetting('receipt.address', s.address);
  db.setSetting('receipt.phone', s.phone);
  db.setSetting('receipt.tin', s.tin);
  db.setSetting('receipt.footer', s.footer);
  db.setSetting('receipt.show_cashier', s.showCashier);
  db.setSetting('receipt.qr', s.qr);
  db.setSetting('receipt.batches', s.batches);
  db.setSetting('receipt.logo', s.logo?.encode() ?? '');
}
