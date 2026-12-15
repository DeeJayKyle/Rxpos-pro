import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/names.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';

/// Stock > Tidy names: names in the house style, and medicines that are on the list twice. Nothing is ticked at first,
/// and nothing changes until a person ticks it and presses the button.
class NamesPage extends ConsumerStatefulWidget {
  const NamesPage({super.key});
  @override
  ConsumerState<NamesPage> createState() => _NamesPageState();
}

class _NamesPageState extends ConsumerState<NamesPage> {
  bool _merge = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final check = NameCheck(ref.watch(databaseProvider));
    return PageFrame(
      title: 'Tidy Names',
      trailing: Segments(child: SegmentedButton<bool>(
        segments: const [ButtonSegment(value: false, label: Text('Names')), ButtonSegment(value: true, label: Text('On the list twice'))],
        selected: {_merge},
        showSelectedIcon: false,
        onSelectionChanged: (s) => setState(() => _merge = s.first),
      )),
      child: AnimatedSwitcher(
        duration: Motion.normal,
        child: _merge ? _Duplicates(key: const ValueKey('dup'), check: check) : _Names(key: const ValueKey('names'), check: check),
      ),
    );
  }
}

class _Names extends ConsumerStatefulWidget {
  const _Names({super.key, required this.check});
  final NameCheck check;
  @override
  ConsumerState<_Names> createState() => _NamesState();
}

class _NamesState extends ConsumerState<_Names> {
  final _ticked = <String>{};

  @override
  Widget build(BuildContext context) {
    final fixes = widget.check.suggestions();
    _ticked.removeWhere((id) => !fixes.any((f) => f.id == id));
    final chosen = [for (final f in fixes) if (_ticked.contains(f.id)) f];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        fixes.isEmpty
            ? 'Every name already follows the house style.'
            : '${fixes.length} ${fixes.length == 1 ? 'name differs' : 'names differ'} from the house style, such as "Amoxicillin 500 mg". '
                'The old name stays as another name, so search still finds it.',
        style: TextStyle(fontSize: 14, color: Palette.quiet),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: RowList<NameFix>(
          cols: const [Col('', width: 44), Col('Now', flex: 3), Col('In the house style', flex: 3), Col('Why', flex: 3)],
          rows: fixes,
          rowHeight: 44,
          emptyIcon: Icons.spellcheck,
          empty: 'Nothing to tidy',
          onTap: (f) => setState(() => _ticked.contains(f.id) ? _ticked.remove(f.id) : _ticked.add(f.id)),
          cells: (f) => [
            Checkbox(value: _ticked.contains(f.id), onChanged: (v) => setState(() => v == true ? _ticked.add(f.id) : _ticked.remove(f.id))),
            cellText(f.from, style: quietCell),
            cellText(f.to),
            cellText(f.why, style: quietCell),
          ],
        ),
      ),
      const SizedBox(height: 12),
      ToolRow(children: [
        TextButton(
          onPressed: fixes.isEmpty ? null : () => setState(() => _ticked.length == fixes.length ? _ticked.clear() : _ticked.addAll(fixes.map((f) => f.id))),
          child: Text(_ticked.length == fixes.length && fixes.isNotEmpty ? 'Untick all' : 'Tick all'),
        ),
        const Spacer(),
        OutlinedButton(
          onPressed: chosen.isEmpty
              ? null
              : () {
                  widget.check.dismiss(chosen);
                  setState(_ticked.clear);
                  notify(context, 'Those names will not be suggested again');
                },
          child: const Text('Leave these names'),
        ),
        const SizedBox(width: 10),
        FilledButton(
          onPressed: chosen.isEmpty ? null : () => _rename(chosen),
          child: Text(chosen.isEmpty ? 'Rename' : 'Rename ${chosen.length}'),
        ),
      ]),
    ]);
  }

  void _rename(List<NameFix> chosen) {
    try {
      final n = widget.check.rename(ref.read(sessionProvider), chosen, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      setState(_ticked.clear);
      notify(context, n == 1 ? 'Renamed 1 medicine' : 'Renamed $n medicines');
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }
}

class _Duplicates extends ConsumerStatefulWidget {
  const _Duplicates({super.key, required this.check});
  final NameCheck check;
  @override
  ConsumerState<_Duplicates> createState() => _DuplicatesState();
}

class _DuplicatesState extends ConsumerState<_Duplicates> {
  final _keep = <int, String>{};
  final _ticked = <String>{};

  @override
  Widget build(BuildContext context) {
    final groups = mergeGroups(widget.check.items());
    if (groups.isEmpty) {
      return const EmptyState('No medicine is on the list twice.', icon: Icons.check_circle_outline);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        '${groups.length} ${groups.length == 1 ? 'group looks' : 'groups look'} like one medicine under different names: the same words, '
        'strength and form. Merging moves all the stock to the one you keep, and the other names stay so search still finds them.',
        style: TextStyle(fontSize: 14, color: Palette.quiet),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: ListView.separated(
          itemCount: groups.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (c, gi) {
            final g = groups[gi];
            final keep = _keep[gi] ?? g.keep;
            final merging = [for (final p in g.items) if (p.id != keep && _ticked.contains(p.id)) p.id];
            return Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final p in g.items)
                  SizedBox(
                    height: 40,
                    child: Row(children: [
                      SizedBox(
                        width: 90,
                        child: p.id == keep
                            ? Tag('Keep', colour: Palette.good)
                            : Checkbox(
                                value: _ticked.contains(p.id),
                                onChanged: (v) => setState(() => v == true ? _ticked.add(p.id) : _ticked.remove(p.id)),
                              ),
                      ),
                      Expanded(child: Text(p.name, style: const TextStyle(fontSize: 15))),
                      SizedBox(width: 140, child: Text(p.form, style: TextStyle(fontSize: 14, color: Palette.quiet))),
                      SizedBox(width: 90, child: Text('${p.stock} in stock', textAlign: TextAlign.right, style: const TextStyle(fontSize: 14))),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 110,
                        child: p.id == keep
                            ? const SizedBox.shrink()
                            : TextButton(onPressed: () => setState(() => _keep[gi] = p.id), child: const Text('Keep this')),
                      ),
                    ]),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: merging.isEmpty ? null : () => _merge(g, keep, merging),
                    child: Text(merging.isEmpty ? 'Tick the ones to merge' : 'Merge ${merging.length} into the kept one'),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    ]);
  }

  Future<void> _merge(MergeGroup g, String keep, List<String> gone) async {
    final kept = g.items.firstWhere((p) => p.id == keep);
    final names = [for (final p in g.items) if (gone.contains(p.id)) p.name];
    final units = g.items.where((p) => gone.contains(p.id)).fold<int>(0, (a, p) => a + p.stock);
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Merge into ${kept.name}?'),
        content: SizedBox(
          width: 460,
          child: Text(
            '${names.join(', ')} will be switched off, and their $units units move to ${kept.name}. '
            'Past sales and deliveries keep their names. This cannot be undone.',
            style: const TextStyle(fontSize: 15, height: 1.4),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Merge')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final done = widget.check.merge(ref.read(sessionProvider), keep, gone, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      setState(() {
        _ticked.removeAll(gone);
        _keep.clear();
      });
      if (mounted) notify(context, 'Merged into ${kept.name}: ${done.units} units moved (${done.numbers.join(', ')})');
    } on StockRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    }
  }
}
