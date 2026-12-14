import 'dart:async';

import 'package:flutter/services.dart';

import '../core/device.dart';
import '../data/database.dart';

/// How this PC or Android device reaches its receipt printer. Cash drawers plug into the printer, so they come along
/// with it. Windows uses its own printers; Android reaches printers over Bluetooth (most Android tills' built-in
/// printer is one) or a USB cable. Both can print to a network printer.
enum PrinterMode {
  none('none', 'No printer'),
  windows('windows', 'Windows printer'),
  bluetooth('bluetooth', 'Bluetooth printer'),
  usb('usb', 'USB printer'),
  network('network', 'Network printer');

  const PrinterMode(this.code, this.label);
  final String code;
  final String label;

  static PrinterMode of(Object? code) => values.firstWhere((m) => m.code == code, orElse: () => none);

  /// The ways this kind of device can print.
  static List<PrinterMode> get choices =>
      onAndroid ? const [none, bluetooth, usb, network] : const [none, windows, network];

  /// A printer this device picks from a list (not typed in like a network printer's address).
  bool get listed => this == windows || this == bluetooth || this == usb;
}

class PrinterSetup {
  const PrinterSetup({
    this.mode = PrinterMode.none,
    this.name = '',
    this.host = '',
    this.port = 9100,
    this.width = 48,
    this.cut = true,
    this.copies = 1,
    this.drawerPin = 2,
    this.label = '',
  });

  final PrinterMode mode;

  /// Which printer: its name in Windows, a Bluetooth printer's address, or a USB printer's maker and model numbers.
  final String name;

  /// What to call it where [name] is only numbers (Bluetooth and USB printers): the printer's own name.
  final String label;
  final String host;
  final int port;
  final int width;
  final bool cut;
  final int copies;

  /// The pin the cash drawer is wired to in the printer's drawer port: 2 on most drawers, 5 on some.
  final int drawerPin;

  bool get ready => switch (mode) {
        PrinterMode.none => false,
        PrinterMode.windows || PrinterMode.bluetooth || PrinterMode.usb => name.isNotEmpty,
        PrinterMode.network => host.isNotEmpty,
      };

  String get where => switch (mode) {
        PrinterMode.none => 'No printer',
        PrinterMode.windows => name,
        PrinterMode.bluetooth || PrinterMode.usb => label.isEmpty ? name : label,
        PrinterMode.network => '$host:$port',
      };

  factory PrinterSetup.read(AppDatabase db) {
    const d = PrinterSetup();
    final width = db.setting('printer.width');
    final port = db.setting('printer.port');
    final copies = db.setting('printer.copies');
    final cut = db.setting('printer.cut');
    final pin = db.setting('printer.drawer_pin');
    return PrinterSetup(
      mode: PrinterMode.of(db.setting('printer.mode')),
      name: (db.setting('printer.name') as String?) ?? '',
      label: (db.setting('printer.label') as String?) ?? '',
      host: (db.setting('printer.host') as String?) ?? '',
      port: port is int && port > 0 && port < 65536 ? port : d.port,
      width: width == 32 ? 32 : d.width,
      cut: cut is bool ? cut : d.cut,
      copies: copies is int ? copies.clamp(1, 3) : d.copies,
      drawerPin: pin == 5 ? 5 : 2,
    );
  }

  void save(AppDatabase db) {
    db.setSetting('printer.mode', mode.code);
    db.setSetting('printer.name', name);
    db.setSetting('printer.label', label);
    db.setSetting('printer.host', host);
    db.setSetting('printer.port', port);
    db.setSetting('printer.width', width);
    db.setSetting('printer.cut', cut);
    db.setSetting('printer.copies', copies);
    db.setSetting('printer.drawer_pin', drawerPin);
  }

  PrinterSetup copyWith(
          {PrinterMode? mode, String? name, String? label, String? host, int? port, int? width, bool? cut, int? copies, int? drawerPin}) =>
      PrinterSetup(
        mode: mode ?? this.mode,
        name: name ?? this.name,
        label: label ?? this.label,
        host: host ?? this.host,
        port: port ?? this.port,
        width: width ?? this.width,
        cut: cut ?? this.cut,
        copies: copies ?? this.copies,
        drawerPin: drawerPin ?? this.drawerPin,
      );
}

class InstalledPrinter {
  const InstalledPrinter(this.name, {this.likely = false, this.isDefault = false, String? id, this.mode = PrinterMode.windows})
      : id = id ?? name;
  final String name;
  final bool likely; // its name looks like a receipt printer
  final bool isDefault;

  /// What is kept to reach it again: the name in Windows, the address of a Bluetooth printer, maker:model on USB.
  final String id;
  final PrinterMode mode;
}

class PrintFailed implements Exception {
  PrintFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sends bytes to the printer. The Windows app does the sending in C++ (windows/runner/receipt_printer.cpp), the
/// Android app in Kotlin (android/app/src/main/kotlin/.../ReceiptPrinters.kt).
abstract class PrinterService {
  /// The printers this device can use: Windows' printers, or on Android the paired Bluetooth printers and the USB
  /// printers plugged in. Throws [PrintFailed] when it cannot look (Bluetooth off or not allowed). With [ask] false
  /// Android is not asked for Bluetooth: a page that opens looks quietly, a tap on Look for printers may ask.
  Future<List<InstalledPrinter>> installed({bool ask = true});
  Future<void> send(PrinterSetup setup, Uint8List bytes);
}

class ChannelPrinterService implements PrinterService {
  static const _channel = MethodChannel('rxpos/printer');

  @override
  Future<List<InstalledPrinter>> installed({bool ask = true}) async {
    if (!onAndroid) return _list(PrinterMode.windows);
    // A USB list needs no permission; Bluetooth may be off or not allowed, and then says so.
    final usb = await _list(PrinterMode.usb).catchError((Object _) => const <InstalledPrinter>[]);
    final bluetooth = await _list(PrinterMode.bluetooth, ask: ask);
    return [...bluetooth, ...usb];
  }

  Future<List<InstalledPrinter>> _list(PrinterMode kind, {bool ask = true}) async {
    try {
      final list = await _channel.invokeListMethod<Object?>('list', {'kind': kind.code, 'ask': ask}) ?? const [];
      return [
        for (final p in list)
          if (p is Map)
            InstalledPrinter('${p['name'] ?? p['id'] ?? ''}',
                id: p['id'] is String ? p['id'] as String : null,
                likely: p['likely'] == true,
                isDefault: p['isDefault'] == true,
                mode: kind),
      ].where((p) => p.name.isNotEmpty).toList();
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      throw PrintFailed(e.message ?? 'Could not look for printers');
    }
  }

  @override
  Future<void> send(PrinterSetup setup, Uint8List bytes) async {
    if (!setup.ready) throw PrintFailed('No receipt printer set up yet');
    try {
      await _channel.invokeMethod<void>('print', {
        'mode': setup.mode.code,
        'printer': setup.name,
        'host': setup.host,
        'port': setup.port,
        'data': bytes,
      }).timeout(const Duration(seconds: 20));
    } on PlatformException catch (e) {
      throw PrintFailed(e.message ?? 'The printer did not answer');
    } on MissingPluginException {
      throw PrintFailed(onAndroid ? 'Printing is not ready on this device' : 'Printing works in the Windows app');
    } on TimeoutException {
      throw PrintFailed('The printer did not answer within 20 seconds');
    }
  }
}

/// Keeps what would have been printed, for tests and for PCs with no printer.
class RecordingPrinterService implements PrinterService {
  RecordingPrinterService({this.printers = const [], this.failWith});
  final List<InstalledPrinter> printers;
  String? failWith;
  final sent = <(PrinterSetup, Uint8List)>[];

  @override
  Future<List<InstalledPrinter>> installed({bool ask = true}) async => printers;

  @override
  Future<void> send(PrinterSetup setup, Uint8List bytes) async {
    if (!setup.ready) throw PrintFailed('No receipt printer set up yet');
    if (failWith != null) throw PrintFailed(failWith!);
    sent.add((setup, bytes));
  }
}
