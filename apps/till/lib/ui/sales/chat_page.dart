import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../calls/calls.dart';
import '../../data/sales.dart' show Session;
import '../../data/team_chat.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart';
import '../../sync/rxpos_files.dart';
import '../../sync/rxpos_link.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/page_frame.dart';
import '../../core/device.dart';

/// Team > Chat, as in the RxPOS apps: General for the whole team and a private chat with each colleague, shared with
/// the RxPOS apps when this till is linked. Each message has RxPOS's menu (right-click it, or its ⋮): a reaction,
/// Reply, Copy, Forward, Pin, Star, Edit (your own, for 24 hours), Info and Delete (for everyone within 48 hours, or for
/// you). Your messages show a tick when sent and two when read.
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key});
  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _find = TextEditingController();
  String _conv = 'team';
  TeamMessage? _replyTo;
  TeamMessage? _editing;
  bool _finding = false;
  bool _starredOnly = false;
  ({String name, double done})? _sending; // a photo, file or voice note on its way to RxPOS
  NoteRecorder? _recorder; // recording a voice note
  Timer? _recTimer;
  int _recSecs = 0;
  ({Uint8List bytes, int secs})? _note; // a recorded voice note, ready to send

  @override
  void dispose() {
    _recTimer?.cancel();
    _recorder?.cancel();
    _text.dispose();
    _scroll.dispose();
    _focus.dispose();
    _find.dispose();
    super.dispose();
  }

  TeamChat get _chat => TeamChat(ref.read(databaseProvider));
  Session get _me => ref.read(sessionProvider);
  DateTime get _now => ref.read(clockProvider)();

  /// Off to RxPOS straight away when linked, not at the next round.
  void _changed() {
    ref.read(dataVersionProvider.notifier).bump();
    if (RxposAccount.read(ref.read(databaseProvider)).ready) ref.read(syncProvider.notifier).tick();
  }

  void _open(String conv) {
    if (conv == _conv) return;
    setState(() {
      _conv = conv;
      _replyTo = null;
      if (_editing != null) _text.clear();
      _editing = null;
      _finding = false;
      _find.clear();
      _starredOnly = false;
    });
    _focus.requestFocus();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    try {
      if (_editing != null) {
        _chat.change(_me, _editing!.id, text: t, now: _now);
      } else {
        _chat.send(_me, t, conv: _conv, replyTo: _replyTo, now: _now);
      }
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
      return;
    }
    _text.clear();
    setState(() {
      _replyTo = null;
      _editing = null;
    });
    _changed();
    _focus.requestFocus();
  }

  /// Sends a photo, file or voice note to RxPOS, then the message that carries it. Words typed go with it.
  Future<void> _sendFile(List<int> bytes, String name, {Map<String, Object?> extra = const {}}) async {
    final account = RxposAccount.read(ref.read(databaseProvider));
    final pass = chatFilePass(ref.read(databaseProvider), ref.read(callPassesProvider), _me.userId);
    if (!account.ready || pass == null) {
      notify(context, 'Photos, files and voice notes go through the cloud: link this $deviceWord first (Settings, Cloud & Backups).', problem: true);
      return;
    }
    final conv = _conv, replyTo = _replyTo;
    setState(() => _sending = (name: name, done: 0));
    try {
      final a = await uploadChatFile(ref.read(cloudTransportProvider), account, pass, bytes, name: name,
          type: extra['voice'] == true ? 'audio/mp4' : null,
          onProgress: (d) => mounted ? setState(() => _sending = (name: name, done: d)) : null);
      _chat.sendFile(_me, {...a, ...extra}, text: _editing == null ? _text.text : '', conv: conv, replyTo: replyTo, now: _now);
      if (_editing == null) _text.clear();
      if (mounted) setState(() => _replyTo = null);
      _changed();
    } on ChatFileRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    } on CloudOffline catch (e) {
      if (mounted) notify(context, '${e.message}. The file was not sent.', problem: true);
    } on ArgumentError catch (e) {
      if (mounted) notify(context, '${e.message}', problem: true);
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  Future<void> _attach() async {
    if (_sending != null) return;
    final ({List<int> bytes, String name})? f;
    try {
      f = await ref.read(pickChatFileProvider)();
    } catch (_) {
      if (mounted) notify(context, 'The file chooser could not open on this $deviceWord.', problem: true);
      return;
    }
    if (f == null || !mounted) return;
    await _sendFile(f.bytes, f.name);
  }

  /// Voice notes, as in RxPOS: up to 3 minutes, then listen, discard or send.
  Future<void> _record() async {
    if (_recorder != null || _sending != null) return;
    final rec = ref.read(noteRecorderProvider)();
    setState(() {
      _recorder = rec;
      _recSecs = 0;
      _note = null;
    });
    if (!await rec.start()) {
      if (!mounted) return;
      setState(() => _recorder = null);
      notify(context, 'The microphone could not be used. Check that one is plugged in and that Windows lets RxPos Pro use it '
          '(Settings, Privacy, Microphone).', problem: true);
      return;
    }
    _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _recSecs++);
      if (_recSecs >= 180) _stopRecording();
    });
  }

  Future<void> _stopRecording() async {
    final rec = _recorder;
    if (rec == null) return;
    _recTimer?.cancel();
    final bytes = await rec.stop();
    if (!mounted) return;
    setState(() {
      _recorder = null;
      _note = bytes == null || bytes.isEmpty ? null : (bytes: bytes, secs: max(1, _recSecs));
    });
    if (bytes == null || bytes.isEmpty) notify(context, 'Nothing was recorded.', problem: true);
  }

  Future<void> _discardRecording() async {
    _recTimer?.cancel();
    final rec = _recorder;
    setState(() {
      _recorder = null;
      _note = null;
    });
    await rec?.cancel();
  }

  Future<void> _sendNote() async {
    final n = _note;
    if (n == null) return;
    setState(() => _note = null);
    final stamp = DateFormat('yyyyMMddHHmm').format(_now);
    await _sendFile(n.bytes, 'voice-note-$stamp.m4a', extra: {'voice': true, 'duration': n.secs});
  }

  Future<void> _openFile(Map<String, Object?> a) async {
    try {
      final bytes = await ref.read(chatFilesProvider).get('${a['path']}');
      final ok = await ref.read(openChatFileProvider)(bytes, '${a['name'] ?? 'file'}');
      if (!ok && mounted) notify(context, 'This $deviceWord has no program that opens ${a['name']}.', problem: true);
    } on ChatFileRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    } on CloudOffline catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    }
  }

  void _cancelContext() {
    setState(() {
      _replyTo = null;
      if (_editing != null) _text.clear();
      _editing = null;
    });
  }

  void _reply(TeamMessage m) {
    setState(() {
      _replyTo = m;
      if (_editing != null) _text.clear();
      _editing = null;
    });
    _focus.requestFocus();
  }

  void _edit(TeamMessage m) {
    setState(() {
      _editing = m;
      _replyTo = null;
      _text.text = m.text;
    });
    _focus.requestFocus();
  }

  Future<void> _copy(TeamMessage m) async {
    await Clipboard.setData(ClipboardData(text: m.text.isNotEmpty ? m.text : m.preview));
    if (mounted) notify(context, 'Copied');
  }

  void _react(TeamMessage m, String emoji) {
    try {
      _chat.react(_me, m, emoji, now: _now);
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
      return;
    }
    _changed();
  }

  void _star(TeamMessage m) {
    final on = _chat.star(_me, m, now: _now);
    _changed();
    notify(context, on ? 'Starred. Find it under the star at the top' : 'Star removed');
  }

  void _pin(TeamMessage m) {
    final on = _chat.pin(_me, m, now: _now);
    _changed();
    notify(context, on ? 'Pinned for everyone in this chat' : 'Unpinned');
  }

  Future<void> _forward(TeamMessage m) async {
    final convs = _chat.conversations(_me.userId);
    final picked = <String>{};
    final go = await showGlass<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Forward to'),
          content: SizedBox(
            width: 420,
            height: 360,
            child: ListView(children: [
              for (final c in convs)
                CheckboxListTile(
                  value: picked.contains(c.id),
                  title: Text(c.name),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (v) => set(() => v == true ? picked.add(c.id) : picked.remove(c.id)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: picked.isEmpty ? null : () => Navigator.pop(d, true), child: const Text('Forward')),
          ],
        ),
      ),
    );
    if (go != true || !mounted || picked.isEmpty) return;
    try {
      _chat.forward(_me, m, picked.toList(), now: _now);
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
      return;
    }
    _changed();
    notify(context, 'Forwarded to ${picked.length} chat${picked.length > 1 ? 's' : ''}');
  }

  Future<void> _delete(TeamMessage m) async {
    final me = _me;
    if (TeamChat.canUnsend(m, me, _now)) {
      final how = await showGlass<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Delete message?'),
          content: const Text('Delete it for everyone, or only hide it for you on this computer?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(d, 'me'), child: const Text('Delete for me')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Palette.bad, foregroundColor: Palette.inkOn(Palette.bad)),
              onPressed: () => Navigator.pop(d, 'all'),
              child: const Text('Delete for everyone'),
            ),
          ],
        ),
      );
      if (how == null || !mounted) return;
      if (how == 'all') {
        try {
          _chat.change(me, m.id, delete: true, now: _now);
        } on ArgumentError catch (e) {
          notify(context, '${e.message}', problem: true);
          return;
        }
        _changed();
      } else {
        _chat.hideForMe(me, m.id, now: _now);
        ref.read(dataVersionProvider.notifier).bump();
      }
      return;
    }
    final yes = await confirmDanger(context,
        title: 'Delete for you?', body: 'It disappears for you on this computer only. Others will still see it.', action: 'Delete for me');
    if (!yes || !mounted) return;
    _chat.hideForMe(me, m.id, now: _now);
    ref.read(dataVersionProvider.notifier).bump();
  }

  Future<void> _info(TeamMessage m) async {
    final chat = _chat;
    final names = {for (final c in chat.colleagues('')) c.id: c.name};
    final seen = chat.seenBy(m).map((id) => names[id] ?? 'Someone').toList();
    final marks = chat.marksIn(m.conv)[m.id] ?? const [];
    final when = DateFormat('d MMM yyyy, HH:mm');
    await showGlass<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Message info'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.preview, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5)),
            const SizedBox(height: 12),
            Text('Sent ${when.format(m.at)} by ${m.fromId == _me.userId ? 'you' : m.fromName}', style: TextStyle(color: Palette.quiet)),
            const SizedBox(height: 10),
            Text('Read by', style: TextStyle(fontWeight: FontWeight.w700, color: Palette.ink)),
            Text(seen.isEmpty ? 'No one yet' : seen.join(', ')),
            const SizedBox(height: 10),
            Text('Reactions', style: TextStyle(fontWeight: FontWeight.w700, color: Palette.ink)),
            Text(marks.where((k) => k.emoji.isNotEmpty).isEmpty
                ? 'None'
                : [for (final k in marks.where((k) => k.emoji.isNotEmpty)) '${k.userId == _me.userId ? 'You' : k.userName} ${k.emoji}'].join(', ')),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
      ),
    );
  }

  /// RxPOS's message menu, at the pointer (right-click) or under the ⋮ button.
  Future<void> _menu(TeamMessage m, Offset at) async {
    final me = _me;
    final now = _now;
    final pinned = _chat.pins(m.conv).any((p) => p.msgId == m.id);
    final mark = _chat.myMark(me, m.id);
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        if (!m.deleted)
          PopupMenuItem<String>(
            enabled: false,
            height: 44,
            child: Builder(
              builder: (c) => Row(mainAxisSize: MainAxisSize.min, children: [
                for (final r in TeamChat.reactions)
                  InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => Navigator.pop(c, 'react:$r'),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: mark?.emoji == r ? BoxDecoration(color: Palette.accentWash, shape: BoxShape.circle) : null,
                      child: Semantics(button: true, label: 'React $r', child: Text(r, style: const TextStyle(fontSize: 20))),
                    ),
                  ),
              ]),
            ),
          ),
        if (!m.deleted) const PopupMenuItem(value: 'reply', child: _MenuRow(Icons.reply_rounded, 'Reply')),
        if (!m.deleted && m.preview.isNotEmpty) const PopupMenuItem(value: 'copy', child: _MenuRow(Icons.copy_rounded, 'Copy')),
        if (!m.deleted && m.call == null) const PopupMenuItem(value: 'forward', child: _MenuRow(Icons.forward_rounded, 'Forward')),
        if (!m.deleted)
          PopupMenuItem(value: 'pin', child: _MenuRow(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, pinned ? 'Unpin' : 'Pin')),
        if (!m.deleted)
          PopupMenuItem(
              value: 'star', child: _MenuRow(mark?.star == true ? Icons.star_border_rounded : Icons.star_rounded, mark?.star == true ? 'Unstar' : 'Star')),
        if (TeamChat.canEdit(m, me, now)) const PopupMenuItem(value: 'edit', child: _MenuRow(Icons.edit_rounded, 'Edit')),
        const PopupMenuItem(value: 'info', child: _MenuRow(Icons.info_outline_rounded, 'Info')),
        PopupMenuItem(value: 'delete', child: _MenuRow(Icons.delete_outline_rounded, 'Delete', color: Palette.bad)),
      ],
    );
    if (v == null || !mounted) return;
    if (v.startsWith('react:')) return _react(m, v.substring(6));
    switch (v) {
      case 'reply':
        _reply(m);
      case 'copy':
        await _copy(m);
      case 'forward':
        await _forward(m);
      case 'pin':
        _pin(m);
      case 'star':
        _star(m);
      case 'edit':
        _edit(m);
      case 'info':
        await _info(m);
      case 'delete':
        await _delete(m);
    }
  }

  /// Rings the colleague of this private chat, over the internet, as an in-app call in RxPOS does.
  Future<void> _call(String name) async {
    final peer = _conv.substring(3).split(':').firstWhere((id) => id != _me.userId, orElse: () => '');
    if (peer.isEmpty) return;
    final why = await ref.read(callProvider.notifier).start(peer, name);
    if (why != null && mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(why)));
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final me = ref.watch(sessionProvider);
    final now = ref.watch(clockProvider)();
    final linked = RxposAccount.read(db).ready;
    final chat = TeamChat(db);
    final convs = chat.conversations(me.userId);
    if (!convs.any((c) => c.id == _conv)) _conv = 'team';
    // Seen up to the newest message: shared, so the writers get their read ticks.
    chat.markRead(me, _conv, now: now);
    final current = convs.firstWhere((c) => c.id == _conv);
    final peers = convs.length - 1;
    final marks = chat.marksIn(_conv);
    final pins = chat.pins(_conv);
    final all = chat.latest(conv: _conv, userId: me.userId);
    final find = _find.text.trim().toLowerCase();
    final list = [
      for (final m in all)
        if ((!_starredOnly || (marks[m.id] ?? const []).any((k) => k.userId == me.userId && k.star)) &&
            (find.isEmpty || m.preview.toLowerCase().contains(find) || m.fromName.toLowerCase().contains(find)))
          m,
    ];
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
      if (m.call != null) {
        rows.add(Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('${mine ? 'You called · ' : ''}${TeamMessage.callText(m.call!)} · ${time.format(m.at)}',
                style: TextStyle(fontSize: 14, color: m.call!['status'] == 'done' ? Palette.quiet : Palette.bad)),
          ),
        ));
        continue;
      }
      final ms = marks[m.id] ?? const <ChatMark>[];
      final reacts = [for (final k in ms) if (k.emoji.isNotEmpty) k];
      final starred = ms.any((k) => k.userId == me.userId && k.star);
      final isPinned = pins.any((p) => p.msgId == m.id);
      final seen = mine ? chat.seenBy(m) : const <String>[];
      final allSeen = _conv == 'team' ? seen.isNotEmpty && seen.length >= peers : seen.isNotEmpty;
      rows.add(Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: GestureDetector(
            excludeFromSemantics: true,
            onSecondaryTapDown: (d) => _menu(m, d.globalPosition),
            onLongPressStart: (d) => _menu(m, d.globalPosition),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              decoration: BoxDecoration(
                color: mine ? Palette.hero.withValues(alpha: 0.12) : Palette.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Palette.line),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(mine ? 'You' : m.fromName,
                        overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Palette.accent)),
                  ),
                  if (m.forwarded && !m.deleted) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.forward_rounded, size: 14, color: Palette.quiet),
                    Text(' Forwarded', style: TextStyle(fontSize: 12.5, color: Palette.quiet, fontStyle: FontStyle.italic)),
                  ],
                  Builder(
                    builder: (b) => IconButton(
                      tooltip: 'Message menu',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.more_vert_rounded),
                      onPressed: () {
                        final box = b.findRenderObject()! as RenderBox;
                        _menu(m, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                      },
                    ),
                  ),
                ]),
                if (m.replyTo != null && !m.deleted)
                  Container(
                    margin: const EdgeInsets.only(bottom: 6, right: 10),
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                    decoration: BoxDecoration(
                      color: Palette.accentWash,
                      borderRadius: BorderRadius.circular(8),
                      border: Border(left: BorderSide(color: Palette.accent, width: 3)),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(m.replyTo!.fromName, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Palette.accent)),
                      Text(m.replyTo!.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
                    ]),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: m.deleted
                      ? Text(mine ? 'You deleted this message' : 'This message was deleted',
                          style: TextStyle(fontSize: 15, fontStyle: FontStyle.italic, color: Palette.quiet))
                      : m.attachment == null
                          ? SelectableText(m.text, style: const TextStyle(fontSize: 15.5, height: 1.35))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                              _Attachment(m.attachment!, onOpen: () => _openFile(m.attachment!)),
                              if (m.text.isNotEmpty && !(m.attachment!['voice'] == true && m.text == 'Voice note'))
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: SelectableText(m.text, style: const TextStyle(fontSize: 15.5, height: 1.35)),
                                ),
                            ]),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (starred) Icon(Icons.star_rounded, size: 14, color: Palette.amber),
                    if (isPinned) Icon(Icons.push_pin_rounded, size: 13, color: Palette.quiet),
                    if (m.edited) Text(' edited · ', style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                    Text(time.format(m.at), style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                    if (mine && linked && !m.sent) Text(' · waiting to send', style: TextStyle(fontSize: 12.5, color: Palette.quiet)),
                    if (mine && !m.deleted) ...[
                      const SizedBox(width: 4),
                      Semantics(
                        label: allSeen ? 'Read' : seen.isNotEmpty ? 'Read by some' : 'Sent',
                        child: Icon(seen.isEmpty ? Icons.done_rounded : Icons.done_all_rounded,
                            size: 16, color: allSeen ? Palette.accent : Palette.quiet),
                      ),
                    ],
                  ]),
                ),
                if (reacts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _info(m),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: Palette.softBox(radius: 12, fill: Palette.page),
                        child: Text(
                          '${{for (final k in reacts) k.emoji}.join()}${reacts.length > 1 ? ' ${reacts.length}' : ''}',
                          semanticsLabel: [for (final k in reacts) '${k.userName} ${k.emoji}'].join(', '),
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ));
    }

    final pinnedMsg = pins.isEmpty ? null : chat.byId(pins.first.msgId);
    final subtitle = _conv == 'team'
        ? (peers > 0 ? '${peers + 1} people · the whole team sees this' : 'Just you so far · add colleagues under Users and roles')
        : 'Private chat';

    final listPane = Container(
      width: 270,
      decoration: Palette.softBox(radius: 14, fill: Palette.page),
      child: ListView(padding: const EdgeInsets.symmetric(vertical: 6), children: [
        for (final c in convs) ...[
          if (c.id != 'team' && c.id == convs[1].id)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Text('Private chats', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Palette.quiet)),
            ),
          Material(
            color: c.id == _conv ? Palette.accentWash : Colors.transparent,
            child: ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 17,
                backgroundColor: Palette.accentSoft,
                child: c.id == 'team'
                    ? Icon(Icons.tag_rounded, size: 18, color: Palette.accent)
                    : Text(_initials(c.name), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Palette.accent)),
              ),
              title: Text(c.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              subtitle: Text(
                  c.last == null ? 'No messages yet' : '${c.last!.fromId == me.userId ? 'You: ' : ''}${c.last!.preview}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              trailing: c.unread > 0
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: Palette.accent, borderRadius: BorderRadius.circular(10)),
                      child: Text('${c.unread}', style: TextStyle(fontSize: 12.5, color: Palette.onAccent, fontWeight: FontWeight.w700)),
                    )
                  : null,
              onTap: () => _open(c.id),
            ),
          ),
        ],
        if (convs.length == 1)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text('Add your colleagues under Users and roles and you can message them here.', style: TextStyle(color: Palette.quiet)),
          ),
      ]),
    );

    final head = Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(current.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text(subtitle, style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        ]),
      ),
      if (_conv.startsWith('dm:'))
        IconButton(
          tooltip: 'Call ${current.name}',
          icon: const Icon(Icons.call_rounded),
          onPressed: () => _call(current.name),
        ),
      IconButton(
        tooltip: 'Search this chat',
        isSelected: _finding,
        icon: const Icon(Icons.search_rounded),
        onPressed: () => setState(() {
          _finding = !_finding;
          if (!_finding) _find.clear();
        }),
      ),
      IconButton(
        tooltip: 'Starred messages',
        isSelected: _starredOnly,
        icon: Icon(_starredOnly ? Icons.star_rounded : Icons.star_border_rounded),
        onPressed: () => setState(() => _starredOnly = !_starredOnly),
      ),
    ]);

    final compose = Focus(
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.escape && (_replyTo != null || _editing != null)) {
          _cancelContext();
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed) {
          _send();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: _text,
        focusNode: _focus,
        minLines: 1,
        maxLines: 4,
        maxLength: TeamChat.maxLength,
        decoration: InputDecoration(
          hintText: _editing != null
              ? 'Edit your message'
              : _conv == 'team'
                  ? 'Message the team'
                  : 'Message ${current.name.split(' ').first}',
          counterText: '',
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );

    final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      head,
      if (_finding)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: TextField(
            controller: _find,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search messages',
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixText: find.isEmpty ? null : '${list.length} found',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      if (pinnedMsg != null && !_finding)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: Palette.softBox(radius: 10, fill: Palette.accentWash),
            child: Row(children: [
              Icon(Icons.push_pin_rounded, size: 16, color: Palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${pins.length > 1 ? '${pins.length} pinned' : 'Pinned'} · ${pinnedMsg.preview}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
              ),
              Text('by ${pins.first.by}', style: TextStyle(fontSize: 13, color: Palette.quiet)),
            ]),
          ),
        ),
      const SizedBox(height: 8),
      Expanded(
        child: Container(
          decoration: Palette.softBox(radius: 14, fill: Palette.page),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: list.isEmpty
              ? Center(
                  child: Text(
                      find.isNotEmpty
                          ? 'Nothing matches that search'
                          : _starredOnly
                              ? 'No starred messages here yet. Open a message\'s menu and choose Star to keep it handy.'
                              : _conv == 'team'
                                  ? 'No messages yet. Say hello to the team.'
                                  : 'Say hi to ${current.name.split(' ').first}',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, color: Palette.quiet)))
              : ListView(controller: _scroll, reverse: true, children: rows.reversed.toList()),
        ),
      ),
      const SizedBox(height: 10),
      if (_replyTo != null || _editing != null)
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: Palette.softBox(radius: 10, fill: Palette.accentWash),
          child: Row(children: [
            Icon(_editing != null ? Icons.edit_rounded : Icons.reply_rounded, size: 18, color: Palette.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(
                    _editing != null
                        ? 'Editing'
                        : 'Replying to ${_replyTo!.fromId == me.userId ? 'yourself' : _replyTo!.fromName}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text((_editing ?? _replyTo)!.preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Palette.quiet)),
              ]),
            ),
            IconButton(tooltip: 'Cancel (Esc)', icon: const Icon(Icons.close_rounded, size: 18), onPressed: _cancelContext),
          ]),
        ),
      if (_sending != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Sending ${_sending!.name}… ${(_sending!.done * 100).round()}%',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Palette.quiet)),
            ),
          ]),
        ),
      if (_recorder != null)
        Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: Palette.softBox(radius: 10, fill: Palette.badSoft),
          child: Row(children: [
            Icon(Icons.fiber_manual_record_rounded, size: 14, color: Palette.bad),
            const SizedBox(width: 8),
            Expanded(child: Text('Recording… ${CallState.clock(_recSecs)}', style: const TextStyle(fontWeight: FontWeight.w600))),
            TextButton.icon(onPressed: _discardRecording, icon: const Icon(Icons.close_rounded, size: 18), label: const Text('Cancel')),
            const SizedBox(width: 6),
            FilledButton.icon(onPressed: _stopRecording, icon: const Icon(Icons.stop_rounded, size: 18), label: const Text('Stop')),
          ]),
        )
      else if (_note != null)
        Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: Palette.softBox(radius: 10, fill: Palette.accentWash),
          child: Row(children: [
            Icon(Icons.mic_rounded, size: 18, color: Palette.accent),
            const SizedBox(width: 8),
            Expanded(child: Text('Voice note · ${CallState.clock(_note!.secs)}', style: const TextStyle(fontWeight: FontWeight.w600))),
            IconButton(
              tooltip: 'Listen',
              icon: const Icon(Icons.play_arrow_rounded),
              onPressed: () => ref.read(openChatFileProvider)(_note!.bytes, 'voice-note.m4a'),
            ),
            IconButton(tooltip: 'Discard', icon: const Icon(Icons.delete_outline_rounded), onPressed: _discardRecording),
            const SizedBox(width: 6),
            FilledButton.icon(onPressed: _sendNote, icon: const Icon(Icons.send_rounded, size: 18), label: const Text('Send')),
          ]),
        )
      else
        Row(children: [
          if (_editing == null) ...[
            IconButton(
              tooltip: 'Send a photo or file',
              icon: const Icon(Icons.attach_file_rounded),
              onPressed: _sending == null ? _attach : null,
            ),
            IconButton(
              tooltip: 'Record a voice note',
              icon: const Icon(Icons.mic_none_rounded),
              onPressed: _sending == null ? _record : null,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(child: compose),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: _send,
            icon: Icon(_editing != null ? Icons.check_rounded : Icons.send_rounded, size: 18),
            label: Text(_editing != null ? 'Save' : 'Send'),
          ),
        ]),
    ]);

    return PageFrame(
      title: 'Chat',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!linked)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('Messages stay on this $deviceWord until it is linked to the cloud (Settings, Cloud & Backups); then they reach the '
                'other tills\' chat and theirs come here.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (_, box) => box.maxWidth < 700
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(
                      height: 44,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final c in convs)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(c.unread > 0 ? '${c.name} (${c.unread})' : c.name),
                              selected: c.id == _conv,
                              onSelected: (_) => _open(c.id),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: main),
                  ])
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [listPane, const SizedBox(width: 14), Expanded(child: main)]),
          ),
        ),
      ]),
    );
  }
}

String _initials(String name) =>
    name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label, {this.color});
  final IconData icon;
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 18, color: color ?? Palette.ink),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: color ?? Palette.ink)),
      ]);
}

/// A photo, voice note or file in a message, as the RxPOS apps show it. A photo is fetched from RxPOS and shown; a voice
/// note and a file open in the program Windows uses for them.
class _Attachment extends ConsumerWidget {
  const _Attachment(this.a, {required this.onOpen});
  final Map<String, Object?> a;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = '${a['type'] ?? ''}';
    final name = '${a['name'] ?? 'Attachment'}';
    final path = a['path'];
    if (path is! String || !path.startsWith('/api/files/')) {
      return Text('$name (can\'t be shown)', style: TextStyle(color: Palette.quiet));
    }
    if (type.startsWith('image/')) {
      return Tooltip(
        message: 'Open the photo',
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 120, minHeight: 90, maxWidth: 280, maxHeight: 280),
              child: FutureBuilder<Uint8List>(
                future: ref.read(chatFilesProvider).get(path),
                builder: (_, snap) => snap.hasData
                    ? Image.memory(snap.data!, fit: BoxFit.cover, semanticLabel: 'Photo',
                        errorBuilder: (_, _, _) => _fileRow(Icons.image_outlined, name, 'Photo'))
                    : snap.hasError
                        ? _fileRow(Icons.image_outlined, name, 'Photo: could not be fetched')
                        : const SizedBox(width: 200, height: 140, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
              ),
            ),
          ),
        ),
      );
    }
    if (type.startsWith('audio/')) {
      final secs = a['duration'] is num ? (a['duration']! as num).round() : null;
      return _fileRow(a['voice'] == true ? Icons.mic_rounded : Icons.audiotrack_rounded,
          a['voice'] == true ? 'Voice note' : name, secs == null ? fileSizeText((a['size'] as num?)?.toInt() ?? 0) : CallState.clock(secs),
          action: IconButton(tooltip: 'Play', icon: const Icon(Icons.play_arrow_rounded), onPressed: onOpen));
    }
    final icon = RegExp('sheet|excel|csv|spreadsheet').hasMatch(type)
        ? Icons.table_chart_outlined
        : RegExp('pdf|word|document|presentation').hasMatch(type)
            ? Icons.description_outlined
            : type.startsWith('video/')
                ? Icons.movie_outlined
                : Icons.insert_drive_file_outlined;
    return _fileRow(icon, name, fileSizeText((a['size'] as num?)?.toInt() ?? 0),
        action: IconButton(tooltip: 'Open', icon: const Icon(Icons.open_in_new_rounded), onPressed: onOpen));
  }

  Widget _fileRow(IconData icon, String title, String sub, {Widget? action}) => Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: Palette.softBox(radius: 10, fill: Palette.accentWash),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 22, color: Palette.accent),
          const SizedBox(width: 10),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(sub, style: TextStyle(fontSize: 13, color: Palette.quiet)),
            ]),
          ),
          ?action,
        ]),
      );
}
