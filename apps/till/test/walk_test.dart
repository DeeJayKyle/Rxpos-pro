// Walks through every page and presses every button on it, one at a time on a fresh copy of the page: nothing may
// throw, overflow or leave a box that will not close. Each box a button opens is saved as a picture in test/walk/,
// so the dialogs can be looked at too. Like the screen pictures, the pictures never fail the test.

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/print/pdf_output.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/sales/insurers_page.dart' show claimOutputProvider;
import 'package:rxpos_pro/ui/stock/labels_page.dart' show labelsOutputProvider;
import 'package:rxpos_pro/ui/stock/supplier_returns_page.dart' show returnsOutputProvider;
import 'package:rxpos_pro/ui/sales/quiz_page.dart' show quizRandomProvider;
import 'package:rxpos_pro/ui/sales/reminders_page.dart' show linkOpenerProvider;
import 'package:rxpos_pro/ui/settings/cloud_page.dart' show dataFolderOutputProvider;
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/drug_info_page.dart' show drugInfoFetchProvider;
import 'package:rxpos_pro/ui/stock/storage_page.dart' show weatherFetchProvider;

import 'support/fonts.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Buttons that would end the walk rather than test a page (locking, signing out), or that open Windows' own file box.
const _skip = ['Lock', 'Sign out', 'Stop training', 'Choose a CSV file', 'Show a test', 'Load the statement', 'Go live'];

/// What a button says: its text, else its tooltip, else its icon.
String _label(WidgetTester tester, Element e) {
  for (final t in find.descendant(of: find.byElementPredicate((x) => x == e), matching: find.byType(Text)).evaluate()) {
    final s = (t.widget as Text).data ?? (t.widget as Text).textSpan?.toPlainText() ?? '';
    if (s.trim().isNotEmpty) return s.trim();
  }
  final w = e.widget;
  if (w is IconButton && w.tooltip != null) return w.tooltip!;
  final tip = e.findAncestorWidgetOfExactType<Tooltip>();
  if (tip?.message != null) return tip!.message!;
  if (w is IconButton && w.icon is Icon) return 'icon ${(w.icon as Icon).icon?.codePoint.toRadixString(16)}';
  return w.runtimeType.toString();
}

bool _enabled(Widget w) => switch (w) {
      ButtonStyleButton b => b.onPressed != null,
      IconButton b => b.onPressed != null,
      PopupMenuButton<dynamic> b => b.enabled,
      _ => false,
    };

/// Tap targets that are not Material buttons: table rows, the till's own buttons, chips and cards. The ink inside a
/// Material button is left out, since the button itself is pressed already.
bool _tappable(Element e) {
  final w = e.widget;
  if (w is! InkWell || (w.onTap == null && w.onDoubleTap == null)) return false;
  var inButton = false;
  e.visitAncestorElements((a) {
    final aw = a.widget;
    if (aw is ButtonStyleButton || aw is IconButton || aw is PopupMenuButton || aw is PopupMenuItem) {
      inButton = true;
      return false;
    }
    return aw is! KeyedSubtree;
  });
  return !inButton;
}

void main() {
  autoUpdateGoldenFiles = true;

  testWidgets('every button on every page', (tester) async {
    await loadFonts();
    // Real soft shadows in the pictures, as Windows draws them (tests draw hard bands by default).
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 13, 10, 42);
    final backupDir = Directory.systemTemp.createTempSync('rxpos-walk');
    addTearDown(() => backupDir.deleteSync(recursive: true));
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    Shifts(db).start(SampleData.firstSession(db), float: 50000, now: DateTime(2026, 12, 13, 8, 2));
    const PrinterSetup(mode: PrinterMode.windows, name: 'EPSON TM-T20III Receipt').save(db);
    final printer = RecordingPrinterService(printers: const [InstalledPrinter('EPSON TM-T20III Receipt', likely: true, isDefault: true)]);

    // A few sales, so lists and reports have rows to open.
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
        // Files are saved and opened by Windows; here they only report where they would go.
        pdfOutputProvider.overrideWithValue((folder, name, _) async => 'Documents/RxPos Pro $folder/$name'),
        returnsOutputProvider.overrideWithValue((name, _) async => 'Documents/RxPos Pro/$name'),
        claimOutputProvider.overrideWithValue((name, _) async => 'Documents/RxPos Pro claims/$name'),
        labelsOutputProvider.overrideWithValue((_, _) async => 'Documents/RxPos Pro labels/labels.pdf'),
        dataFolderOutputProvider.overrideWithValue((folder, _) async => 'Documents/RxPos Pro exports/$folder'),
      ],
      child: const RxPosApp(),
    ));
    await _settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    final owner = db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id'] as String;
    container.read(sessionProvider.notifier).switchTo(owner);
    await _settle(tester);

    final problems = <String>[];
    final pressed = <String>[];
    var pictures = 0;
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);

    Future<void> closeEverything() async {
      for (var i = 0; i < 4 && navigator.canPop(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
      }
      if (navigator.canPop()) {
        navigator.popUntil((r) => r.isFirst);
        await _settle(tester);
      }
      tester.takeException();
    }

    Future<void> open(String page) async {
      container.read(pageProvider.notifier).open(page == 'sell.till' ? 'sales.history' : 'sell.till');
      await _settle(tester);
      container.read(pageProvider.notifier).open(page);
      await _settle(tester);
    }

    // Buttons first, then other tap targets; at most 40 of those a page, so long lists do not make the walk crawl.
    List<Element> buttons(String page) {
      bool shown(Element e) => e.renderObject is RenderBox && (e.renderObject! as RenderBox).hasSize;
      final pageFinder = find.byKey(ValueKey(page));
      final real = find.descendant(of: pageFinder, matching: find.byWidgetPredicate(_enabled)).evaluate().where(shown);
      final other = find.descendant(of: pageFinder, matching: find.byElementPredicate(_tappable)).evaluate().where(shown);
      return [...real, ...other.take(40)];
    }

    for (final p in [for (final s in sections) ...s.pages]) {
      await open(p.id);
      final opened = tester.takeException();
      if (opened != null) problems.add('${p.id}: on opening: $opened');
      final count = buttons(p.id).length;
      for (var i = 0; i < count; i++) {
        await open(p.id);
        final now = buttons(p.id);
        if (i >= now.length) break;
        final e = now[i];
        final label = _label(tester, e);
        if (_skip.any(label.startsWith)) continue;
        final box = e.renderObject! as RenderBox;
        final centre = box.localToGlobal(box.size.center(Offset.zero));
        if (centre.dx < 0 || centre.dy < 0 || centre.dx > 1366 || centre.dy > 768) continue; // scrolled out of sight
        final routesBefore = navigator.canPop();
        await tester.tapAt(centre);
        await _settle(tester);
        pressed.add('${p.id}: $label');
        final problem = tester.takeException();
        if (problem != null) problems.add('${p.id}: "$label": ${'$problem'.split('\n').first}');
        if (!routesBefore && navigator.canPop()) {
          // A box opened: keep a picture of it, then check that Escape closes it.
          await expectLater(find.byType(RxPosApp),
              matchesGoldenFile('walk/${(++pictures).toString().padLeft(3, '0')}-${p.id}-${label.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')}.png'));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await _settle(tester);
          final closing = tester.takeException();
          if (closing != null) problems.add('${p.id}: "$label" closing: ${'$closing'.split('\n').first}');
        }
        await closeEverything();
        if (container.read(lockedProvider)) container.read(lockedProvider.notifier).unlock();
        if (container.read(sessionProvider).userId != owner) container.read(sessionProvider.notifier).switchTo(owner);
      }
    }

    File('test/walk/pressed.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('${pressed.join('\n')}\n\nProblems:\n${problems.join('\n')}\n');
    // ignore: avoid_print
    print('Pressed ${pressed.length} buttons and tap targets on ${sections.expand((s) => s.pages).length} pages; ${problems.length} problems');
    debugDisableShadows = true; // as the test framework expects to find it
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 20)));
}
