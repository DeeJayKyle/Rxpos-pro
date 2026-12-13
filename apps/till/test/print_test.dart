import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/core/phone.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/escpos.dart';
import 'package:rxpos_pro/print/logo.dart';
import 'package:rxpos_pro/print/print_jobs.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/print/receipt.dart';
import 'package:rxpos_pro/state/cart.dart';

/// Receipts, the printer link and the drawer, checked without a real printer: the exact bytes that would be sent.
void main() {
  late AppDatabase db;
  late Sales sales;
  late Session session;
  late Catalog catalog;
  final now = DateTime(2026, 12, 13, 10, 30);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    sales = Sales(db);
    catalog = Catalog(db);
    session = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  ProductHit find(String name) => catalog.search(name, dayOf(now)).firstWhere((p) => p.name == name);

  SavedSale sell(List<PaymentPart> Function(int total) pay, {Cart? cart}) {
    final c = cart ?? const Cart().add(find('Paracetamol 500 mg'), 2).add(find('Cetirizine 10 mg'), 1).setPctOff(1, 10);
    return sales.complete(
        cart: c, tender: Tender(c.figures.total, pay(c.figures.total)), session: session, settings: const Settings(), now: now);
  }

  group('layout', () {
    test('spread keeps both sides on one line and cuts the left first', () {
      expect(spread('Total', '1,000', 12), 'Total  1,000');
      expect(spread('A very long medicine name', '12,000', 20).length, 20);
      expect(spread('A very long medicine name', '12,000', 20), endsWith(' 12,000'));
    });

    test('wrap breaks between words and splits a word longer than the line', () {
      expect(wrap('Artemether Lumefantrine 20/120 mg tablets', 16), ['Artemether', 'Lumefantrine', '20/120 mg', 'tablets']);
      expect(wrap('ABCDEFGHIJKLMNOPQRST', 8), ['ABCDEFGH', 'IJKLMNOP', 'QRST']);
      expect(wrap('', 8), isEmpty);
    });

    for (final width in [32, 48]) {
      test('a real sale fits $width characters and adds up', () {
        final saved = sell((t) => const [PaymentPart(PayMethod.cash, 10000)]);
        final r = ReceiptData.load(db, saved.id)!;
        const style = ReceiptStyle(address: 'Plot 12, Kampala Road', phone: '0772 123456', tin: '1000123456');
        final lines = layoutReceipt(r, ReceiptStyle(width: width, address: style.address, phone: style.phone, tin: style.tin));
        for (final l in lines) {
          expect(l.text.length, lessThanOrEqualTo(l.big ? width ~/ 2 : width), reason: l.text);
        }
        final text = plainText(lines, width);
        expect(text, contains('Sale W1-000001'));
        expect(text, contains('13/12/2026 10:30'));
        expect(text, contains('Served by Amina'));
        expect(text, contains('Paracetamol 500 mg'));
        expect(text, contains('2 strip x 1,000'));
        expect(text, contains('Tel 0772 123456'));
        expect(text, contains('TIN 1000123456'));
        expect(r.total, 3800); // 2,000 + 2,000 less 10 percent
        expect(text, contains('UGX 3,800'));
        expect(text, contains('Subtotal'));
        expect(RegExp(r'Discount +[−-]200').hasMatch(text), isTrue, reason: text);
        expect(text, contains('Change'));
        expect(r.change, 6200);
      });
    }

    test('mobile money shows its reference and no change', () {
      final saved = sell((t) => [PaymentPart(PayMethod.mobileMoney, t, reference: 'MP123')]);
      final text = plainText(layoutReceipt(ReceiptData.load(db, saved.id)!, const ReceiptStyle()), 48);
      expect(text, contains('Mobile money'));
      expect(text, contains('Ref MP123'));
      expect(text, isNot(contains('Change')));
    });

    test('the receipt ends with a QR code of the sale number, and can leave it out', () {
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final r = ReceiptData.load(db, saved.id)!;
      final lines = layoutReceipt(r, const ReceiptStyle());
      expect(lines.where((l) => l.qr == r.number), hasLength(1));
      expect(plainText(lines, 48), contains('[ QR code: ${r.number} ]'));
      // GS ( k, store the data: the sale number follows "1 P 0".
      final bytes = receiptBytes(lines, cut: false, drawer: false);
      expect(_has(bytes, [0x1d, 0x28, 0x6b, r.number.length + 3, 0x00, 0x31, 0x50, 0x30, ...r.number.codeUnits]), isTrue);
      expect(layoutReceipt(r, const ReceiptStyle(qr: false)).any((l) => l.qr != null), isFalse);
    });

    test('a logo is turned into black dots and printed as a raster', () {
      // 16 by 2 pixels: the left half black, the right half white, the last pixel transparent.
      final rgba = Uint8List(16 * 2 * 4);
      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < 16; x++) {
          final i = (y * 16 + x) * 4;
          final v = x < 8 ? 0 : 255;
          rgba.setAll(i, [v, v, v, x == 15 ? 0 : 255]);
        }
      }
      final logo = ReceiptLogo.fromRgba(rgba, 16, 2);
      expect((logo.width, logo.height), (16, 2));
      expect(logo.bits, [0xff, 0x00, 0xff, 0x00]);
      expect(ReceiptLogo.decode(logo.encode())!.bits, logo.bits);
      // Wide pictures shrink to 384 dots.
      expect(ReceiptLogo.fromRgba(Uint8List(1000 * 10 * 4), 1000, 10).width, 384);
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final lines = layoutReceipt(ReceiptData.load(db, saved.id)!, ReceiptStyle(logo: logo));
      expect(lines.first.logo, logo);
      expect(_has(receiptBytes(lines, cut: false, drawer: false), [0x1d, 0x76, 0x30, 0x00, 2, 0, 2, 0, 0xff, 0x00, 0xff, 0x00]), isTrue);
    });

    test('a reprint is marked COPY', () {
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final text = plainText(layoutReceipt(ReceiptData.load(db, saved.id)!, const ReceiptStyle(), copy: true), 48);
      expect(text, contains('COPY'));
    });
  });

  group('bytes', () {
    test('start with a reset, end with a cut, and open the drawer only when asked', () {
      final lines = [const PrintLine('Hello')];
      final b = receiptBytes(lines, cut: true, drawer: true);
      expect(b.sublist(0, 2), [0x1b, 0x40]);
      expect(b.sublist(b.length - 4), [0x1d, 0x56, 0x42, 0x03]);
      expect(_has(b, [0x1b, 0x70, 0x00]), isTrue);
      final plain = receiptBytes(lines, cut: false, drawer: false);
      expect(_has(plain, [0x1b, 0x70, 0x00]), isFalse);
      expect(_has(plain, [0x1d, 0x56]), isFalse);
    });

    test('letters a printer cannot show become plain ones', () {
      expect(String.fromCharCodes(EscPos.asciiOnly('2 × Café – 5 µg')), '2 x Cafe - 5 ug');
      expect(String.fromCharCodes(EscPos.asciiOnly('漢')), '?');
    });
  });

  group('print jobs', () {
    test('no printer set up: nothing is sent and the till says so', () async {
      final service = RecordingPrinterService();
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final r = await PrintJobs(db, service).sale(saved.id, drawer: true);
      expect(r.noPrinter, isTrue);
      expect(r.failed, isFalse); // not shown as a fault
      expect(r.message, 'No receipt printer set up yet');
      expect(service.sent, isEmpty);
    });

    test('a cash sale prints once with the drawer kick; copies print more, kick only once', () async {
      const PrinterSetup(mode: PrinterMode.windows, name: 'EPSON TM-T20III', copies: 2).save(db);
      final service = RecordingPrinterService();
      final saved = sell((t) => const [PaymentPart(PayMethod.cash, 5000)]);
      final r = await PrintJobs(db, service).sale(saved.id, drawer: true);
      expect(r.ok, isTrue);
      expect(service.sent, hasLength(2));
      expect(service.sent.first.$1.name, 'EPSON TM-T20III');
      expect(_has(service.sent[0].$2, [0x1b, 0x70, 0x00]), isTrue);
      expect(_has(service.sent[1].$2, [0x1b, 0x70, 0x00]), isFalse);
    });

    test('no cash taken: the drawer stays shut', () async {
      const PrinterSetup(mode: PrinterMode.network, host: '192.168.1.50').save(db);
      final service = RecordingPrinterService();
      final saved = sell((t) => [PaymentPart(PayMethod.card, t, reference: 'A1')]);
      await PrintJobs(db, service).sale(saved.id, drawer: true);
      expect(service.sent, hasLength(1));
      expect(_has(service.sent.single.$2, [0x1b, 0x70, 0x00]), isFalse);
    });

    test('receipt off but cash taken: only the drawer opens', () async {
      const PrinterSetup(mode: PrinterMode.windows, name: 'POS-80').save(db);
      final service = RecordingPrinterService();
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final r = await PrintJobs(db, service).sale(saved.id, print: false, drawer: true);
      expect(r.message, 'Drawer opened');
      expect(service.sent.single.$2.length, lessThan(16));
    });

    test('the printer\'s own error reaches the cashier', () async {
      const PrinterSetup(mode: PrinterMode.windows, name: 'POS-80').save(db);
      final service = RecordingPrinterService(failWith: 'The printer is out of paper');
      final saved = sell((t) => [PaymentPart(PayMethod.cash, t)]);
      final r = await PrintJobs(db, service).sale(saved.id);
      expect(r.failed, isTrue);
      expect(r.message, 'The printer is out of paper');
    });

    test('settings round-trip', () {
      const s = PrinterSetup(mode: PrinterMode.network, host: '10.0.0.9', port: 9101, width: 32, cut: false, copies: 3);
      s.save(db);
      final back = PrinterSetup.read(db);
      expect([back.mode, back.host, back.port, back.width, back.cut, back.copies], [PrinterMode.network, '10.0.0.9', 9101, 32, false, 3]);
    });
  });

  test('WhatsApp numbers', () {
    expect(whatsappNumber('0772 123456'), '256772123456');
    expect(whatsappNumber('+256 772 123 456'), '256772123456');
    expect(whatsappNumber('772123456'), '256772123456');
    expect(whatsappNumber('00256772123456'), '256772123456');
    expect(whatsappNumber('12'), isNull);
    expect(whatsappNumber(''), isNull);
  });
}

bool _has(List<int> bytes, List<int> part) {
  for (var i = 0; i + part.length <= bytes.length; i++) {
    var ok = true;
    for (var j = 0; j < part.length; j++) {
      if (bytes[i + j] != part[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}
