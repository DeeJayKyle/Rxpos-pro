// The Android side of printing: which ways a device can print, and what the Dart code asks of the Kotlin part.

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/device.dart';
import 'package:rxpos_pro/print/printer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rxpos/printer');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    debugDeviceKind = DeviceKind.android;
  });
  tearDown(() {
    debugDeviceKind = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  void answer(Object? Function(MethodCall) reply) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final r = reply(call);
        if (r is PlatformException) throw r;
        return r;
      });

  test('Android offers Bluetooth, USB and network printers; Windows its own printers and network', () {
    expect(PrinterMode.choices, [PrinterMode.none, PrinterMode.bluetooth, PrinterMode.usb, PrinterMode.network]);
    debugDeviceKind = DeviceKind.windows;
    expect(PrinterMode.choices, [PrinterMode.none, PrinterMode.windows, PrinterMode.network]);
  });

  test('a Bluetooth or USB printer is kept by its id and shown by its name', () {
    const s = PrinterSetup(mode: PrinterMode.bluetooth, name: '00:11:22:33:44:55', label: 'InnerPrinter');
    expect(s.ready, isTrue);
    expect(s.where, 'InnerPrinter');
    expect(const PrinterSetup(mode: PrinterMode.usb, name: '0483:5743').where, '0483:5743');
    expect(const PrinterSetup(mode: PrinterMode.bluetooth).ready, isFalse);
    expect(PrinterMode.of('usb'), PrinterMode.usb);
  });

  test('the list joins paired Bluetooth printers and USB printers, each with its id', () async {
    answer((call) => switch (call.arguments['kind']) {
          'bluetooth' => [
              {'id': '00:11:22:33:44:55', 'name': 'InnerPrinter', 'likely': true, 'isDefault': false},
              {'id': 'AA:BB:CC:DD:EE:FF', 'name': 'Headphones', 'likely': false, 'isDefault': false},
            ],
          'usb' => [
              {'id': '0483:5743', 'name': 'XP-58', 'likely': true, 'isDefault': false},
            ],
          _ => <Object?>[],
        });
    final list = await ChannelPrinterService().installed();
    expect([for (final p in list) (p.mode, p.id, p.name, p.likely)], [
      (PrinterMode.bluetooth, '00:11:22:33:44:55', 'InnerPrinter', true),
      (PrinterMode.bluetooth, 'AA:BB:CC:DD:EE:FF', 'Headphones', false),
      (PrinterMode.usb, '0483:5743', 'XP-58', true),
    ]);
  });

  test('Bluetooth turned off or not allowed is said in words; USB printers are still listed', () async {
    answer((call) => call.arguments['kind'] == 'bluetooth'
        ? PlatformException(code: 'print', message: 'Bluetooth is off. Turn it on, then look again.')
        : [
            {'id': '0483:5743', 'name': 'XP-58', 'likely': true},
          ]);
    expect(() => ChannelPrinterService().installed(),
        throwsA(isA<PrintFailed>().having((e) => e.message, 'message', 'Bluetooth is off. Turn it on, then look again.')));
  });

  test('a page that opens looks quietly; only a tap may make Android ask for Bluetooth', () async {
    answer((_) => <Object?>[]);
    await ChannelPrinterService().installed(ask: false);
    expect(calls.firstWhere((c) => c.arguments['kind'] == 'bluetooth').arguments['ask'], isFalse);
    calls.clear();
    await ChannelPrinterService().installed();
    expect(calls.firstWhere((c) => c.arguments['kind'] == 'bluetooth').arguments['ask'], isTrue);
  });

  test('a receipt goes to the printer by its id, with the bytes as they are', () async {
    answer((_) => null);
    final bytes = Uint8List.fromList([0x1b, 0x40, 0x41, 0x0a, 0x1b, 0x70, 0, 25, 250]);
    await ChannelPrinterService().send(const PrinterSetup(mode: PrinterMode.bluetooth, name: '00:11:22:33:44:55', label: 'InnerPrinter'), bytes);
    expect(calls.single.method, 'print');
    expect(calls.single.arguments['mode'], 'bluetooth');
    expect(calls.single.arguments['printer'], '00:11:22:33:44:55');
    expect(calls.single.arguments['data'], bytes);
  });

  test('what the Android part says went wrong reaches the cashier', () async {
    answer((_) => PlatformException(code: 'print', message: 'The Bluetooth printer did not answer. Is it switched on and close by?'));
    expect(
        () => ChannelPrinterService().send(const PrinterSetup(mode: PrinterMode.bluetooth, name: '00:11:22:33:44:55'), Uint8List(1)),
        throwsA(isA<PrintFailed>().having((e) => e.message, 'message', contains('did not answer'))));
  });
}
