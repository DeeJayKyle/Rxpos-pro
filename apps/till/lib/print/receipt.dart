import 'dart:typed_data';

import '../core/money.dart';
import '../data/database.dart';
import 'escpos.dart';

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
  });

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
  int get change => received - total;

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
    return ReceiptData(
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
  });
  final String name;
  final String unit;
  final int qty;
  final int unitPrice;
  final int discount;
  final int total;
}

class ReceiptPayment {
  const ReceiptPayment(this.method, this.amount, this.tendered, this.reference);
  final PayMethod method;
  final int amount;
  final int tendered;
  final String reference;
}

/// One printed line: the same list feeds the paper and the on-screen preview, so they can't disagree.
class PrintLine {
  const PrintLine(this.text, {this.align = Align.left, this.bold = false, this.big = false});
  final String text;
  final Align align;
  final bool bold;
  final bool big;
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
  });

  /// Characters per line: 32 for 58 mm paper, 48 for 80 mm paper.
  final int width;
  final String address;
  final String phone;
  final String tin;
  final String footer;
  final bool showCashier;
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
    for (final l in wrap(r.pharmacy, w ~/ 2)) PrintLine(l, align: Align.center, bold: true, big: true),
    for (final l in wrap(r.branch, w)) PrintLine(l, align: Align.center),
    for (final l in wrap(st.address, w)) PrintLine(l, align: Align.center),
    if (st.phone.isNotEmpty) PrintLine('Tel ${st.phone}', align: Align.center),
    if (st.tin.isNotEmpty) PrintLine('TIN ${st.tin}', align: Align.center),
    if (copy) const PrintLine('COPY', align: Align.center, bold: true),
    if (r.voided) const PrintLine('VOIDED', align: Align.center, bold: true),
    rule,
    PrintLine(spread('Sale ${r.number}', receiptTime(r.at), w)),
    if (st.showCashier) PrintLine('Served by ${r.cashier}'),
    if (r.customer != null) PrintLine('Customer ${r.customer}'),
    rule,
  ];
  for (final l in r.lines) {
    out.addAll([for (final t in wrap(l.name, w)) PrintLine(t)]);
    out.add(PrintLine(spread('  ${l.qty} ${l.unit} x ${shillings(l.unitPrice)}', shillings(l.qty * l.unitPrice), w)));
    if (l.discount > 0) out.add(PrintLine(spread('  Discount', shillings(-l.discount), w)));
  }
  out.add(rule);
  final lineDiscounts = r.lines.fold(0, (a, l) => a + l.discount);
  final gross = r.lines.fold(0, (a, l) => a + l.qty * l.unitPrice);
  if (r.discount > 0 || lineDiscounts > 0) {
    out.add(PrintLine(spread('Subtotal', shillings(gross), w)));
    out.add(PrintLine(spread('Discount', shillings(-(lineDiscounts + r.discount)), w)));
  }
  final totalText = 'UGX ${shillings(r.total)}';
  out.add(totalText.length * 2 + 6 <= w
      ? PrintLine(spread('TOTAL', totalText, w ~/ 2), bold: true, big: true)
      : PrintLine(spread('TOTAL', totalText, w), bold: true));
  out.add(PrintLine(spread(r.vat > 0 ? 'VAT included' : 'VAT', r.vat > 0 ? shillings(r.vat) : 'Exempt', w)));
  out.add(rule);
  for (final p in r.payments) {
    final label = p.method == PayMethod.cash ? 'Cash received' : p.method.label;
    out.add(PrintLine(spread(label, shillings(p.method == PayMethod.cash ? p.tendered : p.amount), w)));
    if (p.reference.isNotEmpty) out.add(PrintLine('  Ref ${p.reference}'));
  }
  if (r.change > 0) out.add(PrintLine(spread('Change', shillings(r.change), w), bold: true));
  out.add(rule);
  out.addAll([for (final l in wrap(st.footer, w)) PrintLine(l, align: Align.center)]);
  return out;
}

String plainText(List<PrintLine> lines, int width) {
  final b = StringBuffer();
  for (final l in lines) {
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

Uint8List receiptBytes(List<PrintLine> lines, {required bool cut, required bool drawer}) {
  final p = EscPos();
  if (drawer) p.openDrawer(); // first, so the drawer is open while the receipt prints
  for (final l in lines) {
    p.align(l.align).bold(l.bold).big(l.big).text(l.text);
  }
  p.bold(false).big(false).align(Align.left).feed(4);
  if (cut) p.cut();
  return p.bytes();
}

Uint8List drawerOnlyBytes() => (EscPos()..openDrawer()).bytes();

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
  return ReceiptStyle(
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
}
