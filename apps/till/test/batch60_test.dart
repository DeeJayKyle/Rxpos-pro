import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/scan/barcode_read.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/camera_scan.dart';

import 'support/fonts.dart';

/// A barcode drawn as the camera would see it: on white, with a quiet margin, saved as a JPG.
img.Image drawn(Barcode code, String data, {double width = 600, double height = 220, bool upright = false}) {
  final pic = img.Image(width: width.toInt() + 80, height: height.toInt() + 80);
  img.fill(pic, color: img.ColorRgb8(255, 255, 255));
  for (final e in code.make(data, width: width, height: height, drawText: false)) {
    if (e is BarcodeBar && e.black) {
      img.fillRect(pic, x1: (e.left + 40).round(), y1: (e.top + 40).round(), x2: (e.left + e.width + 40).round() - 1,
          y2: (e.top + e.height + 40).round() - 1, color: img.ColorRgb8(0, 0, 0));
    }
  }
  return upright ? img.copyRotate(pic, angle: 90) : pic;
}

void main() {
  test('reads the barcodes on packs from a camera photo: EAN-13, EAN-8, Code 128, QR, a GS1 DataMatrix', () {
    String? read(img.Image p) => readBarcode(img.encodeJpg(p, quality: 85));
    expect(read(drawn(Barcode.ean13(), '6009880450015')), '6009880450015');
    expect(read(drawn(Barcode.ean8(), '96385074')), '96385074');
    expect(read(drawn(Barcode.code128(), 'SLIP-4821'))!, 'SLIP-4821');
    expect(read(drawn(Barcode.qrCode(), 'https://example.test/r/1', width: 300, height: 300)), 'https://example.test/r/1');
    // A pack's 2D code: product number (01), expiry (17), batch (10).
    expect(read(drawn(Barcode.dataMatrix(), '01060098804500151728063010B2207', width: 260, height: 260)),
        '01060098804500151728063010B2207');
    expect(read(drawn(Barcode.ean13(), '6009880450015', upright: true)), '6009880450015', reason: 'a pack held upright');
    expect(read(img.fill(img.Image(width: 400, height: 300), color: img.ColorRgb8(240, 240, 240))), isNull);
    expect(readBarcode(Uint8List(0)), isNull, reason: 'not a picture');
  });

  testWidgets('the camera button reads a pack at the till, in Inventory and in Add Stock', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 15, 9);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final para = db.select("SELECT name, barcode FROM product WHERE barcode IS NOT NULL AND barcode <> '' ORDER BY name LIMIT 1").single;
    final code = para['barcode']! as String, name = para['name']! as String;
    var asked = 0;
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      cameraScanOnProvider.overrideWithValue(true),
      cameraScannerProvider.overrideWithValue((_) async {
        asked++;
        return code;
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('sell.till');
    await settle();
    await tester.tap(find.byKey(const Key('camera-scan')));
    await settle();
    expect(asked, 1);
    expect(c.read(cartProvider).lines.map((l) => l.name), [name], reason: 'added as if scanned at the till');

    c.read(pageProvider.notifier).open('stock.medicines');
    await settle();
    await tester.tap(find.byKey(const Key('camera-scan')));
    await settle();
    expect(find.widgetWithText(TextField, code), findsOneWidget, reason: 'the search holds the code');
    expect(find.text(name), findsWidgets);

    c.read(pageProvider.notifier).open('stock.receive');
    await settle();
    await tester.tap(find.byKey(const Key('camera-scan')));
    await settle();
    expect(find.text('$name added'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
