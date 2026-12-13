import '../core/clock.dart';
import 'audit.dart';
import 'care.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';

/// The team calendar: events the team adds, with repeats, plus refills that fall due and batches that expire, which are
/// worked out from the records rather than stored.

enum CalendarKind { event, refill, expiry }

const calendarRepeats = ['none', 'daily', 'weekly', 'monthly', 'yearly'];

String repeatWords(String repeat) => switch (repeat) {
      'daily' => 'Every day',
      'weekly' => 'Every week',
      'monthly' => 'Every month',
      'yearly' => 'Every year',
      _ => 'Once',
    };

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.day,
    this.start,
    this.end,
    this.repeat = 'none',
    this.until,
    this.notes = '',
  });
  final String id;
  final String title;
  final String day;
  final String? start;
  final String? end;
  final String repeat;
  final String? until;
  final String notes;
}

/// One thing on one day.
class CalendarItem {
  const CalendarItem(this.kind, this.day, this.title, {this.start, this.end, this.detail = '', this.eventId});
  final CalendarKind kind;
  final String day;
  final String title;
  final String? start;
  final String? end;
  final String detail;
  final String? eventId;

  bool get allDay => start == null;
}

final _time = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

class TeamCalendar {
  TeamCalendar(this.db);
  final AppDatabase db;

  String save(Session session,
      {String? id,
      required String title,
      required String day,
      String? start,
      String? end,
      String repeat = 'none',
      String? until,
      String notes = '',
      required DateTime now}) {
    final t = title.trim();
    if (t.isEmpty) throw StateError('Give the event a title');
    if (t.length > 120) throw StateError('Keep the title under 120 letters');
    if (DateTime.tryParse(day) == null) throw StateError('Pick a date');
    final s = (start ?? '').trim().isEmpty ? null : start!.trim();
    final e = (end ?? '').trim().isEmpty ? null : end!.trim();
    if (s != null && !_time.hasMatch(s)) throw StateError('Write the start time as 09:30');
    if (e != null && !_time.hasMatch(e)) throw StateError('Write the end time as 17:00');
    if (e != null && s == null) throw StateError('An end time needs a start time');
    if (e != null && e.compareTo(s!) <= 0) throw StateError('The end must be after the start');
    if (!calendarRepeats.contains(repeat)) throw ArgumentError('Unknown repeat');
    final u = repeat == 'none' || (until ?? '').isEmpty ? null : until;
    if (u != null && u.compareTo(day) < 0) throw StateError('A repeat cannot end before the first day');
    if (notes.length > 1000) throw StateError('Keep the notes under 1,000 letters');
    final eventId = id ?? newId();
    db.transaction(() {
      db.execute(
          'INSERT INTO calendar_event (id, title, day, start_time, end_time, repeat, repeat_until, notes, created_by, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET title = excluded.title, day = excluded.day, '
          'start_time = excluded.start_time, end_time = excluded.end_time, repeat = excluded.repeat, '
          'repeat_until = excluded.repeat_until, notes = excluded.notes, updated_at = excluded.updated_at',
          [eventId, t, day, s, e, repeat, u, notes.trim(), session.userId, now.millisecondsSinceEpoch]);
      recordChange(db, now, session.tillCode, 'calendar_event', eventId, rowOf(db, 'calendar_event', eventId));
      audit(db,
          userId: session.userId,
          action: id == null ? 'calendar.added' : 'calendar.changed',
          summary: '${id == null ? 'Added' : 'Changed'} "$t" on $day',
          entity: 'calendar_event',
          entityId: eventId,
          now: now);
    });
    return eventId;
  }

  void delete(Session session, String id, {required DateTime now}) {
    db.transaction(() {
      final r = db.select('SELECT title, day FROM calendar_event WHERE id = ? AND deleted = 0', [id]);
      if (r.isEmpty) throw StateError('That event is not on the calendar');
      db.execute('UPDATE calendar_event SET deleted = 1, updated_at = ? WHERE id = ?', [now.millisecondsSinceEpoch, id]);
      recordChange(db, now, session.tillCode, 'calendar_event', id, rowOf(db, 'calendar_event', id));
      audit(db,
          userId: session.userId,
          action: 'calendar.deleted',
          summary: 'Deleted "${r.first['title']}" on ${r.first['day']}',
          entity: 'calendar_event',
          entityId: id,
          now: now);
    });
  }

  List<CalendarEvent> events() => [
        for (final r in db.select('SELECT * FROM calendar_event WHERE deleted = 0 ORDER BY day, start_time'))
          CalendarEvent(
            id: r['id']! as String,
            title: r['title']! as String,
            day: r['day']! as String,
            start: r['start_time'] as String?,
            end: r['end_time'] as String?,
            repeat: r['repeat']! as String,
            until: r['repeat_until'] as String?,
            notes: r['notes']! as String,
          ),
      ];

  /// Everything from [from] to [to], both included, sorted by day, then all-day items, then by time.
  List<CalendarItem> items({required String from, required String to, String? today, bool refills = true, bool expiries = true}) {
    final out = <CalendarItem>[];
    final a = DateTime.parse(from);
    final b = DateTime.parse(to);
    for (final e in events()) {
      for (final d in occurrences(e, a, b)) {
        out.add(CalendarItem(CalendarKind.event, dayOf(d), e.title, start: e.start, end: e.end, detail: e.notes, eventId: e.id));
      }
    }
    if (refills) {
      // Every refill whose due day falls in the range, however overdue that is from today.
      final t = today ?? from;
      final span = DateTime.parse(t).difference(a).inDays;
      final ahead = b.difference(DateTime.parse(t)).inDays;
      for (final r in Reminders(db).refillsDue(t, overdueDays: span < 0 ? 0 : span, aheadDays: ahead < 0 ? 0 : ahead)) {
        if (r.due.compareTo(from) < 0 || r.due.compareTo(to) > 0) continue;
        out.add(CalendarItem(CalendarKind.refill, r.due, 'Refill: ${r.customer}', detail: r.medicine));
      }
    }
    if (expiries) {
      for (final r in db.select(
          'SELECT p.name, b.expiry, b.batch_no, b.qty FROM batch b JOIN product p ON p.id = b.product_id '
          'WHERE b.qty > 0 AND b.expiry BETWEEN ? AND ? ORDER BY b.expiry, p.name',
          [from, to])) {
        final no = (r['batch_no']! as String).isEmpty ? '' : ' batch ${r['batch_no']},';
        out.add(CalendarItem(CalendarKind.expiry, r['expiry']! as String, 'Expires: ${r['name']}', detail: '$no ${r['qty']} left'.trim()));
      }
    }
    out.sort((x, y) {
      final c = x.day.compareTo(y.day);
      if (c != 0) return c;
      if (x.allDay != y.allDay) return x.allDay ? -1 : 1;
      final s = (x.start ?? '').compareTo(y.start ?? '');
      return s != 0 ? s : x.kind.index.compareTo(y.kind.index);
    });
    return out;
  }

  /// The .ics text for a list of items, for Google, Outlook or a phone.
  String ics(List<CalendarItem> items, {required String pharmacy, required DateTime now}) {
    String esc(String s) => s.replaceAll(r'\', r'\\').replaceAll(';', r'\;').replaceAll(',', r'\,').replaceAll('\n', r'\n');
    String stamp(DateTime t) {
      final u = t.toUtc();
      String p(int n) => n.toString().padLeft(2, '0');
      return '${u.year}${p(u.month)}${p(u.day)}T${p(u.hour)}${p(u.minute)}${p(u.second)}Z';
    }

    final b = StringBuffer()
      ..write('BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//RxPos Pro//Calendar//EN\r\nCALSCALE:GREGORIAN\r\n')
      ..write('X-WR-CALNAME:${esc(pharmacy)}\r\n');
    var n = 0;
    for (final i in items) {
      final day = i.day.replaceAll('-', '');
      b
        ..write('BEGIN:VEVENT\r\n')
        ..write('UID:${i.kind.name}-${n++}-$day@rxpos.pro\r\n')
        ..write('DTSTAMP:${stamp(now)}\r\n');
      if (i.allDay) {
        final next = dayOf(DateTime.parse(i.day).add(const Duration(days: 1))).replaceAll('-', '');
        b.write('DTSTART;VALUE=DATE:$day\r\nDTEND;VALUE=DATE:$next\r\n');
      } else {
        final s = i.start!.replaceAll(':', '');
        final e = (i.end ?? _plusHour(i.start!)).replaceAll(':', '');
        b.write('DTSTART:${day}T${s}00\r\nDTEND:${day}T${e}00\r\n');
      }
      b.write('SUMMARY:${esc(i.title)}\r\n');
      if (i.detail.isNotEmpty) b.write('DESCRIPTION:${esc(i.detail)}\r\n');
      b.write('END:VEVENT\r\n');
    }
    b.write('END:VCALENDAR\r\n');
    return b.toString();
  }

  /// The address that opens Google Calendar with this item filled in.
  Uri googleLink(CalendarItem i) {
    final day = i.day.replaceAll('-', '');
    final dates = i.allDay
        ? '$day/${dayOf(DateTime.parse(i.day).add(const Duration(days: 1))).replaceAll('-', '')}'
        : '${day}T${i.start!.replaceAll(':', '')}00/${day}T${(i.end ?? _plusHour(i.start!)).replaceAll(':', '')}00';
    return Uri.https('calendar.google.com', '/calendar/render',
        {'action': 'TEMPLATE', 'text': i.title, 'dates': dates, if (i.detail.isNotEmpty) 'details': i.detail});
  }
}

String _plusHour(String hhmm) {
  final h = int.parse(hhmm.substring(0, 2));
  return h >= 23 ? '23:59' : '${(h + 1).toString().padLeft(2, '0')}${hhmm.substring(2)}';
}

/// The days an event happens between [a] and [b], both included. A monthly event on the 31st happens on the last day
/// of shorter months; a yearly one on 29 February happens on 28 February in other years.
List<DateTime> occurrences(CalendarEvent e, DateTime a, DateTime b) {
  final first = DateTime.parse(e.day);
  final last = e.until == null ? b : DateTime.parse(e.until!);
  final end = last.isBefore(b) ? last : b;
  if (end.isBefore(a)) return const [];
  final out = <DateTime>[];
  bool inRange(DateTime d) => !d.isBefore(a) && !d.isAfter(end);
  switch (e.repeat) {
    case 'none':
      if (inRange(first)) out.add(first);
    case 'daily' || 'weekly':
      final step = e.repeat == 'daily' ? 1 : 7;
      var k = first.isBefore(a) ? (a.difference(first).inDays + step - 1) ~/ step : 0;
      for (var d = _addDays(first, k * step); !d.isAfter(end); d = _addDays(first, ++k * step)) {
        if (inRange(d)) out.add(d);
      }
    case 'monthly':
      for (var k = 0;; k++) {
        final d = _monthDay(first.year, first.month + k, first.day);
        if (d.isAfter(end)) break;
        if (inRange(d)) out.add(d);
      }
    case 'yearly':
      for (var y = first.year; y <= end.year; y++) {
        final d = _monthDay(y, first.month, first.day);
        if (inRange(d)) out.add(d);
      }
  }
  return out;
}

DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

DateTime _monthDay(int year, int month, int day) {
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day > lastDay ? lastDay : day);
}
