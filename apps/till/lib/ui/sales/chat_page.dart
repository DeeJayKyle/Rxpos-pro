import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/team_chat.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/rxpos_link.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/page_frame.dart';
import '../../core/device.dart';

/// Team > Team chat: one conversation for the whole team, shared with the RxPOS apps (their "General" chat) when this
/// till is linked to RxPOS. Your own messages can be edited or deleted for everyone.
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key});
  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    try {
      TeamChat(ref.read(databaseProvider)).send(ref.read(sessionProvider), t, now: ref.read(clockProvider)());
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
      return;
    }
    _text.clear();
    ref.read(dataVersionProvider.notifier).bump();
    _focus.requestFocus();
    // Off to RxPOS straight away when linked, not at the next half-minute round.
    if (RxposAccount.read(ref.read(databaseProvider)).ready) ref.read(syncProvider.notifier).tick();
  }

  Future<void> _edit(TeamMessage m) async {
    final c = TextEditingController(text: m.text);
    final text = await showGlass<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Edit your message'),
        content: SizedBox(width: 480, child: TextField(controller: c, autofocus: true, maxLines: 4, minLines: 1)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (text == null || !mounted) return;
    try {
      TeamChat(ref.read(databaseProvider)).change(ref.read(sessionProvider), m.id, text: text, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
    }
  }

  Future<void> _delete(TeamMessage m) async {
    final yes = await showGlass<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete for everyone?'),
        content: const Text('The message is taken away on every till and in the RxPOS apps.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    TeamChat(ref.read(databaseProvider)).change(ref.read(sessionProvider), m.id, delete: true, now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final me = ref.watch(sessionProvider);
    final now = ref.watch(clockProvider)();
    final linked = RxposAccount.read(db).ready;
    final list = TeamChat(db).latest();
    final time = DateFormat('HH:mm');
    final rows = <Widget>[];
    String? lastDay;
    for (final m in list) {
      final day = TeamChat.dayLabel(m.at, now);
      if (day != lastDay) {
        rows.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Center(child: Text(day, style: TextStyle(fontSize: 13.5, color: Palette.quiet, fontWeight: FontWeight.w600))),
        ));
        lastDay = day;
      }
      final mine = m.fromId == me.userId;
      rows.add(Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
            decoration: BoxDecoration(
              color: mine ? Palette.hero.withValues(alpha: 0.12) : Palette.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Palette.line),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Text(mine ? 'You' : m.fromName, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Palette.accent)),
                const SizedBox(width: 8),
                Text(time.format(m.at), style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                if (m.edited) Text(' · edited', style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                if (mine && linked && !m.sent) Text(' · waiting to send', style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                if (mine && !m.deleted)
                  PopupMenuButton<String>(
                    tooltip: 'Edit or delete',
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    onSelected: (v) => v == 'edit' ? _edit(m) : _delete(m),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete for everyone')),
                    ],
                  ),
              ]),
              const SizedBox(height: 2),
              m.deleted
                  ? Text('This message was deleted', style: TextStyle(fontSize: 15, fontStyle: FontStyle.italic, color: Palette.quiet))
                  : SelectableText(m.text, style: const TextStyle(fontSize: 15.5, height: 1.35)),
            ]),
          ),
        ),
      ));
    }
    return PageFrame(
      title: 'Chat',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!linked)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('Messages stay on this $deviceWord until it is linked to RxPOS (Settings, Cloud & Backups); then they reach the '
                'RxPOS apps\' General chat and theirs come here.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
          ),
        Expanded(
          child: Container(
            decoration: Palette.softBox(radius: 14, fill: Palette.page),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: list.isEmpty
                ? Center(child: Text('No messages yet. Say hello to the team.', style: TextStyle(fontSize: 16, color: Palette.quiet)))
                : ListView(controller: _scroll, reverse: true, children: rows.reversed.toList()),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _text,
              focusNode: _focus,
              minLines: 1,
              maxLines: 4,
              maxLength: TeamChat.maxLength,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Write to the team',
                counterText: '',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(onPressed: _send, icon: const Icon(Icons.send_rounded, size: 18), label: const Text('Send')),
        ]),
      ]),
    );
  }
}
