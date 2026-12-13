import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/stock.dart';
import '../theme.dart';
import '../../core/money.dart';

/// The day a batch shows on: its expiry day, or the 1st for a month-only expiry (YYYY-MM).
DateTime calendarDay(String expiry) => expiry.length == 7 ? DateTime.parse('$expiry-01') : DateTime.parse(expiry.substring(0, 10));

/// For colours and checks a month-only expiry means the last day of that month.
DateTime expiryDay(String expiry) {
  if (expiry.length != 7) return DateTime.parse(expiry.substring(0, 10));
  final first = DateTime.parse('$expiry-01');
  return DateTime(first.year, first.month + 1, 0);
}

enum ExpiryTone { expired, urgent, soon, later }

ExpiryTone expiryTone(String expiry, DateTime today, int warnDays) {
  final d = DateTime(today.year, today.month, today.day);
  final days = expiryDay(expiry).difference(d).inDays;
  if (days < 0) return ExpiryTone.expired;
  if (days <= 30) return ExpiryTone.urgent;
  if (days <= warnDays) return ExpiryTone.soon;
  return ExpiryTone.later;
}

/// The month the calendar opens on: the month of the next batch to expire, or this month when none is coming.
DateTime openingMonth(List<ExpiryRow> rows, DateTime today) {
  final d = DateTime(today.year, today.month, today.day);
  for (final r in rows) {
    if (!expiryDay(r.expiry).isBefore(d)) {
      final c = calendarDay(r.expiry);
      return DateTime(c.year, c.month);
    }
  }
  return DateTime(today.year, today.month);
}

/// A month grid, Monday first. Each batch in stock shows on its expiry day, at most three a day and then "+N more".
class ExpiryCalendar extends StatefulWidget {
  const ExpiryCalendar({super.key, required this.rows, required this.today, required this.warnDays, required this.onPick});
  final List<ExpiryRow> rows;
  final DateTime today;
  final int warnDays;
  final void Function(ExpiryRow row) onPick;

  @override
  State<ExpiryCalendar> createState() => _ExpiryCalendarState();
}

class _ExpiryCalendarState extends State<ExpiryCalendar> {
  late DateTime _month = openingMonth(widget.rows, widget.today);
  String? _openDay; // a day whose "+N more" was pressed

  static (Color, Color) colours(ExpiryTone t) => switch (t) {
        ExpiryTone.expired => (Palette.badSoft, Palette.bad),
        ExpiryTone.urgent => (Palette.amberSoft, Palette.amber),
        ExpiryTone.soon => (Palette.accentWash, Palette.accent),
        ExpiryTone.later => (Palette.goodSoft, Palette.good),
      };

  void _move(int by) => setState(() {
        _month = DateTime(_month.year, _month.month + by);
        _openDay = null;
      });

  @override
  Widget build(BuildContext context) {
    final byDay = <String, List<ExpiryRow>>{};
    for (final r in widget.rows) {
      final c = calendarDay(r.expiry);
      if (c.year != _month.year || c.month != _month.month) continue;
      (byDay['${c.day}'] ??= []).add(r);
    }
    final inMonth = byDay.values.fold(0, (a, l) => a + l.length);
    final first = DateTime(_month.year, _month.month);
    final lead = first.weekday - 1; // Monday first
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final weeks = ((lead + days) / 7).ceil();
    final today = DateTime(widget.today.year, widget.today.month, widget.today.day);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(tooltip: 'Last month', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 210,
          child: AnimatedSwitcher(
            duration: Motion.normal,
            child: Text(DateFormat('MMMM yyyy').format(_month),
                key: ValueKey(_month), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
        ),
        IconButton(tooltip: 'Next month', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
        const SizedBox(width: 10),
        Text(inMonth == 0 ? 'Nothing expires this month' : '$inMonth ${inMonth == 1 ? 'batch expires' : 'batches expire'} this month',
            style: TextStyle(fontSize: 15, color: Palette.quiet)),
        const Spacer(),
        for (final t in ExpiryTone.values) ...[
          Container(width: 12, height: 12, decoration: BoxDecoration(color: colours(t).$2, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 5),
          Text(switch (t) { ExpiryTone.expired => 'Expired', ExpiryTone.urgent => '30 days', ExpiryTone.soon => '${widget.warnDays} days', ExpiryTone.later => 'Later' },
              style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
          const SizedBox(width: 12),
        ],
      ]),
      const SizedBox(height: 6),
      Row(children: [
        for (final d in const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'])
          Expanded(child: Text(d, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: Palette.quiet))),
      ]),
      const SizedBox(height: 4),
      Expanded(
        child: Column(children: [
          for (var w = 0; w < weeks; w++)
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < 7; i++) Expanded(child: _day(w * 7 + i - lead + 1, days, byDay, today)),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _day(int day, int days, Map<String, List<ExpiryRow>> byDay, DateTime today) {
    if (day < 1 || day > days) return const SizedBox.shrink();
    final date = DateTime(_month.year, _month.month, day);
    final isToday = date == today;
    final list = byDay['$day'] ?? const <ExpiryRow>[];
    final open = _openDay == '$day';
    final shown = open ? list : list.take(3).toList();
    return Container(
      margin: const EdgeInsets.all(2),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isToday ? Palette.accent : Palette.line, width: isToday ? 1.6 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$day', style: TextStyle(fontSize: 13, fontWeight: isToday ? FontWeight.w700 : FontWeight.w500, color: isToday ? Palette.accent : Palette.quiet)),
        Expanded(
          child: ClipRect(
            child: ListView(physics: open ? null : const NeverScrollableScrollPhysics(), padding: EdgeInsets.zero, children: [
              for (final r in shown) _chip(r),
              if (!open && list.length > 3)
                InkWell(
                  onTap: () => setState(() => _openDay = '$day'),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('+${list.length - 3} more', style: TextStyle(fontSize: 12.5, color: Palette.accent)),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _chip(ExpiryRow r) {
    final (soft, strong) = colours(expiryTone(r.expiry, widget.today, widget.warnDays));
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Material(
        color: soft,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => widget.onPick(r),
          child: Tooltip(
            message: '${r.name}\n${units(r.qty, r.unit)}${r.batchNo.isEmpty ? '' : ' · batch ${r.batchNo}'}',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: strong, width: 3))),
              child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: Palette.ink)),
            ),
          ),
        ),
      ),
    );
  }
}
