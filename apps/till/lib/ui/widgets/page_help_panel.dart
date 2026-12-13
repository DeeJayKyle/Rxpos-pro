import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/help.dart';
import '../../data/page_help.dart';
import '../../state/app_state.dart';
import '../nav.dart';
import '../theme.dart';
import 'tour.dart';

/// True when the page has something to say beyond its title.
bool hasPageHelp(String pageId) {
  if (pageHelp.containsKey(pageId)) return true;
  try {
    return pageOf(pageId).about.isNotEmpty;
  } on StateError {
    return false;
  }
}

/// The ? beside a page's title: that page's help in a panel on the right, over the page.
Future<void> showPageHelp(BuildContext context, WidgetRef ref, String pageId) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close help',
      barrierColor: Colors.black.withValues(alpha: 0.12),
      transitionDuration: Motion.of(context, const Duration(milliseconds: 220)),
      pageBuilder: (_, _, _) => Align(alignment: Alignment.centerRight, child: _HelpPanel(pageId: pageId)),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0.25, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Motion.curve)),
        child: FadeTransition(opacity: a, child: child),
      ),
    );

class _HelpPanel extends ConsumerWidget {
  const _HelpPanel({required this.pageId});
  final String pageId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = pageOf(pageId);
    final help = pageHelp[pageId];
    final questions = [for (final id in help?.faqs ?? const <String>[]) ...faqs.where((f) => f.id == id)];
    return Material(
      color: Palette.page,
      elevation: 12,
      child: SizedBox(
        width: 440,
        height: double.infinity,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 12, 8),
              child: Row(children: [
                Icon(Icons.help_outline, color: Palette.accent),
                const SizedBox(width: 10),
                Expanded(child: Text(page.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
                IconButton(tooltip: 'Close · Esc', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
            ),
            const Divider(),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(24, 12, 24, 24), children: [
                if (page.about.isNotEmpty) ...[
                  Text(page.about, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
                  const SizedBox(height: 14),
                ],
                for (final (i, step) in (help?.steps ?? const <String>[]).indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: Palette.accentWash, shape: BoxShape.circle),
                        child: Text('${i + 1}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.accent)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(step, style: const TextStyle(fontSize: 15.5, height: 1.35))),
                    ]),
                  ),
                if (questions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Questions people ask', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Palette.quiet)),
                  const SizedBox(height: 4),
                  for (final f in questions)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 10),
                      shape: const Border(),
                      title: Text(f.question, style: const TextStyle(fontSize: 15.5)),
                      children: [Text(f.answer, style: TextStyle(fontSize: 15, color: Palette.quiet, height: 1.35))],
                    ),
                ],
              ]),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Row(children: [
                if (pageId == 'sell.till')
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      ref.read(tourRequestProvider.notifier).start();
                    },
                    icon: const Icon(Icons.tour_outlined, size: 20),
                    label: const Text('Show the till tour'),
                  ),
                const Spacer(),
                if (mayOpen(ref.read(sessionProvider), 'team.help'))
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      ref.read(pageProvider.notifier).open('team.help');
                    },
                    child: const Text('All help and support'),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
