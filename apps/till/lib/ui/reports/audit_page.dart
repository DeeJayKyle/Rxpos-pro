import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/audit.dart';
import '../../state/app_state.dart';
import '../nav.dart' show mayOpen;
import '../screen_size.dart';
import '../theme.dart';
import '../../core/money.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/common.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;

/// Reports > Reports > Audit Log: who did what and when, one day at a time, newest first, narrowed by person, kind of action, or
/// to the risky ones (marked with a flag). Nothing here can be changed or removed.
class AuditPage extends ConsumerStatefulWidget {
  const AuditPage({super.key});
  @override
  ConsumerState<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends ConsumerState<AuditPage> {
  Period _period = recall('audit.period', Period.today);
  final _search = TextEditingController();
  String? _who;
  AuditKind? _kind;
  bool _risky = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final now = ref.watch(clockProvider)();
    final (from, to) = _period.range(now);
    final entries =
        auditEntries(db, from: from, to: to, query: _search.text.trim(), userId: _who, kind: _kind, riskyOnly: _risky, limit: 5000);
    final risky = _risky ? entries.length : entries.where((e) => e.risky).length;
    final people = auditPeople(db);
    final time = from == to ? DateFormat('HH:mm:ss') : DateFormat('d MMM HH:mm');
    final filtered = _who != null || _kind != null || _risky || _search.text.trim().isNotEmpty;
    return PageFrame(
      title: 'Audit Log',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (mayOpen(ref.watch(sessionProvider), 'reports.safety')) ...[
          OutlinedButton.icon(
              key: const Key('safety-check'),
              onPressed: () => ref.read(pageProvider.notifier).open('reports.safety'),
              icon: const Icon(Icons.health_and_safety_outlined, size: 18),
              label: const Text('Safety check')),
          const SizedBox(width: 8),
        ],
        BusyButton(
          onPressed: () async {
            if (entries.isEmpty) return notify(context, 'Nothing to save');
            final path = await ref.read(returnsOutputProvider)('Audit log $from to $to.csv', auditCsv(entries));
            if (context.mounted) notify(context, 'Saved $path');
          },
          icon: Icons.download_outlined,
          label: 'CSV',
          busyLabel: 'Saving…',
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('audit.period', p))),
          SearchBox(controller: _search, hint: 'Search names and actions', width: 280, onChanged: (_) => setState(() {})),
        ]),
        const SizedBox(height: 6),
        ToolRow(children: [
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
            cols: [const Col('', width: 36), Col(from == to ? 'Time' : 'When', width: from == to ? 100 : 130), const Col('Who', width: 180), const Col('Kind', width: 200), const Col('What happened', flex: 4)],
            rows: entries,
            emptyIcon: Icons.history,
            empty: filtered ? 'Nothing in this time matches' : 'Nothing recorded in this time',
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
