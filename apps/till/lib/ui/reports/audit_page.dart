import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../data/audit.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';

/// Reports > Audit log: who did what and when, one day at a time, newest first. Nothing here can be changed or removed.
class AuditPage extends ConsumerStatefulWidget {
  const AuditPage({super.key});
  @override
  ConsumerState<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends ConsumerState<AuditPage> {
  late DateTime _day = ref.read(clockProvider)();
  final _search = TextEditingController();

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
    final today = dayOf(ref.watch(clockProvider)());
    final day = dayOf(_day);
    final entries = auditEntries(db, day: day, query: _search.text.trim());
    final time = DateFormat('HH:mm:ss');
    const head = TextStyle(fontSize: 15, color: Palette.quiet);
    return PageFrame(
      title: 'Audit log',
      trailing: Row(children: [
        SizedBox(
          width: 300,
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search names and actions',
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
        const SizedBox(width: 18),
        IconButton(tooltip: 'Day before', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 170,
          child: Text(day == today ? 'Today' : DateFormat('EEE d MMM yyyy').format(_day),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500)),
        ),
        IconButton(tooltip: 'Day after', onPressed: day == today ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            SizedBox(width: 110, child: Text('Time', style: head)),
            SizedBox(width: 200, child: Text('Who', style: head)),
            Expanded(child: Text('What happened', style: head)),
          ]),
        ),
        const Divider(),
        Expanded(
          child: entries.isEmpty
              ? const Center(child: Text('Nothing recorded on this day', style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : ListView.builder(
                  itemCount: entries.length,
                  itemExtent: 46,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    final alert = e.action == 'pin_locked' || e.action == 'void' || e.action == 'pin_wrong';
                    return Row(children: [
                      SizedBox(width: 110, child: Text(time.format(e.at), style: const TextStyle(fontSize: 15.5, color: Palette.quiet))),
                      SizedBox(width: 200, child: Text(e.userName.isEmpty ? '—' : e.userName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5))),
                      Expanded(
                        child: Text(e.summary,
                            overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: alert ? Palette.bad : Palette.ink)),
                      ),
                    ]);
                  },
                ),
        ),
      ]),
    );
  }
}
