import '../data/database.dart';
import '../data/sales.dart' show HeldSale;
import '../data/shifts.dart';
import 'printer.dart';
import 'receipt.dart';

/// What happened when the till tried to print or open the drawer, shown on the sale-done screen.
class PrintOutcome {
  const PrintOutcome._(this.ok, this.message, {this.noPrinter = false});
  const PrintOutcome.done(String message) : this._(true, message);
  const PrintOutcome.failed(String message) : this._(false, message);
  const PrintOutcome.skipped(String message) : this._(true, message);

  /// Not a fault: this PC simply has no receipt printer yet.
  static const none = PrintOutcome._(false, 'No receipt printer set up yet', noPrinter: true);

  final bool ok;
  final String message;
  final bool noPrinter;

  bool get failed => !ok && !noPrinter;
}

/// Receipts, reprints, test pages and the cash drawer, all through one printer setup.
class PrintJobs {
  PrintJobs(this.db, this.service);
  final AppDatabase db;
  final PrinterService service;

  PrinterSetup get setup => PrinterSetup.read(db);

  /// Prints a saved sale. The drawer opens with it when [drawer] is true and the sale took cash.
  Future<PrintOutcome> sale(String saleId, {bool copy = false, bool print = true, bool drawer = false}) async {
    final s = setup;
    final r = ReceiptData.load(db, saleId);
    if (r == null) return const PrintOutcome.failed('That sale was not found');
    final cash = r.payments.any((p) => p.method.code == 'cash');
    final kick = drawer && cash;
    if (!print && !kick) return const PrintOutcome.skipped('Receipt not printed');
    if (!s.ready) return PrintOutcome.none;
    try {
      if (print) {
        final lines = layoutReceipt(r, readReceiptStyle(db, width: s.width), copy: copy);
        for (var i = 0; i < (copy ? 1 : s.copies); i++) {
          await service.send(s, receiptBytes(lines, cut: s.cut, drawer: kick && i == 0, pin: s.drawerPin));
        }
        return PrintOutcome.done('Receipt printed on ${s.where}'); // the drawer has its own line on the screen
      }
      await service.send(s, drawerOnlyBytes(pin: s.drawerPin));
      return const PrintOutcome.done('Drawer opened');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  /// Prints a return's credit note. The drawer opens with it when [drawer] is true and cash goes back.
  Future<PrintOutcome> creditNote(String returnId, {bool copy = false, bool print = true, bool drawer = false}) async {
    final s = setup;
    final r = CreditNoteData.load(db, returnId);
    if (r == null) return const PrintOutcome.failed('That return was not found');
    final kick = drawer && !copy && r.refunds.any((p) => p.$1.code == 'cash');
    if (!print && !kick) return const PrintOutcome.skipped('Credit note not printed');
    if (!s.ready) return PrintOutcome.none;
    try {
      if (print) {
        await service.send(s, receiptBytes(layoutCreditNote(r, readReceiptStyle(db, width: s.width), copy: copy), cut: s.cut, drawer: kick, pin: s.drawerPin));
        return PrintOutcome.done(kick ? 'Credit note printed and drawer opened' : 'Credit note printed');
      }
      await service.send(s, drawerOnlyBytes(pin: s.drawerPin));
      return const PrintOutcome.done('Drawer opened');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  /// Prints a practice sale's receipt, marked "TRAINING - NOT A SALE". The drawer never opens for practice.
  Future<PrintOutcome> practice(ReceiptData r, {bool copy = false}) async {
    final s = setup;
    if (!s.ready) return PrintOutcome.none;
    try {
      await service.send(s, receiptBytes(layoutReceipt(r, readReceiptStyle(db, width: s.width), copy: copy), cut: s.cut, drawer: false));
      return PrintOutcome.done('Practice receipt printed on ${s.where}');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  Future<PrintOutcome> quote(String quoteId) async {
    final s = setup;
    if (!s.ready) return PrintOutcome.none;
    final lines = layoutQuote(db, quoteId, readReceiptStyle(db, width: s.width));
    if (lines == null) return const PrintOutcome.failed('That quotation was not found');
    try {
      await service.send(s, receiptBytes(lines, cut: s.cut, drawer: false));
      return const PrintOutcome.done('Quotation printed');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  Future<PrintOutcome> shiftReport(String shiftId, {bool money = true}) async {
    final s = setup;
    if (!s.ready) return PrintOutcome.none;
    final lines = layoutShiftReport(db, shiftId, readReceiptStyle(db, width: s.width), money: money);
    if (lines == null) return const PrintOutcome.failed('That shift was not found');
    try {
      await service.send(s, receiptBytes(lines, cut: s.cut, drawer: false));
      return const PrintOutcome.done('Shift report printed');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  Future<PrintOutcome> dayReport(DayState d) async {
    final s = setup;
    if (!s.ready) return PrintOutcome.none;
    try {
      await service.send(s, receiptBytes(layoutDayReport(db, d, readReceiptStyle(db, width: s.width)), cut: s.cut, drawer: false));
      return const PrintOutcome.done('Day report printed');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  /// Prints a held sale's slip, with its code as text and as a QR code to scan at another till.
  Future<PrintOutcome> slip(HeldSale h) async {
    final s = setup;
    if (!s.ready) return PrintOutcome.none;
    final pharmacy = db.select('SELECT pharmacy FROM branch LIMIT 1').firstOrNull?['pharmacy'] as String? ?? 'RxPos Pro';
    final list = h.cart.priceList;
    final lines = layoutSlip(
        pharmacy: pharmacy, code: h.slip, at: h.at, by: h.by, total: h.cart.figures.total, width: s.width,
        lines: [for (final l in h.cart.lines) ('${l.name} (${l.unit})', l.qty, l.qty * l.price(list))]);
    try {
      await service.send(s, receiptBytes(lines, cut: s.cut, drawer: false));
      return PrintOutcome.done('Slip ${h.slip} printed');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  Future<PrintOutcome> drawer() async {
    final s = setup;
    if (!s.ready) return const PrintOutcome.failed('The drawer opens through the receipt printer, which is not set up yet');
    try {
      await service.send(s, drawerOnlyBytes(pin: s.drawerPin));
      return const PrintOutcome.done('Drawer opened');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }

  Future<PrintOutcome> test(PrinterSetup s) async {
    if (!s.ready) return const PrintOutcome.failed('Choose a printer first');
    try {
      await service.send(s, testPageBytes(s.where, s.width, cut: s.cut));
      return PrintOutcome.done('Test page sent to ${s.where}');
    } on PrintFailed catch (e) {
      return PrintOutcome.failed(e.message);
    }
  }
}
