import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/setup.dart';
import '../../state/app_state.dart';
import '../theme.dart';

/// The owner's list of what is left to set up, at the top of the dashboard until everything is done or it is hidden.
class SetupChecklistCard extends ConsumerWidget {
  const SetupChecklistCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    ref.watch(dataVersionProvider);
    if (!ref.watch(sessionProvider).can('settings') || setupChecklistHidden(db)) return const SizedBox.shrink();
    final items = setupChecklist(db);
    final done = items.where((i) => i.done).length;
    if (done == items.length) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
      decoration: Palette.softBox(radius: 14, fill: Palette.card),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.rocket_launch_outlined, color: Palette.accent),
          const SizedBox(width: 10),
          const Text('Getting set up', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Text('$done of ${items.length} done', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          const SizedBox(width: 12),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: done / items.length, minHeight: 6, backgroundColor: Palette.line, color: Palette.good),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () {
              hideSetupChecklist(db);
              ref.read(dataVersionProvider.notifier).bump();
            },
            child: const Text('Hide'),
          ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 8, children: [
          for (final i in items)
            Tooltip(
              message: i.why,
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: i.done ? null : () => ref.read(pageProvider.notifier).open(i.page),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: i.done ? Palette.goodSoft : Palette.page,
                    border: Border.all(color: i.done ? Colors.transparent : Palette.line),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(i.done ? Icons.check_circle : Icons.radio_button_unchecked, size: 17, color: i.done ? Palette.good : Palette.quiet),
                    const SizedBox(width: 7),
                    Text(i.label, style: TextStyle(fontSize: 14.5, color: i.done ? Palette.good : Palette.ink, fontWeight: i.done ? null : FontWeight.w600)),
                    if (!i.done) ...[const SizedBox(width: 4), Icon(Icons.chevron_right, size: 16, color: Palette.quiet)],
                  ]),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}
