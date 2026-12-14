import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/client_messages.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart' show StockRefused;
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/sales/reminders_page.dart' show linkOpenerProvider;
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/table.dart' show SaveDialog;

import 'support/fonts.dart';

/// Batch 39: Messages & SMS and All Branches, as RxPOS has them.
void main() {
  final now = DateTime(2026, 12, 14, 9);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    // Sample clients come without phone numbers; give two of them one.
    final ids = [for (final r in db.select('SELECT id FROM customer ORDER BY name LIMIT 2')) r['id']! as String];
    db.execute("UPDATE customer SET phone = '0772 123456' WHERE id = ?", [ids.first]);
    db.execute("UPDATE customer SET phone = '0701 654321' WHERE id = ?", [ids.last]);
  });
  tearDown(() => db.close());

  test('templates start with RxPOS\'s three; adding, changing and deleting is audited', () {
    final m = ClientMessages(db);
    expect(m.templates().map((t) => t.name), ['Welcome', 'Special offer', 'Opening hours']);
    m.saveTemplate(owner, name: 'Clinic day', text: 'Hello {name}, the clinic is on Saturday at {pharmacy}.', now: now);
    expect(m.templates(), hasLength(4));
    final id = m.templates().last.id;
    m.saveTemplate(owner, id: id, name: 'Clinic day', text: 'Hello {name}, the clinic is on Sunday.', now: now);
    expect(m.templates().last.text, contains('Sunday'));
    m.removeTemplate(owner, 'tpl-offer', now: now);
    expect(m.templates().map((t) => t.name), ['Welcome', 'Opening hours', 'Clinic day']);
    expect(db.select("SELECT 1 FROM audit_log WHERE action = 'message_template'"), hasLength(3));
    expect(() => m.saveTemplate(owner, name: '', text: 'x'), throwsA(isA<StockRefused>()));
    expect(() => m.saveTemplate(SampleData.firstSession(db), name: 'a', text: 'b'), throwsA(isA<StockRefused>()), reason: 'a cashier may not');
  });

  test('placeholders fill in the first name, pharmacy, amount and date; SMS are counted by 160', () {
    expect(ClientMessages.fill('Hi {name}, {pharmacy} says you owe {amount} on {date}', name: 'Nakato Grace', pharmacy: 'Sample Pharmacy', owed: 5000, date: '2026-12-14'),
        'Hi Nakato, Sample Pharmacy says you owe UGX 5,000 on 2026-12-14');
    expect(ClientMessages.smsCount('a' * 160), 1);
    expect(ClientMessages.smsCount('a' * 161), 2);
  });

  test('who gets it: clients with a reachable phone; those who owe; those picked', () {
    final m = ClientMessages(db);
    final all = m.audience(MessageAudience.all);
    expect(all, hasLength(2));
    expect(all.every((c) => c.phone.trim().isNotEmpty), isTrue);
    expect(m.audience(MessageAudience.debtors).every((c) => c.owed > 0), isTrue);
    expect(m.audience(MessageAudience.pick, picked: {all.first.id}).single.id, all.first.id);
  });

  testWidgets('Messages & SMS sends by WhatsApp one by one; All Branches shows this branch and the others', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    db.execute("INSERT INTO other_branch (id, name, till_code, active, updated_at) VALUES ('b2', 'Ntinda branch', 'N1', 1, 0)");
    final opened = <Uri>[];
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      linkOpenerProvider.overrideWithValue((uri) async {
        opened.add(uri);
        return true;
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('team.messages');
    await settle();
    expect(find.text('Send a message'), findsOneWidget);
    expect(find.text('Templates (3)'), findsOneWidget);
    expect(find.byKey(const Key('message-preview')), findsOneWidget);
    final sms = tester.widget<OutlinedButton>(find.ancestor(of: find.text('Send by SMS'), matching: find.byWidgetPredicate((w) => w is OutlinedButton)));
    expect(sms.onPressed, isNull, reason: 'SMS waits for the RxPOS link');
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/115-messages.png'));
    autoUpdateGoldenFiles = false;

    // Pick one client and send by WhatsApp.
    final first = ClientMessages(db).audience(MessageAudience.all).first;
    await tester.tap(find.byKey(const Key('message-audience')));
    await settle();
    await tester.tap(find.text('Choose clients…').last);
    await settle();
    await tester.tap(find.text(first.name).last);
    await settle();
    expect(find.text('1 client selected. Only clients with a phone number are listed.'), findsOneWidget);
    await tester.tap(find.text('Send by WhatsApp'));
    await settle();
    expect(find.text('WhatsApp 1 of 1: ${first.name}'), findsOneWidget);
    await tester.tap(find.text('Open WhatsApp'));
    await settle();
    expect(opened.single.host, 'wa.me');
    expect(opened.single.queryParameters['text'], contains(first.name.split(' ').first));
    expect(db.select("SELECT 1 FROM audit_log WHERE action = 'client_messages'"), hasLength(1));

    // A new template from the Templates tab.
    await tester.tap(find.text('Templates (3)'));
    await settle();
    await tester.tap(find.text('New template'));
    await settle();
    final fields = find.descendant(of: find.byType(SaveDialog), matching: find.byType(TextField));
    await tester.enterText(fields.first, 'Clinic day');
    await tester.enterText(fields.last, 'Hello {name}, the clinic is on Saturday.');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(SaveDialog), matching: find.text('Save')));
    await settle();
    expect(find.text('Templates (4)'), findsOneWidget);

    c.read(pageProvider.notifier).open('stock.branches');
    await settle();
    expect(find.text('Ntinda branch'), findsOneWidget);
    expect(find.text('This till'), findsOneWidget);
    expect(find.text('Low / out of stock'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(Shell), matchesGoldenFile('screens/116-all-branches.png'));
    autoUpdateGoldenFiles = false;
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
