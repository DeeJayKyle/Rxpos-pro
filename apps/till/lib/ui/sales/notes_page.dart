import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/device_prefs.dart';
import '../../data/notes.dart';
import '../../data/sales.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import '../screen_size.dart';

IconData pageIcon(String name) => switch (name) {
      'checklist' => Icons.checklist,
      'pill' => Icons.medication_outlined,
      'fridge' => Icons.kitchen_outlined,
      'handover' => Icons.swap_horiz,
      'meeting' => Icons.groups_outlined,
      'shield' => Icons.shield_outlined,
      'cash' => Icons.payments_outlined,
      'truck' => Icons.local_shipping_outlined,
      'clean' => Icons.cleaning_services_outlined,
      'phone' => Icons.phone_outlined,
      'star' => Icons.star_outline,
      'warning' => Icons.warning_amber_outlined,
      'book' => Icons.menu_book_outlined,
      'people' => Icons.people_outline,
      'clock' => Icons.schedule,
      'calendar' => Icons.event_outlined,
      'idea' => Icons.lightbulb_outline,
      _ => Icons.description_outlined,
    };

Color? coverColour(String c) => switch (c) {
      'teal' => const Color(0xFF0E8C7F),
      'sky' => const Color(0xFF3A8FD6),
      'violet' => const Color(0xFF7A4FD0),
      'rose' => const Color(0xFFD0506E),
      'amber' => const Color(0xFFD99A1E),
      'lime' => const Color(0xFF7FA82B),
      'slate' => const Color(0xFF5B6B7C),
      'gold' => const Color(0xFFB8902F),
      _ => null,
    };

/// Team > Notes and SOPs: pages for procedures, checklists and handovers, with pages under pages.
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});
  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  final _search = TextEditingController();
  String? _open;
  final _folded = <String>{};

  @override
  void initState() {
    super.initState();
    final v = devicePref(ref.read(databaseProvider), 'notes.open');
    _open = v == null || v.isEmpty ? null : v;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(String? id) {
    setState(() => _open = id);
    setDevicePref(ref.read(databaseProvider), 'notes.open', id ?? '');
  }

  Set<String> get _starred {
    final v = devicePref(ref.read(databaseProvider), 'notes.starred.${ref.read(sessionProvider).userId}') ?? '';
    return {for (final s in v.split(',')) if (s.isNotEmpty) s};
  }

  void _star(String id) {
    final s = _starred;
    if (!s.remove(id)) s.add(id);
    setDevicePref(ref.read(databaseProvider), 'notes.starred.${ref.read(sessionProvider).userId}', s.join(','));
    setState(() {});
  }

  void _new({String? parent, NoteTemplate? template}) {
    final id = NotePages(ref.read(databaseProvider))
        .create(ref.read(sessionProvider), parentId: parent, template: template, now: ref.read(clockProvider)());
    if (parent != null) _folded.remove(parent);
    ref.read(dataVersionProvider.notifier).bump();
    _select(id);
  }

  Future<void> _delete(NotePage p) async {
    final notes = NotePages(ref.read(databaseProvider));
    final n = notes.withChildren(p.id).length;
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${p.shownTitle}"?'),
        content: Text(n > 1 ? 'The ${n - 1} page${n == 2 ? '' : 's'} under it go too, on every till.' : 'It goes from every till.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(c, true), style: FilledButton.styleFrom(backgroundColor: Palette.bad), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    notes.delete(ref.read(sessionProvider), p.id, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    if (_open == p.id) _select(p.parentId);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final notes = NotePages(ref.watch(databaseProvider));
    final tree = notes.tree();
    final q = _search.text.trim();
    final found = q.length >= 2 ? notes.search(q) : null;
    final starred = _starred;
    final open = _open == null ? null : notes.byId(_open!);
    final hasChildren = {for (final (p, _) in tree) if (p.parentId != null) p.parentId!};

    // Hide pages under a folded page.
    final shown = <(NotePage, int)>[];
    int? hideBelow;
    for (final (p, depth) in tree) {
      if (hideBelow != null && depth > hideBelow) continue;
      hideBelow = null;
      shown.add((p, depth));
      if (_folded.contains(p.id)) hideBelow = depth;
    }

    Widget pageRow(NotePage p, int depth, {bool flat = false}) {
      final selected = p.id == _open;
      final (done, all) = p.progress;
      return InkWell(
        onTap: () => _select(p.id),
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: Motion.fast,
          height: 38,
          padding: EdgeInsets.only(left: 4.0 + (flat ? 0 : depth * 16), right: 2),
          decoration: BoxDecoration(color: selected ? Palette.accentSoft : null, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            SizedBox(
              width: 22,
              child: !flat && hasChildren.contains(p.id)
                  ? InkWell(
                      onTap: () => setState(() => _folded.contains(p.id) ? _folded.remove(p.id) : _folded.add(p.id)),
                      child: Icon(_folded.contains(p.id) ? Icons.chevron_right : Icons.expand_more, size: 18, color: Palette.quiet),
                    )
                  : null,
            ),
            Icon(pageIcon(p.icon), size: 18, color: coverColour(p.cover) ?? Palette.quiet),
            const SizedBox(width: 8),
            Expanded(
              child: Text(p.shownTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: selected ? FontWeight.w600 : null, color: Palette.ink)),
            ),
            if (all > 0) Text('$done/$all', style: TextStyle(fontSize: 12, color: Palette.quiet)),
          ]),
        ),
      );
    }

    return PageFrame(
      title: 'Notes & SOPs',
      trailing: PopupMenuButton<NoteTemplate?>(
        tooltip: 'New page',
        onSelected: (t) => _new(template: t),
        itemBuilder: (c) => [
          const PopupMenuItem(value: null, child: Text('Empty page')),
          const PopupMenuDivider(),
          for (final t in noteTemplates)
            PopupMenuItem(value: t, child: Row(children: [Icon(pageIcon(t.icon), size: 18), const SizedBox(width: 10), Text(t.name)])),
        ],
        child: IgnorePointer(child: FilledButton.icon(onPressed: () {}, icon: const Icon(Icons.add), label: const Text('New page'))),
      ),
      child: Panes(labels: const ['Pages', 'Page'], crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 270,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SearchBox(controller: _search, hint: 'Search the notes', width: 270, onChanged: (_) => setState(() {})),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(children: [
                if (found != null) ...[
                  Text(found.isEmpty ? 'Nothing found' : '${found.length} found', style: quietCell),
                  for (final p in found) pageRow(p, 0, flat: true),
                ] else ...[
                  if (starred.isNotEmpty) ...[
                    Padding(padding: const EdgeInsets.fromLTRB(4, 0, 0, 4), child: Text('Starred', style: quietCell)),
                    for (final (p, _) in tree)
                      if (starred.contains(p.id)) pageRow(p, 0, flat: true),
                    const Divider(height: 16),
                  ],
                  if (tree.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: Text('No pages yet. Start one from a template, such as the opening checklist.', style: quietCell),
                    ),
                  for (final (p, depth) in shown) pageRow(p, depth),
                ],
              ]),
            ),
          ]),
        ),
        const VerticalDivider(width: 28),
        Expanded(
          child: open == null
              ? Center(child: Text('Pick a page, or start a new one', style: quietCell))
              : _NoteEditor(
                  key: ValueKey(open.id),
                  page: open,
                  starred: starred.contains(open.id),
                  onStar: () => _star(open.id),
                  onNewUnder: () => _new(parent: open.id),
                  onDuplicate: () {
                    final id = notes.duplicate(ref.read(sessionProvider), open.id, now: ref.read(clockProvider)());
                    ref.read(dataVersionProvider.notifier).bump();
                    _select(id);
                  },
                  onDelete: () => _delete(open),
                ),
        ),
      ]),
    );
  }
}

class _NoteEditor extends ConsumerStatefulWidget {
  const _NoteEditor(
      {super.key, required this.page, required this.starred, required this.onStar, required this.onNewUnder, required this.onDuplicate, required this.onDelete});
  final NotePage page;
  final bool starred;
  final VoidCallback onStar;
  final VoidCallback onNewUnder;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  @override
  ConsumerState<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<_NoteEditor> {
  late NotePage _page;
  late final TextEditingController _title;
  final _text = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  Timer? _saveTimer;
  bool _dirty = false;
  late final NotePages _notes;
  late final Session _session;
  late final DateTime Function() _clock;

  @override
  void initState() {
    super.initState();
    _notes = NotePages(ref.read(databaseProvider));
    _session = ref.read(sessionProvider);
    _clock = ref.read(clockProvider);
    _page = widget.page;
    _title = TextEditingController(text: _page.title);
    if (_page.blocks.isEmpty) _page = _page.copyWith(blocks: [NoteBlock.blank()]);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    if (_dirty) _saveNow();
    _title.dispose();
    for (final c in _text.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  TextEditingController _controller(NoteBlock b) => _text.putIfAbsent(b.id, () => TextEditingController(text: b.text));

  FocusNode _node(NoteBlock b) => _focus.putIfAbsent(b.id, () => FocusNode(onKeyEvent: (node, e) => _key(b.id, e)));

  void _saveNow() {
    _dirty = false;
    final blocks = [for (final b in _page.blocks) b.copyWith(text: _text[b.id]?.text ?? b.text)];
    try {
      _notes.save(_session, _page.copyWith(title: _title.text, blocks: blocks), now: _clock());
    } on StateError {
      // The page was deleted on another till, or is too long; nothing more to save here.
    }
  }

  void _changed({bool rebuildList = false}) {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _saveNow();
      ref.read(dataVersionProvider.notifier).bump();
    });
    if (rebuildList) setState(() {});
  }

  int _index(String id) => _page.blocks.indexWhere((b) => b.id == id);

  void _setBlocks(List<NoteBlock> blocks, {String? focus, int? at}) {
    setState(() => _page = _page.copyWith(blocks: blocks));
    _changed();
    if (focus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final node = _focus[focus];
        final c = _text[focus];
        if (node == null || c == null) return;
        node.requestFocus();
        c.selection = TextSelection.collapsed(offset: (at ?? c.text.length).clamp(0, c.text.length));
      });
    }
  }

  NoteBlock _current(String id) {
    final b = _page.blocks[_index(id)];
    return b.copyWith(text: _text[id]?.text ?? b.text);
  }

  /// Enter: a new block after this one, carrying the text after the cursor; an empty list item ends the list.
  void _enter(String id) {
    final i = _index(id);
    if (i < 0) return;
    final b = _current(id);
    final c = _controller(b);
    const lists = {'todo', 'bullet', 'number'};
    if (lists.contains(b.type) && c.text.isEmpty) {
      _setBlocks([..._page.blocks]..[i] = b.copyWith(type: 'text'), focus: id, at: 0);
      return;
    }
    final at = c.selection.isValid ? c.selection.start.clamp(0, c.text.length) : c.text.length;
    final before = c.text.substring(0, at);
    final after = c.text.substring(at);
    c.text = before;
    final next = NoteBlock.blank(lists.contains(b.type) ? b.type : 'text', after);
    _controller(next);
    _setBlocks([..._page.blocks]
      ..[i] = b.copyWith(text: before)
      ..insert(i + 1, next), focus: next.id, at: 0);
  }

  KeyEventResult _key(String id, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final i = _index(id);
    final c = _text[id];
    if (i < 0 || c == null) return KeyEventResult.ignored;
    final sel = c.selection;
    final atStart = sel.isValid && sel.isCollapsed && sel.start == 0;
    final atEnd = sel.isValid && sel.isCollapsed && sel.start == c.text.length;
    if ((e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _enter(id);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.backspace && atStart) {
      final b = _current(id);
      if (b.type != 'text') {
        _setBlocks([..._page.blocks]..[i] = b.copyWith(type: 'text'), focus: id, at: 0);
        return KeyEventResult.handled;
      }
      if (i == 0) return KeyEventResult.ignored;
      // Join with the block above, the cursor where they meet.
      var j = i - 1;
      while (j >= 0 && _page.blocks[j].type == 'divider') {
        j--;
      }
      if (j < 0) return KeyEventResult.ignored;
      final above = _current(_page.blocks[j].id);
      final join = above.text.length;
      _controller(above).text = above.text + c.text;
      _setBlocks([..._page.blocks]
        ..[j] = above.copyWith(text: above.text + c.text)
        ..removeAt(i), focus: above.id, at: join);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp && atStart && i > 0) {
      _focusBlock(i - 1, end: true);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowDown && atEnd && i < _page.blocks.length - 1) {
      _focusBlock(i + 1, end: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusBlock(int i, {required bool end}) {
    var j = i;
    final step = end ? -1 : 1;
    while (j >= 0 && j < _page.blocks.length && _page.blocks[j].type == 'divider') {
      j += step;
    }
    if (j < 0 || j >= _page.blocks.length) return;
    final b = _page.blocks[j];
    final c = _text[b.id];
    _focus[b.id]?.requestFocus();
    if (c != null) c.selection = TextSelection.collapsed(offset: end ? c.text.length : 0);
  }

  void _typed(String id, String text) {
    if (text == '/') {
      _text[id]!.text = '';
      _typeMenu(id);
      return;
    }
    final md = markdownStart(text);
    final i = _index(id);
    if (md != null && i >= 0 && _page.blocks[i].type == 'text') {
      final (type, rest) = md;
      _text[id]!.text = rest;
      if (type == 'divider') {
        final next = NoteBlock.blank();
        _controller(next);
        _setBlocks([..._page.blocks]
          ..[i] = _page.blocks[i].copyWith(type: 'divider', text: '')
          ..insert(i + 1, next), focus: next.id, at: 0);
      } else {
        _setBlocks([..._page.blocks]..[i] = _page.blocks[i].copyWith(type: type, text: rest), focus: id, at: 0);
      }
      return;
    }
    _changed();
  }

  Future<void> _typeMenu(String id) async {
    final box = _focus[id]?.context?.findRenderObject() as RenderBox?;
    final origin = box?.localToGlobal(Offset(0, box.size.height)) ?? const Offset(300, 300);
    final type = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(origin.dx, origin.dy, origin.dx + 1, origin.dy + 1),
      items: [for (final t in blockTypes) PopupMenuItem(value: t, child: Text(blockTypeName(t)))],
    );
    if (type == null || !mounted) return;
    _turnInto(id, type);
  }

  void _turnInto(String id, String type) {
    final i = _index(id);
    if (i < 0) return;
    final b = _current(id);
    if (type == 'divider') {
      _text[id]?.text = '';
      _setBlocks([..._page.blocks]..[i] = b.copyWith(type: 'divider', text: ''));
    } else {
      _setBlocks([..._page.blocks]..[i] = b.copyWith(type: type), focus: id);
    }
  }

  void _blockAction(String id, String action) {
    final i = _index(id);
    if (i < 0) return;
    final list = [..._page.blocks];
    switch (action) {
      case 'duplicate':
        final b = _current(id);
        final copy = NoteBlock.blank(b.type, b.text);
        _controller(copy);
        list.insert(i + 1, copy.copyWith(checked: b.checked));
        _setBlocks(list, focus: copy.id);
      case 'up' when i > 0:
        list.insert(i - 1, list.removeAt(i));
        _setBlocks(list);
      case 'down' when i < list.length - 1:
        list.insert(i + 1, list.removeAt(i));
        _setBlocks(list);
      case 'delete':
        list.removeAt(i);
        if (list.isEmpty) list.add(NoteBlock.blank());
        _setBlocks(list);
      default:
        if (action.startsWith('type:')) _turnInto(id, action.substring(5));
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _page.blocks;
    final (done, all) = _page.progress;
    final cover = coverColour(_page.cover);
    final numbers = <int>[];
    var n = 0;
    for (final b in blocks) {
      n = b.type == 'number' ? n + 1 : 0;
      numbers.add(n);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnimatedContainer(
        duration: Motion.normal,
        height: cover == null ? 0 : 36,
        decoration: BoxDecoration(color: cover?.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(10)),
      ),
      SizedBox(height: cover == null ? 0 : 10),
      Row(children: [
        PopupMenuButton<String>(
          tooltip: 'Icon',
          onSelected: (v) {
            setState(() => _page = _page.copyWith(icon: v));
            _changed();
          },
          itemBuilder: (c) => [
            PopupMenuItem(
              enabled: false,
              child: Wrap(spacing: 4, runSpacing: 4, children: [
                for (final i in pageIcons)
                  IconButton(
                    tooltip: i,
                    onPressed: () => Navigator.pop(c, i),
                    icon: Icon(pageIcon(i), color: i == _page.icon ? Palette.accent : Palette.ink),
                  ),
              ]),
            ),
          ],
          child: Padding(padding: const EdgeInsets.all(6), child: Icon(pageIcon(_page.icon), size: 30, color: cover ?? Palette.accent)),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(hintText: 'Untitled', border: InputBorder.none, isDense: true),
          ),
        ),
        IconButton(
          tooltip: widget.starred ? 'Take the star off' : 'Star this page on this computer',
          onPressed: widget.onStar,
          icon: Icon(widget.starred ? Icons.star : Icons.star_outline, color: widget.starred ? Palette.amber : Palette.quiet),
        ),
        PopupMenuButton<String>(
          tooltip: 'Page',
          onSelected: (v) {
            switch (v) {
              case 'under':
                widget.onNewUnder();
              case 'duplicate':
                _saveNow();
                widget.onDuplicate();
              case 'untick':
                _setBlocks([for (final b in _page.blocks) b.type == 'todo' ? _current(b.id).copyWith(checked: false) : _current(b.id)]);
              case 'delete':
                widget.onDelete();
              default:
                if (v.startsWith('cover:')) {
                  setState(() => _page = _page.copyWith(cover: v.substring(6)));
                  _changed();
                }
            }
          },
          itemBuilder: (c) => [
            const PopupMenuItem(value: 'under', child: Text('New page under this one')),
            const PopupMenuItem(value: 'duplicate', child: Text('Duplicate this page')),
            if (all > 0) const PopupMenuItem(value: 'untick', child: Text('Untick every to-do')),
            const PopupMenuDivider(),
            for (final cv in pageCovers)
              PopupMenuItem(
                value: 'cover:$cv',
                child: Row(children: [
                  Container(width: 16, height: 16, decoration: BoxDecoration(color: coverColour(cv) ?? Colors.transparent,
                      border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(4))),
                  const SizedBox(width: 10),
                  Text(cv.isEmpty ? 'No cover' : '${cv[0].toUpperCase()}${cv.substring(1)} cover'),
                ]),
              ),
            const PopupMenuDivider(),
            PopupMenuItem(value: 'delete', child: Text('Delete this page', style: TextStyle(color: Palette.bad))),
          ],
        ),
      ]),
      if (all > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: done / all),
                  duration: Motion.normal,
                  builder: (c, v, _) => LinearProgressIndicator(value: v, minHeight: 6, color: Palette.good, backgroundColor: Palette.line),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text('$done/$all done', style: quietCell),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        child: Text('Type / for a block, or start a line with #, [], -, 1. or > to change it. Saved as you type.',
            style: TextStyle(fontSize: 12.5, color: Palette.faint)),
      ),
      Expanded(
        child: ReorderableListView.builder(
          buildDefaultDragHandles: false,
          itemCount: blocks.length,
          onReorderItem: (from, to) {
            final list = [..._page.blocks];
            final b = list.removeAt(from);
            list.insert(to, b);
            _setBlocks(list);
          },
          itemBuilder: (context, i) {
            return _block(blocks[i], i, numbers[i]);
          },
        ),
      ),
    ]);
  }

  Widget _block(NoteBlock b, int i, int number) {
    final grip = Row(mainAxisSize: MainAxisSize.min, children: [
      ReorderableDragStartListener(
        index: i,
        child: MouseRegion(cursor: SystemMouseCursors.grab, child: Icon(Icons.drag_indicator, size: 18, color: Palette.faint)),
      ),
      PopupMenuButton<String>(
        tooltip: 'Block',
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: Icon(Icons.more_horiz, size: 18, color: Palette.faint),
        onSelected: (v) => _blockAction(b.id, v),
        itemBuilder: (c) => [
          for (final t in blockTypes)
            if (t != b.type) PopupMenuItem(value: 'type:$t', child: Text('Turn into ${blockTypeName(t).toLowerCase()}')),
          const PopupMenuDivider(),
          const PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
          const PopupMenuItem(value: 'up', child: Text('Move up')),
          const PopupMenuItem(value: 'down', child: Text('Move down')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    ]);
    if (b.type == 'divider') {
      return Row(key: ValueKey(b.id), children: [grip, const Expanded(child: Divider(height: 24))]);
    }
    final style = switch (b.type) {
      'h1' => const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
      'h2' => const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      'h3' => const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      'quote' => TextStyle(fontSize: 15.5, fontStyle: FontStyle.italic, color: Palette.quiet),
      _ => TextStyle(
          fontSize: 15.5,
          color: b.type == 'todo' && b.checked ? Palette.faint : Palette.ink,
          decoration: b.type == 'todo' && b.checked ? TextDecoration.lineThrough : null),
    };
    final hidden = b.type == 'toggle' && !b.open;
    Widget field = TextField(
      controller: _controller(b),
      focusNode: _node(b),
      style: style,
      maxLines: hidden ? 1 : null,
      onChanged: (t) => _typed(b.id, t),
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        hintText: switch (b.type) {
          'h1' || 'h2' || 'h3' => 'Heading',
          'todo' => 'To-do',
          'toggle' => 'Toggle: the first line shows when folded',
          _ => i == 0 ? 'Type / for a block' : null,
        },
        hintStyle: TextStyle(color: Palette.faint),
      ),
    );
    final lead = switch (b.type) {
      'todo' => Checkbox(
          value: b.checked,
          visualDensity: VisualDensity.compact,
          onChanged: (v) {
            final idx = _index(b.id);
            if (idx >= 0) _setBlocks([..._page.blocks]..[idx] = _current(b.id).copyWith(checked: v ?? false));
          },
        ),
      'bullet' => const SizedBox(width: 24, child: Center(child: Text('•', style: TextStyle(fontSize: 18)))),
      'number' => SizedBox(width: 28, child: Text('$number.', textAlign: TextAlign.right, style: const TextStyle(fontSize: 15.5))),
      'toggle' => IconButton(
          tooltip: b.open ? 'Fold' : 'Open',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            final idx = _index(b.id);
            if (idx >= 0) _setBlocks([..._page.blocks]..[idx] = _current(b.id).copyWith(open: !b.open));
          },
          icon: AnimatedRotation(turns: b.open ? 0.25 : 0, duration: Motion.fast, child: const Icon(Icons.play_arrow, size: 16)),
        ),
      'callout' => Padding(padding: const EdgeInsets.only(right: 8), child: Icon(Icons.lightbulb_outline, size: 20, color: Palette.amber)),
      _ => null,
    };
    if (lead != null) field = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [lead, const SizedBox(width: 4), Expanded(child: field)]);
    if (b.type == 'callout') {
      field = Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(color: Palette.amber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
        child: field,
      );
    } else if (b.type == 'quote') {
      field = Container(
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: Palette.line, width: 3))),
        child: field,
      );
    }
    return Padding(
      key: ValueKey(b.id),
      padding: EdgeInsets.only(top: b.type.startsWith('h') ? 10 : 2, bottom: 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [grip, const SizedBox(width: 4), Expanded(child: field)]),
    );
  }
}

/// Plain text of a page, for copying into a message.
String noteText(NotePage p) {
  final b = StringBuffer('${p.shownTitle}\n\n');
  var n = 0;
  for (final x in p.blocks) {
    n = x.type == 'number' ? n + 1 : 0;
    b.writeln(switch (x.type) {
      'todo' => '${x.checked ? '[x]' : '[ ]'} ${x.text}',
      'bullet' => '- ${x.text}',
      'number' => '$n. ${x.text}',
      'quote' => '> ${x.text}',
      'divider' => '---',
      _ => x.text,
    });
  }
  return b.toString();
}

/// For tests: the blocks of a page as stored.
String blocksJson(NotePage p) => jsonEncode([for (final b in p.blocks) b.toJson()]);
