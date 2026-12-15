import 'dart:convert';

import '../core/clock.dart';
import 'database.dart';
import 'sales.dart' show Session, newId;

/// The message a reply quotes, as the RxPOS apps keep it: who wrote it and its first 140 letters.
class ChatQuote {
  const ChatQuote({required this.id, required this.fromName, required this.text});
  final String id;
  final String fromName;
  final String text;

  Map<String, Object?> toJson() => {'id': id, 'fromName': fromName, 'text': text};
  static ChatQuote? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = '${v['id'] ?? ''}';
    if (id.isEmpty) return null;
    return ChatQuote(id: id, fromName: '${v['fromName'] ?? ''}', text: '${v['text'] ?? ''}');
  }
}

class TeamMessage {
  const TeamMessage({required this.id, required this.at, required this.fromId, required this.fromName, required this.text,
      required this.deleted, required this.sent, required this.edited, this.conv = 'team', this.replyTo, this.forwarded = false,
      this.rec = const {}});
  final String id;
  final DateTime at;
  final String fromId;
  final String fromName;
  final String text;
  final bool deleted;
  final bool sent;
  final bool edited;
  final String conv;
  final ChatQuote? replyTo;
  final bool forwarded;

  /// RxPOS's own record of the message, when it came from there (attachments and calls are shown from it).
  final Map<String, Object?> rec;

  /// A call made in the RxPOS apps ({status, secs}), shown as a line in the conversation.
  Map<String, Object?>? get call => rec['call'] is Map ? (rec['call']! as Map).cast<String, Object?>() : null;
  Map<String, Object?>? get attachment => rec['attachment'] is Map ? (rec['attachment']! as Map).cast<String, Object?>() : null;

  static String callText(Map<String, Object?> c) {
    final status = '${c['status'] ?? ''}';
    if (status == 'done') {
      final secs = c['secs'] is num ? (c['secs']! as num).round() : 0;
      return 'Voice call · ${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    }
    return status == 'declined' || status == 'busy' ? 'Call not answered' : 'Missed voice call';
  }

  /// One line about the message, as the RxPOS apps show it in the list, a reply and the pinned bar.
  String get preview {
    if (deleted) return 'This message was deleted';
    final c = call;
    if (c != null) return '📞 ${callText(c)}';
    final a = attachment;
    if (a != null) {
      final what = a['voice'] == true
          ? '🎤 Voice note'
          : '${a['type'] ?? ''}'.startsWith('image/')
              ? '📷 Photo'
              : '📎 ${a['name'] ?? 'File'}';
      return text.isNotEmpty && text != 'Voice note' ? '$what: $text' : what;
    }
    return text;
  }
}

/// One person's reaction and star on a message.
class ChatMark {
  const ChatMark({required this.userId, required this.userName, required this.emoji, required this.star});
  final String userId;
  final String userName;
  final String emoji;
  final bool star;
}

class ChatPin {
  const ChatPin({required this.msgId, required this.by, required this.at});
  final String msgId;
  final String by;
  final DateTime at;
}

/// A conversation in the list: General, or a private chat with one colleague.
class ChatConversation {
  const ChatConversation({required this.id, required this.name, required this.last, required this.unread, this.peerId});
  final String id;
  final String name;
  final TeamMessage? last;
  final int unread;
  final String? peerId;
}

/// The team chat shared with the RxPOS apps: their General conversation ("team") and private chats between two people
/// (`dm:<id>:<id>`), with replies, forwards, reactions, stars, pins and read ticks. Everything goes up and comes down
/// with the RxPOS link; without the link it stays on this PC.
class TeamChat {
  TeamChat(this.db);
  final AppDatabase db;
  static const maxLength = 4000;
  static const reactions = ['👍', '❤️', '😂', '😮', '🙏', '✅'];

  /// RxPOS: your own messages can be edited for 24 hours and deleted for everyone for 48.
  static const editHours = 24, unsendHours = 48;

  static String dmId(String a, String b) => 'dm:${([a, b]..sort()).join(':')}';

  static bool isConv(String conv) => conv == 'team' || conv.startsWith('dm:');

  TeamMessage _row(Map<String, Object?> r) {
    Map<String, Object?> rec = const {};
    final raw = r['rec'] as String?;
    if (raw != null && raw.isNotEmpty) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) rec = v.cast<String, Object?>();
      } on FormatException {
        // kept as it is
      }
    }
    ChatQuote? quote;
    final q = r['reply_to'] as String?;
    if (q != null && q.isNotEmpty) {
      try {
        quote = ChatQuote.fromJson(jsonDecode(q));
      } on FormatException {
        quote = null;
      }
    }
    return TeamMessage(
      id: r['id']! as String,
      at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
      fromId: r['from_id']! as String,
      fromName: r['from_name']! as String,
      text: r['text']! as String,
      deleted: r['deleted'] == 1,
      sent: r['sent_at'] != null,
      edited: r['deleted'] != 1 && (r['edited_at'] != null || (r['updated_at']! as int) > (r['at']! as int)),
      conv: r['conv'] as String? ?? 'team',
      replyTo: quote,
      forwarded: r['forwarded'] == 1,
      rec: rec,
    );
  }

  TeamMessage? byId(String id) => db.select('SELECT * FROM team_message WHERE id = ?', [id]).map(_row).firstOrNull;

  /// The latest messages of one conversation, oldest first, without those the person deleted for themselves.
  List<TeamMessage> latest({String conv = 'team', String? userId, int limit = 300}) => [
        for (final r in db.select(
            'SELECT * FROM (SELECT * FROM team_message m WHERE conv = ? '
            'AND NOT EXISTS (SELECT 1 FROM team_hidden h WHERE h.msg_id = m.id AND h.user_id = ?) ORDER BY at DESC LIMIT ?) ORDER BY at',
            [conv, userId ?? '', limit]))
          _row(r),
      ];

  String send(Session session, String text, {String conv = 'team', TeamMessage? replyTo, DateTime? now}) {
    final t = text.trim();
    if (t.isEmpty) throw ArgumentError('Type a message');
    if (t.length > maxLength) throw ArgumentError('A message is at most $maxLength letters');
    _canWrite(session, conv);
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final id = newId();
    db.execute('INSERT INTO team_message (id, at, from_id, from_name, text, updated_at, conv, reply_to) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', [
      id, at, session.userId, session.userName, t, at, conv,
      replyTo == null ? null : jsonEncode(quoteOf(replyTo, session).toJson()),
    ]);
    return id;
  }

  /// A photo, file or voice note already sent to the RxPOS cloud ([attachment] is {path, name, type, size}, and voice and
  /// duration for a voice note), with words beside it if any. Returns the new id.
  String sendFile(Session session, Map<String, Object?> attachment, {String text = '', String conv = 'team', TeamMessage? replyTo, DateTime? now}) {
    final t = text.trim();
    if (t.length > maxLength) throw ArgumentError('A message is at most $maxLength letters');
    final path = attachment['path'];
    if (path is! String || !path.startsWith('/api/files/')) throw ArgumentError('That file was not sent to the cloud');
    _canWrite(session, conv);
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final id = newId();
    db.execute('INSERT INTO team_message (id, at, from_id, from_name, text, updated_at, conv, reply_to, rec) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)', [
      id, at, session.userId, session.userName, t.isEmpty && attachment['voice'] == true ? 'Voice note' : t, at, conv,
      replyTo == null ? null : jsonEncode(quoteOf(replyTo, session).toJson()),
      jsonEncode({'attachment': attachment}),
    ]);
    return id;
  }

  /// The call line in a private chat ("Missed voice call", "Voice call · 2:31"), as RxPOS writes it: one per call, by
  /// the caller. [status] is RxPOS's word: done (talked), no answer, declined, busy, failed or ended.
  void logCall(Session session, String peerId, String callId, String status, int secs, {DateTime? now}) {
    final conv = dmId(session.userId, peerId);
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    db.execute(
        "INSERT OR IGNORE INTO team_message (id, at, from_id, from_name, text, updated_at, conv, rec) VALUES (?, ?, ?, ?, '', ?, ?, ?)", [
      'call-$callId', at, session.userId, session.userName, at, conv,
      jsonEncode({
        'call': {'status': status, 'secs': secs},
      }),
    ]);
  }

  void _canWrite(Session session, String conv) {
    if (!isConv(conv)) throw ArgumentError('That conversation is not a team chat');
    if (conv.startsWith('dm:') && !conv.substring(3).split(':').contains(session.userId)) {
      throw ArgumentError('That private chat is between two other people');
    }
  }

  /// What a reply shows of the message it answers.
  static ChatQuote quoteOf(TeamMessage m, Session session) {
    final p = m.preview;
    return ChatQuote(id: m.id, fromName: m.fromId == session.userId ? 'You' : m.fromName, text: p.length > 140 ? p.substring(0, 140) : p);
  }

  /// Sends a copy of [m] to each conversation, marked "Forwarded". Returns the new ids.
  List<String> forward(Session session, TeamMessage m, List<String> convs, {DateTime? now}) {
    if (m.deleted) throw ArgumentError('A deleted message cannot be forwarded');
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final ids = <String>[];
    for (final c in convs) {
      _canWrite(session, c);
      final id = newId();
      final a = m.attachment;
      db.execute(
          'INSERT INTO team_message (id, at, from_id, from_name, text, updated_at, conv, forwarded, rec) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)',
          [id, at, session.userId, session.userName, m.text, at, c, a == null ? null : jsonEncode({'attachment': a})]);
      ids.add(id);
    }
    return ids;
  }

  /// Edits (within 24 hours) or deletes for everyone (within 48 hours) one of the person's own messages.
  void change(Session session, String id, {String? text, bool delete = false, DateTime? now}) {
    final m = byId(id);
    if (m == null || m.fromId != session.userId || m.call != null) throw ArgumentError('Only your own messages can be changed');
    if (m.deleted) throw ArgumentError('That message was deleted');
    final when = now ?? DateTime.now();
    final minutes = when.difference(m.at).inMinutes;
    final at = when.millisecondsSinceEpoch;
    if (delete) {
      if (minutes >= unsendHours * 60) {
        throw ArgumentError('Messages can be deleted for everyone for $unsendHours hours. Delete it for yourself instead.');
      }
      db.execute("UPDATE team_message SET text = '', deleted = 1, reply_to = NULL, updated_at = ?, sent_at = NULL WHERE id = ?", [at, id]);
    } else {
      if (minutes >= editHours * 60) throw ArgumentError('Messages can be edited for $editHours hours after they are sent');
      final t = (text ?? '').trim();
      if (t.isEmpty || t.length > maxLength) throw ArgumentError('Type a message');
      db.execute('UPDATE team_message SET text = ?, edited_at = ?, updated_at = ?, sent_at = NULL WHERE id = ?', [t, at, at, id]);
    }
  }

  /// Whether the person may still edit, or delete for everyone, their own message.
  static bool canEdit(TeamMessage m, Session s, DateTime now) =>
      m.fromId == s.userId && !m.deleted && m.call == null && m.attachment == null && m.text.isNotEmpty && now.difference(m.at).inMinutes < editHours * 60;
  static bool canUnsend(TeamMessage m, Session s, DateTime now) =>
      m.fromId == s.userId && !m.deleted && m.call == null && now.difference(m.at).inMinutes < unsendHours * 60;

  /// "Delete for me": the message no longer shows for this person on this computer. Others still see it.
  void hideForMe(Session session, String id, {DateTime? now}) => db.execute(
      'INSERT OR IGNORE INTO team_hidden (msg_id, user_id, at) VALUES (?, ?, ?)', [id, session.userId, (now ?? DateTime.now()).millisecondsSinceEpoch]);

  // ---- reactions and stars

  Map<String, List<ChatMark>> marksIn(String conv) {
    final out = <String, List<ChatMark>>{};
    for (final r in db.select('SELECT * FROM team_mark WHERE conv = ? AND gone = 0 ORDER BY updated_at', [conv])) {
      (out[r['msg_id']! as String] ??= []).add(ChatMark(
          userId: r['user_id']! as String, userName: r['user_name']! as String, emoji: r['emoji']! as String, star: r['star'] == 1));
    }
    return out;
  }

  ChatMark? myMark(Session s, String msgId) {
    final r = db.select('SELECT * FROM team_mark WHERE id = ? AND gone = 0', ['$msgId:${s.userId}']).firstOrNull;
    return r == null ? null : ChatMark(userId: s.userId, userName: s.userName, emoji: r['emoji']! as String, star: r['star'] == 1);
  }

  void _mark(Session s, TeamMessage m, {String? emoji, bool? star, DateTime? now}) {
    final had = myMark(s, m.id);
    final e = emoji ?? had?.emoji ?? '';
    final st = star ?? had?.star ?? false;
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    db.execute(
        'INSERT INTO team_mark (id, msg_id, user_id, user_name, conv, emoji, star, gone, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) '
        'ON CONFLICT (id) DO UPDATE SET user_name = excluded.user_name, emoji = excluded.emoji, star = excluded.star, gone = excluded.gone, '
        'updated_at = excluded.updated_at, sent_at = NULL',
        ['${m.id}:${s.userId}', m.id, s.userId, s.userName, m.conv, e, st ? 1 : 0, e.isEmpty && !st ? 1 : 0, at]);
  }

  /// Puts the person's reaction on a message, or takes it off when it is the same one.
  void react(Session s, TeamMessage m, String emoji, {DateTime? now}) {
    if (m.deleted) throw ArgumentError('That message was deleted');
    _mark(s, m, emoji: myMark(s, m.id)?.emoji == emoji ? '' : emoji, now: now);
  }

  /// Stars or unstars a message for the person. Returns whether it is starred now.
  bool star(Session s, TeamMessage m, {DateTime? now}) {
    final on = !(myMark(s, m.id)?.star ?? false);
    _mark(s, m, star: on, now: now);
    return on;
  }

  // ---- pins

  List<ChatPin> pins(String conv) => [
        for (final r in db.select('SELECT * FROM team_pin WHERE conv = ? AND gone = 0 ORDER BY at DESC', [conv]))
          ChatPin(msgId: r['msg_id']! as String, by: r['by_name']! as String, at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int)),
      ];

  /// Pins a message in its conversation for everyone, or unpins it. Returns whether it is pinned now.
  bool pin(Session s, TeamMessage m, {DateTime? now}) {
    final id = '${m.conv}:${m.id}';
    final on = db.select('SELECT 1 FROM team_pin WHERE id = ? AND gone = 0', [id]).isEmpty;
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    db.execute(
        'INSERT INTO team_pin (id, conv, msg_id, by_name, at, gone, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL) '
        'ON CONFLICT (id) DO UPDATE SET by_name = excluded.by_name, at = excluded.at, gone = excluded.gone, updated_at = excluded.updated_at, sent_at = NULL',
        [id, m.conv, m.id, s.userName, at, on ? 0 : 1, at]);
    return on;
  }

  // ---- read ticks and unread counts

  int _readAt(String conv, String userId) =>
      (db.select('SELECT at FROM team_read WHERE id = ?', ['$conv:$userId']).firstOrNull?['at'] as int?) ?? 0;

  /// The person has seen the conversation up to its newest message (shared, so the writers get their read ticks).
  void markRead(Session s, String conv, {DateTime? now}) {
    final last = db.select('SELECT MAX(at) AS a FROM team_message WHERE conv = ?', [conv]).first['a'] as int?;
    if (last == null || last <= _readAt(conv, s.userId)) return;
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    db.execute(
        'INSERT INTO team_read (id, conv, user_id, at, updated_at, sent_at) VALUES (?, ?, ?, ?, ?, NULL) '
        'ON CONFLICT (id) DO UPDATE SET at = excluded.at, updated_at = excluded.updated_at, sent_at = NULL',
        ['$conv:${s.userId}', conv, s.userId, last, at]);
  }

  /// Who else has read [m] (their read mark is at or after it).
  List<String> seenBy(TeamMessage m) => [
        for (final r in db.select('SELECT user_id FROM team_read WHERE conv = ? AND user_id <> ? AND at >= ?',
            [m.conv, m.fromId, m.at.millisecondsSinceEpoch]))
          r['user_id']! as String,
      ];

  int unread(String conv, String userId) => db.select(
      'SELECT COUNT(*) AS n FROM team_message m WHERE conv = ? AND from_id <> ? AND deleted = 0 AND at > ? '
      'AND NOT EXISTS (SELECT 1 FROM team_hidden h WHERE h.msg_id = m.id AND h.user_id = ?)',
      [conv, userId, _readAt(conv, userId), userId]).first['n']! as int;

  /// Unread messages in General and the person's private chats, for the menu badge.
  int unreadAll(String userId) => [for (final c in conversations(userId)) c.unread].fold(0, (a, b) => a + b);

  int unreadSince(DateTime since, String userId) => db.select(
      'SELECT COUNT(*) AS n FROM team_message WHERE at > ? AND from_id <> ? AND deleted = 0',
      [since.millisecondsSinceEpoch, userId]).first['n']! as int;

  /// The colleagues one can message privately: everyone else who can sign in.
  List<({String id, String name})> colleagues(String userId) => [
        for (final r in db.select("SELECT id, name FROM app_user WHERE active = 1 AND id <> ? AND id <> 'rxpos-link' ORDER BY name", [userId]))
          (id: r['id']! as String, name: r['name']! as String),
      ];

  /// General first, then a private chat with each colleague (newest first), as in the RxPOS apps.
  List<ChatConversation> conversations(String userId) {
    TeamMessage? lastOf(String conv) =>
        db.select('SELECT * FROM team_message WHERE conv = ? ORDER BY at DESC LIMIT 1', [conv]).map(_row).firstOrNull;
    final dms = [
      for (final c in colleagues(userId))
        ChatConversation(
            id: dmId(userId, c.id), name: c.name, last: lastOf(dmId(userId, c.id)), unread: unread(dmId(userId, c.id), userId), peerId: c.id),
    ]..sort((a, b) {
        final x = a.last?.at, y = b.last?.at;
        if (x == null || y == null) return x == null && y == null ? a.name.compareTo(b.name) : (x == null ? 1 : -1);
        return y.compareTo(x);
      });
    return [ChatConversation(id: 'team', name: 'General', last: lastOf('team'), unread: unread('team', userId)), ...dms];
  }

  static String dayLabel(DateTime t, DateTime now) {
    final d = dayOf(t), today = dayOf(now);
    if (d == today) return 'Today';
    if (d == dayOf(now.subtract(const Duration(days: 1)))) return 'Yesterday';
    return d;
  }
}
