import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/calls/calls.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/team_chat.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_files.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/sales/chat_page.dart';

/// The RxPOS cloud's file store (/api/files) as its worker keeps it: pieces put together, the whole file's SHA-256
/// checked with the last piece, and a signed path back. Sync posts are answered with nothing new.
class _Files implements CloudTransport {
  final pieces = <String, List<List<int>>>{};
  final kept = <String, List<int>>{};
  final kinds = <String, String>{};
  final auth = <String>[];
  String? refuse;

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    if (url.path == '/api/sync') return CloudReply(200, utf8.encode(jsonEncode({'changes': [], 'cursor': 1, 'applied': 0})));
    if (method == 'GET' && url.path.startsWith('/api/files/')) {
      final f = kept[url.path];
      return f == null ? CloudReply(404, utf8.encode('{}')) : CloudReply(200, f);
    }
    if (url.path != '/api/files') return CloudReply(404, utf8.encode('{}'));
    auth.add(headers['Authorization'] ?? '');
    if (refuse != null) return CloudReply(413, utf8.encode(jsonEncode({'error': refuse})));
    final b = jsonDecode(utf8.decode(body!)) as Map<String, Object?>;
    final id = b['id']! as String, n = b['n']! as int, chunks = b['chunks']! as int;
    (pieces[id] ??= []).add(base64Decode(b['data']! as String));
    if (n < chunks - 1) return CloudReply(200, utf8.encode(jsonEncode({'ok': true})));
    final all = [for (final p in pieces[id]!) ...p];
    if (all.length != b['size'] || sha256.convert(all).toString() != b['sha256']) {
      return CloudReply(400, utf8.encode(jsonEncode({'error': 'The file was damaged on the way. Send it again.'})));
    }
    final path = '/api/files/tenant1/$id/sig';
    kept[path] = all;
    kinds[path] = b['type']! as String;
    return CloudReply(200, utf8.encode(jsonEncode({'ok': true, 'done': true, 'path': path})));
  }
}

class _Recorder implements NoteRecorder {
  bool started = false;
  @override
  Future<bool> start() async => started = true;
  @override
  Future<Uint8List?> stop() async => Uint8List.fromList(List.filled(4000, 7));
  @override
  Future<void> cancel() async {}
}

/// The start of a real PNG, as the cloud wants for a photo.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  final now = DateTime(2026, 12, 15, 9);

  AppDatabase pharmacy() {
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Trial Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: now);
    db.execute("INSERT INTO app_user (id, name, role, max_discount_pct, active, updated_at) VALUES ('amina', 'Amina Nalwoga', 'cashier', 0, 1, 0)");
    const RxposAccount(url: 'https://rx.test', pharmacy: 'trial', token: 'u.link', name: 'Trial Pharmacy').save(db);
    return db;
  }

  test('a file goes to RxPOS in pieces with its SHA-256, and the message carries it as RxPOS does', () async {
    final db = pharmacy();
    final cloud = _Files();
    final account = RxposAccount.read(db);
    final big = List<int>.generate(1300 * 1024, (i) => i % 251);
    final progress = <double>[];
    final a = await uploadChatFile(cloud, account, 'u.amina', big, name: 'Stock count.pdf', onProgress: progress.add);
    expect(progress, [1 / 3, 2 / 3, 1.0], reason: '600 KB pieces, as RxPOS sends');
    expect(a['type'], 'application/pdf');
    expect(a['size'], big.length);
    expect(cloud.kept[a['path']], big);
    expect(cloud.auth.toSet(), {'Bearer u.amina'});

    expect(() => uploadChatFile(cloud, account, 'u', List.filled(maxChatFile + 1, 0), name: 'big.mp4'),
        throwsA(isA<ChatFileRefused>().having((e) => e.message, 'message', contains('up to 15 MB'))));
    cloud.refuse = 'This pharmacy’s file storage is full.';
    expect(() => uploadChatFile(cloud, account, 'u', [1, 2], name: 'x.pdf'),
        throwsA(isA<ChatFileRefused>().having((e) => e.message, 'message', 'This pharmacy’s file storage is full.')));

    // The message, and what goes to RxPOS for it.
    final me = Session.forUser(db, 'amina');
    final chat = TeamChat(db);
    final id = chat.sendFile(me, {...a, 'voice': true, 'duration': 12}, conv: TeamChat.dmId('amina', 'x'), now: now);
    final m = chat.byId(id)!;
    expect(m.text, 'Voice note');
    expect(m.preview, '🎤 Voice note');
    expect(TeamChat.canEdit(m, me, now), isFalse, reason: 'RxPOS edits words only');
    final rec = rxposMessage(db.select('SELECT * FROM team_message WHERE id = ?', [id]).single, 'main')['rec']! as Map;
    expect(rec['attachment'], {...a, 'voice': true, 'duration': 12});
    expect(() => chat.sendFile(me, {'path': 'https://elsewhere.test/x'}), throwsArgumentError);
    expect(chatFileUrl(account, '/api/files/../api/sync'), isNull);
    expect(chatFileUrl(account, 'https://elsewhere.test/api/files/x'), isNull);
  });

  testWidgets('a photo and a voice note from the chat page, and opening one', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = pharmacy();
    final cloud = _Files();
    final rec = _Recorder();
    final opened = <String>[];
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      cloudTransportProvider.overrideWithValue(cloud),
      pickChatFileProvider.overrideWithValue(() async => (bytes: _png.toList(), name: 'shelf B1.png')),
      noteRecorderProvider.overrideWithValue(() => rec),
      openChatFileProvider.overrideWithValue((bytes, name) async {
        opened.add('$name ${bytes.length}');
        return true;
      }),
    ]);
    addTearDown(c.dispose);
    c.read(sessionProvider.notifier).switchTo('amina');
    c.read(callPassesProvider.notifier).keep('amina', 'u.amina');
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: ChatPage()))));
    await tester.pumpAndSettle();

    // A photo, with words typed beside it.
    await tester.enterText(find.byType(TextField).last, 'Shelf B1 after the count');
    await tester.tap(find.byTooltip('Send a photo or file'));
    await tester.pumpAndSettle();
    final photo = TeamChat(db).latest(conv: 'team', userId: 'amina').single;
    expect(photo.preview, '📷 Photo: Shelf B1 after the count');
    expect(photo.attachment!['type'], 'image/png');
    expect(cloud.auth.last, 'Bearer u.amina', reason: 'sent with her own sign-in');
    expect(find.bySemanticsLabel('Photo'), findsOneWidget);
    expect(find.text('Shelf B1 after the count'), findsOneWidget);
    await tester.tap(find.byTooltip('Open the photo'));
    await tester.pumpAndSettle();
    expect(opened, ['shelf B1.png ${_png.length}']);

    // A voice note: record, stop, then send.
    await tester.tap(find.byTooltip('Record a voice note'));
    await tester.pump();
    expect(rec.started, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Recording… 0:02'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Voice note · 0:02'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Send').first);
    await tester.pumpAndSettle();
    final note = TeamChat(db).latest(conv: 'team', userId: 'amina').singleWhere((m) => m.attachment?['voice'] == true);
    expect(note.attachment, containsPair('voice', true));
    expect(note.attachment, containsPair('duration', 2));
    expect(note.attachment!['type'], 'audio/mp4');
    expect(note.attachment!['name'], 'voice-note-202612150900.m4a');
    expect(cloud.kinds[note.attachment!['path']], 'audio/mp4');
    await tester.tap(find.byTooltip('Play').last);
    await tester.pumpAndSettle();
    expect(opened.last, 'voice-note-202612150900.m4a 4000');
  });
}
