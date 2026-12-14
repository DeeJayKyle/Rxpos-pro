import 'package:flutter/material.dart';
import '../screen_size.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/setup.dart';
import '../../state/app_state.dart';
import '../setup/setup_wizard.dart';
import '../theme.dart';

/// The owner's list of what is left to set up, at the top of the dashboard until everything is done or it is hidden.
/// While the sample data is in use, it leads with going live.
class SetupChecklistCard extends ConsumerWidget {
  const SetupChecklistCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    ref.watch(dataVersionProvider);
    if (!ref.watch(sessionProvider).can('settings') || setupChecklistHidden(db)) return const SizedBox.shrink();
    final items = setupChecklist(db);
    final trying = setupStage(db) == SetupStage.trying;
    final done = items.where((i) => i.done).length;
    if (done == items.length && !trying) return const SizedBox.shrink();
    final icon = Icon(Icons.rocket_launch_outlined, color: Palette.accent);
    const title = Text('Getting set up', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600));
    final count = Text('$done of ${items.length} done', style: TextStyle(fontSize: 14.5, color: Palette.quiet));
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(value: done / items.length, minHeight: 6, backgroundColor: Palette.line, color: Palette.good),
    );
    final hide = TextButton(
      onPressed: () {
        hideSetupChecklist(db);
        ref.read(dataVersionProvider.notifier).bump();
      },
      child: const Text('Hide'),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
      decoration: Palette.softBox(radius: 14, fill: Palette.card),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ByWidth(least: 520, wide: () => Row(children: [
          icon,
          const SizedBox(width: 10),
          title,
          const SizedBox(width: 12),
          count,
          const SizedBox(width: 12),
          Expanded(child: bar),
          const SizedBox(width: 8),
          hide,
        ]), narrow: () => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // A small phone: the bar goes under the title.
          Row(children: [icon, const SizedBox(width: 10), Expanded(child: title), hide]),
          Row(children: [count, const SizedBox(width: 12), Expanded(child: bar), const SizedBox(width: 8)]),
        ])),
        if (trying) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(Icons.science_outlined, color: Palette.amber),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('You are trying RxPos Pro on sample data. When you are ready, go live: the samples are put aside and '
                    'you set up your own pharmacy.', style: TextStyle(fontSize: 14.5)),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: canGoLive(ref, db) ? '' : 'Going live works in the installed app',
                child: FilledButton(onPressed: canGoLive(ref, db) ? () => openGoLive(context) : null, child: const Text('Go live')),
              ),
            ]),
          ),
        ],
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
