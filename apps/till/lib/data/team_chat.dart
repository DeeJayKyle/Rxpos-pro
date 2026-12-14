import '../core/clock.dart';
import 'database.dart';
import 'sales.dart' show Session, newId;

class TeamMessage {
  const TeamMessage({required this.id, required this.at, required this.fromId, required this.fromName, required this.text,
      required this.deleted, required this.sent, required this.edited});
  final String id;
  final DateTime at;
  final String fromId;
  final String fromName;
  final String text;
  final bool deleted;
  final bool sent;
  final bool edited;
}

/// The team chat shared with the RxPOS apps (their "General" conversation). Messages go up and come down with the
/// RxPOS link; without the link they stay on this PC.
class TeamChat {
  TeamChat(this.db);
  final AppDatabase db;
  static const maxLength = 4000;

  List<TeamMessage> latest({int limit = 300}) => [
        for (final r in db.select('SELECT * FROM (SELECT * FROM team_message ORDER BY at DESC LIMIT ?) ORDER BY at', [limit]))
          TeamMessage(
            id: r['id']! as String,
            at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            fromId: r['from_id']! as String,
            fromName: r['from_name']! as String,
            text: r['text']! as String,
            deleted: r['deleted'] == 1,
            sent: r['sent_at'] != null,
            edited: (r['updated_at']! as int) > (r['at']! as int) && r['deleted'] != 1,
          ),
      ];

  String send(Session session, String text, {DateTime? now}) {
    final t = text.trim();
    if (t.isEmpty) throw ArgumentError('Type a message');
    if (t.length > maxLength) throw ArgumentError('A message is at most $maxLength letters');
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final id = newId();
    db.execute('INSERT INTO team_message (id, at, from_id, from_name, text, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
        [id, at, session.userId, session.userName, t, at]);
    return id;
  }

  /// Edits or deletes (for everyone) one of the person's own messages.
  void change(Session session, String id, {String? text, bool delete = false, DateTime? now}) {
    final r = db.select('SELECT from_id FROM team_message WHERE id = ?', [id]);
    if (r.isEmpty || r.first['from_id'] != session.userId) throw ArgumentError('Only your own messages can be changed');
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (delete) {
      db.execute("UPDATE team_message SET text = '', deleted = 1, updated_at = ?, sent_at = NULL WHERE id = ?", [at, id]);
    } else {
      final t = (text ?? '').trim();
      if (t.isEmpty || t.length > maxLength) throw ArgumentError('Type a message');
      db.execute('UPDATE team_message SET text = ?, updated_at = ?, sent_at = NULL WHERE id = ?', [t, at, id]);
    }
  }

  int unreadSince(DateTime since, String userId) => db.select(
      'SELECT COUNT(*) AS n FROM team_message WHERE at > ? AND from_id <> ? AND deleted = 0',
      [since.millisecondsSinceEpoch, userId]).first['n']! as int;

  static String dayLabel(DateTime t, DateTime now) {
    final d = dayOf(t), today = dayOf(now);
    if (d == today) return 'Today';
    if (d == dayOf(now.subtract(const Duration(days: 1)))) return 'Yesterday';
    return d;
  }
}
