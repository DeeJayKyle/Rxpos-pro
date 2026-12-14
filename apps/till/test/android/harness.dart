// The app as the Android tests see it: the sample pharmacy with a few sales, the owner signed in, a recording printer
// and nothing that reaches the internet or the device's files.

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/device.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/print/pdf_output.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/ui/sales/insurers_page.dart' show claimOutputProvider;
import 'package:rxpos_pro/ui/sales/quiz_page.dart' show quizRandomProvider;
import 'package:rxpos_pro/ui/sales/reminders_page.dart' show linkOpenerProvider;
import 'package:rxpos_pro/ui/settings/cloud_page.dart' show dataFolderOutputProvider;
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/drug_info_page.dart' show drugInfoFetchProvider;
import 'package:rxpos_pro/ui/stock/labels_page.dart' show labelsOutputProvider;
import 'package:rxpos_pro/ui/stock/storage_page.dart' show weatherFetchProvider;
import 'package:rxpos_pro/ui/stock/supplier_returns_page.dart' show returnsOutputProvider;

import '../support/fonts.dart';

/// A phone held upright (Pixel-sized) and a landscape tablet or Android till (most countertop tills are 1280 × 800).
const phone = Size(412, 915);
const tablet = Size(1280, 800);

/// Other sizes every page must fit: a small, cheap phone; a 10-inch tablet held upright; a 7-inch tablet held sideways.
const smallPhone = Size(360, 740);
const uprightTablet = Size(800, 1280);
const smallTablet = Size(1024, 600);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class AndroidApp {
  AndroidApp(this.db, this.container, this.printer);
  final AppDatabase db;
  final ProviderContainer container;
  final RecordingPrinterService printer;

  void open(String page) => container.read(pageProvider.notifier).open(page);
}

/// Starts the app at [size] (logical pixels) as the Android version, with the owner signed in.
Future<AndroidApp> startAndroid(WidgetTester tester, Size size, {double pixelRatio = 2}) async {
  await loadFonts();
  debugDeviceKind = DeviceKind.android;
  addTearDown(() => debugDeviceKind = null);
  debugDisableShadows = false;
  addTearDown(() => debugDisableShadows = true);
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);

  final now = DateTime(2026, 12, 13, 10, 42);
  final backupDir = Directory.systemTemp.createTempSync('rxpos-android');
  addTearDown(() => backupDir.deleteSync(recursive: true));
  final db = AppDatabase.memory();
  SampleData.install(db, now: now);
  addTearDown(db.close);
  Shifts(db).start(SampleData.firstSession(db), float: 50000, now: DateTime(2026, 12, 13, 8, 2));
  const PrinterSetup(mode: PrinterMode.bluetooth, name: '00:11:22:33:44:55', label: 'InnerPrinter').save(db);
  final printer = RecordingPrinterService(printers: const [
    InstalledPrinter('InnerPrinter', id: '00:11:22:33:44:55', likely: true, mode: PrinterMode.bluetooth),
    InstalledPrinter('XP-58 Thermal', id: '0483:5743', likely: true, mode: PrinterMode.usb),
  ]);
  final catalog = Catalog(db);
  final session = SampleData.firstSession(db);
  for (final name in ['Paracetamol 500 mg', 'Amoxicillin 500 mg', 'Cetirizine 10 mg']) {
    final cart = const Cart().add(catalog.search(name, dayOf(now)).firstWhere((h) => h.name == name), 2);
    Sales(db).complete(
        cart: cart,
        tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
        session: session,
        settings: const Settings(),
        now: now);
  }

  await tester.pumpWidget(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(printer),
      backupFolderProvider.overrideWithValue(backupDir),
      drugInfoFetchProvider.overrideWithValue((_) async => '{"results": []}'),
      weatherFetchProvider.overrideWithValue((_) async => throw const SocketException('offline in tests')),
      linkOpenerProvider.overrideWithValue((_) async => true),
      quizRandomProvider.overrideWithValue(Random(5)),
      pdfOutputProvider.overrideWithValue((folder, name, _) async => 'files/RxPos Pro $folder/$name'),
      returnsOutputProvider.overrideWithValue((name, _) async => 'files/RxPos Pro/$name'),
      claimOutputProvider.overrideWithValue((name, _) async => 'files/RxPos Pro claims/$name'),
      labelsOutputProvider.overrideWithValue((_, _) async => 'files/RxPos Pro labels/labels.pdf'),
      dataFolderOutputProvider.overrideWithValue((folder, _) async => 'files/RxPos Pro exports/$folder'),
    ],
    child: const RxPosApp(),
  ));
  await settle(tester);
  final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
  final owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String;
  container.read(sessionProvider.notifier).switchTo(owner);
  await settle(tester);
  return AndroidApp(db, container, printer);
}
