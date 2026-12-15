import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../nav.dart';
import '../screen_size.dart';
import 'page_help_panel.dart';

/// Marks a page shown inside another page (a view of the Reports page): its frame drops its own margins and help.
class EmbeddedPage extends InheritedWidget {
  const EmbeddedPage({super.key, required this.title, required super.child});

  /// The name the outer page gives this view: shown in place of the page's own title.
  final String title;
  static EmbeddedPage? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<EmbeddedPage>();
  @override
  bool updateShouldNotify(EmbeddedPage oldWidget) => oldWidget.title != title;
}

/// The frame of every page: its title (with a ? for the page's help), then on the right the page's search,
/// filters or period and its actions (the main action last and solid), and the page itself.
class PageFrame extends ConsumerWidget {
  const PageFrame({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(pageProvider);
    // under a row of tabs the page starts a little higher
    final tabbed = tabsOf(ref.watch(sessionProvider), page).isNotEmpty;
    final outer = EmbeddedPage.of(context);
    final embedded = outer != null;
    final compact = context.isCompact;
    final help = !embedded && hasPageHelp(page)
        ? IconButton(
            tooltip: 'Help with this page',
            iconSize: 19,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            onPressed: () => showPageHelp(context, ref, page),
            icon: const Icon(Icons.help_outline),
          )
        : null;
    if (compact) {
      // A phone: the title on its own line, the page's tools under it sliding sideways, the page below.
      return Padding(
        padding: EdgeInsets.fromLTRB(12, tabbed ? 8 : 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Flexible(
              child: Text(outer?.title ?? title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            ),
            if (help != null) ...[const SizedBox(width: 2), help],
          ]),
          if (trailing != null) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: trailing),
          ],
          const SizedBox(height: 10),
          Expanded(child: child),
        ]),
      );
    }
    return Padding(
      padding: embedded ? EdgeInsets.zero : EdgeInsets.fromLTRB(32, tabbed ? 16 : 24, 32, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // One header height on every page, so the page itself always starts at the same place.
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          // A crowded header shrinks its tools a touch rather than cutting the title or overflowing.
          child: Row(children: [
            Text(outer?.title ?? title, style: TextStyle(fontSize: embedded ? 18 : 22, fontWeight: FontWeight.w600)),
            if (help != null) ...[const SizedBox(width: 4), help],
            const SizedBox(width: 12),
            if (trailing != null)
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: trailing),
                ),
              ),
          ]),
        ),
        SizedBox(height: embedded ? 12 : 18),
        Expanded(child: child),
      ]),
    );
  }
}
