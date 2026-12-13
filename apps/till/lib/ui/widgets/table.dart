import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/clock.dart';
import '../theme.dart';
import 'count_up.dart';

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

/// A list with a header row, built lazily so thousands of rows scroll without a stutter.
class RowList<T> extends StatelessWidget {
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
  });
  final List<Col> cols;
  final List<T> rows;
  final List<Widget> Function(T row) cells;
  final void Function(T row)? onTap;
  final bool Function(T row)? selected;
  final String empty;
  final double rowHeight;
  final Widget? footer;

  /// The narrowest the list can be: its fixed columns, 90 px for each shared one, and the gaps.
  double get _least => 12 + cols.fold<double>(0, (sum, c) => sum + (c.width ?? 90));

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final list = _list();
        // A list squeezed narrower than its columns (a detail panel open beside it, a small screen) scrolls sideways
        // rather than cutting its columns off.
        if (!box.hasBoundedWidth || box.maxWidth >= _least) return list;
        return Scrollbar(
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: _least, child: list)),
        );
      });

  Widget _list() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
          child: Row(children: [
            for (final c in cols)
              _place(c, Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, color: Palette.quiet))),
          ]),
        ),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text(empty, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : ListView.builder(
                  itemCount: rows.length,
                  itemExtent: rowHeight,
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    final on = selected?.call(r) ?? false;
                    final cs = cells(r);
                    return Material(
                      color: on ? Palette.accentWash : Palette.page,
                      child: InkWell(
                        onTap: onTap == null ? null : () => onTap!(r),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                          child: Row(children: [for (var j = 0; j < cols.length; j++) _place(cols[j], j < cs.length ? cs[j] : const SizedBox())]),
                        ),
                      ),
                    );
                  },
                ),
        ),
        ?footer,
      ]);
}

/// A search box for the top of a page.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.controller, required this.hint, required this.onChanged, this.width = 320, this.autofocus = false});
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
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(tooltip: 'Clear (Esc)', icon: const Icon(Icons.close, size: 18), onPressed: _clear),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
        ),
      );
}

/// A figure with its label, for the top of reports and detail panels.
class Figure extends StatelessWidget {
  const Figure(this.label, this.value, {super.key, this.note, this.tone, this.hero = false});
  final String label;
  final String value;
  final String? note;
  final Color? tone;

  /// The one figure a page leads with, on a card filled with the look's main colour.
  final bool hero;
  @override
  Widget build(BuildContext context) {
    final quiet = hero ? Color.alphaBlend(Palette.onHero.withValues(alpha: 0.78), Palette.hero) : Palette.quiet;
    return Container(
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
        ]),
      );
  }
}

/// A row of figures sharing the width equally.
class FigureRow extends StatelessWidget {
  const FigureRow(this.figures, {super.key});
  final List<Figure> figures;
  @override
  Widget build(BuildContext context) => IntrinsicHeight( // every card as tall as the tallest, notes or not
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < figures.length; i++) ...[
            if (i > 0) const SizedBox(width: 14),
            Expanded(child: figures[i]),
          ],
        ]),
      );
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
  quarter('90 days');

  const Period(this.label);
  final String label;

  (String from, String to) range(DateTime now) {
    final d = DateTime(now.year, now.month, now.day);
    return switch (this) {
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
  const PeriodPicker({super.key, required this.value, required this.onChanged, this.options = Period.values});
  final Period value;
  final ValueChanged<Period> onChanged;
  final List<Period> options;
  @override
  Widget build(BuildContext context) => SegmentedButton<Period>(
        segments: [for (final p in options) ButtonSegment(value: p, label: Text(p.label))],
        selected: {value},
        showSelectedIcon: false,
        onSelectionChanged: (s) => onChanged(s.first),
      );
}

/// A small coloured label, for states such as Low or Expired.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, Color? colour}) : _colour = colour;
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
  const SaveDialog({super.key, required this.title, required this.body, required this.onSave, this.saveLabel = 'Save', this.width = 560});
  final String title;
  final Widget body;
  final String saveLabel;
  final double width;

  /// Saves, returning null when done or the reason it was refused.
  final String? Function() onSave;

  @override
  State<SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<SaveDialog> {
  String? _problem;

  void _save() {
    final p = widget.onSave();
    if (p == null) {
      Navigator.pop(context, true);
    } else {
      setState(() => _problem = p);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: widget.width,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              widget.body,
              if (_problem != null) ...[
                const SizedBox(height: 12),
                Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
          FilledButton(onPressed: _save, child: Text(widget.saveLabel)),
        ],
      );
}

/// A labelled text field for dialogs.
class Field extends StatelessWidget {
  const Field(this.label, this.controller, {super.key, this.digits = false, this.hint, this.obscure = false, this.lines = 1, this.autofocus = false});
  final String label;
  final TextEditingController controller;
  final bool digits;
  final String? hint;
  final bool obscure;
  final int lines;
  final bool autofocus;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          autofocus: autofocus,
          obscureText: obscure,
          maxLines: lines,
          minLines: 1,
          keyboardType: digits ? TextInputType.number : null,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      );
}

/// Whole shillings from what was typed, ignoring commas and spaces. Null when it is not a number.
int? amountOf(String text) => int.tryParse(text.replaceAll(RegExp(r'[,\s]'), ''));
