import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/setup.dart';
import 'package:rxpos_pro/data/team_chat.dart';
import 'package:rxpos_pro/sync/cloud.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

/// The RxPOS cloud as far as the link needs it: it keeps what is posted and hands back what an RxPOS app wrote.
class _FakeRxpos implements CloudTransport {
  final posted = <Map<String, Object?>>[];
  final waiting = <Map<String, Object?>>[];
  @override
  Future<CloudReply> send(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    final b = jsonDecode(utf8.decode(body!)) as Map<String, Object?>;
    posted.addAll((b['changes']! as List).cast<Map<String, Object?>>());
    final out = [...waiting];
    waiting.clear();
    return CloudReply(200, utf8.encode(jsonEncode({'changes': out, 'cursor': 1, 'applied': 0})));
  }

  Map<String, Object?>? last(String t, String id) => posted.lastWhere((c) => c['t'] == t && c['id'] == id, orElse: () => const {});
}

void main() {
  final now = DateTime(2026, 12, 15, 9);
  DateTime at(int m) => now.add(Duration(minutes: m));

  (AppDatabase, Session, Session) pharmacy() {
    final db = AppDatabase.memory();
    startPharmacy(db, const SetupDetails(pharmacy: 'Trial Pharmacy', branch: 'Main', ownerName: 'Herbert', ownerPin: '2580'), now: now);
    final owner = Session.forUser(db, db.select("SELECT id FROM app_user WHERE role = 'owner'").first['id']! as String);
    db.execute("INSERT INTO app_user (id, name, role, max_discount_pct, active, updated_at) VALUES ('amina', 'Amina Nalwoga', 'cashier', 0, 1, 0)");
    return (db, owner, Session.forUser(db, 'amina'));
  }

  test('private chats, replies, reactions, stars, pins, read ticks and the 24 and 48 hour limits, as in RxPOS', () {
    final (db, herbert, amina) = pharmacy();
    final chat = TeamChat(db);
    final dm = TeamChat.dmId(herbert.userId, 'amina');
    expect(dm, TeamChat.dmId('amina', herbert.userId));
    expect([for (final c in chat.conversations(herbert.userId)) c.name], ['General', 'Amina Nalwoga']);

    final hi = chat.send(herbert, 'Can you count shelf B1?', conv: dm, now: at(1));
    expect(chat.unread(dm, 'amina'), 1);
    expect(chat.unreadAll('amina'), 1);
    expect(chat.seenBy(chat.byId(hi)!), isEmpty); // one tick
    chat.markRead(amina, dm, now: at(2));
    expect(chat.unread(dm, 'amina'), 0);
    expect(chat.seenBy(chat.byId(hi)!), ['amina']); // two ticks

    final ok = chat.send(amina, 'Yes, after lunch', conv: dm, replyTo: chat.byId(hi), now: at(3));
    final reply = chat.byId(ok)!;
    expect(reply.replyTo!.fromName, 'Herbert');
    expect(reply.replyTo!.text, 'Can you count shelf B1?');
    expect(() => chat.send(amina, 'peek', conv: 'dm:x:y'), throwsArgumentError); // someone else's private chat

    chat.react(herbert, reply, '👍', now: at(4));
    expect(chat.marksIn(dm)[ok]!.single.emoji, '👍');
    chat.react(herbert, reply, '👍', now: at(5)); // the same one again takes it off
    expect(chat.marksIn(dm)[ok], isNull);
    expect(chat.star(herbert, reply, now: at(6)), isTrue);
    expect(chat.myMark(herbert, ok)!.star, isTrue);
    expect(chat.pin(amina, reply, now: at(7)), isTrue);
    expect(chat.pins(dm).single.by, 'Amina Nalwoga');
    expect(chat.pin(amina, reply, now: at(8)), isFalse);
    expect(chat.pins(dm), isEmpty);

    // Forward to General: a copy marked Forwarded.
    final fwd = chat.forward(herbert, reply, ['team'], now: at(9)).single;
    expect(chat.byId(fwd)!.forwarded, isTrue);
    expect(chat.byId(fwd)!.conv, 'team');

    // Edit for 24 hours, delete for everyone for 48; delete for me at any time, for me only.
    expect(() => chat.change(herbert, hi, text: 'Shelf B2', now: now.add(const Duration(hours: 25))), throwsArgumentError);
    chat.change(herbert, hi, text: 'Can you count shelf B2?', now: at(10));
    expect(chat.byId(hi)!.edited, isTrue);
    expect(() => chat.change(amina, hi, delete: true, now: at(11)), throwsArgumentError); // not hers
    expect(() => chat.change(herbert, hi, delete: true, now: now.add(const Duration(hours: 49))), throwsArgumentError);
    chat.change(herbert, hi, delete: true, now: at(12));
    expect(chat.byId(hi)!.preview, 'This message was deleted');
    chat.hideForMe(amina, ok, now: at(13));
    expect([for (final m in chat.latest(conv: dm, userId: 'amina')) m.id], [hi]);
    expect([for (final m in chat.latest(conv: dm, userId: herbert.userId)) m.id], [hi, ok]);
  });

  test('chat goes to and comes from the RxPOS apps: private chats, replies, reactions, pins and read marks', () async {
    final (db, herbert, amina) = pharmacy();
    const RxposAccount(url: 'https://rx.example', pharmacy: 'trial', email: 'h@trial.rx', token: 't').save(db);
    db.setSetting('rxpos.started', true);
    db.setSetting('rxpos.sent_seq', db.select('SELECT COALESCE(MAX(seq), 0) AS s FROM change_record').first['s']);
    final cloud = _FakeRxpos();
    final link = RxposSync(db, cloud);
    final chat = TeamChat(db);
    final dm = TeamChat.dmId(herbert.userId, 'amina');
    String iso(int m) => at(m).toUtc().toIso8601String();

    // From an RxPOS app: a photo in the private chat, someone else's private chat, and a client conversation.
    cloud.waiting.addAll([
      {'t': 'messages', 'id': 'rx-1', 'at': iso(1), 'rec': {'id': 'rx-1', 'date': iso(1), 'fromId': 'amina', 'fromName': 'Amina Nalwoga',
        'conv': dm, 'channel': 'team', 'text': 'Delivery note', 'attachment': {'name': 'note.jpg', 'type': 'image/jpeg', 'key': 'k1'},
        'updatedAt': iso(1)}},
      {'t': 'messages', 'id': 'rx-2', 'at': iso(1), 'rec': {'id': 'rx-2', 'date': iso(1), 'fromId': 'pat', 'conv': 'dm:pat:zed', 'text': 'no'}},
      {'t': 'messages', 'id': 'rx-3', 'at': iso(1), 'rec': {'id': 'rx-3', 'date': iso(1), 'fromId': 'x', 'conv': 'client:c1', 'text': 'no'}},
      {'t': 'chatReads', 'id': 'team:amina', 'at': iso(1), 'rec': {'id': 'team:amina', 'conv': 'team', 'userId': 'amina', 'at': iso(30)}},
    ]);
    expect((await link.run(now: () => at(2))).ok, isTrue);
    final photo = chat.byId('rx-1')!;
    expect(photo.preview, '📷 Photo: Delivery note');
    expect(chat.byId('rx-2'), isNull);
    expect(chat.byId('rx-3'), isNull);
    expect(chat.unread(dm, herbert.userId), 1);

    // From here: a reply, a reaction, a star, a pin and the read mark; then editing a message keeps RxPOS's photo.
    final reply = chat.send(herbert, 'Thanks', conv: dm, replyTo: photo, now: at(3));
    chat.react(herbert, photo, '✅', now: at(3));
    chat.pin(herbert, photo, now: at(3));
    chat.markRead(herbert, dm, now: at(3));
    expect(link.waiting, greaterThanOrEqualTo(4));
    expect((await link.run(now: () => at(4))).ok, isTrue);
    expect(link.waiting, 0);
    final sentReply = cloud.last('messages', reply)!['rec']! as Map;
    expect(sentReply['conv'], dm);
    expect((sentReply['replyTo']! as Map)['id'], 'rx-1');
    final mark = cloud.last('chatMarks', 'rx-1:${herbert.userId}')!['rec']! as Map;
    expect([mark['msgId'], mark['emoji'], mark['star'], mark['conv']], ['rx-1', '✅', false, dm]);
    expect((cloud.last('chatPins', '$dm:rx-1')!['rec']! as Map)['msgId'], 'rx-1');
    expect((cloud.last('chatReads', '$dm:${herbert.userId}')!['rec']! as Map)['at'], iso(3)); // up to the newest message, his own reply

    // Amina's ticks on Herbert's message come from her read mark in RxPOS; unpinning there unpins here.
    cloud.waiting.addAll([
      {'t': 'chatReads', 'id': '$dm:amina', 'at': iso(6), 'rec': {'id': '$dm:amina', 'conv': dm, 'userId': 'amina', 'at': iso(3)}},
      {'t': 'chatPins', 'id': '$dm:rx-1', 'at': iso(6), 'deleted': true},
    ]);
    expect((await link.run(now: () => at(6))).ok, isTrue);
    expect(chat.seenBy(chat.byId(reply)!), ['amina']);
    expect(chat.pins(dm), isEmpty);

    // Taking the reaction off goes as a deletion; deleting a message for everyone drops its photo and quote.
    chat.react(herbert, photo, '✅', now: at(7));
    chat.change(herbert, reply, delete: true, now: at(7));
    expect((await link.run(now: () => at(8))).ok, isTrue);
    expect(cloud.last('chatMarks', 'rx-1:${herbert.userId}')!['deleted'], isTrue);
    final gone = cloud.last('messages', reply)!['rec']! as Map;
    expect([gone['deleted'], gone['text'], gone.containsKey('replyTo')], [true, '', false]);
    expect(amina.userId, 'amina');
  });
}
