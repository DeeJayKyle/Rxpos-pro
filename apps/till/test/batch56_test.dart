import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/core/money.dart';
import 'package:rxpos_pro/data/catalog.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/updates.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/cart.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/state/update_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/ui/sales/reminders_page.dart' show linkOpenerProvider;
import 'package:rxpos_pro/ui/settings/printers_page.dart' show PrintersPage;
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

/// The releases page, as GitHub answers: one release, or no internet.
class _Releases implements CloudTransport {
  _Releases(this.release);
  Map<String, Object?>? release;
  final asked = <(Uri, Map<String, String>)>[];

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    asked.add((url, headers));
    final r = release;
    if (r == null) throw CloudOffline('No internet connection');
    return CloudReply(200, utf8.encode(jsonEncode(r)));
  }
}

Map<String, Object?> _release(String tag, {bool draft = false}) => {
      'tag_name': tag,
      'html_url': 'https://github.com/DeeJayKyle/rxpos-pro/releases/tag/$tag',
      'draft': draft,
      'prerelease': false,
      'body': '## What is new\n- Check a delivery by scanning each pack\n- Medicines grouped by drug class\nSome closing words',
      'assets': [
        {'name': 'RxPosPro-Setup-$tag.exe', 'browser_download_url': 'https://example.test/setup.exe'},
        {'name': 'RxPosPro-$tag-windows.zip', 'browser_download_url': 'https://example.test/portable.zip'},
        {'name': 'RxPosPro-$tag.apk', 'browser_download_url': 'https://example.test/app.apk'},
      ],
    };

/// Batch 56: RxPos Pro says when a newer version is out, with the download for this computer, and each computer is
/// told once what is new after an update (docs/HANDOFF.md).
void main() {
  final now = DateTime(2026, 12, 15, 10);
  late AppDatabase db;
  late Session owner;

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  test('versions are compared part by part, not as text', () {
    expect(compareVersions('1.10.0', '1.9.3'), greaterThan(0));
    expect(compareVersions('v1.3.0', '1.3'), 0);
    expect(compareVersions('1.2.0', '1.2.1'), lessThan(0));
    expect(compareVersions('2.0.0-beta', '1.9.9'), greaterThan(0));
  });

  test('a release picks the download for this computer; drafts and odd tags are not releases', () {
    final r = Release.fromJson(_release('v1.3.0'))!;
    expect(r.version, '1.3.0');
    expect(r.downloadFor(android: true), 'https://example.test/app.apk');
    expect(r.downloadFor(android: false), 'https://example.test/setup.exe');
    expect(r.highlights(), ['Check a delivery by scanning each pack', 'Medicines grouped by drug class']);
    final noFiles = Release.fromJson({..._release('v1.3.0'), 'assets': []})!;
    expect(noFiles.downloadFor(android: false), noFiles.page, reason: 'no file: the release page');
    expect(Release.fromJson(_release('v1.3.0', draft: true)), isNull);
    expect(Release.fromJson(_release('nightly')), isNull);
  });

  test('the look says newer, current or offline, and never throws', () async {
    final t = _Releases(_release('v1.3.0'));
    final newer = await checkForUpdate(t, current: '1.2.0', now: now);
    expect(newer.status, UpdateStatus.newer);
    expect(newer.latest!.version, '1.3.0');
    expect(t.asked.single.$1, latestReleaseUrl);
    expect(t.asked.single.$2['user-agent'], 'RxPos-Pro', reason: 'GitHub refuses requests without one');
    expect((await checkForUpdate(t, current: '1.3.0')).status, UpdateStatus.current);
    expect((await checkForUpdate(t, current: '1.4.0')).status, UpdateStatus.current);
    t.release = null;
    final off = await checkForUpdate(t, current: '1.2.0');
    expect(off.status, UpdateStatus.offline);
    expect(off.problem, 'No internet connection');
  });

  test('no internet after a newer version was found keeps it', () async {
    final t = _Releases(_release('v9.0.0'));
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      cloudTransportProvider.overrideWithValue(t),
    ]);
    addTearDown(c.dispose);
    expect((await c.read(updateProvider.notifier).check()).status, UpdateStatus.newer);
    t.release = null;
    final after = await c.read(updateProvider.notifier).check();
    expect(after.status, UpdateStatus.newer);
    expect(after.latest!.version, '9.0.0');
    expect(after.problem, 'No internet connection');
  });

  test('What\'s new shows once on a computer that was in use before today, not on a new one', () {
    final today = dayOf(now);
    expect(whatsNewDue(db, today), isFalse, reason: 'no sales yet: a new pharmacy');
    final hit = Catalog(db).search('Paracetamol 500 mg', today).first;
    final cart = const Cart().add(hit, 1);
    Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
        session: owner, settings: const Settings(), now: now.subtract(const Duration(days: 1)));
    expect(whatsNewDue(db, today), isTrue);
    whatsNewSeen(db);
    expect(whatsNewDue(db, today), isFalse);
    expect(db.setting('till.whats_new_seen'), whatsNewVersion);
  });

  testWidgets('the top bar says Update to 1.4.0; the box opens the download; Settings looks again; What\'s new closes',
      (tester) async {
    await loadFonts();
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final today = dayOf(now);
    final hit = Catalog(db).search('Paracetamol 500 mg', today).first;
    final cart = const Cart().add(hit, 2);
    Sales(db).complete(cart: cart, tender: Tender(cart.figures.total, [PaymentPart(PayMethod.cash, cart.figures.total)]),
        session: owner, settings: const Settings(), now: now.subtract(const Duration(days: 1)));
    final t = _Releases(_release('v1.4.0'));
    final opened = <Uri>[];
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
      cloudTransportProvider.overrideWithValue(t),
      linkOpenerProvider.overrideWithValue((u) async {
        opened.add(u);
        return true;
      }),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('reports.dashboard');
    await settle();
    expect(find.byKey(const Key('update-chip')), findsNothing, reason: 'not looked yet');
    expect(find.text('New in RxPos Pro $whatsNewVersion'), findsOneWidget);
    await tester.runAsync(() => c.read(updateProvider.notifier).check());
    await settle();
    expect(find.text('Update to 1.4.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/122-whats-new-and-update.png'));
    autoUpdateGoldenFiles = false;

    await tester.tap(find.byKey(const Key('update-chip')));
    await settle();
    expect(find.text('RxPos Pro 1.4.0 is out'), findsOneWidget);
    expect(find.text('Check a delivery by scanning each pack'), findsOneWidget);
    autoUpdateGoldenFiles = true;
    await expectLater(find.byType(RxPosApp), matchesGoldenFile('screens/123-update-box.png'));
    autoUpdateGoldenFiles = false;
    await tester.tap(find.byKey(const Key('update-download')));
    await settle();
    expect(opened.single.toString(), 'https://example.test/app.apk', reason: 'tests run as Android');

    await tester.tap(find.byKey(const Key('whats-new-done')));
    await settle();
    expect(find.text('New in RxPos Pro $whatsNewVersion'), findsNothing);
    expect(db.setting('till.whats_new_seen'), whatsNewVersion);

    c.read(pageProvider.notifier).open('settings.tills');
    await settle();
    final row = find.byKey(const Key('update-open'));
    await tester.scrollUntilVisible(row, 250, scrollable: find.descendant(of: find.byType(PrintersPage), matching: find.byType(Scrollable)).first);
    await settle();
    expect(find.textContaining('1.4.0 is out'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
