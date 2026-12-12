// Receipts as ESC/POS bytes for thermal receipt printers (Epson TM, Xprinter, Rongta, most 58 / 80 mm printers), sent
// straight to the printer by receipt_printer.dart: no print dialog, and the cash drawer opens through the printer's
// drawer port. Ported from the React app's src/escpos.ts (RxPOS 1.43.0) so both apps print the same slip.
// Pure Dart: no Flutter, no store, so the bytes are tested directly (test/printer/escpos_test.dart).
import 'dart:typed_data';

import '../entities/sale.dart';
import '../entities/settings.dart';
import '../rules/kits.dart';
import '../rules/money.dart';

const _esc = 0x1b, _gs = 0x1d, _lf = 0x0a;

/// Characters per line in the printer's normal font (Font A, 12x24): 58 mm paper 32, 80 mm paper 48.
int columnsFor(num paper) => paper.round() == 58 ? 32 : 48;

/// Drawer kick: ESC p m t1 t2, a 50 ms on / 500 ms off pulse on drawer pin 2 (m = 0) or pin 5 (m = 1).
List<int> drawerKick([int pin = 2]) => [_esc, 0x70, pin == 5 ? 1 : 0, 0x19, 0xfa];

const _swap = {
  '×': 'x', '·': '-', '—': '-', '–': '-', '−': '-', '‘': "'", '’': "'", '“': '"', '”': '"', '…': '...', '✓': 'v',
  '•': '*', ' ': ' ', ' ': ' ',
};

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ù': 'u',
  'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'À': 'A', 'Á': 'A', 'Â': 'A', 'Ã': 'A', 'Ä': 'A', 'Å': 'A',
  'Ç': 'C', 'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E', 'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I', 'Ñ': 'N', 'Ò': 'O',
  'Ó': 'O', 'Ô': 'O', 'Õ': 'O', 'Ö': 'O', 'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U', 'Ý': 'Y',
};

/// Thermal printers print one 8-bit code page; most start on PC437. Anything outside plain ASCII is written in ASCII
/// so a name never comes out as garbage (× → x, · → -, é → e, anything else → ?).
String ascii(Object? text) {
  final b = StringBuffer();
  for (final r in '${text ?? ''}'.runes) {
    final c = String.fromCharCode(r);
    final s = _swap[c] ?? _accents[c];
    if (s != null) {
      b.write(s);
    } else if (r == 0x0a || (r >= 0x20 && r <= 0x7e)) {
      b.write(c);
    } else if (r >= 0x300 && r <= 0x36f) {
      // a combining accent on its own: dropped, as the React app's NFD step does
    } else {
      b.write('?');
    }
  }
  return b.toString();
}

/// Words wrapped to the line width; a word longer than a line is cut.
List<String> wrap(String text, int width) {
  final out = <String>[];
  for (final para in ascii(text).split('\n')) {
    var line = '';
    for (var word in para.split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
      while (word.length > width) {
        if (line.isNotEmpty) {
          out.add(line);
          line = '';
        }
        out.add(word.substring(0, width));
        word = word.substring(width);
      }
      if (word.isEmpty) continue;
      if (line.isEmpty) {
        line = word;
      } else if (line.length + 1 + word.length <= width) {
        line += ' $word';
      } else {
        out.add(line);
        line = word;
      }
    }
    out.add(line);
  }
  return out;
}

/// Left text and right amount on one line; the left side wraps above when both don't fit.
List<String> twoCols(String left, String right, int width) {
  final r = ascii(right);
  final room = width - r.length - 1;
  final lines = wrap(left, room < 1 ? 1 : room);
  final last = lines.isEmpty ? '' : lines.removeLast();
  final gap = width - last.length - r.length;
  return [...lines, last + ' ' * (gap < 1 ? 1 : gap) + r];
}

/// A small builder of ESC/POS commands.
class Esc {
  Esc() {
    _b.add(const [_esc, 0x40]); // ESC @ : start from the printer's defaults
  }

  final _b = BytesBuilder(copy: false);

  Esc raw(List<int> bytes) {
    _b.add(bytes);
    return this;
  }

  Esc text(String s) => raw(ascii(s).codeUnits);
  Esc line([String s = '']) => text(s).raw(const [_lf]);
  Esc align(String a) => raw([_esc, 0x61, a == 'center' ? 1 : a == 'right' ? 2 : 0]);
  Esc bold(bool on) => raw([_esc, 0x45, on ? 1 : 0]);
  Esc big(bool on) => raw([_gs, 0x21, on ? 0x11 : 0]); // double width and height
  Esc feed([int n = 1]) => raw([_esc, 0x64, n]);

  /// CODE128 barcode of the receipt number (code set B), the same number the screen receipt's barcode carries.
  Esc barcode(Object? value) {
    var v = ascii(value);
    if (v.length > 40) v = v.substring(0, 40);
    if (v.isEmpty) return this;
    final data = [0x7b, 0x42, ...v.codeUnits]; // {B then the text
    return raw([_gs, 0x68, 50, _gs, 0x77, 2, _gs, 0x48, 0, _gs, 0x6b, 73, data.length, ...data, _lf]);
  }

  /// A QR code (model 2); printers without QR support print nothing for it.
  Esc qr(Object? value, [int size = 5]) {
    final d = ascii(value).codeUnits;
    if (d.isEmpty) return this;
    final n = d.length + 3;
    return raw([
      _gs, 0x28, 0x6b, 4, 0, 0x31, 0x41, 0x32, 0, //
      _gs, 0x28, 0x6b, 3, 0, 0x31, 0x43, size, //
      _gs, 0x28, 0x6b, 3, 0, 0x31, 0x45, 0x31, //
      _gs, 0x28, 0x6b, n & 255, n >> 8, 0x31, 0x50, 0x30, ...d, //
      _gs, 0x28, 0x6b, 3, 0, 0x31, 0x51, 0x30, _lf,
    ]);
  }

  Esc cut() => feed(3).raw(const [_gs, 0x56, 66, 0]); // feed to the cutter, then a partial cut
  Esc kick(int pin) => raw(drawerKick(pin));
  Uint8List bytes() => _b.toBytes();
}

String _s(Object? v) => v == null ? '' : '$v';
double _n(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

/// The receipt as ESC/POS bytes, with the same lines as the screen and PDF receipts.
/// [paper] is 58 or 80 (mm); [kick] opens the drawer on that pin (2 or 5) first, or not when null; [cut] cuts after.
Uint8List receiptBytes(Sale sale, PharmacySettings st, {String branchName = '', int paper = 80, int? kick, bool cut = true}) {
  String fmt(num n) => formatMoney(n, currency: st.currency, decimals: st.decimalPlaces);
  final w = columnsFor(paper);
  final e = Esc();
  final rule = '-' * w;
  final raw = sale.raw;
  final proforma = raw['proforma'] == true || sale.number.startsWith('PF');
  final when = sale.date.replaceFirst('T', ' ').split('.').first;
  final whenShort = when.length > 16 ? when.substring(0, 16) : when;
  void row(String a, String b) {
    for (final l in twoCols(a, b, w)) {
      e.line(l);
    }
  }

  void para(String t) {
    for (final l in wrap(t, w)) {
      e.line(l);
    }
  }

  // the drawer opens first: the cashier counts change while the receipt prints
  if (kick != null) e.kick(kick);
  e.align('center').bold(true).big(true);
  for (final l in wrap(st.name.isEmpty ? 'Pharmacy' : st.name, w ~/ 2)) {
    e.line(l);
  }
  e.big(false).bold(false);
  if (branchName.isNotEmpty) e.line(branchName);
  if (st.address.isNotEmpty) para(st.address);
  if (st.phone.isNotEmpty) e.line('Tel: ${st.phone}');
  final tin = _s(st.raw['tin']);
  if (tin.isNotEmpty) e.line('TIN: $tin');
  if (proforma) e.bold(true).line('PROFORMA INVOICE').bold(false);
  if (raw['training'] == true) e.bold(true).line('TRAINING - NOT A SALE').bold(false);
  e.line('${sale.number}${whenShort.isNotEmpty ? ' - $whenShort' : ''}');
  final by = sale.cashier.isEmpty ? _s(raw['createdBy']) : sale.cashier;
  e.line('${proforma ? 'Prepared by' : 'Served by'}: $by');
  if (sale.customerName.isNotEmpty && sale.customerName != 'Walk-in Customer') e.line('Customer: ${sale.customerName}');
  e.align('left').line(rule);
  final rawItems = rawSaleItems(raw);
  for (final (n, i) in sale.items.indexed) {
    row(i.name, fmt(i.qty * i.price));
    final p = i.pack;
    final how = [p != null ? '${formatQty(p.count)} x ${p.name} (${formatQty(p.size)}) @ ${fmt(p.price)}' : '${formatQty(i.qty)} x ${fmt(i.price)}'];
    if (i.alloc.length == 1 && i.alloc.first.batch.isNotEmpty) how.add('B/N ${i.alloc.first.batch}');
    if (i.alloc.isNotEmpty && i.alloc.first.expiry.isNotEmpty) how.add('Exp ${i.alloc.first.expiry}');
    para('  ${how.join(' - ')}');
    if (n < rawItems.length) {
      final kit = kitContents(rawItems[n]);
      if (kit.isNotEmpty) para('  KIT - $kit');
    }
    final d = i.directions;
    if (d != null) {
      final notes = d['notes'] is List ? (d['notes'] as List).join(', ') : '';
      final t = [_s(d['dose']), _s(d['freq']), if (_s(d['days']).isNotEmpty) 'for ${_s(d['days'])} days'].where((x) => x.isNotEmpty).join(' ') +
          (notes.isNotEmpty ? ' - $notes' : '');
      if (t.trim().isNotEmpty) para('  $t');
    }
  }
  e.line(rule);
  row('Subtotal', fmt(sale.subtotal));
  if (sale.discount > 0) row('Discount', '-${fmt(sale.discount)}');
  if (sale.tax > 0) row('Tax', fmt(sale.tax));
  e.bold(true);
  row('TOTAL', fmt(sale.total));
  e.bold(false);
  final ins = raw['insurance'];
  final billed = ins is Map ? (_n(ins['share']) > 0 ? _n(ins['share']) : 0.0) : 0.0;
  if (!proforma) {
    final payments = raw['payments'];
    if (payments is List && payments.length > 1) {
      for (final p in payments.whereType<Map>()) {
        row('Paid (${_s(p['method'])})', fmt(_n(p['amount'])));
      }
      if (sale.tendered > sale.paid) row('Change', fmt(sale.tendered - sale.paid));
    } else {
      row('Paid (${sale.payment})', fmt(sale.payment == 'Cash' && sale.tendered > 0 ? sale.tendered : sale.paid));
      if (sale.payment == 'Cash' && sale.tendered > sale.paid) row('Change', fmt(sale.tendered - sale.paid));
    }
    if (ins is Map) {
      row('${_s(ins['insurer'])} (${_s(ins['scheme'])})', fmt(billed));
      e.line('Member no. ${_s(ins['memberNo'])}');
    }
    final unpaid = sale.total - sale.paid - billed;
    if (unpaid > 0.005) row('Balance on credit', fmt(unpaid));
  }
  final momo = raw['momo'];
  if (momo is Map) {
    final txid = _s(momo['txid'] ?? momo['ref']);
    if (txid.isNotEmpty) row('${momo['provider'] == 'airtel' ? 'Airtel' : 'MoMo'} Ref', txid);
    if (momo['confirmed'] == true) {
      para('Payment confirmed by the mobile network');
    } else if (momo['manual'] == true) {
      para('Payment recorded by staff (transaction ID from the customer; not confirmed by the network)');
    }
  }
  e.align('center');
  if (sale.status == 'refunded') e.bold(true).line('REFUNDED').bold(false);
  if (_s(raw['returnOf']).isNotEmpty) e.bold(true).line('CREDIT NOTE for ${_s(raw['returnOfNumber'])}').bold(false);
  e.feed(1);
  if (sale.number.isNotEmpty) e.barcode(sale.number);
  final footer = proforma ? 'Prices valid for 7 days.' : _s(st.raw['receiptFooter']);
  if (footer.isNotEmpty) para(footer);
  e.align('left');
  if (cut) {
    e.cut();
  } else {
    e.feed(4);
  }
  return e.bytes();
}

/// A short test page: the printer's name, the paper width and a ruler, so the width setting can be checked.
Uint8List testPageBytes({int paper = 80, String title = 'RxPOS test print', String detail = '', int? kick}) {
  final w = columnsFor(paper);
  final e = Esc();
  if (kick != null) e.kick(kick);
  e.align('center').bold(true).line(title).bold(false);
  if (detail.isNotEmpty) {
    for (final l in wrap(detail, w)) {
      e.line(l);
    }
  }
  e.line('$paper mm paper - $w characters a line');
  e.align('left').line(('1234567890' * ((w + 9) ~/ 10)).substring(0, w));
  e.line('-' * w);
  for (final l in twoCols('Paracetamol 500mg', '1,000', w)) {
    e.line(l);
  }
  e.bold(true);
  for (final l in twoCols('TOTAL', '1,000', w)) {
    e.line(l);
  }
  e.bold(false);
  e.align('center').line('If this page reads well, receipts will too.').align('left');
  e.cut();
  return e.bytes();
}
