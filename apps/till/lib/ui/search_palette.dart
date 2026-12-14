import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/money.dart';
import '../data/catalog.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'settings/settings_index.dart';
import 'theme.dart';
import 'widgets/forms.dart';
import 'widgets/glass.dart';

/// Ctrl+K: one search for every page and medicine. Enter opens the page, or adds the medicine to the sale.
Future<void> showSearchPalette(BuildContext context, WidgetRef ref) {
  final session = ref.read(sessionProvider);
  final pages = [
    for (final s in visibleSections(session))
      for (final p in s.pages) (s, p),
  ];
  return showGlass<void>(
    context: context,
    builder: (dialogContext) {
      var typed = '';
      var pick = 0;
      return StatefulBuilder(builder: (context, setState) {
        final t = typed.trim().toLowerCase();
        final pageHits = t.isEmpty
            ? pages.take(6).toList()
            : pages.where((e) => e.$2.title.toLowerCase().contains(t) || e.$1.title.toLowerCase().contains(t)).take(6).toList();
        // settings the person may change, so the search can take them straight to the field
        final settingHits = t.length < 2
            ? const <SettingEntry>[]
            : settingsIndex.where((e) => mayOpen(session, e.pageId) && e.matches(t)).take(4).toList();
        final today = dayOf(ref.read(clockProvider)());
        final meds = t.isEmpty ? const <ProductHit>[] : ref.read(catalogProvider).search(t, today, limit: 6);
        final count = pageHits.length + settingHits.length + meds.length;
        final medsFrom = pageHits.length + settingHits.length;
        void choose(int i) {
          Navigator.pop(dialogContext);
          if (i < pageHits.length) {
            ref.read(pageProvider.notifier).open(pageHits[i].$2.id);
          } else if (i < medsFrom) {
            final e = settingHits[i - pageHits.length];
            settingToShow.value = e.label;
            ref.read(pageProvider.notifier).open(e.pageId);
          } else {
            final m = meds[i - medsFrom];
            ref.read(cartProvider.notifier).set(ref.read(cartProvider).add(m, 1));
            ref.read(pageProvider.notifier).open('sell.till');
          }
        }

        return Dialog(
          alignment: const Alignment(0, -0.6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: SizedBox(
            width: 640,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Focus(
                  onKeyEvent: (_, e) {
                    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                    if (e.logicalKey == LogicalKeyboardKey.arrowDown && count > 0) {
                      setState(() => pick = (pick + 1) % count);
                      return KeyEventResult.handled;
                    }
                    if (e.logicalKey == LogicalKeyboardKey.arrowUp && count > 0) {
                      setState(() => pick = (pick - 1 + count) % count);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    autofocus: true,
                    style: const TextStyle(fontSize: 18),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search pages, settings and medicines',
                      border: InputBorder.none,
                    ),
                    onChanged: (v) => setState(() {
                      typed = v;
                      pick = 0;
                    }),
                    onSubmitted: (_) {
                      if (count > 0) choose(pick.clamp(0, count - 1));
                    },
                  ),
                ),
              ),
              const Divider(),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 6), children: [
                  if (pageHits.isNotEmpty) const _Heading('Pages'),
                  for (final (i, e) in pageHits.indexed)
                    _Row(
                      selected: i == pick,
                      icon: e.$1.icon,
                      title: e.$2.title,
                      subtitle: e.$1.title,
                      trailing: e.$2.built ? '' : 'Not built yet',
                      onTap: () => choose(i),
                    ),
                  if (settingHits.isNotEmpty) const _Heading('Settings'),
                  for (final (j, e) in settingHits.indexed)
                    _Row(
                      selected: pageHits.length + j == pick,
                      icon: Icons.tune,
                      title: e.label,
                      subtitle: e.where,
                      trailing: '',
                      onTap: () => choose(pageHits.length + j),
                    ),
                  if (meds.isNotEmpty) const _Heading('Medicines'),
                  for (final (j, m) in meds.indexed)
                    _Row(
                      selected: medsFrom + j == pick,
                      icon: Icons.medication_outlined,
                      title: m.name,
                      subtitle: '${m.detail} · ${m.stock <= 0 ? 'out of stock' : '${m.stock} in stock'}',
                      trailing: 'UGX ${shillings(m.retailPrice)}',
                      onTap: () => choose(medsFrom + j),
                    ),
                  if (count == 0) Padding(padding: const EdgeInsets.all(20), child: Text('Nothing matches', style: TextStyle(color: Palette.quiet))),
                ]),
              ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('Enter opens the page or adds the medicine to the sale · Esc closes',
                    style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
              ),
            ]),
          ),
        );
      });
    },
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
        child: Text(text, style: TextStyle(fontSize: 13, color: Palette.quiet, fontWeight: FontWeight.w600)),
      );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final String trailing;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: selected ? Palette.accentWash : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            child: Row(children: [
              Icon(icon, color: Palette.quiet, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                  Text(subtitle, style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
                ]),
              ),
              Text(trailing, style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
        ),
      );
}
