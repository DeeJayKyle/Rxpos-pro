import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/invoice_match.dart';
import 'package:rxpos_pro/data/invoice_read.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/stock/invoice_scan.dart';

import 'support/fonts.dart';

/// The pharmacy cloud's invoice reader, standing in: never the live cloud.
class _Reader implements CloudTransport {
  _Reader(this.pages);
  final List<Map<String, Object?>> pages;
  final asked = <({Uri url, Map<String, String> headers, Map<String, Object?> body})>[];
  int status = 200;

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    asked.add((url: url, headers: headers, body: jsonDecode(utf8.decode(body!)) as Map<String, Object?>));
    if (status != 200) return CloudReply(status, utf8.encode(jsonEncode({'error': 'Only staff who receive stock can read invoices.'})));
    return CloudReply(200, utf8.encode(jsonEncode(pages[(asked.length - 1) % pages.length])));
  }
}

Uint8List _page({int w = 1200, int h = 1600}) => img.encodePng(img.fill(img.Image(width: w, height: h), color: img.ColorRgb8(255, 255, 255)));

void main() {
  test('invoice words are matched as the RxPOS apps match them', () {
    expect(foldWords('Amoxycillin 500 MG Caps'), 'amoxicilin 500mg caps');
    expect(nameWords('AMOXYCILLIN 500MG CAPS 10X10'), ['amoxicilin']);
    expect(nameWords('PCM 500mg tabs'), ['paracetamol'], reason: 'invoice short forms');
    expect(strengthsOf('Ceftriaxone 1g inj'), ['1000mg']);
    expect(strengthsOf('Coartem 80/480 tabs'), ['80/480']);
    expect(strengthsOf('Amoxil 125mg/5ml susp 100ml'), ['125mg'], reason: 'a volume is the pack, not the strength');
    expect(wordLike('metronidazo1e', 'metronidazole'), greaterThan(0.9), reason: 'l and 1 are easily misread');
    expect(wordLike('amox', 'amoxicilin'), 0.9);
    expect(wordLike('cipro', 'metro'), 0);

    final items = [
      MatchItem(id: 'pcm', name: 'Paracetamol 500 mg', generic: 'paracetamol', barcode: '6001234500011', stock: 10),
      MatchItem(id: 'amx', name: 'Amoxicillin 500 mg', generic: 'amoxicillin', stock: 5),
      MatchItem(id: 'amxl', name: 'Amoxil 500 mg', generic: 'amoxicillin'),
      MatchItem(id: 'met', name: 'Metformin 500 mg', generic: 'metformin'),
      MatchItem(id: 'mtz', name: 'Metronidazole 400 mg', generic: 'metronidazole'),
    ];
    expect(matchProduct('PCM 500MG TABS 10X10', items)?.id, 'pcm');
    expect(matchProduct('Metronidazo1e 400mg', items)?.id, 'mtz', reason: 'handwriting');
    // a different strength is never chosen by itself, only offered
    final met = rankProducts('Metformin 850mg', items);
    expect(met.first.item.id, 'met');
    expect(met.first.sure, isFalse);
    expect(met.first.why, 'strength differs (500mg)');
    // two medicines as likely: neither is chosen
    final amox = rankProducts('AMOXYCILLIN 500MG CAPS', items);
    expect(amox.first.sure, isFalse);
    expect(amox.map((r) => r.item.id), containsAll(['amx', 'amxl']));
    // ... until it was received as one of them before
    expect(matchProduct('AMOXYCILLIN 500MG CAPS', items, learned: {learnedKey('Amoxycillin 500mg caps'): 'amxl'})?.id, 'amxl');
    expect(matchProduct('Item 6001234500011', items)?.id, 'pcm', reason: 'a barcode on the line');
    expect(matchProduct('Surgical gloves', items), isNull);

    final suppliers = {'qc': 'Quality Chemicals Ltd', 'ab': 'Abacus Pharma (A) Ltd'};
    expect(matchSupplier('QUALITY CHEMICALS (U) LIMITED', suppliers), 'qc');
    expect(matchSupplier('Quallty Chemicals', suppliers), 'qc', reason: 'a letter misread');
    expect(matchSupplier('ABACUS PHARMA (A) LIMITED', suppliers), 'ab');
    expect(matchSupplier('Pharmaceuticals Ltd', suppliers), isNull, reason: 'only the common words');

    expect(normDate('06/2028'), '2028-06-30', reason: 'a month alone is the 30th');
    expect(normDate('Feb-27'), '2027-02-28');
    expect(normDate('12/03/2026'), '2026-03-12');
    expect(normDate('Jun 2026', endOfMonth: false), '2026-06-01');
    expect(normDate('31/02/2026'), '');
    expect(normDate('soon'), '');

    final f = fillFromLast(batch: '', expiry: '2027-01-30', check: ['expiry'], last: (batch: 'B77', expiry: '2028-05-30'), today: '2026-12-15');
    expect((f.batch, f.expiry), ('B77', '2028-05-30'));
    expect(f.used, ['batch', 'expiry']);
    expect(fillFromLast(batch: 'X1', expiry: '2027-01-30', last: (batch: 'B77', expiry: '2028-05-30')).used, isEmpty,
        reason: 'nothing is taken when the line was read well');
    expect(fillFromLast(batch: '', expiry: '', last: (batch: '', expiry: '2026-01-30'), today: '2026-12-15').used, isEmpty,
        reason: 'an expiry that has passed is not used');
  });

  test('pages go to the cloud as pictures it takes, and the readings are put together', () async {
    final big = invoicePage(_page(w: 3000, h: 1000))!;
    expect(big, startsWith('data:image/jpeg;base64,'));
    final b = img.decodeJpg(base64Decode(big.substring(23)))!;
    expect((b.width, b.height), (2000, 667));
    final small = img.decodeJpg(base64Decode(invoicePage(_page(w: 600, h: 400))!.substring(23)))!;
    expect(small.width, 1400, reason: 'a small photo is enlarged a little');
    expect(invoicePage(Uint8List.fromList([1, 2, 3])), isNull);

    final db = AppDatabase.memory();
    addTearDown(db.close);
    final reader = _Reader([
      {'supplier': 'Quality Chemicals', 'invoiceNo': 'A-1', 'date': '2026-12-12', 'items': [{'name': 'PCM 500mg', 'qty': 2, 'unitCost': 700}], 'linesTotal': 1400, 'readings': 2},
      {'items': [{'name': 'Cipro 500', 'qty': 1, 'lineTotal': 2500, 'check': ['batch']}], 'total': 3900, 'linesTotal': 2500, 'readings': 2},
    ]);
    await expectLater(readInvoice(db, reader, ['data:image/jpeg;base64,AA']), throwsA(isA<CloudOffline>()), reason: 'not linked');
    db.setSetting('rxpos.url', 'https://cloud.test');
    db.setSetting('rxpos.token', 'tok');
    final seen = <String>[];
    final r = await readInvoice(db, reader, ['data:image/jpeg;base64,AA', 'data:image/jpeg;base64,BB'], onPage: (n, of) => seen.add('$n/$of'));
    expect(reader.asked.map((a) => a.url.toString()), everyElement('https://cloud.test/api/ai/invoice'));
    expect(reader.asked.first.headers['authorization'], 'Bearer tok');
    expect(reader.asked.map((a) => a.body['image']), ['data:image/jpeg;base64,AA', 'data:image/jpeg;base64,BB']);
    expect(seen.first, '1/2');
    expect((r.supplier, r.invoiceNo, r.total, r.linesTotal, r.readings), ('Quality Chemicals', 'A-1', 3900, 3900, 2));
    expect([for (final i in r.items) '${i.page} ${i.name} ${i.qty}'], ['1 PCM 500mg 2', '2 Cipro 500 1']);
    expect(r.totalMatches, isTrue);
    expect(r.items.last.check, ['batch']);
    reader.status = 403;
    await expectLater(readInvoice(db, reader, ['data:image/jpeg;base64,AA']),
        throwsA(isA<CloudOffline>().having((e) => e.message, 'why', 'Only staff who receive stock can read invoices.')));
    reader.status = 401;
    await expectLater(readInvoice(db, reader, ['data:image/jpeg;base64,AA']),
        throwsA(isA<CloudOffline>().having((e) => e.message, 'why', contains('Sign in to the cloud again'))));
  });

  testWidgets('Add Stock reads a supplier\'s invoice into lines to check, and nothing is stocked until it is saved', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1440, 1000);
    final now = DateTime(2026, 12, 15, 9);
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    db.setSetting('rxpos.url', 'https://cloud.test');
    db.setSetting('rxpos.token', 'tok');
    final qc = Purchasing(db).saveSupplier(owner, name: 'Quality Chemicals Ltd', now: now);
    String idOf(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).single['id']! as String;
    final pcm = Medicines(db).byId(idOf('Paracetamol 500 mg'))!;
    final amox = idOf('Amoxicillin 500 mg');
    int stockOf(String id) => Medicines(db).byId(id)!.stock;
    final before = (stockOf(pcm.id), stockOf(amox));
    final reader = _Reader([
      {
        'supplier': 'QUALITY CHEMICALS (U) LIMITED', 'invoiceNo': 'INV-889', 'date': '12/12/2026', 'total': 10 * pcm.cost + 30000 + 20000,
        'linesTotal': 10 * pcm.cost + 30000 + 20000, 'readings': 2,
        'items': [
          {'name': 'PCM 500MG TABS', 'qty': 10, 'unitCost': pcm.cost, 'batch': 'P-221', 'expiry': '06/2028'},
          {'name': 'AMOXYCILLIN 500MG CAPS', 'qty': 12, 'lineTotal': 30000, 'batch': 'A-9', 'expiry': 'Mar-28'},
          {'name': 'Metronidazo1e 400mg', 'qty': 20, 'lineTotal': 20000, 'batch': 'M-5', 'expiry': '', 'check': ['expiry'], 'unclear': true},
        ],
      },
    ]);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      cloudTransportProvider.overrideWithValue(reader),
      invoiceFilesProvider.overrideWithValue(() async => [(name: 'invoice.png', bytes: _page())]),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    c.read(pageProvider.notifier).open('stock.receive');
    await settle();

    await tester.tap(find.byKey(const Key('read-invoice')));
    await settle();
    await tester.tap(find.text('Choose photos or a PDF'));
    // the page is made ready away from the screen's thread: real time for that
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && reader.asked.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await settle();
    expect(reader.asked, hasLength(1));
    expect(reader.asked.single.headers['authorization'], 'Bearer tok');
    expect(reader.asked.single.body['image'], startsWith('data:image/jpeg;base64,'));

    // the supplier, number, date and total come from the invoice
    expect(find.byKey(const Key('invoice-banner')), findsOneWidget);
    expect(find.textContaining('Filled from the invoice no. INV-889'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'INV-889'), findsOneWidget);
    expect(find.text('Quality Chemicals Ltd'), findsWidgets);
    expect(qc, isNotEmpty);
    // Paracetamol and the misread Metronidazole are matched; Amoxicillin could be two medicines: the person picks
    expect(find.text('Paracetamol 500 mg'), findsOneWidget);
    expect(find.text('Metronidazole 400 mg'), findsOneWidget);
    expect(find.byKey(const Key('unmatched-lines')), findsOneWidget);
    expect(find.byKey(ValueKey('suggest-$amox')), findsOneWidget);
    expect(find.textContaining('expiry from the last delivery'), findsOneWidget, reason: 'the unread expiry is the last delivery\'s, to check');
    expect(find.widgetWithText(TextField, '30/06/2028'), findsOneWidget, reason: 'an expiry month is the 30th');

    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/127-invoice-read.png'));
    autoUpdateGoldenFiles = false;

    Future<void> save() async {
      await tester.tap(find.text('Save delivery'));
      await settle();
      if (find.text('Save anyway').evaluate().isNotEmpty) {
        await tester.tap(find.text('Save anyway'));
        await settle();
      }
    }

    // the notice over the bottom of the page goes by itself
    await tester.pump(const Duration(seconds: 10));
    await settle();
    await tester.tap(find.byType(Checkbox));
    await settle();
    await save();
    expect(find.textContaining('from the invoice have no medicine yet'), findsOneWidget);
    expect(stockOf(pcm.id), before.$1, reason: 'nothing is stocked until the lines are settled');

    await tester.tap(find.byKey(ValueKey('suggest-$amox')));
    await settle();
    expect(find.byKey(const Key('unmatched-lines')), findsNothing);
    await save();
    expect(find.textContaining('still to check'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('line-checked-Metronidazo1e 400mg')));
    await settle();
    await save();
    expect(find.textContaining('saved. The stock is up'), findsOneWidget);
    expect(stockOf(pcm.id), before.$1 + 10);
    expect(stockOf(amox), before.$2 + 12);
    // the invoice's words are learned: next time Amoxicillin is matched at once
    final next = matchInvoice(db, InvoiceReading.merge([reader.pages.first]), suppliers: {qc: 'Quality Chemicals Ltd'}, now: now);
    expect(next.unmatched, 0);
    expect(next.lines.firstWhere((l) => l.read.name.startsWith('AMOXY')).matchWhy, 'received as this before');
    expect(next.supplierId, qc);
  });
}
