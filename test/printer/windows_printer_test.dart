// Receipt printing on a Windows till (lib/core/printer/receipt_printer.dart, windows/runner/receipt_printer.cpp): the
// choice of a Windows printer is kept by its name, and a print without one asks the cashier to choose it.
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/printer/receipt_printer.dart';

void main() {
  test('a Windows printer is named by the printer chosen', () {
    const p = PrinterSettings(mode: 'windows', name: 'POS-80 Receipt');
    expect(p.direct, isTrue);
    expect(p.label, 'POS-80 Receipt');
    final back = PrinterSettings.parse(p.encode());
    expect(back.name, 'POS-80 Receipt');
  });

  test('printing to a Windows printer that was never chosen asks for it', () async {
    final printer = ReceiptPrinter();
    await expectLater(
      printer.testPrint(const PrinterSettings(mode: 'windows')),
      throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains('Choose the receipt printer'))),
    );
  });

  test('only a Windows computer lists Windows printers', () async {
    // these tests run on Linux: no list, and no call to the Windows side
    expect(await ReceiptPrinter().list('windows'), isEmpty);
  });
}
