import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart' show DayStyle;
import '../../data/audit.dart';
import '../../state/app_state.dart';
import '../../state/look.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/common.dart';

/// Settings > Look and colours: the looks this pharmacy's tills may use and the one a new computer starts on.
/// Each person still picks light, dark or Windows' setting, and a look, on their own computer from the top bar.
class LookPage extends ConsumerWidget {
  const LookPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final pharmacy = PharmacyLooks.read(db);
    final choice = ref.watch(lookChoiceProvider);
    final night = ref.watch(nightHoursProvider);
    final allowed = pharmacy.allowed.isEmpty ? [for (final f in Looks.families) f.id] : pharmacy.allowed;

    void save(List<String> ids, String def) {
      final problem = PharmacyLooks.save(db, ids, def);
      if (problem != null) {
        notify(context, problem, problem: true);
        return;
      }
      final s = ref.read(sessionProvider);
      audit(db, userId: s.userId, action: 'settings.looks', summary: 'Looks allowed: ${ids.length}; new computers start on '
          '${Looks.family(def).name}', now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
    }

    final groups = <String, List<LookFamily>>{};
    for (final f in Looks.families) {
      groups.putIfAbsent(f.group, () => []).add(f);
    }

    return PageFrame(
      title: 'Look and colours',
      child: ListView(children: [
        FormSection(
          title: 'On this computer',
          note: 'Light or dark, dates and text size are this computer\'s own; they are also in the look menu at the top.',
          children: [
            FormRow(
              label: 'Light or dark',
              controlWidth: 560,
              child: Choice<LookMode>(
                options: [for (final m in LookMode.values) (m, m.label)],
                value: choice.mode,
                onChanged: (m) => ref.read(lookChoiceProvider.notifier).setMode(m),
              ),
            ),
            FormRow(
              label: 'Dates',
              help: 'How days are written on this computer\'s screens',
              controlWidth: 560,
              child: Choice<DayStyle>(
                options: [for (final d in DayStyle.values) (d, d.example)],
                value: ref.watch(dayStyleProvider),
                onChanged: (d) => ref.read(dayStyleProvider.notifier).set(d),
              ),
            ),
            FormRow(
              label: 'My text size',
              help: 'Each person\'s own, on this computer',
              controlWidth: 560,
              child: Choice<TextSize>(
                options: [for (final t in TextSize.values) (t, t.label)],
                value: ref.watch(textSizeProvider),
                onChanged: (t) => ref.read(textSizeProvider.notifier).set(t),
              ),
            ),
            if (choice.mode == LookMode.night)
              FormRow(
                label: 'Dark hours',
                help: 'Dark from the first hour until the second, every day',
                controlWidth: 300,
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  _Hour(value: night.from, onChanged: (h) => ref.read(nightHoursProvider.notifier).set(NightHours(h, night.to))),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('until')),
                  _Hour(value: night.to, onChanged: (h) => ref.read(nightHoursProvider.notifier).set(NightHours(night.from, h))),
                ]),
              ),
          ],
        ),
        Text('Choose the looks people on this pharmacy\'s tills may pick, and the one a new computer starts on. '
            'Everyone picks light, dark or Windows\' own setting from the top bar, on their own computer.',
            style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 8),
        Row(children: [
          TextButton(
            onPressed: allowed.length == Looks.families.length ? null : () => save([for (final f in Looks.families) f.id], pharmacy.defaultId),
            child: Text(allowed.length == Looks.families.length ? 'Every look is allowed' : 'Allow every look'),
          ),
        ]),
        for (final g in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 8),
            child: Text(g.key, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          Wrap(spacing: 14, runSpacing: 14, children: [
            for (final f in g.value)
              _LookCard(
                family: f,
                allowed: allowed.contains(f.id),
                isDefault: pharmacy.defaultId == f.id,
                mine: choice.family == f.id,
                onAllowed: (v) => save(v ? [...allowed, f.id] : [for (final x in allowed) if (x != f.id) x], pharmacy.defaultId),
                onDefault: () => save(allowed.contains(f.id) ? allowed : [...allowed, f.id], f.id),
                onUse: () => ref.read(lookChoiceProvider.notifier).pick(f.id),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _LookCard extends StatelessWidget {
  const _LookCard(
      {required this.family, required this.allowed, required this.isDefault, required this.mine, required this.onAllowed, required this.onDefault,
      required this.onUse});
  final LookFamily family;
  final bool allowed;
  final bool isDefault;
  final bool mine;
  final ValueChanged<bool> onAllowed;
  final VoidCallback onDefault;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: Motion.normal,
      width: 300,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: mine ? Palette.accent : Palette.line, width: mine ? 2 : 1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: _Mini(look: family.light)),
          const SizedBox(width: 8),
          Expanded(child: _Mini(look: family.dark)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text(family.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600))),
          if (isDefault)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: Palette.accentWash, borderRadius: BorderRadius.circular(6)),
              child: Text('New computers', style: TextStyle(fontSize: 12.5, color: Palette.accent, fontWeight: FontWeight.w600)),
            ),
        ]),
        if (family.core.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              for (final (i, c) in family.core.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Tooltip(
                  message: const ['Main', 'Secondary', 'Accent'][i],
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 14, height: 14, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: Palette.line))),
                    const SizedBox(width: 5),
                    Text(hex(c), style: TextStyle(fontSize: 12.5, color: Palette.quiet, fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
              ],
            ]),
          ),
        // The buttons go under the tick box when the card is too narrow for them beside it.
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(value: allowed, onChanged: (v) => onAllowed(v ?? false), semanticLabel: '${family.name} allowed'),
            const Text('Allowed'),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (!isDefault) TextButton(onPressed: onDefault, child: const Text('Start new ones on it')),
            if (!mine && allowed) TextButton(onPressed: onUse, child: const Text('Use here')),
          ]),
        ]),
      ]),
    );
  }
}

/// A small picture of a page in this look: the menu, a list, and a button.
class _Mini extends StatelessWidget {
  const _Mini({required this.look});
  final Look look;
  @override
  Widget build(BuildContext context) => Container(
        height: 74,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: look.page, borderRadius: BorderRadius.circular(8), border: Border.all(color: look.line)),
        child: Row(children: [
          Container(width: 26, color: look.menu, child: Column(children: [
            const SizedBox(height: 8),
            for (var i = 0; i < 4; i++)
              Container(margin: const EdgeInsets.symmetric(vertical: 3), width: 12, height: 4,
                  decoration: BoxDecoration(color: i == 1 ? look.menuMark : look.menuQuiet, borderRadius: BorderRadius.circular(2))),
          ])),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 46, height: 6, decoration: BoxDecoration(color: look.ink, borderRadius: BorderRadius.circular(3))),
                const SizedBox(height: 6),
                for (var i = 0; i < 3; i++)
                  Container(margin: const EdgeInsets.only(bottom: 4), height: 4, decoration: BoxDecoration(color: [look.chart, look.line, look.chartHi][i], borderRadius: BorderRadius.circular(2))),
                const Spacer(),
                Container(width: 34, height: 12, decoration: BoxDecoration(color: look.accent, borderRadius: BorderRadius.circular(4))),
              ]),
            ),
          ),
        ]),
      );
}

/// A colour as #RRGGBB, as the theme specification writes it.
String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _Hour extends StatelessWidget {
  const _Hour({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => DropdownButton<int>(
        value: value,
        underline: const SizedBox(),
        borderRadius: BorderRadius.circular(10),
        items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
        onChanged: (h) => h == null ? null : onChanged(h),
      );
}
