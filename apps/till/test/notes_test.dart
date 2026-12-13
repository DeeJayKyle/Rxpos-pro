import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/notes.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';

// Notes and SOPs: pages under pages, templates, saving, search, delete with children.
void main() {
  late AppDatabase db;
  late Session owner;
  final now = DateTime(2026, 12, 13, 9, 0);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: DateTime(2026, 10, 1));
    owner = SampleData.firstSession(db, role: 'owner');
  });
  tearDown(() => db.close());

  int changes(String id) => db.select("SELECT COUNT(*) AS n FROM change_record WHERE entity = 'note_page' AND entity_id = ?", [id]).first['n']! as int;

  test('markdown starts turn a line into a block', () {
    expect(markdownStart('# Opening'), ('h1', 'Opening'));
    expect(markdownStart('## Cash'), ('h2', 'Cash'));
    expect(markdownStart('[] Count float'), ('todo', 'Count float'));
    expect(markdownStart('- Gloves'), ('bullet', 'Gloves'));
    expect(markdownStart('1. First'), ('number', 'First'));
    expect(markdownStart('> Ask first'), ('quote', 'Ask first'));
    expect(markdownStart('---'), ('divider', ''));
    expect(markdownStart('Plain text'), isNull);
  });

  test('blocks round-trip and bad blocks are dropped', () {
    final b = NoteBlock.blank('todo', 'Record the fridge').copyWith(checked: true);
    expect(NoteBlock.fromJson(jsonDecode(jsonEncode(b.toJson())))!.checked, isTrue);
    expect(NoteBlock.fromJson({'type': 'nonsense'}), isNull);
    expect(NoteBlock.fromJson('text'), isNull);
  });

  test('a page from a template, pages under it, and the tree in order', () {
    final notes = NotePages(db);
    final opening = notes.create(owner, template: noteTemplates.first, now: now);
    final sop = notes.create(owner, title: 'SOPs', now: now);
    final cold = notes.create(owner, parentId: sop, template: noteTemplates[1], now: now);
    final tree = notes.tree();
    expect([for (final (p, d) in tree) '${p.shownTitle}:$d'], ['Opening checklist:0', 'SOPs:0', 'Cold chain SOP:1']);
    final p = notes.byId(opening)!;
    expect(p.icon, 'checklist');
    expect(p.progress, (0, 6));
    expect(changes(cold), 1);
    final audited = db.select("SELECT summary FROM audit_log WHERE action = 'note.added' ORDER BY rowid").map((r) => r['summary']).toList();
    expect(audited, contains('Added the note page "Cold chain SOP"'));
  });

  test('saving keeps the blocks, checks lengths and untick resets a checklist', () {
    final notes = NotePages(db);
    final id = notes.create(owner, template: noteTemplates.first, now: now);
    final p = notes.byId(id)!;
    final ticked = p.copyWith(title: 'Morning', blocks: [for (final b in p.blocks) b.type == 'todo' ? b.copyWith(checked: true) : b]);
    notes.save(owner, ticked, now: now.add(const Duration(minutes: 1)));
    expect(notes.byId(id)!.title, 'Morning');
    expect(notes.byId(id)!.progress, (6, 6));
    notes.untick(owner, id, now: now.add(const Duration(minutes: 2)));
    expect(notes.byId(id)!.progress, (0, 6));
    expect(() => notes.save(owner, p.copyWith(title: 'x' * 121), now: now), throwsStateError);
    expect(() => notes.save(owner, p.copyWith(blocks: [NoteBlock.blank('text', 'y' * 200001)]), now: now), throwsStateError);
    // Saving is not audited: people type all day.
    expect(db.select("SELECT 1 FROM audit_log WHERE entity = 'note_page' AND action NOT IN ('note.added')"), isEmpty);
  });

  test('search needs every word; duplicate copies blocks with new ids', () {
    final notes = NotePages(db);
    final cold = notes.create(owner, template: noteTemplates[1], now: now);
    notes.create(owner, template: noteTemplates[3], now: now);
    expect([for (final p in notes.search('fridge food')) p.id], [cold]);
    expect(notes.search('fridge zebra'), isEmpty);
    expect(notes.search('a'), isEmpty);
    final copy = notes.duplicate(owner, cold, now: now);
    final a = notes.byId(cold)!;
    final b = notes.byId(copy)!;
    expect(b.title, 'Cold chain SOP (copy)');
    expect([for (final x in b.blocks) x.text], [for (final x in a.blocks) x.text]);
    expect(b.blocks.first.id, isNot(a.blocks.first.id));
  });

  test('deleting a page takes the pages under it, on every till', () {
    final notes = NotePages(db);
    final top = notes.create(owner, title: 'SOPs', now: now);
    final child = notes.create(owner, parentId: top, title: 'Cash', now: now);
    final grandchild = notes.create(owner, parentId: child, title: 'Float', now: now);
    final other = notes.create(owner, title: 'Handover', now: now);
    expect(notes.delete(owner, top, now: now), 3);
    expect(notes.byId(grandchild), isNull);
    expect([for (final (p, _) in notes.tree()) p.id], [other]);
    expect(changes(grandchild), 2);
    expect(() => notes.save(owner, NotePage(id: top, title: 'Back', icon: 'page', cover: '', blocks: const []), now: now), throwsStateError);
    expect(db.select("SELECT summary FROM audit_log WHERE action = 'note.deleted'").first['summary'],
        'Deleted the note page "SOPs" and 2 under it');
  });
}
