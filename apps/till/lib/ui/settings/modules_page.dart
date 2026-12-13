import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';

/// Settings > Modules on or off: the administrator hides the parts of the app this pharmacy does not use, for
/// everyone on every till. Nothing is deleted: turning a module back on brings back its page and its history.
class ModulesPage extends ConsumerWidget {
  const ModulesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final off = {for (final m in (db.setting('modules.off') as List<Object?>?) ?? const []) m.toString()};
    void change(String id, bool on) {
      final next = {...off};
      if (on) {
        next.remove(id);
      } else {
        next.add(id);
      }
      db.setSetting('modules.off', next.toList()..sort());
      ref.read(sessionProvider.notifier).refresh();
      ref.read(dataVersionProvider.notifier).bump();
    }

    return PageFrame(
      title: 'Modules on or off',
      child: ListView(children: [
        const Text('Turn off what this pharmacy does not use, and its page leaves the menu for everyone on every till. '
            'Nothing is deleted, and turning it back on brings everything back.',
            style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 18),
        for (final s in sections)
          if (s.pages.any((p) => p.optional)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Text(s.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            for (final p in s.pages.where((p) => p.optional))
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 720,
                  child: FormSwitch(label: p.title, help: p.about, value: !off.contains(p.id), onChanged: (v) => change(p.id, v)),
                ),
              ),
          ],
      ]),
    );
  }
}
