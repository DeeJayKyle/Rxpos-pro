import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/device.dart';
import '../../data/database.dart';
import '../../state/touch_state.dart' show touchExtra;
import '../screen_size.dart';
import '../theme.dart';
import 'count_up.dart';
import 'day_picker.dart';
import 'common.dart' show notify;
import 'glass.dart';
import 'record_link.dart';

/// One column of a list: a fixed width, or a share of what is left.
class Col {
  const Col(this.label, {this.width, this.flex = 1, this.right = false});
  final String label;
  final double? width;
  final int flex;
  final bool right;
}

Widget _place(Col c, Widget child) {
  // Each column keeps 6 px clear on both sides, so neighbouring columns never run together.
  final aligned = Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Align(alignment: c.right ? Alignment.centerRight : Alignment.centerLeft, child: child),
  );
  return c.width != null ? SizedBox(width: c.width, child: aligned) : Expanded(flex: c.flex, child: aligned);
}

const cellStyle = TextStyle(fontSize: 15.5);
const strongCell = TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600);
TextStyle get quietCell => TextStyle(fontSize: 14.5, color: Palette.quiet);

/// Plain text for a cell, cut with an ellipsis when it does not fit.
Widget cellText(String text, {TextStyle style = cellStyle, bool right = false}) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: right ? TextAlign.right : TextAlign.left, style: style);

/// Something to do with one row, offered on a right click.
class RowAction<T> {
  const RowAction(this.label, this.onPressed, {this.icon, this.danger = false});
  final String label;
  final void Function(T row) onPressed;
  final IconData? icon;
  final bool danger;
}

/// A filter in force, shown as a chip above the list; its ✕ takes it off.
class ListFilter {
  const ListFilter(this.label, this.onClear);
  final String label;
  final VoidCallback onClear;
}

/// A list with a header row, built lazily so thousands of rows scroll without a stutter.
///
/// Click a heading to sort by it, again to reverse, a third time for the list's own order. Up and Down move through
/// the rows and Enter opens one. Lists over 20 rows are lightly striped. A list squeezed narrower than its columns
/// scrolls sideways with its first column held still.
/// A row of a list and its cells, made the first time they are needed.
class _Shown<T> {
  _Shown(this.row, this._make);
  final T row;
  final List<Widget> Function(T) _make;
  late final List<Widget> cells = _make(row);
}

class RowList<T> extends StatefulWidget {
  const RowList({
    super.key,
    required this.cols,
    required this.rows,
    required this.cells,
    this.onTap,
    this.selected,
    this.empty = 'Nothing to show',
    this.rowHeight = 52,
    this.footer,
    this.emptyIcon,
    this.emptyAction,
    this.totals,
    this.total,
    this.filters = const [],
    this.menu,
    this.sortable = true,
  });
  final List<Col> cols;
  final List<T> rows;
  final List<Widget> Function(T row) cells;
  final void Function(T row)? onTap;
  final bool Function(T row)? selected;
  final String empty;
  final double rowHeight;
  final Widget? footer;

  /// What an empty list shows above its sentence, and the button for the next step (e.g. "Add a medicine").
  final IconData? emptyIcon;
  final Widget? emptyAction;

  /// A totals row held at the foot of the list, one cell a column (leave a cell empty with SizedBox()).
  final List<Widget>? totals;

  /// How many rows there are before a search or filter, for "12 of 32 shown".
  final int? total;

  /// The filters in force, shown as chips.
  final List<ListFilter> filters;

  /// What a right click on a row offers.
  final List<RowAction<T>> Function(T row)? menu;

  /// False for a list whose order is the point (a count in shelf order, lines being typed in).
  final bool sortable;

  @override
  State<RowList<T>> createState() => _RowListState<T>();
}

class _RowListState<T> extends State<RowList<T>> {
  int? _sortCol;
  bool _up = true;
  int? _cursor;
  final _focus = FocusNode(debugLabel: 'list');
  late final ScrollController _vertical;
  late final ScrollController _frozen;

  /// Where this list's scroll place is kept, so coming back to the page finds the list where it was left.
  late final String _placeKey = 'rows:${widget.cols.map((c) => c.label).join('|')}';
  bool _linking = false;

  @override
  void initState() {
    super.initState();
    final at = recall<double>(_placeKey, 0);
    _vertical = ScrollController(initialScrollOffset: at);
    _frozen = ScrollController(initialScrollOffset: at);
    _vertical.addListener(() {
      keep(_placeKey, _vertical.offset);
    });
    _focus.addListener(() => setState(() {}));
    // The held first column and the rest scroll up and down together.
    _vertical.addListener(() => _link(_vertical, _frozen));
    _frozen.addListener(() => _link(_frozen, _vertical));
  }

  void _link(ScrollController from, ScrollController to) {
    if (_linking || !to.hasClients || !from.hasClients) return;
    _linking = true;
    if (to.offset != from.offset) to.jumpTo(from.offset.clamp(0.0, to.position.maxScrollExtent));
    _linking = false;
  }

  @override
  void dispose() {
    _focus.dispose();
    _vertical.dispose();
    _frozen.dispose();
    super.dispose();
  }

  double get _least => 12 + widget.cols.fold<double>(0, (sum, c) => sum + (c.width ?? 90));

  /// The rows in the order shown, each with its cells built once.
  List<_Shown<T>> _shown() {
    // A row's cells are made only when it comes on screen, so a long list keeps up with typing in its search.
    final built = [for (final r in widget.rows) _Shown<T>(r, widget.cells)];
    final col = _sortCol;
    if (col == null) return built;
    final keys = [for (final b in built) sortKey(col < b.cells.length ? b.cells[col] : null)];
    // Equal rows keep the list's own order.
    final order = List.generate(built.length, (i) => i)
      ..sort((a, b) {
        final c = compareKeys(keys[a], keys[b]);
        return c != 0 ? (_up ? c : -c) : a.compareTo(b);
      });
    return [for (final i in order) built[i]];
  }

  void _sortBy(int i) => setState(() {
        if (_sortCol != i) {
          _sortCol = i;
          _up = true;
        } else if (_up) {
          _up = false;
        } else {
          _sortCol = null;
        }
      });

  KeyEventResult _key(FocusNode node, KeyEvent e, List<_Shown<T>> shown) {
    if (e is KeyUpEvent || shown.isEmpty || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    final k = e.logicalKey;
    int? next;
    if (k == LogicalKeyboardKey.arrowDown) next = ((_cursor ?? -1) + 1).clamp(0, shown.length - 1);
    if (k == LogicalKeyboardKey.arrowUp) next = ((_cursor ?? shown.length) - 1).clamp(0, shown.length - 1);
    if (k == LogicalKeyboardKey.home) next = 0;
    if (k == LogicalKeyboardKey.end) next = shown.length - 1;
    if (next != null) {
      setState(() => _cursor = next);
      _reveal(next);
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) && _cursor != null && _cursor! < shown.length) {
      widget.onTap?.call(shown[_cursor!].row);
      return KeyEventResult.handled;
    }
    // RxPOS's row keys: E edits, Delete deletes, Ctrl+C copies the row; Esc lets go of the row.
    if (_cursor == null || _cursor! >= shown.length) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.escape) {
      setState(() => _cursor = null);
      return KeyEventResult.handled;
    }
    final row = shown[_cursor!].row;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final actions = widget.menu?.call(row) ?? const [];
    RowAction<T>? find(bool Function(RowAction<T>) test) {
      for (final a in actions) {
        if (test(a)) return a;
      }
      return null;
    }

    final act = switch (k) {
      LogicalKeyboardKey.keyE when !ctrl => find((a) => a.label.startsWith('Edit')),
      LogicalKeyboardKey.delete => find((a) => a.danger),
      _ => null,
    };
    if (act != null) {
      act.onPressed(row);
      return KeyEventResult.handled;
    }
    if (ctrl && k == LogicalKeyboardKey.keyC) {
      _copy(row, csv: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Rows grow with the person's text size, so two-line rows are never cut.
  double get _rowHeight => widget.rowHeight * MediaQuery.textScalerOf(context).scale(16) / 16 + touchExtra(context);

  void _reveal(int i) {
    if (!_vertical.hasClients) return;
    final rowHeight = _rowHeight;
    final top = i * rowHeight;
    final view = _vertical.position.viewportDimension;
    final at = _vertical.offset;
    if (top < at) {
      _vertical.jumpTo(top);
    } else if (top + rowHeight > at + view) {
      _vertical.jumpTo((top + rowHeight - view).clamp(0, _vertical.position.maxScrollExtent));
    }
  }

  /// The row's words, one a column: "Name: Panadol, Price: 2,000" to read, or a CSV line with the headings above it.
  void _copy(T row, {required bool csv}) {
    final cs = widget.cells(row);
    final words = [for (var j = 0; j < widget.cols.length; j++) (j < cs.length ? cellWords(cs[j]) : null)?.trim() ?? ''];
    String quote(String v) => v.contains(RegExp('[",\n]')) ? '"${v.replaceAll('"', '""')}"' : v;
    final heads = [for (final c in widget.cols) c.label.trim()];
    final text = csv
        ? '${[for (var j = 0; j < heads.length; j++) if (heads[j].isNotEmpty) quote(heads[j])].join(',')}\n'
            '${[for (var j = 0; j < heads.length; j++) if (heads[j].isNotEmpty) quote(words[j])].join(',')}'
        : [for (var j = 0; j < heads.length; j++) if (words[j].isNotEmpty) heads[j].isEmpty ? words[j] : '${heads[j]}: ${words[j]}'].join(', ');
    Clipboard.setData(ClipboardData(text: text));
    if (mounted) notify(context, csv ? 'Row copied as CSV' : 'Row copied');
  }

  /// RxPOS's row menu: Open, the page's own actions (Edit (E) … Delete (Del) in red, last), Copy and Copy as CSV.
  Future<void> _openMenu(T row, Offset at) async {
    final own = widget.menu?.call(row) ?? <RowAction<T>>[];
    final actions = <RowAction<T>>[
      if (widget.onTap != null) RowAction<T>('Open', (r) => widget.onTap!(r), icon: Icons.open_in_new),
      ...own.where((a) => !a.danger),
      RowAction<T>('Copy', (r) => _copy(r, csv: false), icon: Icons.copy_outlined),
      RowAction<T>('Copy as CSV', (r) => _copy(r, csv: true), icon: Icons.table_rows_outlined),
      ...own.where((a) => a.danger),
    ];
    String keys(RowAction<T> a) => a.label == 'Open'
        ? 'Enter'
        : a.label == 'Copy'
            ? 'Ctrl+C'
            : a.danger && identical(a, own.where((x) => x.danger).firstOrNull)
                ? 'Del'
                : a.label.startsWith('Edit') && identical(a, own.where((x) => x.label.startsWith('Edit')).firstOrNull)
                    ? 'E'
                    : '';
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final picked = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        for (var i = 0; i < actions.length; i++)
          PopupMenuItem(
            value: i,
            height: 40,
            child: Row(children: [
              if (actions[i].icon != null) ...[
                Icon(actions[i].icon, size: 18, color: actions[i].danger ? Palette.bad : Palette.quiet),
                const SizedBox(width: 12),
              ],
              Expanded(child: Text(actions[i].label, style: TextStyle(fontSize: 15, color: actions[i].danger ? Palette.bad : null))),
              if (keys(actions[i]).isNotEmpty) ...[
                const SizedBox(width: 18),
                Text(keys(actions[i]), style: TextStyle(fontSize: 13, color: Palette.quiet)),
              ],
            ]),
          ),
      ],
    );
    if (picked != null) actions[picked].onPressed(row);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown();
    if (_cursor != null && _cursor! >= shown.length) _cursor = null;
    final body = LayoutBuilder(builder: (context, box) {
      if (!box.hasBoundedWidth || box.maxWidth >= _least) return _table(shown, 0, widget.cols.length, _vertical);
      // Too narrow for every column (a phone). With room for it, the first column stays put and the
      // rest scrolls sideways; otherwise the whole table scrolls sideways.
      if (widget.cols.length < 3 || box.maxWidth < 260) return _sideways(_table(shown, 0, widget.cols.length, _vertical));
      final first = widget.cols.first;
      final firstWidth = math.min(12.0 + (first.width ?? 160.0), box.maxWidth * 0.45);
      final restCols = widget.cols.skip(1);
      final restWidth = restCols.fold<double>(0, (sum, c) => sum + (c.width ?? 90));
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: firstWidth, child: _table(shown, 0, 1, _frozen, fixedFirst: firstWidth - 12)),
        Container(width: 1, color: Palette.line),
        Expanded(
          child: Scrollbar(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: restWidth + 12, child: _table(shown, 1, widget.cols.length, _vertical)),
            ),
          ),
        ),
      ]);
    });
    // With nothing to list, the headings still need to fit: they scroll sideways on a phone.
    final emptyHeader = LayoutBuilder(builder: (context, box) =>
        !box.hasBoundedWidth || box.maxWidth >= _least ? _header(0, widget.cols.length) : _sideways(_header(0, widget.cols.length)));
    return Focus(
      focusNode: _focus,
      canRequestFocus: widget.onTap != null,
      skipTraversal: widget.onTap == null,
      onKeyEvent: (n, e) => _key(n, e, shown),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.filters.isNotEmpty || (widget.total != null && widget.total != widget.rows.length)) _filterBar(),
        Expanded(child: widget.rows.isEmpty ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          emptyHeader,
          Expanded(child: EmptyState(widget.empty, icon: widget.emptyIcon, action: widget.emptyAction)),
        ]) : body),
        ?widget.footer,
      ]),
    );
  }

  /// The table at its least width, scrolled sideways inside whatever room there is.
  Widget _sideways(Widget table) => Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: _least, child: table),
        ),
      );

  Widget _filterBar() => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (widget.total != null)
            Text('${widget.rows.length} of ${widget.total} shown', style: TextStyle(fontSize: 14, color: Palette.quiet)),
          for (final f in widget.filters)
            InputChip(
              label: Text(f.label, style: const TextStyle(fontSize: 13.5)),
              onDeleted: f.onClear,
              deleteButtonTooltipMessage: 'Take this filter off',
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
        ]),
      );

  Widget _header(int from, int to, {double? fixedFirst}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
        child: Row(children: [
          for (var j = from; j < to; j++) _place(_colFor(j, fixedFirst), _heading(j)),
        ]),
      );

  Col _colFor(int j, double? fixedFirst) {
    final c = widget.cols[j];
    return j == 0 && fixedFirst != null ? Col(c.label, width: fixedFirst, right: c.right) : c;
  }

  Widget _heading(int j) {
    final c = widget.cols[j];
    final style = TextStyle(fontSize: 14.5, color: _sortCol == j ? Palette.ink : Palette.quiet, fontWeight: _sortCol == j ? FontWeight.w600 : null);
    final label = Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    if (!widget.sortable || c.label.trim().isEmpty || widget.rows.length < 2) return label;
    final arrow = _sortCol == j ? Icon(_up ? Icons.arrow_upward : Icons.arrow_downward, size: 14, color: Palette.ink) : null;
    return Tooltip(
      message: _sortCol != j ? 'Sort by ${c.label.toLowerCase()}' : (_up ? 'Reverse' : 'Back to the usual order'),
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => _sortBy(j),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (c.right && arrow != null) ...[arrow, const SizedBox(width: 4)],
          Flexible(child: label),
          if (!c.right && arrow != null) ...[const SizedBox(width: 4), arrow],
        ]),
      ),
    );
  }

  Widget _table(List<_Shown<T>> shown, int from, int to, ScrollController controller, {double? fixedFirst}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(from, to, fixedFirst: fixedFirst),
        Expanded(
          child: ListView.builder(
            controller: controller,
            itemCount: shown.length,
            itemExtent: _rowHeight,
            itemBuilder: (_, i) => _row(shown[i], i, shown.length, from, to, fixedFirst),
          ),
        ),
        // The totals sit in each part of a split list, so they line up with, and scroll with, their columns.
        if (widget.totals != null) _totals(from, to, fixedFirst),
      ]);

  Widget _row(_Shown<T> item, int i, int count, int from, int to, double? fixedFirst) {
    final r = item.row;
    final cs = item.cells;
    final on = widget.selected?.call(r) ?? false;
    final cursor = _focus.hasFocus && _cursor == i;
    // Lists over 20 rows are striped very lightly, so the eye can follow a row across.
    final striped = count > 20 && i.isOdd;
    final colour = on
        ? Palette.accentWash
        : cursor
            ? Color.alphaBlend(Palette.accent.withValues(alpha: 0.07), Palette.page)
            : striped
                ? Color.alphaBlend(Palette.ink.withValues(alpha: 0.025), Palette.page)
                : Palette.page;
    Widget row = Material(
      color: colour,
      child: InkWell(
        excludeFromSemantics: true, // the row's Semantics below carries its click, named
        onTap: widget.onTap == null
            ? null
            : () {
                setState(() => _cursor = i);
                _focus.requestFocus();
                widget.onTap!(r);
              },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
          // The row Up and Down are on has a bar at its left edge, drawn over the row so nothing moves.
          foregroundDecoration: cursor && from == 0 ? BoxDecoration(border: Border(left: BorderSide(color: Palette.accent, width: 3))) : null,
          child: Row(children: [
            for (var j = from; j < to; j++) _place(_colFor(j, fixedFirst), j < cs.length ? cs[j] : const SizedBox()),
          ]),
        ),
      ),
    );
    // In dark looks the chosen row glows softly in the accent.
    if (on && Palette.dark) {
      row = DecoratedBox(
        decoration: BoxDecoration(boxShadow: [BoxShadow(color: Palette.accent.withValues(alpha: 0.22), blurRadius: 12, spreadRadius: -1)]),
        position: DecorationPosition.background,
        child: row,
      );
    }
    row = GestureDetector(
        onSecondaryTapDown: (d) {
          _focus.requestFocus();
          setState(() => _cursor = i);
          _openMenu(r, d.globalPosition);
        },
        child: row);
    // Narrator reads a row as one sentence: each heading with what is under it. A list whose columns all have
    // headings holds only words, so the row stands for its cells; one with an unheaded column (its buttons) keeps them.
    final spoken = [
      for (var j = from; j < to && j < cs.length; j++)
        if (cellWords(cs[j])?.trim() case final w? when w.isNotEmpty) widget.cols[j].label.trim().isEmpty ? w : '${widget.cols[j].label.trim()}: $w',
    ].join(', ');
    final wordsOnly = widget.cols.every((c) => c.label.trim().isNotEmpty);
    return Semantics(
      container: true,
      button: widget.onTap != null,
      selected: on,
      label: spoken,
      onTap: widget.onTap == null ? null : () => widget.onTap!(r),
      excludeSemantics: wordsOnly,
      child: row,
    );
  }

  Widget _totals(int from, int to, double? fixedFirst) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        decoration: BoxDecoration(
          color: Palette.accentWash,
          border: Border(top: BorderSide(color: Palette.ink.withValues(alpha: 0.35), width: 1.5)),
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontWeight: FontWeight.w600),
          child: Row(children: [
            for (var j = from; j < to; j++) _place(_colFor(j, fixedFirst), j < widget.totals!.length ? widget.totals![j] : const SizedBox()),
          ]),
        ),
      );
}

/// What a cell sorts by: the first words it shows, read as a number, a date or text.
(int, Comparable<Object>) sortKey(Widget? cell) {
  final text = cellWords(cell)?.trim();
  if (text == null || text.isEmpty || text == '—' || text == '-') return (9, '');
  final plain = text.replaceAll(RegExp(r'^UGX\s*'), '').replaceAll(',', '').replaceAll('−', '-').replaceAll('%', '').trim();
  final n = double.tryParse(plain.split(' ').first);
  if (n != null && RegExp(r'^-?[\d.]+(\s|$)').hasMatch(plain)) {
    // "3 boxes" sorts as 3, but "13 Dec 2026" is a date, tried next.
    final date = _dateOf(text);
    if (date != null) return (1, date.millisecondsSinceEpoch);
    return (0, n);
  }
  final date = _dateOf(text);
  if (date != null) return (1, date.millisecondsSinceEpoch);
  return (2, text.toLowerCase());
}

int compareKeys((int, Comparable<Object>) a, (int, Comparable<Object>) b) =>
    a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);

final _dateForms = [
  DateFormat('d MMM yyyy, HH:mm'),
  DateFormat('d MMM yyyy'),
  DateFormat('dd/MM/yyyy'),
  DateFormat('d MMM, HH:mm'),
  DateFormat('d MMM'),
  DateFormat('MMM yyyy'),
  DateFormat('yyyy-MM-dd'),
];

DateTime? _dateOf(String text) {
  final t = text.split(' · ').first.trim();
  for (final f in _dateForms) {
    try {
      return f.parseStrict(t);
    } on FormatException {
      continue;
    }
  }
  return null;
}

/// The first words a cell shows, found without building it.
String? cellWords(Widget? w) {
  if (w == null) return null;
  if (w is Text) return w.data ?? w.textSpan?.toPlainText();
  if (w is RichText) return w.text.toPlainText();
  if (w is CountUp) return w.text;
  if (w is RecordLink) return w.text;
  if (w is Tooltip) return cellWords(w.child);
  if (w is Flex) {
    for (final c in w.children) {
      final t = cellWords(c);
      if (t != null && t.trim().isNotEmpty) return t;
    }
    return null;
  }
  if (w is ParentDataWidget) return cellWords(w.child);
  if (w is SingleChildRenderObjectWidget) return cellWords(w.child);
  if (w is ProxyWidget) return cellWords(w.child);
  if (w is Tag) return w.text;
  return null;
}

/// A search box for the top of a page.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.controller, required this.hint, required this.onChanged, this.width = 320, this.autofocus = false, this.extra});

  /// A button beside the clear button, such as the camera.
  final Widget? extra;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final double width;
  final bool autofocus;
  void _clear() {
    controller.clear();
    onChanged('');
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        // Esc clears a search that has text; on an empty one it goes on to close whatever is open.
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape && controller.text.isNotEmpty) {
              _clear();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => TextField(
              controller: controller,
              autofocus: autofocus,
              onChanged: onChanged,
              decoration: InputDecoration(
                isDense: true,
                hintText: hint,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: controller.text.isEmpty && extra == null
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        if (controller.text.isNotEmpty)
                          IconButton(tooltip: keyless('Clear (Esc)'), icon: const Icon(Icons.close, size: 18), onPressed: _clear),
                        ?extra,
                      ]),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
        ),
      );
}

/// A figure with its label, for the top of reports and detail panels.
class Figure extends StatelessWidget {
  const Figure(this.label, this.value, {super.key, this.note, this.tone, this.hero = false, this.change, this.upIsGood = true});
  final String label;
  final String value;
  final String? note;
  final Color? tone;

  /// This time's figure against the same length of time just before: shown as "▲ 12% on the 7 days before".
  final (int now, int before)? change;

  /// False for figures where going up is bad (expenses, returns): the arrow's colour turns round.
  final bool upIsGood;

  /// The one figure a page leads with, on a card filled with the look's main colour.
  final bool hero;
  @override
  Widget build(BuildContext context) {
    final quiet = hero ? Color.alphaBlend(Palette.onHero.withValues(alpha: 0.78), Palette.hero) : Palette.quiet;
    // Read as one phrase: "Today's sales, UGX 120,000".
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        decoration: Palette.softBox(fill: hero ? Palette.hero : null, border: hero ? Palette.hero : null),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, color: quiet)),
          const SizedBox(height: 4),
          // A long figure shrinks to fit its card rather than lose its last digits.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: CountUp(value,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: hero ? Palette.onHero : tone ?? Palette.ink)),
          ),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: quiet)),
          ],
          if (change != null) ...[
            const SizedBox(height: 2),
            _Change(change!.$1, change!.$2, upIsGood: upIsGood, quiet: quiet),
          ],
        ]),
      ),
    );
  }
}

class _Change extends StatelessWidget {
  const _Change(this.now, this.before, {required this.upIsGood, required this.quiet});
  final int now, before;
  final bool upIsGood;
  final Color quiet;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 13, color: quiet);
    if (before == 0) return Text(now == 0 ? 'none before either' : 'none the time before', style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    final pct = ((now - before) / before.abs() * 100).round();
    if (pct == 0) return Text('= the same as the time before', style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    final good = (pct > 0) == upIsGood;
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '${pct > 0 ? '▲' : '▼'} ${pct.abs()}% ', style: TextStyle(fontWeight: FontWeight.w600, color: good ? Palette.good : Palette.bad)),
        const TextSpan(text: 'on the time before'),
      ]),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// The same number of days just before [from]–[to], to compare with.
(String from, String to) daysBefore(String from, String to) {
  final f = DateTime.parse(from), t = DateTime.parse(to);
  final days = t.difference(f).inDays + 1;
  return (dayOf(f.subtract(Duration(days: days))), dayOf(f.subtract(const Duration(days: 1))));
}

/// A row of figures sharing the width equally.
class FigureRow extends StatelessWidget {
  const FigureRow(this.figures, {super.key});
  final List<Figure> figures;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // On a narrow screen the figures go two to a line.
        final perLine = box.maxWidth < 130.0 * figures.length ? (box.maxWidth < 360 ? 1 : 2) : figures.length;
        final lines = [for (var i = 0; i < figures.length; i += perLine) figures.sublist(i, (i + perLine).clamp(0, figures.length))];
        Widget line(List<Figure> row) => IntrinsicHeight( // every card as tall as the tallest, notes or not
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < perLine; i++) ...[
                  if (i > 0) const SizedBox(width: 14),
                  Expanded(child: i < row.length ? row[i] : const SizedBox()),
                ],
              ]),
            );
        if (lines.length == 1) return line(lines.first);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < lines.length; i++) ...[if (i > 0) const SizedBox(height: 10), line(lines[i])],
        ]);
      });
}

/// A side panel that slides in beside a list when a row is picked.
class SidePanel extends StatelessWidget {
  const SidePanel({super.key, required this.open, required this.child, this.width = 460});
  final bool open;
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.normal,
        curve: Motion.curve,
        width: open ? width + 20 : 0,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topRight,
            minWidth: width + 20,
            maxWidth: width + 20,
            child: Padding(
              padding: const EdgeInsets.only(left: 20),
              child: Container(
                decoration: Palette.softBox(radius: 14),
                padding: const EdgeInsets.all(20),
                child: open ? child : const SizedBox(),
              ),
            ),
          ),
        ),
      );
}

/// The stretch of days a report or list covers.
enum Period {
  today('Today'),
  yesterday('Yesterday'),
  week('7 days'),
  month('This month'),
  lastMonth('Last month'),
  quarter('90 days'),

  /// Days the person picked: From and To.
  custom('Dates');

  const Period(this.label);
  final String label;

  /// The periods offered as buttons; [custom] is the From–to button beside them.
  static const standard = [today, yesterday, week, month, lastMonth, quarter];

  /// The days of [custom], as picked last (one choice for the whole app while it is open).
  static String? _from, _to;
  static void pick(String from, String to) {
    _from = from;
    _to = to;
  }

  /// "3 Dec to 10 Dec" once days were picked.
  static String? get customLabel {
    if (_from == null || _to == null) return null;
    final f = DateFormat('d MMM');
    return _from == _to ? f.format(DateTime.parse(_from!)) : '${f.format(DateTime.parse(_from!))} to ${f.format(DateTime.parse(_to!))}';
  }

  (String from, String to) range(DateTime now) {
    final d = DateTime(now.year, now.month, now.day);
    return switch (this) {
      Period.custom => (_from ?? dayOf(d.subtract(const Duration(days: 6))), _to ?? dayOf(d)),
      Period.today => (dayOf(d), dayOf(d)),
      Period.yesterday => (dayOf(d.subtract(const Duration(days: 1))), dayOf(d.subtract(const Duration(days: 1)))),
      Period.week => (dayOf(d.subtract(const Duration(days: 6))), dayOf(d)),
      Period.month => (dayOf(DateTime(d.year, d.month)), dayOf(d)),
      Period.lastMonth => (dayOf(DateTime(d.year, d.month - 1)), dayOf(DateTime(d.year, d.month, 0))),
      Period.quarter => (dayOf(d.subtract(const Duration(days: 89))), dayOf(d)),
    };
  }
}

class PeriodPicker extends StatelessWidget {
  const PeriodPicker({super.key, required this.value, required this.onChanged, this.options = Period.standard, this.dates = true});
  final Period value;
  final ValueChanged<Period> onChanged;
  final List<Period> options;

  /// Offer the From–to button.
  final bool dates;

  /// Asks for the first day, then the last.
  Future<void> _pickDates(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final (f0, t0) = Period.custom.range(now);
    final from = await pickDay(context, initial: DateTime.parse(f0), first: DateTime(2020), last: today, title: 'From');
    if (from == null || !context.mounted) return;
    final start = DateTime.parse(t0).isBefore(from) ? from : DateTime.parse(t0);
    final to = await pickDay(context, initial: start, first: from, last: today, title: 'To');
    if (to == null) return;
    Period.pick(dayOf(from), dayOf(to));
    onChanged(Period.custom);
  }

  @override
  Widget build(BuildContext context) {
    final custom = value == Period.custom;
    // A phone, or any space too narrow for the row of buttons: one button opens the list instead.
    return LayoutBuilder(builder: (context, box) {
      final roomy = box.hasBoundedWidth ? box.maxWidth >= options.length * 120 + (dates ? 56 : 0) : !context.isCompact;
      return _build(context, custom, roomy);
    });
  }

  Widget _build(BuildContext context, bool custom, bool roomy) {
    final picker = !roomy
        ? PopupMenuButton<Period>(
            tooltip: 'Pick the period',
            initialValue: custom ? null : value,
            onSelected: onChanged,
            itemBuilder: (_) => [for (final p in options) PopupMenuItem(value: p, child: Text(p.label))],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(custom ? 'Period' : value.label, style: const TextStyle(fontSize: 14.5)),
                const SizedBox(width: 4),
                const Icon(Icons.expand_more, size: 18),
              ]),
            ),
          )
        : null;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (picker != null) picker else Segments(child: SegmentedButton<Period>(
        segments: [for (final p in options) ButtonSegment(value: p, label: Text(p.label))],
        // While picked days are in force none of the buttons is lit; the From–to button is.
        selected: custom ? const {} : {value},
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        onSelectionChanged: (s) {
          if (s.isNotEmpty) onChanged(s.first);
        },
      )),
      if (dates) ...[
        const SizedBox(width: 6),
        custom
            ? FilledButton.tonalIcon(
                onPressed: () => _pickDates(context),
                icon: const Icon(Icons.date_range, size: 18),
                label: Text(Period.customLabel ?? 'Dates'),
              )
            : IconButton(
                tooltip: 'Pick the days: from and to',
                onPressed: () => _pickDates(context),
                icon: const Icon(Icons.date_range),
              ),
      ],
    ]);
  }
}

/// A small coloured label, for states such as Low or Expired.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this._colour});
  final String text;
  final Color? _colour;
  Color get colour => _colour ?? Palette.quiet;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: colour.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(fontSize: 13, color: colour, fontWeight: FontWeight.w600)),
      );
}

/// A dialog that saves something: shows the reason inline when saving is refused, and closes when it succeeds.
class SaveDialog extends StatefulWidget {
  const SaveDialog({super.key, required this.title, required this.body, required this.onSave, this.saveLabel = 'Save', this.width = 560, this.danger = false});
  final String title;
  final Widget body;
  final String saveLabel;

  /// The save ends or strikes out something: its button is red.
  final bool danger;
  final double width;

  /// Saves, returning null when done or the reason it was refused.
  final String? Function() onSave;

  @override
  State<SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<SaveDialog> {
  String? _problem;
  final _claim = _ProblemClaim();

  /// The problem no box took, shown under the form once the boxes have had their look.
  bool _loose = false;

  /// Counts refused saves, so the boxes look again even when the same problem comes twice.
  int _tries = 0;

  void _clear() {
    if (_problem != null) setState(() => _problem = null);
  }

  /// The boxes in the form, with what each held when the form opened, its label and whether it must be filled.
  final _boxes = <TextEditingController, ({String start, String label, bool required})>{};

  void _register(TextEditingController c, String label, bool required) {
    final had = _boxes[c];
    if (had != null && had.label == label && had.required == required) return;
    _boxes[c] = (start: had?.start ?? c.text, label: label, required: required);
    if (had == null) c.addListener(_typed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  bool _wasDirty = false;
  String _wasMissing = '';

  void _typed() {
    if (!mounted) return;
    final missing = _missing.join();
    if (_dirty != _wasDirty || missing != _wasMissing) setState(() {});
  }

  /// Something was typed since the form opened.
  bool get _dirty => _boxes.entries.any((e) => e.key.text != e.value.start);

  /// The required boxes still empty, by label.
  List<String> get _missing => [for (final e in _boxes.entries) if (e.value.required && e.key.text.trim().isEmpty) e.value.label.split(',').first];

  @override
  void dispose() {
    for (final c in _boxes.keys) {
      c.removeListener(_typed);
    }
    super.dispose();
  }

  /// Closing a form with something typed in it asks first.
  Future<void> _leave() async {
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    final go = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: const Text('What you typed in this form will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Palette.bad), onPressed: () => Navigator.pop(c, true), child: const Text('Leave')),
        ],
      ),
    );
    if (go == true && mounted) Navigator.pop(context, false);
  }

  void _save() {
    if (_missing.isNotEmpty) return;
    final p = widget.onSave();
    if (p == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _problem = p;
        _tries++;
        _loose = false;
        _claim.by = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _problem == p) setState(() => _loose = _claim.by == null);
      });
    }
  }

  /// Enter saves, unless the box being typed in takes more than one line (a note), where Enter starts a new line.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    final editable = focused?.findAncestorWidgetOfExactType<EditableText>() ?? (focused?.widget is EditableText ? focused!.widget as EditableText : null);
    if (editable != null && editable.maxLines != 1) return KeyEventResult.ignored;
    _save();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final missing = _missing;
    _wasDirty = _dirty;
    _wasMissing = missing.join();
    return PopScope(
      canPop: !_wasDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _key,
        child: _FormProblem(
          problem: _problem,
          tries: _tries,
          claim: _claim,
          child: AlertDialog(
            title: Text(widget.title),
            content: SizedBox(
              width: widget.width,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  widget.body,
                  // A problem no box claimed (the save was refused for another reason) shows under the form.
                  if (_problem != null && _loose)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
                    ),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: _leave, child: const Text('Cancel')),
              // Save waits until every box marked • is filled, and says which are not.
              Tooltip(
                message: missing.isEmpty ? '' : 'Fill in ${missing.join(', ').toLowerCase()} first',
                child: FilledButton(
                    style: widget.danger ? FilledButton.styleFrom(backgroundColor: Palette.bad) : null,
                    onPressed: missing.isEmpty ? _save : null,
                    child: Text(widget.saveLabel)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Which box, if any, shows the form's problem: the first whose label the problem names ("Enter the amount" goes to
/// "Amount, UGX").
class _ProblemClaim {
  Object? by;
}

class _FormProblem extends InheritedWidget {
  const _FormProblem({required this.problem, required this.tries, required this.claim, required super.child});
  final String? problem;
  final int tries;
  final _ProblemClaim claim;

  /// The problem, when it belongs to the box labelled [label].
  static String? forField(BuildContext context, String label, Object who) {
    final f = context.dependOnInheritedWidgetOfExactType<_FormProblem>();
    final p = f?.problem;
    if (f == null || p == null) return null;
    if (f.claim.by != null) return identical(f.claim.by, who) ? p : null;
    final key = label.split(',').first.trim().toLowerCase();
    final words = [key, ...key.split(' ').where((w) => w.length >= 4)];
    if (!words.any((w) => p.toLowerCase().contains(w))) return null;
    f.claim.by = who;
    return p;
  }

  /// Takes the form's problem away.
  static void clear(BuildContext context) => context.findAncestorStateOfType<_SaveDialogState>()?._clear();

  /// Tells the form about a box in it.
  static void register(BuildContext context, TextEditingController c, String label, bool required) =>
      context.findAncestorStateOfType<_SaveDialogState>()?._register(c, label, required);

  @override
  bool updateShouldNotify(_FormProblem old) => old.problem != problem || old.tries != tries;
}

/// A labelled text field for dialogs.
class Field extends StatefulWidget {
  const Field(this.label, this.controller,
      {super.key,
      this.digits = false,
      this.hint,
      this.obscure = false,
      this.lines = 1,
      this.autofocus = false,
      this.error,
      this.required = false,
      this.suggestions = const []});
  final String label;
  final TextEditingController controller;
  final bool digits;
  final String? hint;
  final bool obscure;
  final int lines;
  final bool autofocus;

  /// A short reason under the box, which turns red: "Give a name".
  final String? error;

  /// Marks the label with a dot: the form can't be saved without it.
  final bool required;

  /// Names already used here (suppliers, prescribers, payees), offered as the person types.
  final List<String> suggestions;

  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// A box for shillings: its label names UGX. It takes digits only and shows commas as you type.
  bool get _money => widget.digits && widget.label.contains('UGX');

  Widget _box(BuildContext context, String? problem, {VoidCallback? onSubmitted}) => TextField(
        controller: widget.controller,
        focusNode: _focus,
        autofocus: widget.autofocus || problem != null,
        // Typing in the box the problem was about takes the problem away.
        onChanged: problem == null ? null : (_) => _FormProblem.clear(context),
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
        obscureText: widget.obscure,
        maxLines: widget.lines,
        minLines: 1,
        keyboardType: widget.digits ? TextInputType.number : null,
        inputFormatters: _money ? const [ShillingsFormatter()] : null,
        decoration: InputDecoration(
          label: widget.required
              ? Text.rich(TextSpan(text: widget.label, children: [TextSpan(text: ' •', style: TextStyle(color: Palette.bad))]))
              : Text(widget.label),
          hintText: widget.hint,
          errorText: widget.error ?? problem,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final problem = _FormProblem.forField(context, widget.label, widget.controller);
    _FormProblem.register(context, widget.controller, widget.label, widget.required);
    final names = {for (final s in widget.suggestions) if (s.trim().isNotEmpty) s.trim()}.toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: names.isEmpty
          ? _box(context, problem)
          : RawAutocomplete<String>(
              textEditingController: widget.controller,
              focusNode: _focus,
              optionsBuilder: (v) {
                final q = v.text.trim().toLowerCase();
                if (q.isEmpty) return const [];
                return names.where((n) => n.toLowerCase().contains(q) && n.toLowerCase() != q).take(6);
              },
              fieldViewBuilder: (context, _, _, submit) => _box(context, problem, onSubmitted: submit),
              optionsViewBuilder: (context, pick, options) => Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 6,
                  color: Palette.card,
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420, maxHeight: 260),
                    child: ListView(padding: const EdgeInsets.symmetric(vertical: 4), shrinkWrap: true, children: [
                      for (final o in options)
                        InkWell(
                          onTap: () => pick(o),
                          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Text(o, style: const TextStyle(fontSize: 15))),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Digits only, grouped with commas as they are typed: 100000 shows as 100,000. The cursor stays after the same digit.
class ShillingsFormatter extends TextInputFormatter {
  const ShillingsFormatter();
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) {
    final digits = value.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue();
    final grouped = digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final cursor = value.selection.baseOffset < 0 ? value.text.length : value.selection.baseOffset;
    final digitsBefore = value.text.substring(0, cursor.clamp(0, value.text.length)).replaceAll(RegExp(r'[^0-9]'), '').length;
    var at = 0, seen = 0;
    while (at < grouped.length && seen < digitsBefore) {
      if (grouped[at] != ',') seen++;
      at++;
    }
    return TextEditingValue(text: grouped, selection: TextSelection.collapsed(offset: at));
  }
}

/// What an empty list shows: a soft icon, its sentence and, where there is one, the button for the next step.
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key, this.icon, this.action});
  final String text;
  final IconData? icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: Palette.accentWash, shape: BoxShape.circle),
              child: Icon(icon ?? Icons.inbox_outlined, size: 30, color: Palette.quiet),
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Palette.quiet)),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ]),
        ),
      );
}

/// Whole shillings from what was typed, ignoring commas and spaces. Null when it is not a number.
int? amountOf(String text) => int.tryParse(text.replaceAll(RegExp(r'[,\s]'), ''));


/// What each page was showing (its tab, period and filters), kept while the app is open so going back to a page
/// finds it as it was left.
final _pageMemory = <String, Object?>{};

/// The value a page left under [key], or [fallback] the first time.
T recall<T>(String key, T fallback) => _pageMemory[key] is T ? _pageMemory[key] as T : fallback;

/// Forgets what every page was showing, so each opens as it first did ("Reset this device's layout").
void forgetPages() => _pageMemory.clear();

/// Keeps [value] under [key] and hands it back: `setState(() => _period = keep('expenses.period', p))`.
T keep<T>(String key, T value) {
  _pageMemory[key] = value;
  return value;
}


/// Names already written in [column] of [table], most used first, for a box's suggestions.
List<String> namesUsed(AppDatabase db, String table, String column) => [
      for (final r in db.select("SELECT $column AS n FROM $table WHERE TRIM($column) <> '' GROUP BY $column ORDER BY COUNT(*) DESC LIMIT 200"))
        r['n']! as String,
    ];
