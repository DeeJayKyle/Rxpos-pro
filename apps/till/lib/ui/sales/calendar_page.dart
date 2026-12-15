import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../data/calendar.dart';
import '../../state/app_state.dart';
import '../money/money_widgets.dart' show DayField, pickField;
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'reminders_page.dart' show linkOpenerProvider;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

Color kindColour(CalendarKind k) => switch (k) {
      // lighter tones on a dark look, so small event text stays readable
      CalendarKind.event => Palette.now.dark ? const Color(0xFF4CC9B8) : const Color(0xFF0E8C7F),
      CalendarKind.refill => Palette.now.dark ? const Color(0xFFB7A2F5) : const Color(0xFF7A4FD0),
      CalendarKind.expiry => Palette.amber,
    };

/// Team > Calendar: a month of team events, refills falling due and batches expiring, with the chosen day beside it.
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});
  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  late DateTime _month;
  late String _day;

  @override
  void initState() {
    super.initState();
    final now = ref.read(clockProvider)();
    _month = DateTime(now.year, now.month);
    _day = dayOf(now);
  }

  /// The Monday on or before the first of the month, and 42 days from it.
  (DateTime, DateTime) get _grid {
    final first = DateTime(_month.year, _month.month);
    final start = DateTime(first.year, first.month, first.day - (first.weekday - 1));
    return (start, DateTime(start.year, start.month, start.day + 41));
  }

  Future<void> _edit({CalendarEvent? e, String? day}) async {
    final title = TextEditingController(text: e?.title ?? '');
    final start = TextEditingController(text: e?.start ?? '');
    final end = TextEditingController(text: e?.end ?? '');
    final notes = TextEditingController(text: e?.notes ?? '');
    String? on = e?.day ?? day ?? _day;
    var repeat = e?.repeat ?? 'none';
    String? until = e?.until;
    await showGlass<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: e == null ? 'Add an event' : 'Edit the event',
          width: 560,
          onSave: () {
            if (on == null) return 'Pick a date';
            try {
              TeamCalendar(ref.read(databaseProvider)).save(ref.read(sessionProvider),
                  id: e?.id, title: title.text, day: on!, start: start.text, end: end.text, repeat: repeat, until: until,
                  notes: notes.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              setState(() => _day = on!);
              return null;
            } on StateError catch (err) {
              return err.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field('Title', title, autofocus: e == null),
            Row(children: [
              Expanded(flex: 3, child: DayField(label: 'Date', value: on, onChanged: (v) => set(() => on = v))),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: Field('Starts', start, hint: '09:30, or empty')),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: Field('Ends', end, hint: '10:30')),
            ]),
            Row(children: [
              Expanded(child: pickField<String>('Repeats', repeat, [for (final r in calendarRepeats) (r, repeatWords(r))], (v) => set(() => repeat = v))),
              const SizedBox(width: 12),
              Expanded(
                child: repeat == 'none'
                    ? const SizedBox.shrink()
                    : DayField(label: 'Until', value: until, optional: true, onChanged: (v) => set(() => until = v)),
              ),
            ]),
            Field('Notes', notes, lines: 3),
          ]),
        ),
      ),
    );
    for (final t in [title, start, end, notes]) {
      disposeLater(t.dispose);
    }
  }

  Future<void> _delete(String id) async {
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this event?'),
        content: const Text('A repeating event goes from every day it was on.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Palette.bad), onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    TeamCalendar(ref.read(databaseProvider)).delete(ref.read(sessionProvider), id, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
  }

  Future<void> _ics(TeamCalendar cal) async {
    final now = ref.read(clockProvider)();
    final today = dayOf(now);
    final items = cal.items(from: today, to: dayOf(now.add(const Duration(days: 400))), today: today);
    final path = await ref.read(returnsOutputProvider)('Pharmacy calendar.ics',
        cal.ics(items, pharmacy: ref.read(sessionProvider).pharmacy, now: now));
    if (mounted) {
      notify(context, 'Saved $path. Open it to add everything to Outlook, Google or a phone.');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final cal = TeamCalendar(ref.watch(databaseProvider));
    final today = dayOf(ref.watch(clockProvider)());
    final (start, end) = _grid;
    final items = cal.items(from: dayOf(start), to: dayOf(end), today: today);
    final byDay = <String, List<CalendarItem>>{};
    for (final i in items) {
      (byDay[i.day] ??= []).add(i);
    }
    final events = {for (final e in cal.events()) e.id: e};
    return PageFrame(
      title: 'Calendar',
      trailing: Row(children: [
        IconButton(tooltip: 'Month before', onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)), icon: const Icon(Icons.chevron_left)),
        SizedBox(width: 150, child: Text(DateFormat('MMMM yyyy').format(_month), textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
        IconButton(tooltip: 'Month after', onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1)), icon: const Icon(Icons.chevron_right)),
        TextButton(
          onPressed: () => setState(() {
            final now = ref.read(clockProvider)();
            _month = DateTime(now.year, now.month);
            _day = dayOf(now);
          }),
          child: const Text('Today'),
        ),
        const SizedBox(width: 8),
        IconButton(tooltip: 'Save as a calendar file (.ics)', onPressed: () => _ics(cal), icon: const Icon(Icons.download_outlined)),
        const SizedBox(width: 4),
        FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Add an event')),
      ]),
      child: Panes(labels: const ['Month', 'Day'], crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Column(children: [
            Row(children: [
              for (final d in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
                Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 6, left: 6), child: Text(d, style: quietCell))),
            ]),
            Expanded(
              child: Column(children: [
                for (var w = 0; w < 6; w++)
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (var d = 0; d < 7; d++)
                        Expanded(child: _dayCell(DateTime(start.year, start.month, start.day + w * 7 + d), byDay, today)),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
        const SizedBox(width: 16),
        SizedBox(width: 320, child: _agenda(byDay[_day] ?? const [], events, cal)),
      ]),
    );
  }

  Widget _dayCell(DateTime d, Map<String, List<CalendarItem>> byDay, String today) {
    final key = dayOf(d);
    final list = byDay[key] ?? const <CalendarItem>[];
    final inMonth = d.month == _month.month;
    final picked = key == _day;
    return InkWell(
      onTap: () => setState(() => _day = key),
      onDoubleTap: () => _edit(day: key),
      child: AnimatedContainer(
        duration: Motion.fast,
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 2),
        decoration: BoxDecoration(
          color: picked ? Palette.accentSoft : null,
          border: Border.all(color: picked ? Palette.accent : Palette.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: LayoutBuilder(builder: (context, box) {
          final room = ((box.maxHeight - 22) / 17).floor().clamp(0, 3);
          final shown = list.length > room ? (room > 0 ? room - 1 : 0) : list.length;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (key == today) // today stands out as a filled circle
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Palette.accent, shape: BoxShape.circle),
                child: Text('${d.day}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Palette.onAccent)),
              )
            else
              SizedBox(
                height: 22,
                child: Text('${d.day}',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: inMonth ? Palette.ink : Palette.faint)),
              ),
            for (final i in list.take(shown))
              Tooltip(
                message: i.title,
                waitDuration: const Duration(milliseconds: 400),
                child: Text(i.title,
                    // a lone item may use the room the cell has, so "Staff meeting" is not cut to "Staff meeti..."
                    maxLines: list.length == 1 ? room : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.35, color: kindColour(i.kind))),
              ),
            if (list.length > shown && room > 0)
              Text('+${list.length - shown} more', maxLines: 1, style: TextStyle(fontSize: 12, height: 1.35, color: Palette.quiet)),
          ]);
        }),
      ),
    );
  }

  Widget _agenda(List<CalendarItem> list, Map<String, CalendarEvent> events, TeamCalendar cal) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Palette.softBox(radius: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(DateFormat('EEEE d MMMM').format(DateTime.parse(_day)), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(children: [
          for (final k in CalendarKind.values) ...[
            Container(width: 9, height: 9, decoration: BoxDecoration(color: kindColour(k), shape: BoxShape.circle)),
            const SizedBox(width: 4),
            Text(switch (k) { CalendarKind.event => 'Event', CalendarKind.refill => 'Refill', CalendarKind.expiry => 'Expiry' },
                style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
            const SizedBox(width: 10),
          ],
        ]),
        const Divider(height: 20),
        if (list.isEmpty)
          Text('Nothing on this day. Double-click a day to add an event.', style: quietCell)
        else
          Expanded(
            child: ListView(children: [
              for (final i in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(width: 4, height: 38, margin: const EdgeInsets.only(right: 10, top: 2), color: kindColour(i.kind)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(i.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        Text([
                          if (!i.allDay) i.end == null ? i.start! : '${i.start} to ${i.end}' else 'All day',
                          if (i.eventId != null && events[i.eventId]?.repeat != 'none') repeatWords(events[i.eventId]!.repeat),
                          if (i.detail.isNotEmpty) i.detail,
                        ].join(' · '), style: quietCell),
                      ]),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'More',
                      onSelected: (v) {
                        switch (v) {
                          case 'google':
                            ref.read(linkOpenerProvider)(cal.googleLink(i));
                          case 'edit':
                            _edit(e: events[i.eventId]);
                          case 'delete':
                            _delete(i.eventId!);
                        }
                      },
                      itemBuilder: (c) => [
                        const PopupMenuItem(value: 'google', child: Text('Add to Google Calendar')),
                        if (i.eventId != null) ...[
                          const PopupMenuItem(value: 'edit', child: Text('Edit')),
                          const PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ],
                    ),
                  ]),
                ),
            ]),
          ),
      ]),
    );
  }
}
