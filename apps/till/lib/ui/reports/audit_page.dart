import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../data/audit.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../../core/money.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Reports > Audit log: who did what and when, one day at a time, newest first, narrowed by person, kind of action, or
/// to the risky ones (marked with a flag). Nothing here can be changed or removed.
class AuditPage extends ConsumerStatefulWidget {
  const AuditPage({super.key});
  @override
  ConsumerState<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends ConsumerState<AuditPage> {
  late DateTime _day = ref.read(clockProvider)();
  final _search = TextEditingController();
  String? _who;
  AuditKind? _kind;
  bool _risky = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _move(int days) => setState(() => _day = _day.add(Duration(days: days)));

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final now = ref.watch(clockProvider)();
    final today = dayOf(now);
    final day = dayOf(_day);
    final entries = auditEntries(db, day: day, query: _search.text.trim(), userId: _who, kind: _kind, riskyOnly: _risky);
    final risky = _risky ? entries.length : entries.where((e) => e.risky).length;
    final people = auditPeople(db);
    final time = DateFormat('HH:mm:ss');
    final filtered = _who != null || _kind != null || _risky || _search.text.trim().isNotEmpty;
    return PageFrame(
      title: 'Audit log',
      trailing: Row(children: [
        SearchBox(controller: _search, hint: 'Search names and actions', width: 280, onChanged: (_) => setState(() {})),
        const SizedBox(width: 14),
        IconButton(tooltip: 'Day before', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 160,
          child: Text(day == today ? 'Today' : DateFormat('EEE d MMM yyyy').format(_day),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500)),
        ),
        IconButton(tooltip: 'Day after', onPressed: day == today ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
        IconButton(
          tooltip: 'Pick a day',
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: () async {
            final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2020), lastDate: now);
            if (d != null) setState(() => _day = d);
          },
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          DropdownButton<String?>(
            value: _who,
            hint: const Text('Everyone'),
            items: [
              const DropdownMenuItem<String?>(child: Text('Everyone')),
              for (final (id, name) in people) DropdownMenuItem<String?>(value: id, child: Text(name)),
            ],
            onChanged: (v) => setState(() => _who = v),
          ),
          const SizedBox(width: 20),
          DropdownButton<AuditKind?>(
            value: _kind,
            hint: const Text('Every kind of action'),
            items: [
              const DropdownMenuItem<AuditKind?>(child: Text('Every kind of action')),
              for (final k in AuditKind.values) DropdownMenuItem<AuditKind?>(value: k, child: Text(k.label)),
            ],
            onChanged: (v) => setState(() => _kind = v),
          ),
          const SizedBox(width: 20),
          FilterChip(
            avatar: Icon(Icons.flag_outlined, size: 18, color: Palette.bad),
            label: const Text('Risky only'),
            selected: _risky,
            onSelected: (v) => setState(() => _risky = v),
          ),
          const Spacer(),
          Text(
            '${counted(entries.length, 'line')}${risky > 0 && !_risky ? ' · $risky risky' : ''}',
            style: TextStyle(fontSize: 15, color: Palette.quiet),
          ),
          if (filtered) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() {
                _who = null;
                _kind = null;
                _risky = false;
                _search.clear();
              }),
              child: const Text('Show all'),
            ),
          ],
        ]),
        const SizedBox(height: 6),
        Expanded(
          child: RowList<AuditEntry>(
            cols: const [Col('', width: 36), Col('Time', width: 100), Col('Who', width: 180), Col('Kind', width: 200), Col('What happened', flex: 4)],
            rows: entries,
            emptyIcon: Icons.history,
            empty: filtered ? 'Nothing on this day matches' : 'Nothing recorded on this day',
            cells: (e) => [
              e.risky
                  ? Semantics(label: 'Risky', child: Icon(Icons.flag, size: 18, color: Palette.bad))
                  : const SizedBox(),
              cellText(time.format(e.at), style: quietCell),
              cellText(e.userName.isEmpty ? '—' : e.userName),
              cellText(e.kind.label, style: quietCell),
              cellText(e.summary, style: e.risky ? TextStyle(fontSize: 15.5, color: Palette.bad) : cellStyle),
            ],
          ),
        ),
      ]),
    );
  }
}
