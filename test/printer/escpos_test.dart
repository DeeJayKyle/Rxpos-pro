// Receipts straight to the thermal printer (lib/core/printer/escpos.dart): the ESC/POS bytes, the drawer kick and the
// line widths, case for case with the React app's tests/unit-escpos.mjs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/entities/sale.dart';
import 'package:rxpos/core/entities/settings.dart';
import 'package:rxpos/core/printer/escpos.dart';
import 'package:rxpos/core/printer/receipt_printer.dart';

int has(List<int> b, List<int> seq) {
  for (var i = 0; i <= b.length - seq.length; i++) {
    var all = true;
    for (var j = 0; j < seq.length; j++) {
      if (b[i + j] != seq[j]) {
        all = false;
        break;
      }
    }
    if (all) return i;
  }
  return -1;
}

String text(List<int> b) => latin1.decode(b);

final saleRecord = <String, Object?>{
  'id': 's1', 'number': 'R-000123', 'date': '2026-11-26T10:00:00Z', 'cashier': 'Amina', 'customerName': 'Walk-in Customer', //
  'payment': 'Cash',
  'items': [
    {'id': 'p1', 'name': 'Paracetamol 500mg tablets', 'qty': 20, 'price': 100, 'alloc': [{'batch': 'B12', 'expiry': '2027-06-30'}]},
    {
      'id': 'p2', 'name': 'Amoxicillin 250mg capsules (a very long name that has to wrap on a narrow roll)', 'qty': 1, 'price': 6000, //
      'pack': {'count': 1, 'name': 'Box', 'size': 21, 'price': 6000},
      'directions': {'dose': '1 cap', 'freq': '3 times a day', 'days': 7},
    },
  ],
  'subtotal': 8000, 'discount': 0, 'tax': 0, 'total': 8000, 'paid': 8000, 'tendered': 10000,
};

Sale sale([Map<String, Object?> patch = const {}]) => Sale.fromRecord({...saleRecord, ...patch});
final st = PharmacySettings.fromRecord({'name': 'City Care Pharmacy', 'phone': '0700 000000', 'tin': '1000', 'receiptFooter': 'Thank you. Get well soon!'});

void main() {
  test('columns: 58 mm 32, 80 mm 48', () {
    expect([columnsFor(58), columnsFor(80)], [32, 48]);
  });

  test('drawer kick: ESC p, pin 2 is m=0, pin 5 is m=1', () {
    expect(drawerKick(), [0x1b, 0x70, 0, 0x19, 0xfa]);
    expect(drawerKick(5), [0x1b, 0x70, 1, 0x19, 0xfa]);
  });

  test('text is plain ASCII on the printer', () {
    expect(ascii('2 × Panadol · café — ok'), '2 x Panadol - cafe - ok');
    expect(ascii('UGX 1,000'), 'UGX 1,000');
    expect(ascii('漢'), '?');
  });

  test('wrap keeps every line within the width, long words cut', () {
    final lines = wrap('Supercalifragilisticexpialidocious syrup 100ml for the children', 12);
    expect(lines.every((l) => l.length <= 12), isTrue, reason: lines.join('|'));
    expect(lines.join().replaceAll(RegExp(r'\s'), ''), 'Supercalifragilisticexpialidocioussyrup100mlforthechildren');
  });

  test('two columns: the amount flush right on the last line', () {
    final l = twoCols('A medicine with a rather long name indeed', 'UGX 12,000', 32);
    expect(l.every((x) => x.length <= 32), isTrue);
    expect(l.last.length, 32);
    expect(l.last.endsWith('UGX 12,000'), isTrue);
  });

  for (final paper in [58, 80]) {
    test('a $paper mm receipt: reset first, every line fits, totals, change, footer, cut', () {
      final b = receiptBytes(sale(), st, paper: paper);
      expect(b.sublist(0, 2), [0x1b, 0x40]);
      final t = text(b);
      for (final want in ['City Care', 'R-000123', 'Served by: Amina', 'Paracetamol 500mg', 'B/N B12', '1 cap 3 times a day for 7 days', 'TOTAL', '8,000', 'Paid (Cash)', '10,000', 'Change', '2,000', 'Get well soon']) {
        expect(t.contains(want), isTrue, reason: 'missing $want');
      }
      final w = columnsFor(paper);
      for (final run in t.split(RegExp(r'[\x00-\x1f]'))) {
        expect(run.length <= w + 2, isTrue, reason: 'too long for $paper mm: "$run"');
      }
      expect(has(b, [0x1d, 0x56, 66, 0]) > 0, isTrue, reason: 'cut');
      expect(has(b, [0x1b, 0x70]), -1, reason: 'no drawer kick unless asked');
    });
  }

  test('a cash sale with the drawer on: the kick comes first, before the text', () {
    expect(has(receiptBytes(sale(), st, kick: 2), [0x1b, 0x70, 0, 0x19, 0xfa]), 2);
    expect(has(receiptBytes(sale(), st, kick: 5), [0x1b, 0x70, 1]), 2);
  });

  test('no cut when the printer has no cutter', () {
    expect(has(receiptBytes(sale(), st, cut: false), [0x1d, 0x56]), -1);
  });

  test('the receipt number as a CODE128 barcode', () {
    final b = receiptBytes(sale(), st);
    final i = has(b, [0x1d, 0x6b, 73]);
    expect(i > 0, isTrue);
    expect(b[i + 3], 'R-000123'.length + 2);
    expect(text(b.sublist(i + 4, i + 4 + 10)), '{BR-000123');
  });

  test('proforma, training, refund, insurance and credit lines', () {
    expect(text(receiptBytes(sale({'number': 'PF-0001'}), st)).contains('PROFORMA INVOICE'), isTrue);
    expect(text(receiptBytes(sale({'number': 'PF-0001'}), st)).contains('Paid ('), isFalse);
    expect(text(receiptBytes(sale({'training': true}), st)).contains('TRAINING - NOT A SALE'), isTrue);
    expect(text(receiptBytes(sale({'status': 'refunded'}), st)).contains('REFUNDED'), isTrue);
    final ins = text(receiptBytes(sale({'payment': 'Insurance', 'paid': 2000, 'insurance': {'insurer': 'Jubilee', 'scheme': 'Gold', 'memberNo': 'J-9', 'share': 6000}}), st));
    expect(ins.contains('Jubilee (Gold)') && ins.contains('Member no. J-9') && !ins.contains('Balance on credit'), isTrue);
    expect(text(receiptBytes(sale({'payment': 'Credit', 'paid': 0}), st)).contains('Balance on credit'), isTrue);
  });

  test('kits: what the kit contains', () {
    final kit = {'id': 'k1', 'name': 'Malaria kit', 'qty': 1, 'price': 5000, 'kit': {'components': [{'name': 'Coartem', 'qty': 1, 'per': 1}]}};
    expect(text(receiptBytes(sale({'items': [kit]}), st)).contains('KIT - Contains 1 x Coartem'), isTrue);
  });

  test('test page: the ruler is exactly one line, kick only when asked', () {
    final t = text(testPageBytes(paper: 58));
    expect(t.contains('12345678901234567890123456789012\n'), isTrue);
    expect(t.contains('123456789012345678901234567890123'), isFalse);
    expect(has(testPageBytes(paper: 80), [0x1b, 0x70]), -1);
    expect(has(testPageBytes(paper: 80, kick: 2), [0x1b, 0x70, 0]) > 0, isTrue);
  });

  test('printer settings: kept as JSON, a mode this device lacks falls back to the print dialog', () {
    const p = PrinterSettings(mode: 'dialog', host: '192.168.1.50', port: 9100, kickPin: 5, paper: 58);
    final back = PrinterSettings.parse(p.encode());
    expect((back.host, back.port, back.kickPin, back.paper), ('192.168.1.50', 9100, 5, 58));
    // the tests run on a computer, which has no Bluetooth printing
    expect(PrinterSettings.parse('{"mode":"bluetooth","address":"00:11:22:33:44:55"}').mode, 'dialog');
    expect(PrinterSettings.parse('not json').mode, 'dialog');
    expect(const PrinterSettings().paperFor(PharmacySettings.fromRecord({'paperWidth': 58})), 58);
    expect(const PrinterSettings(paper: 80).paperFor(PharmacySettings.fromRecord({'paperWidth': 58})), 80);
  });
}
