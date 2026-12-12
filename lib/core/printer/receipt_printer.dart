// The receipt printer on this till (This device → Receipt printer): print straight to a thermal printer in ESC/POS
// and open the cash drawer, or use the print dialog as before. Which printer is a setting of this device only, kept
// with the device's other values (never synced). Same choices as the React app's src/printer.ts:
//   Android: a Bluetooth printer paired in Android settings, a USB printer (OTG), or a network printer (IP, port 9100).
//   Windows: a printer installed in Windows (a USB receipt printer with its driver: the bytes go through it raw), or a
//   network printer (IP, port 9100).
//   Elsewhere: the print dialog.
// If a direct print fails, the print dialog opens instead, so a receipt is never lost.
// The Android side is android/app/src/main/kotlin/io/github/rxpos/rxpos/ReceiptPrinter.kt, the Windows side
// windows/runner/receipt_printer.cpp.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/device_settings.dart';
import '../entities/sale.dart';
import '../entities/settings.dart';
import '../platform.dart';
import 'escpos.dart';

/// The device key the printer choice is kept under (Settings → This device).
const printerKey = 'printer';

/// How this device reaches its receipt printer.
class PrinterSettings {
  const PrinterSettings({
    this.mode = 'dialog',
    this.host = '',
    this.port = 9100,
    this.address = '',
    this.usb = '',
    this.name = '',
    this.paper = 0,
    this.kick = true,
    this.kickPin = 2,
    this.cut = true,
  });

  /// 'dialog' | 'bluetooth' | 'usb' | 'network' (Android) | 'windows' | 'network' (Windows)
  final String mode;
  final String host;
  final int port;
  /// the Bluetooth printer's address
  final String address;
  /// the USB printer as vendor:product
  final String usb;
  /// the chosen printer's name, as shown (on Windows, also the Windows printer to print to)
  final String name;
  /// 58 or 80 (mm); 0 = the pharmacy's paper width setting, or 80
  final int paper;
  /// open the cash drawer after a cash sale
  final bool kick;
  final int kickPin;
  final bool cut;

  bool get direct => mode != 'dialog';

  static PrinterSettings parse(String? json) {
    if (json == null || json.isEmpty) return const PrinterSettings();
    try {
      final m = jsonDecode(json) as Map<String, Object?>;
      int i(Object? v, int d) => v is num ? v.toInt() : int.tryParse('$v') ?? d;
      final p = PrinterSettings(
        mode: '${m['mode'] ?? 'dialog'}',
        host: '${m['host'] ?? ''}',
        port: i(m['port'], 9100),
        address: '${m['address'] ?? ''}',
        usb: '${m['usb'] ?? ''}',
        name: '${m['name'] ?? ''}',
        paper: i(m['paper'], 0),
        kick: m['kick'] != false,
        kickPin: i(m['kickPin'], 2) == 5 ? 5 : 2,
        cut: m['cut'] != false,
      );
      // e.g. a choice made on another kind of device
      return printerModes().any((x) => x.$1 == p.mode) ? p : p.copyWith(mode: 'dialog');
    } catch (_) {
      return const PrinterSettings();
    }
  }

  String encode() => jsonEncode({
        'mode': mode, 'host': host, 'port': port, 'address': address, 'usb': usb, 'name': name, 'paper': paper, //
        'kick': kick, 'kickPin': kickPin, 'cut': cut,
      });

  PrinterSettings copyWith({String? mode, String? host, int? port, String? address, String? usb, String? name, int? paper, bool? kick, int? kickPin, bool? cut}) =>
      PrinterSettings(
        mode: mode ?? this.mode,
        host: host ?? this.host,
        port: port ?? this.port,
        address: address ?? this.address,
        usb: usb ?? this.usb,
        name: name ?? this.name,
        paper: paper ?? this.paper,
        kick: kick ?? this.kick,
        kickPin: kickPin ?? this.kickPin,
        cut: cut ?? this.cut,
      );

  /// The paper width to print for: this device's choice, else the pharmacy's setting, else 80 mm.
  int paperFor(PharmacySettings? st) {
    if (paper == 58 || paper == 80) return paper;
    final s = st?.raw['paperWidth'];
    final n = s is num ? s.toInt() : int.tryParse('${s ?? ''}') ?? 80;
    return n == 58 ? 58 : n == 210 ? 210 : 80;
  }

  /// What the test page names the printer by.
  String get label => switch (mode) {
        'network' => '$host:$port',
        'bluetooth' => name.isNotEmpty ? name : address,
        'usb' => name.isNotEmpty ? name : (usb.isNotEmpty ? usb : 'USB'),
        'windows' => name,
        _ => '',
      };
}

/// The ways this device can reach a printer, in the order shown.
List<(String, String)> printerModes() => [
      ('dialog', 'Print dialog'),
      if (onAndroid) ...[('bluetooth', 'Bluetooth printer'), ('usb', 'USB printer'), ('network', 'Network printer (IP address)')],
      if (onWindows) ...[('windows', 'Receipt printer installed in Windows (USB)'), ('network', 'Network printer (IP address)')],
    ];

/// A printer the device can see: [id] is the Bluetooth address, the USB vendor:product or the Windows printer's name.
typedef FoundPrinter = ({String id, String name, bool likely});

/// The direct printing bridge. Tests swap it for a fake.
class ReceiptPrinter {
  ReceiptPrinter([MethodChannel? channel]) : _ch = channel ?? const MethodChannel('rxpos/printer');
  final MethodChannel _ch;

  /// Printers this device can see for [mode] ('bluetooth' / 'usb' on Android, 'windows' on Windows).
  Future<List<FoundPrinter>> list(String mode) async {
    final can = onAndroid ? mode == 'bluetooth' || mode == 'usb' : onWindows && mode == 'windows';
    if (!can) return const [];
    try {
      final r = await _ch.invokeListMethod<Map<Object?, Object?>>('list', {'kind': mode}) ?? const [];
      return [for (final p in r) (id: '${p['id'] ?? ''}', name: '${p['name'] ?? ''}', likely: p['likely'] == true)];
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'The printer list could not be read');
    }
  }

  /// Send ESC/POS bytes to this device's printer. Throws [PrinterException] with a message a cashier can act on.
  Future<void> send(Uint8List bytes, PrinterSettings p) async {
    switch (p.mode) {
      case 'network' when p.host.isEmpty:
        throw const PrinterException("Set the printer's IP address in This device → Receipt printer");
      case 'bluetooth' when p.address.isEmpty:
        throw const PrinterException('Choose the Bluetooth printer in This device → Receipt printer');
      case 'windows' when p.name.isEmpty:
        throw const PrinterException('Choose the receipt printer in This device → Receipt printer');
      case 'dialog':
        throw const PrinterException('This device prints with the print dialog');
    }
    if (!onAndroid && !onWindows) throw const PrinterException("This device can't print directly yet: use the print dialog");
    try {
      await _ch.invokeMethod<void>('print', {
        'mode': p.mode,
        'host': p.host,
        'port': p.port,
        'address': p.address,
        'usb': p.usb,
        'printer': p.name,
        'data': bytes,
      });
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'The printer did not answer');
    } on MissingPluginException {
      throw const PrinterException("This device can't print directly yet: use the print dialog");
    }
  }

  /// Print a receipt straight to the printer. Returns false when this device uses the print dialog (or the paper is
  /// A4), so the caller opens the dialog. A failed direct print throws, and the caller falls back to the dialog.
  Future<bool> printReceipt(Sale sale, PharmacySettings st, PrinterSettings p, {String branchName = ''}) async {
    final paper = p.paperFor(st);
    if (!p.direct || paper == 210) return false;
    final cash = sale.payment == 'Cash' && sale.raw['training'] != true;
    await send(receiptBytes(sale, st, branchName: branchName, paper: paper, kick: cash && p.kick ? p.kickPin : null, cut: p.cut), p);
    return true;
  }

  /// Open the cash drawer only: when the setting is on, or always for the button on This device. Quietly does
  /// nothing with the print dialog, which can't reach a drawer.
  Future<bool> openDrawer(PrinterSettings p, {bool always = false}) async {
    if (!p.direct || (!always && !p.kick)) return false;
    await send(Uint8List.fromList(drawerKick(p.kickPin)), p);
    return true;
  }

  /// The test print, from This device: proves the connection, the paper width and (if asked) the drawer.
  Future<void> testPrint(PrinterSettings p, {PharmacySettings? st, bool withDrawer = false}) {
    final paper = p.paperFor(st);
    return send(testPageBytes(paper: paper == 210 ? 80 : paper, detail: '${p.label} - ${DateTime.now().toString().split('.').first}', kick: withDrawer ? p.kickPin : null), p);
  }
}

class PrinterException implements Exception {
  const PrinterException(this.message);
  final String message;
  @override
  String toString() => message;
}

final receiptPrinterProvider = Provider<ReceiptPrinter>((_) => ReceiptPrinter());

/// This device's printer choice (Settings → This device → Receipt printer).
final printerSettingsProvider = Provider<PrinterSettings>((ref) => PrinterSettings.parse(ref.watch(deviceValueProvider(printerKey)).value));
