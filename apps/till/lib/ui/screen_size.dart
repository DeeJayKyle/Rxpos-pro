import 'package:flutter/material.dart';

/// The widths pages lay out for. The Windows till is wide; an Android tablet or countertop till held sideways is
/// wide too; a tablet held upright is medium; a phone is compact.
enum ScreenSize { compact, medium, wide }

ScreenSize screenSizeOf(BuildContext context) => screenSizeFor(MediaQuery.sizeOf(context).width);

ScreenSize screenSizeFor(double width) => width < 640
    ? ScreenSize.compact
    : width < 1000
        ? ScreenSize.medium
        : ScreenSize.wide;

extension ScreenSizeOf on BuildContext {
  /// A phone held upright: one column, the menu in a drawer, side panels opened full screen.
  bool get isCompact => screenSizeOf(this) == ScreenSize.compact;

  /// Narrower than a laptop: the menu folds to icons.
  bool get isNarrow => screenSizeOf(this) != ScreenSize.wide;
}

/// A row of controls (a search box, filter buttons, a total) above a list. On a phone the controls wrap onto
/// as many lines as they need (also on a tablet beside the menu), and gaps and spacers meant for a wide row drop out.
class ToolRow extends StatelessWidget {
  const ToolRow({super.key, required this.children, this.crossAxisAlignment = CrossAxisAlignment.center});
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  static Widget? _forWrap(Widget w) {
    if (w is Spacer) return null;
    if (w is SizedBox && w.child == null && w.height == null) return null; // a gap between controls
    if (w is Flexible) return SizedBox(width: double.infinity, child: w.child); // Expanded too: a line of its own
    return w;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // Under about a laptop's width (a phone, a tablet beside the menu, a small window) the controls wrap.
        if (!box.hasBoundedWidth || box.maxWidth >= 1000) return Row(crossAxisAlignment: crossAxisAlignment, children: children);
        return _wrap();
      });

  Widget _wrap() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [for (final c in children) ?_forWrap(c)],
    );
  }
}

/// Something laid out for a wide screen, such as a hand-made table: where there is less room than [width] it
/// keeps that width and scrolls sideways.
class Sideways extends StatelessWidget {
  const Sideways({super.key, required this.width, required this.child});
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (!box.hasBoundedWidth || box.maxWidth >= width) return child;
        return SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: width, child: child));
      });
}

/// Panes side by side on a wide screen (a list and the details beside it, say). On a phone there is room for one
/// at a time: each gets a tab, named by [labels]. [children] are the row's children as for a wide screen; gaps
/// fall away on a phone and fixed widths or [Expanded] around a pane are taken off.
class Panes extends StatelessWidget {
  const Panes({super.key, required this.labels, required this.children, this.crossAxisAlignment = CrossAxisAlignment.stretch});
  final List<String> labels;
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  static Widget? _pane(Widget w) {
    if (w is Spacer || w is VerticalDivider) return null;
    if (w is SizedBox) return w.child; // a gap gives null; a pane given a width gives the pane
    if (w is Flexible) return w.child;
    return w;
  }

  @override
  Widget build(BuildContext context) {
    if (!context.isCompact) return Row(crossAxisAlignment: crossAxisAlignment, children: children);
    final panes = [for (final c in children) ?_pane(c)];
    assert(panes.length == labels.length, 'one label for each pane');
    if (panes.length == 1) return panes.single;
    return DefaultTabController(
      length: panes.length,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TabBar(tabs: [for (final l in labels) Tab(text: l)]),
        const SizedBox(height: 8),
        Expanded(child: TabBarView(children: panes)),
      ]),
    );
  }
}

/// Boxes side by side on a wide screen, one under another on a phone. For a scrolling page: on a phone the
/// [Expanded] wrappers fall away and the gaps between the boxes turn from across to down.
class SideBySide extends StatelessWidget {
  const SideBySide({super.key, required this.children, this.crossAxisAlignment = CrossAxisAlignment.start});
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  static Widget? _forColumn(Widget w) {
    if (w is Spacer) return null;
    if (w is SizedBox && w.child == null && w.height == null) return SizedBox(height: w.width);
    if (w is Flexible) return w.child;
    return w;
  }

  @override
  Widget build(BuildContext context) {
    if (!context.isCompact) return Row(crossAxisAlignment: crossAxisAlignment, children: children);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final c in children) ?_forColumn(c)]);
  }
}

/// A page body: boxes at the top and a list in an [Expanded] filling the rest. On a phone the boxes would leave
/// the list no room, so the whole scrolls instead and each [Expanded] part gets [phoneHeight]. So does a short screen.
class FillColumn extends StatelessWidget {
  const FillColumn({super.key, required this.children, this.phoneHeight = 480});
  final List<Widget> children;
  final double phoneHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // A phone, or a screen too short for the boxes and a useful list (a tablet held sideways, say).
        final short = context.isCompact || (box.hasBoundedHeight && box.maxHeight < 700);
        if (!short) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
        return SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final c in children) c is Expanded ? SizedBox(height: phoneHeight, child: c.child) : c,
          ]),
        );
      });
}

/// A row of segment buttons. On a phone it keeps each label on one line and scrolls sideways when it does not fit,
/// in place of squeezing the labels letter by letter.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.isCompact) return child;
    return LayoutBuilder(builder: (context, box) {
      if (!box.hasBoundedWidth) return child;
      return SingleChildScrollView(scrollDirection: Axis.horizontal, child: child);
    });
  }
}
