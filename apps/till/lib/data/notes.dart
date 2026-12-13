import 'dart:convert';

import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';

/// Notes and SOPs: pages for procedures, checklists, handovers and meeting notes, pages under pages, shared by every till.

const blockTypes = ['text', 'h1', 'h2', 'h3', 'todo', 'bullet', 'number', 'toggle', 'callout', 'quote', 'divider'];

String blockTypeName(String t) => switch (t) {
      'h1' => 'Heading 1',
      'h2' => 'Heading 2',
      'h3' => 'Heading 3',
      'todo' => 'To-do',
      'bullet' => 'Bulleted list',
      'number' => 'Numbered list',
      'toggle' => 'Toggle',
      'callout' => 'Callout',
      'quote' => 'Quote',
      'divider' => 'Divider',
      _ => 'Text',
    };

const pageIcons = ['page', 'checklist', 'pill', 'fridge', 'handover', 'meeting', 'shield', 'cash', 'truck', 'clean', 'phone', 'star',
  'warning', 'book', 'people', 'clock', 'calendar', 'idea'];
const pageCovers = ['', 'teal', 'sky', 'violet', 'rose', 'amber', 'lime', 'slate', 'gold'];

class NoteBlock {
  const NoteBlock(this.id, this.type, this.text, {this.checked = false, this.open = true});
  final String id;
  final String type;
  final String text;
  final bool checked; // a to-do that is done
  final bool open; // a toggle that shows what is under it

  NoteBlock copyWith({String? type, String? text, bool? checked, bool? open}) =>
      NoteBlock(id, type ?? this.type, text ?? this.text, checked: checked ?? this.checked, open: open ?? this.open);

  Map<String, Object?> toJson() => {'id': id, 'type': type, 'text': text, if (type == 'todo') 'checked': checked, if (type == 'toggle') 'open': open};

  static NoteBlock? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final type = blockTypes.contains(j['type']) ? j['type']! as String : 'text';
    return NoteBlock(j['id']! as String, type, j['text'] is String ? j['text']! as String : '',
        checked: j['checked'] == true, open: j['open'] != false);
  }

  static NoteBlock blank([String type = 'text', String text = '']) => NoteBlock(newId(), type, text);
}

/// What a typed Markdown start turns a block into: "# " a heading, "[] " a to-do, "- " a bullet, "1. " a number, "> " a quote.
(String, String)? markdownStart(String text) {
  const starts = {'### ': 'h3', '## ': 'h2', '# ': 'h1', '[] ': 'todo', '[ ] ': 'todo', '- ': 'bullet', '* ': 'bullet', '1. ': 'number',
    '> ': 'quote', '---': 'divider'};
  for (final e in starts.entries) {
    if (text.startsWith(e.key)) return (e.value, e.value == 'divider' ? '' : text.substring(e.key.length));
  }
  return null;
}

class NotePage {
  const NotePage({
    required this.id,
    this.parentId,
    required this.title,
    this.icon = 'page',
    this.cover = '',
    this.blocks = const [],
    this.position = 0,
    this.updatedAt,
  });
  final String id;
  final String? parentId;
  final String title;
  final String icon;
  final String cover;
  final List<NoteBlock> blocks;
  final int position;
  final DateTime? updatedAt;

  String get shownTitle => title.trim().isEmpty ? 'Untitled' : title.trim();

  /// To-dos done and in all.
  (int, int) get progress {
    final todos = blocks.where((b) => b.type == 'todo');
    return (todos.where((b) => b.checked).length, todos.length);
  }

  NotePage copyWith({String? title, String? icon, String? cover, List<NoteBlock>? blocks}) => NotePage(
      id: id, parentId: parentId, title: title ?? this.title, icon: icon ?? this.icon, cover: cover ?? this.cover,
      blocks: blocks ?? this.blocks, position: position, updatedAt: updatedAt);
}

class NoteTemplate {
  const NoteTemplate(this.name, this.icon, this.blocks);
  final String name;
  final String icon;
  final List<(String, String)> blocks; // type, text
}

const noteTemplates = [
  NoteTemplate('Opening checklist', 'checklist', [
    ('callout', 'Tick each step as you open. Untick them all at the end of the day to use the list again tomorrow.'),
    ('todo', 'Switch off the alarm and open the shutters'),
    ('todo', 'Record the fridge and room temperatures'),
    ('todo', 'Count the float and open the shift on the till'),
    ('todo', 'Check the printer has paper and the drawer opens'),
    ('todo', 'Look at the reminders and the refills due today'),
    ('todo', 'Check deliveries expected today'),
  ]),
  NoteTemplate('Cold chain SOP', 'fridge', [
    ('h2', 'Keeping fridge medicines safe'),
    ('text', 'Vaccines, insulin and other cold-chain medicines are kept between 2 and 8 °C.'),
    ('number', 'Record the fridge temperature at opening, midday and closing.'),
    ('number', 'If it is outside 2 to 8 °C, check the door seal and the power, then record it again after 30 minutes.'),
    ('number', 'If it is still outside the range, move the stock to the backup cool box and tell the pharmacist in charge.'),
    ('callout', 'Never put food or drinks in the medicine fridge.'),
  ]),
  NoteTemplate('Shift handover', 'handover', [
    ('h2', 'Handover'),
    ('text', 'Cash counted and shift closed:'),
    ('text', 'Clients waiting for orders or refills:'),
    ('text', 'Stock that ran out today:'),
    ('text', 'Anything the next shift must do:'),
  ]),
  NoteTemplate('Dispensing SOP', 'pill', [
    ('h2', 'Dispensing'),
    ('number', 'Check the prescription: patient, prescriber, date, medicine, strength and dose.'),
    ('number', 'Ask about allergies and other medicines the patient takes.'),
    ('number', 'Pick the medicine with the nearest expiry first and check it against the prescription.'),
    ('number', 'Label it with the patient name, dose, how often and for how many days.'),
    ('number', 'Explain how to take it and ask the patient to repeat it back.'),
    ('quote', 'If anything is unclear, call the prescriber before you dispense.'),
  ]),
  NoteTemplate('Staff meeting', 'meeting', [
    ('h2', 'Staff meeting'),
    ('text', 'Who was there:'),
    ('h3', 'What we talked about'),
    ('bullet', ''),
    ('h3', 'What each person will do'),
    ('todo', ''),
  ]),
];

class NotePages {
  NotePages(this.db);
  final AppDatabase db;

  NotePage _page(Map<String, Object?> r) {
    List<NoteBlock> blocks;
    try {
      final j = jsonDecode(r['blocks']! as String);
      blocks = j is List ? [for (final b in j) ?NoteBlock.fromJson(b)] : const [];
    } on FormatException {
      blocks = const [];
    }
    return NotePage(
      id: r['id']! as String,
      parentId: r['parent_id'] as String?,
      title: r['title']! as String,
      icon: r['icon']! as String,
      cover: r['cover']! as String,
      blocks: blocks,
      position: r['position']! as int,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
    );
  }

  /// Every page that has not been deleted, in tree order: each page followed by the pages under it.
  List<(NotePage, int)> tree() {
    final all = [for (final r in db.select('SELECT * FROM note_page WHERE deleted = 0 ORDER BY position, title')) _page(r)];
    final ids = {for (final p in all) p.id};
    final under = <String?, List<NotePage>>{};
    for (final p in all) {
      // A page whose parent is gone sits at the top.
      (under[ids.contains(p.parentId) ? p.parentId : null] ??= []).add(p);
    }
    final out = <(NotePage, int)>[];
    void walk(String? parent, int depth) {
      for (final p in under[parent] ?? const <NotePage>[]) {
        out.add((p, depth));
        if (depth < 20) walk(p.id, depth + 1);
      }
    }

    walk(null, 0);
    return out;
  }

  NotePage? byId(String id) {
    final r = db.select('SELECT * FROM note_page WHERE id = ? AND deleted = 0', [id]);
    return r.isEmpty ? null : _page(r.first);
  }

  /// A new page, empty or from a template, at the end of its parent's pages.
  String create(Session session, {String? parentId, String title = '', NoteTemplate? template, required DateTime now}) {
    final id = newId();
    db.transaction(() {
      final pos = db.select('SELECT COALESCE(MAX(position), -1) + 1 AS p FROM note_page WHERE parent_id IS ?', [parentId]).first['p']! as int;
      final blocks = template == null ? [NoteBlock.blank()] : [for (final (t, x) in template.blocks) NoteBlock.blank(t, x)];
      final name = template?.name ?? title.trim();
      db.execute(
          'INSERT INTO note_page (id, parent_id, title, icon, cover, blocks, position, created_by, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, parentId, name, template?.icon ?? 'page', '', jsonEncode([for (final b in blocks) b.toJson()]), pos, session.userId,
            now.millisecondsSinceEpoch]);
      recordChange(db, now, session.tillCode, 'note_page', id, rowOf(db, 'note_page', id));
      audit(db, userId: session.userId, action: 'note.added', summary: 'Added the note page "${name.isEmpty ? 'Untitled' : name}"',
          entity: 'note_page', entityId: id, now: now);
    });
    return id;
  }

  /// Saves a page's title, look and blocks. Not audited: pages are saved as people type.
  void save(Session session, NotePage p, {required DateTime now}) {
    if (p.title.length > 120) throw StateError('Keep the title under 120 letters');
    final blocks = jsonEncode([for (final b in p.blocks) b.toJson()]);
    if (blocks.length > 200000) throw StateError('This page is too long. Split it into pages under it.');
    db.transaction(() {
      final n = db.select('SELECT 1 FROM note_page WHERE id = ? AND deleted = 0', [p.id]);
      if (n.isEmpty) throw StateError('That page was deleted');
      db.execute('UPDATE note_page SET title = ?, icon = ?, cover = ?, blocks = ?, updated_at = ? WHERE id = ?',
          [p.title, pageIcons.contains(p.icon) ? p.icon : 'page', pageCovers.contains(p.cover) ? p.cover : '', blocks,
            now.millisecondsSinceEpoch, p.id]);
      recordChange(db, now, session.tillCode, 'note_page', p.id, rowOf(db, 'note_page', p.id));
    });
  }

  /// A copy of a page beside it, titled "(copy)"; the pages under it are not copied.
  String duplicate(Session session, String id, {required DateTime now}) {
    final p = byId(id);
    if (p == null) throw StateError('That page was deleted');
    final copy = create(session, parentId: p.parentId, title: '${p.shownTitle} (copy)', now: now);
    save(session, NotePage(id: copy, parentId: p.parentId, title: '${p.shownTitle} (copy)', icon: p.icon, cover: p.cover,
        blocks: [for (final b in p.blocks) NoteBlock(newId(), b.type, b.text, checked: b.checked, open: b.open)]), now: now);
    return copy;
  }

  /// The page and every page under it.
  List<String> withChildren(String id) {
    final out = <String>[id];
    for (var i = 0; i < out.length && out.length < 5000; i++) {
      out.addAll([for (final r in db.select('SELECT id FROM note_page WHERE parent_id = ? AND deleted = 0', [out[i]])) r['id']! as String]);
    }
    return out;
  }

  /// Deletes a page and the pages under it, on every till. Returns how many went.
  int delete(Session session, String id, {required DateTime now}) {
    final p = byId(id);
    if (p == null) throw StateError('That page was already deleted');
    final ids = withChildren(id);
    db.transaction(() {
      for (final x in ids) {
        db.execute('UPDATE note_page SET deleted = 1, updated_at = ? WHERE id = ?', [now.millisecondsSinceEpoch, x]);
        recordChange(db, now, session.tillCode, 'note_page', x, rowOf(db, 'note_page', x));
      }
      audit(db,
          userId: session.userId,
          action: 'note.deleted',
          summary: 'Deleted the note page "${p.shownTitle}"${ids.length > 1 ? ' and ${ids.length - 1} under it' : ''}',
          entity: 'note_page',
          entityId: id,
          now: now);
    });
    return ids.length;
  }

  /// Unticks every to-do on a page, so a checklist can be used again.
  void untick(Session session, String id, {required DateTime now}) {
    final p = byId(id);
    if (p == null) return;
    save(session, p.copyWith(blocks: [for (final b in p.blocks) b.type == 'todo' ? b.copyWith(checked: false) : b]), now: now);
  }

  /// Pages whose title or text holds every word typed.
  List<NotePage> search(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
    if (words.isEmpty) return const [];
    return [
      for (final (p, _) in tree())
        if (words.every((w) => p.title.toLowerCase().contains(w) || p.blocks.any((b) => b.text.toLowerCase().contains(w)))) p,
    ];
  }
}
