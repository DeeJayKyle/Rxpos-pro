import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/calls/calls.dart';
import 'package:rxpos_pro/calls/voice_link.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/team_chat.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/state/sync_state.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';
import 'package:rxpos_pro/ui/call_screen.dart';

/// The RxPOS cloud's call line (/api/rtc), as its worker keeps it: messages to each person, kept two minutes.
class _Cloud implements CloudTransport {
  _Cloud(this.clock);
  final DateTime Function() clock;
  final people = <String, ({String uid, String name})>{}; // pass → person
  final rows = <Map<String, Object?>>[];
  bool relay = true;

  List<String> sentBy(String uid) => [for (final r in rows) if (r['from_uid'] == uid) r['type']! as String];

  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    final who = people[(headers['Authorization'] ?? '').replaceFirst('Bearer ', '')];
    if (who == null) return CloudReply(403, utf8.encode(jsonEncode({'error': 'Sign in with your own account to make calls.'})));
    if (url.path.endsWith('/config')) {
      return CloudReply(200, utf8.encode(jsonEncode({
        'iceServers': [
          {'urls': ['stun:stun.cloudflare.com:3478']},
        ],
        'relay': relay,
      })));
    }
    if (method == 'POST') {
      final b = jsonDecode(utf8.decode(body!)) as Map<String, Object?>;
      rows.add({
        'id': rows.length + 1,
        'to_uid': b['to'],
        'from_uid': who.uid,
        'from_name': who.name,
        'type': b['type'],
        'call_id': b['callId'],
        'data': b['data'],
        'at': clock().millisecondsSinceEpoch,
      });
      return CloudReply(200, utf8.encode(jsonEncode({'ok': true})));
    }
    final since = int.parse(url.queryParameters['since'] ?? '0');
    final mine = [
      for (final r in rows)
        if (r['to_uid'] == who.uid && (r['id']! as int) > since && (r['at']! as int) > clock().millisecondsSinceEpoch - 120000) r,
    ];
    return CloudReply(200, utf8.encode(jsonEncode({'messages': mine, 'last': mine.isEmpty ? (since == 0 ? rows.length : since) : mine.last['id']})));
  }
}

class _Link extends VoiceLink {
  final did = <String>[];
  bool muted = false;
  bool closed = false;
  @override
  Future<Map<String, Object?>> offer({bool restart = false}) async {
    did.add(restart ? 'reoffer' : 'offer');
    return {'type': 'offer', 'sdp': restart ? 'v=0 restart' : 'v=0 offer'};
  }

  @override
  Future<Map<String, Object?>> answer(Map<String, Object?> offer) async {
    did.add('answer ${offer['sdp']}');
    return {'type': 'answer', 'sdp': 'v=0 answer'};
  }

  @override
  Future<void> accept(Map<String, Object?> answer) async => did.add('accept ${answer['sdp']}');
  @override
  Future<void> addCandidate(Map<String, Object?> candidate) async => did.add('ice ${candidate['candidate']}');
  @override
  void mute(bool on) => muted = on;
  @override
  Future<void> close() async => closed = true;
}

void main() {
  final start = DateTime(2026, 12, 15, 9);
  late DateTime t;
  late _Cloud cloud;

  /// One computer of the trial pharmacy, with Herbert and Amina, signed in as [me] with their RxPOS password.
  ({ProviderContainer c, AppDatabase db, List<_Link> links, List<String> sounds}) computer(String me) {
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Trial Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: start);
    db.execute("INSERT INTO app_user (id, name, role, max_discount_pct, active, updated_at) VALUES ('herbert', 'Herbert', 'admin', 0, 1, 0)");
    db.execute("INSERT INTO app_user (id, name, role, max_discount_pct, active, updated_at) VALUES ('amina', 'Amina Nalwoga', 'cashier', 0, 1, 0)");
    const RxposAccount(url: 'https://rx.test', pharmacy: 'trial', token: 'u.link', name: 'Trial Pharmacy').save(db);
    final links = <_Link>[];
    final sounds = <String>[];
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => t),
      cloudTransportProvider.overrideWithValue(cloud),
      voiceLinkOpenerProvider.overrideWithValue((servers) async => (links..add(_Link()..did.add('open ${servers.length}'))).last),
      callSoundProvider.overrideWithValue(sounds.add),
    ]);
    c.read(sessionProvider.notifier).switchTo(me);
    c.read(callPassesProvider.notifier).keep(me, 'u.$me');
    return (c: c, db: db, links: links, sounds: sounds);
  }

  setUp(() {
    t = start;
    cloud = _Cloud(() => t)
      ..people['u.herbert'] = (uid: 'herbert', name: 'Herbert')
      ..people['u.amina'] = (uid: 'amina', name: 'Amina Nalwoga');
  });

  Future<void> wait(WidgetTester tester, Duration d) async {
    t = t.add(d);
    await tester.pump(d);
  }

  testWidgets('a call between two computers, as RxPOS makes it: ring, answer, talk, mute, hang up and the call line', (tester) async {
    final a = computer('herbert'), b = computer('amina');
    addTearDown(a.c.dispose);
    addTearDown(b.c.dispose);
    final herbert = a.c.read(callProvider.notifier), amina = b.c.read(callProvider.notifier);
    expect(herbert.canCall, isTrue);

    expect(await herbert.start('amina', 'Amina Nalwoga'), isNull);
    await tester.pump();
    expect(a.c.read(callProvider)!.status, CallStatus.calling);
    expect(a.c.read(callProvider)!.label(t), 'Ringing…');
    expect(cloud.sentBy('herbert'), ['ring', 'offer']);
    expect(a.links.single.did, ['open 1', 'offer']);
    expect(a.sounds, ['ringback']);

    await amina.check();
    final ringing = b.c.read(callProvider)!;
    expect(ringing.status, CallStatus.ringing);
    expect(ringing.peerName, 'Herbert');
    expect(ringing.offer!['sdp'], 'v=0 offer');
    expect(b.sounds, ['ring']);

    await wait(tester, const Duration(seconds: 3));
    expect(a.sounds, ['ringback', 'ringback']);
    expect(b.sounds, ['ring', 'ring']);

    await amina.answer();
    expect(b.c.read(callProvider)!.status, CallStatus.connecting);
    expect(b.links.single.did, ['open 1', 'answer v=0 offer']);
    await herbert.check();
    expect(a.c.read(callProvider)!.status, CallStatus.connecting);
    expect(a.links.single.did.last, 'accept v=0 answer');

    // network candidates pass both ways
    a.links.single.onCandidate!({'candidate': 'candidate:1 udp', 'sdpMid': '0', 'sdpMLineIndex': 0});
    await tester.pump();
    await amina.check();
    expect(b.links.single.did.last, 'ice candidate:1 udp');

    a.links.single.onPath!(VoicePath.connected);
    b.links.single.onPath!(VoicePath.connected);
    expect(a.c.read(callProvider)!.status, CallStatus.live);
    await wait(tester, const Duration(seconds: 5));
    expect(a.sounds.length, 2, reason: 'the ringback stops once answered');
    expect(a.c.read(callProvider)!.label(t), '0:05');

    herbert.toggleMute();
    expect(a.c.read(callProvider)!.muted, isTrue);
    expect(a.links.single.muted, isTrue);

    await wait(tester, const Duration(seconds: 146));
    amina.hangUp();
    expect(b.c.read(callProvider)!.label(t), 'Call ended · 2:31');
    await tester.pump();
    await herbert.check();
    expect(a.c.read(callProvider)!.status, CallStatus.ended);
    expect(a.links.single.closed, isTrue);

    // The caller writes the call line in the private chat; the callee writes none (it comes to them through RxPOS).
    final line = TeamChat(a.db).byId('call-${a.c.read(callProvider)!.id}')!;
    expect(line.conv, TeamChat.dmId('herbert', 'amina'));
    expect(line.preview, '📞 Voice call · 2:31');
    expect(b.db.select("SELECT 1 FROM team_message WHERE id LIKE 'call-%'"), isEmpty);
    final sent = rxposMessage(a.db.select("SELECT * FROM team_message WHERE id LIKE 'call-%'").single, 'main')['rec']! as Map;
    expect(sent['call'], {'status': 'done', 'secs': 151});
    expect(sent['conv'], TeamChat.dmId('herbert', 'amina'));

    // the screens close by themselves a moment later
    await wait(tester, const Duration(seconds: 2));
    expect(a.c.read(callProvider), isNull);
    expect(b.c.read(callProvider), isNull);
  });

  testWidgets('no answer after 45 seconds, a missed call, decline, busy, and stale rings', (tester) async {
    final a = computer('herbert'), b = computer('amina');
    addTearDown(a.c.dispose);
    addTearDown(b.c.dispose);
    final herbert = a.c.read(callProvider.notifier), amina = b.c.read(callProvider.notifier);

    await herbert.start('amina', 'Amina Nalwoga');
    await tester.pump();
    await amina.check();
    await wait(tester, const Duration(seconds: 45));
    expect(a.c.read(callProvider)!.status, CallStatus.noAnswer);
    expect(cloud.sentBy('herbert').last, 'hangup');
    await amina.check();
    expect(b.c.read(callProvider)!.label(t), 'Missed call');
    expect(TeamChat(a.db).latest(conv: TeamChat.dmId('herbert', 'amina'), userId: 'herbert').last.preview, '📞 Missed voice call');
    await wait(tester, const Duration(seconds: 2));

    // Declined: the caller sees "Busy right now".
    await herbert.start('amina', 'Amina Nalwoga');
    await tester.pump();
    await amina.check();
    amina.decline();
    await tester.pump();
    await herbert.check();
    expect(a.c.read(callProvider)!.label(t), 'Busy right now');
    await wait(tester, const Duration(seconds: 2));

    // Already on a call: a second caller hears "On another call".
    final c = computer('herbert'); // Herbert's second computer rings Amina too
    addTearDown(c.c.dispose);
    await herbert.start('amina', 'Amina Nalwoga');
    await tester.pump();
    await amina.check();
    await amina.answer();
    await c.c.read(callProvider.notifier).start('amina', 'Amina Nalwoga');
    await tester.pump();
    await amina.check();
    expect(b.c.read(callProvider)!.id, a.c.read(callProvider)!.id, reason: 'the call she is on stays');
    await c.c.read(callProvider.notifier).check();
    expect(c.c.read(callProvider)!.label(t), 'On another call');
    herbert.hangUp();
    await tester.pump();
    await amina.check();
    await wait(tester, const Duration(seconds: 2));
    expect(b.c.read(callProvider), isNull);

    // A ring older than 40 seconds (the phone was asleep) does not ring, nor does a late copy of a finished call's ring.
    cloud.rows.add({'id': cloud.rows.length + 1, 'to_uid': 'amina', 'from_uid': 'herbert', 'from_name': 'Herbert', 'type': 'ring',
        'call_id': 'old', 'data': null, 'at': t.subtract(const Duration(seconds: 41)).millisecondsSinceEpoch});
    await amina.check();
    expect(b.c.read(callProvider), isNull);
  });

  testWidgets('answered before the details came, a dropped line found again, and a call that cannot connect', (tester) async {
    final a = computer('herbert'), b = computer('amina');
    addTearDown(a.c.dispose);
    addTearDown(b.c.dispose);
    final herbert = a.c.read(callProvider.notifier), amina = b.c.read(callProvider.notifier);

    cloud.relay = false; // this cloud has no relay for mobile data
    // Only the ring has arrived when Amina answers: she connects as soon as the offer comes.
    await amina.onMessage(CallMessage(id: 1, from: 'herbert', fromName: 'Herbert', type: 'ring', callId: 'c1', at: t));
    await amina.answer();
    expect(b.links, isEmpty);
    await amina.onMessage(CallMessage(id: 2, from: 'herbert', fromName: 'Herbert', type: 'offer', callId: 'c1', data: {'type': 'offer', 'sdp': 'late'}, at: t));
    expect(b.links.single.did.last, 'answer late');
    expect(cloud.sentBy('amina'), ['answer']);
    // no sound path within 25 seconds: it fails with the reason, and stays on screen until closed
    await wait(tester, const Duration(seconds: 25));
    expect(b.c.read(callProvider)!.status, CallStatus.failed);
    expect(b.c.read(callProvider)!.reason, contains('need the call relay'));
    expect(cloud.sentBy('amina').last, 'hangup');
    await wait(tester, const Duration(seconds: 5));
    expect(b.c.read(callProvider), isNotNull);
    amina.close();
    expect(b.c.read(callProvider), isNull);

    // A live call loses the network: after 3 seconds the caller finds a new route without hanging up.
    await herbert.start('amina', 'Amina Nalwoga');
    await tester.pump();
    await amina.check();
    await amina.answer();
    await herbert.check();
    a.links.last.onPath!(VoicePath.connected);
    b.links.last.onPath!(VoicePath.connected);
    a.links.last.onPath!(VoicePath.disconnected);
    expect(a.c.read(callProvider)!.label(t), 'Reconnecting…');
    await wait(tester, const Duration(seconds: 3));
    expect(a.links.last.did.last, 'reoffer');
    await amina.check();
    expect(b.links.last.did.last, 'answer v=0 restart');
    await herbert.check();
    expect(a.links.last.did.last, 'accept v=0 answer');
    a.links.last.onPath!(VoicePath.connected);
    expect(a.c.read(callProvider)!.weak, isFalse);
    await wait(tester, const Duration(seconds: 13));
    expect(a.c.read(callProvider)!.status, CallStatus.live, reason: 'found again in time: the call goes on');

    // Lost for good: 12 seconds after the new route is tried, the call ends with the reason.
    a.links.last.onPath!(VoicePath.disconnected);
    await wait(tester, const Duration(seconds: 15));
    expect(a.c.read(callProvider)!.status, CallStatus.failed);
    expect(a.c.read(callProvider)!.reason, startsWith('The call dropped'));
  });

  testWidgets('without their own RxPOS sign-in a person cannot call, and nobody calls themselves', (tester) async {
    final a = computer('herbert');
    addTearDown(a.c.dispose);
    final calls = a.c.read(callProvider.notifier);
    expect(await calls.start('herbert', 'Herbert'), 'You cannot call yourself');
    a.c.read(callPassesProvider.notifier).drop('herbert');
    expect(calls.canCall, isFalse);
    expect(await calls.start('amina', 'Amina Nalwoga'), contains('your own sign-in to the pharmacy account'));
    expect(a.c.read(callProvider), isNull);
    // A pass RxPOS no longer takes: the call fails with what to do.
    a.c.read(callPassesProvider.notifier).keep('herbert', 'u.old');
    await calls.start('amina', 'Amina Nalwoga');
    await tester.pump();
    expect(a.c.read(callProvider)!.status, CallStatus.failed);
    expect(a.c.read(callProvider)!.reason, 'Sign in with your own account to make calls.');
  });

  testWidgets('the call screen: who is calling, Answer and Decline, then Mute and Hang up', (tester) async {
    final b = computer('amina');
    addTearDown(b.c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: b.c,
      child: const MaterialApp(home: Scaffold(body: Stack(children: [SizedBox.expand(), Positioned.fill(child: CallOverlay())]))),
    ));
    expect(find.text('Incoming call'), findsNothing);
    await b.c.read(callProvider.notifier).onMessage(CallMessage(id: 1, from: 'herbert', fromName: 'Herbert', type: 'offer', callId: 'c1',
        data: {'type': 'offer', 'sdp': 'v=0'}, at: t));
    await tester.pump();
    expect(find.text('Herbert'), findsOneWidget);
    expect(find.text('H'), findsOneWidget); // the initial in the round badge
    expect(find.text('Incoming call'), findsOneWidget);
    expect(find.byTooltip('Decline'), findsOneWidget);
    await tester.tap(find.byTooltip('Answer'));
    await tester.pump();
    expect(find.text('Connecting…'), findsOneWidget);
    b.links.single.onPath!(VoicePath.connected);
    await tester.pump();
    expect(find.text('0:00'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(find.byTooltip('Unmute'), findsOneWidget);
    await tester.tap(find.byTooltip('Hang up'));
    await tester.pump();
    expect(find.text('Call ended'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Call ended'), findsNothing);
  });
}
