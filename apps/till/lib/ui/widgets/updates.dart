import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../data/updates.dart';
import '../../state/app_state.dart';
import '../../state/update_state.dart';
import '../nav.dart' show mayOpen;
import '../sales/reminders_page.dart' show linkOpenerProvider;
import '../shell.dart' show appVersion;
import '../theme.dart';
import 'common.dart' show notify;
import 'glass.dart';

bool get _android => defaultTargetPlatform == TargetPlatform.android;

/// The top bar's "Update to 1.3.0", shown only when a newer version is out.
class UpdateChip extends ConsumerWidget {
  const UpdateChip({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(updateProvider);
    if (u.status != UpdateStatus.newer || u.latest == null) return const SizedBox.shrink();
    final label = 'Update to ${u.latest!.version}';
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: compact
          ? IconButton(
              key: const Key('update-chip'),
              tooltip: label,
              icon: Icon(Icons.system_update_alt, color: Palette.accent),
              onPressed: () => showUpdate(context, ref),
            )
          : TextButton.icon(
              key: const Key('update-chip'),
              onPressed: () => showUpdate(context, ref),
              icon: Icon(Icons.system_update_alt, size: 19, color: Palette.accent),
              label: Text(label, style: TextStyle(fontSize: 15, color: Palette.accent, fontWeight: FontWeight.w600)),
            ),
    );
  }
}

/// The newer version: what is in it, and its download for this computer (the person installs it; records stay).
Future<void> showUpdate(BuildContext context, WidgetRef ref) async {
  final r = ref.read(updateProvider).latest;
  if (r == null) return;
  final points = r.highlights();
  await showGlass<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('RxPos Pro ${r.version} is out'),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('This ${_android ? 'device' : 'computer'} runs $appVersion. '
              '${_android ? 'Download the new APK and open it to install it over this one.' : 'Download the installer and run it over this one.'} '
              'Sales, stock and settings stay.',
              style: const TextStyle(fontSize: 15.5)),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final p in points)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('•  ', style: TextStyle(fontSize: 15)),
                  Expanded(child: Text(p, style: const TextStyle(fontSize: 15))),
                ]),
              ),
          ],
        ]),
      ),
      actions: [
        if (r.page.isNotEmpty)
          TextButton(onPressed: () => ref.read(linkOpenerProvider)(Uri.parse(r.page)), child: const Text('All that is new')),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Later')),
        FilledButton.icon(
          key: const Key('update-download'),
          onPressed: () async {
            Navigator.pop(c);
            final ok = await ref.read(linkOpenerProvider)(Uri.parse(r.downloadFor(android: _android)));
            if (!ok && context.mounted) notify(context, 'Could not open the download. Open ${r.page} in the browser', problem: true);
          },
          icon: const Icon(Icons.download, size: 18),
          label: Text(_android ? 'Download the APK' : 'Download the installer'),
        ),
      ],
    ),
  );
}

/// Settings > This Device & Updates: the version, a look for a newer one, and its download.
class UpdateRow extends ConsumerWidget {
  const UpdateRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(updateProvider);
    final when = u.at == null ? '' : ' (looked ${DateFormatShort.of(u.at!)})';
    final (text, tone) = switch (u.status) {
      UpdateStatus.unknown => ('Not looked yet', Palette.quiet),
      UpdateStatus.checking => ('Looking…', Palette.quiet),
      UpdateStatus.current => ('This is the newest version$when', Palette.good),
      UpdateStatus.newer => ('${u.latest!.version} is out$when', Palette.accent),
      UpdateStatus.offline => ('Could not look: ${u.problem ?? 'no internet'}', Palette.bad),
    };
    return Row(children: [
      Flexible(child: Text(text, key: const Key('update-state'), style: TextStyle(fontSize: 15.5, color: tone))),
      const SizedBox(width: 14),
      if (u.status == UpdateStatus.newer)
        FilledButton(key: const Key('update-open'), onPressed: () => showUpdate(context, ref), child: const Text('See the update'))
      else
        OutlinedButton(
          key: const Key('update-check'),
          onPressed: u.status == UpdateStatus.checking ? null : () => ref.read(updateProvider.notifier).check(),
          child: const Text('Look for a newer version'),
        ),
    ]);
  }
}

/// Short day and time for "looked at".
abstract final class DateFormatShort {
  static String of(DateTime t) => '${dayShown(dayOf(t))} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// The dashboard's "What's new in 1.3.0", once on each computer after an update (RxPOS's src/whatsnew.ts).
class WhatsNewCard extends ConsumerStatefulWidget {
  const WhatsNewCard({super.key});
  @override
  ConsumerState<WhatsNewCard> createState() => _WhatsNewCardState();
}

class _WhatsNewCardState extends ConsumerState<WhatsNewCard> {
  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    if (!whatsNewDue(db, dayOf(ref.watch(clockProvider)()))) return const SizedBox.shrink();
    final session = ref.watch(sessionProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: Palette.softBox(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.auto_awesome, color: Palette.accent),
              const SizedBox(width: 10),
              const Expanded(child: Text('New in RxPos Pro $whatsNewVersion', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              TextButton(
                key: const Key('whats-new-done'),
                onPressed: () => setState(() => whatsNewSeen(db)),
                child: const Text('Got it'),
              ),
            ]),
            const SizedBox(height: 6),
            for (final (text, page) in whatsNewItems)
              InkWell(
                onTap: mayOpen(session, page)
                    ? () {
                        whatsNewSeen(db);
                        ref.read(pageProvider.notifier).open(page);
                      }
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline, size: 18, color: Palette.good),
                    const SizedBox(width: 10),
                    Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5))),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
