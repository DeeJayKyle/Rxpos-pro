import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart' show counted;
import '../../data/client_messages.dart';
import '../../data/care.dart' show normalisePhone, whatsAppLink;
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart';
import '../../sync/rxpos_link.dart';
import '../customer_display_app.dart' show healthTips;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dispose_later.dart';
import '../widgets/forms.dart';
import '../widgets/glass.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'reminders_page.dart' show linkOpenerProvider;

/// Messages & SMS, as RxPOS has it: one message to many clients by WhatsApp (one press each, free) or by SMS
/// through the RxPOS cloud once this till is linked; and the pharmacy's own templates.
class MessagesPage extends ConsumerStatefulWidget {
  const MessagesPage({super.key});
  @override
  ConsumerState<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends ConsumerState<MessagesPage> {
  String _tab = recall('messages.tab', 'send');
  String _tplId = '';
  final _text = TextEditingController();
  MessageAudience _audience = MessageAudience.all;
  final _picked = <String>{};
  int? _queue; // the next client to open WhatsApp for, while sending one by one

  @override
  void initState() {
    super.initState();
    final first = ClientMessages(ref.read(databaseProvider)).templates().firstOrNull;
    if (first != null) {
      _tplId = first.id;
      _text.text = first.text;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _fill(MessageClient c) {
    final session = ref.read(sessionProvider);
    return ClientMessages.fill(_text.text, name: c.name, pharmacy: session.pharmacy, owed: c.owed, date: dayOf(ref.read(clockProvider)()));
  }

  Future<void> _openWhatsApp(List<MessageClient> list) async {
    final i = _queue!;
    final c = list[i];
    final opened = await ref.read(linkOpenerProvider)(whatsAppLink(normalisePhone(c.phone)!, _fill(c)));
    if (!mounted) return;
    if (!opened) {
      notify(context, 'WhatsApp did not open. Is WhatsApp installed on this computer?', problem: true);
      return;
    }
    if (i + 1 >= list.length) {
      ClientMessages(ref.read(databaseProvider))
          .recordSent(ref.read(sessionProvider), channel: 'whatsapp', sent: list.length, of: list.length, now: ref.read(clockProvider)());
      setState(() => _queue = null);
      notify(context, 'Done: ${counted(list.length, 'WhatsApp message')} prepared');
    } else {
      setState(() => _queue = i + 1);
    }
  }

  Future<void> _sendSms(List<MessageClient> list) async {
    if (!await confirmDanger(context,
        title: 'Send ${counted(list.length, 'SMS', 'SMS')}?',
        body: 'SMS are sent through the pharmacy\'s RxPOS account and charged by its SMS provider.',
        action: 'Send SMS')) {
      return;
    }
    final db = ref.read(databaseProvider);
    var ok = 0;
    String? problem;
    for (final c in list) {
      try {
        await rxposSendSms(db, ref.read(cloudTransportProvider), phone: normalisePhone(c.phone)!, message: _fill(c));
        ok++;
      } on CloudOffline catch (e) {
        problem ??= '${c.name}: ${e.message}';
      }
    }
    ClientMessages(db).recordSent(ref.read(sessionProvider), channel: 'sms', sent: ok, of: list.length, now: ref.read(clockProvider)());
    if (mounted) notify(context, problem == null ? '${counted(ok, 'SMS', 'SMS')} sent' : '$ok sent. $problem', problem: problem != null);
  }

  Future<void> _editTemplate(MessageTemplate? t) async {
    final name = TextEditingController(text: t?.name ?? '');
    final text = TextEditingController(text: t?.text ?? '');
    await showGlass<bool>(
      context: context,
      builder: (c) => SaveDialog(
        title: t == null ? 'New template' : 'Edit template',
        onSave: () {
          try {
            ClientMessages(ref.read(databaseProvider))
                .saveTemplate(ref.read(sessionProvider), id: t?.id, name: name.text, text: text.text, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StockRefused catch (e) {
            return e.message;
          }
        },
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Field('Name', name),
          Field('Message ({name} {pharmacy} {amount} {date})', text, lines: 4),
        ]),
      ),
    );
    disposeLater(name.dispose);
    disposeLater(text.dispose);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final messages = ClientMessages(db);
    final templates = messages.templates();
    final everyone = messages.withPhone();
    final list = messages.audience(_audience, picked: _picked);
    final smsReady = RxposAccount.read(db).ready;
    final mayEdit = session.can('settings');
    final tip = healthTips[ref.watch(clockProvider)().day % healthTips.length];

    Widget sendTab() => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ListView(children: [
              FormSection(title: 'Message', children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final t in templates)
                    ChoiceChip(
                      label: Text(t.name),
                      selected: _tplId == t.id,
                      onSelected: (_) => setState(() {
                        _tplId = t.id;
                        _text.text = t.text;
                      }),
                    ),
                  ChoiceChip(
                    avatar: const Icon(Icons.favorite_outline, size: 16),
                    label: const Text('Today\'s health tip'),
                    selected: _tplId == 'tip',
                    onSelected: (_) => setState(() {
                      _tplId = 'tip';
                      _text.text = tip;
                    }),
                  ),
                ]),
                const SizedBox(height: 12),
                Semantics(
                  label: 'The message',
                  child: TextField(
                    key: const Key('message-text'),
                    controller: _text,
                    maxLines: 6,
                    onChanged: (_) => setState(() => _tplId = ''),
                    decoration: InputDecoration(
                        hintText: 'Write your message. Placeholders: {name} {pharmacy} {amount} {date}',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  ),
                ),
                const SizedBox(height: 6),
                Text('${_text.text.length} characters · ${ClientMessages.smsCount(_text.text)} SMS each · placeholders: {name} {pharmacy} {amount} {date}',
                    style: TextStyle(fontSize: 14, color: Palette.quiet)),
                if (list.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: Palette.softBox(),
                    child: Text('Preview for ${list.first.name}: ${_fill(list.first)}', key: const Key('message-preview'), style: const TextStyle(fontSize: 15)),
                  ),
                ],
              ]),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: ListView(children: [
              FormSection(title: 'Who gets it', children: [
                DropdownButtonFormField<MessageAudience>(
                  key: const Key('message-audience'),
                  initialValue: _audience,
                  isExpanded: true,
                  decoration: InputDecoration(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  items: [
                    for (final a in MessageAudience.values)
                      DropdownMenuItem(
                          value: a, child: Text(a == MessageAudience.pick ? a.label : '${a.label} (${messages.audience(a).length})')),
                  ],
                  onChanged: (a) => setState(() {
                    _audience = a ?? _audience;
                    _queue = null;
                  }),
                ),
                if (_audience == MessageAudience.pick) ...[
                  const SizedBox(height: 8),
                  if (everyone.isEmpty)
                    Text('No clients with a phone number yet. Add phone numbers on Customers to send them reminders and offers.',
                        style: TextStyle(color: Palette.quiet))
                  else
                    for (final c in everyone)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _picked.contains(c.id),
                        title: Text(c.name),
                        subtitle: Text(c.phone),
                        onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                      ),
                ],
                const SizedBox(height: 8),
                Text('${counted(list.length, 'client')} selected. Only clients with a phone number are listed.',
                    key: const Key('message-count'), style: TextStyle(fontSize: 14, color: Palette.quiet)),
                const SizedBox(height: 12),
                if (_queue != null && _queue! < list.length)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: Palette.softBox(),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('WhatsApp ${_queue! + 1} of ${list.length}: ${list[_queue!].name}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(children: [
                        FilledButton.icon(
                            onPressed: () => _openWhatsApp(list), icon: const Icon(Icons.chat_outlined, size: 18), label: const Text('Open WhatsApp')),
                        const SizedBox(width: 8),
                        TextButton(onPressed: () => setState(() => _queue = null), child: const Text('Stop')),
                      ]),
                    ]),
                  )
                else
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton.icon(
                      onPressed: () {
                        if (_text.text.trim().isEmpty || list.isEmpty) {
                          notify(context, 'Write a message and choose who gets it', problem: true);
                          return;
                        }
                        setState(() => _queue = 0);
                      },
                      icon: const Icon(Icons.chat_outlined, size: 18),
                      label: const Text('Send by WhatsApp'),
                    ),
                    Tooltip(
                      message: smsReady ? '' : 'SMS goes through the RxPOS cloud: link this till to RxPOS first',
                      child: OutlinedButton.icon(
                        onPressed: !smsReady
                            ? null
                            : () {
                                if (_text.text.trim().isEmpty || list.isEmpty) {
                                  notify(context, 'Write a message and choose who gets it', problem: true);
                                  return;
                                }
                                _sendSms(list);
                              },
                        icon: const Icon(Icons.sms_outlined, size: 18),
                        label: const Text('Send by SMS'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => ref.read(linkOpenerProvider)(Uri.https('wa.me', '/', {
                        'text': ClientMessages.fill(_text.text, name: 'there', pharmacy: session.pharmacy, date: dayOf(ref.read(clockProvider)()))
                      })),
                      icon: const Icon(Icons.groups_outlined, size: 18),
                      label: const Text('Share to a WhatsApp group / status'),
                    ),
                  ]),
              ]),
              Text('To call a client, use the phone number on Customers.', style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
        ]);

    Widget templatesTab() => ListView(children: [
          if (mayEdit)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                  onPressed: () => _editTemplate(null), icon: const Icon(Icons.add, size: 18), label: const Text('New template')),
            ),
          const SizedBox(height: 12),
          for (final t in templates)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(t.text, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                  const SizedBox(height: 8),
                  Row(children: [
                    TextButton(
                        onPressed: () => setState(() {
                              _tab = keep('messages.tab', 'send');
                              _tplId = t.id;
                              _text.text = t.text;
                            }),
                        child: const Text('Use')),
                    if (mayEdit) ...[
                      TextButton(onPressed: () => _editTemplate(t), child: const Text('Edit')),
                      TextButton(
                        style: dangerText(),
                        onPressed: () async {
                          if (!await confirmDanger(context, title: 'Delete "${t.name}"?', body: 'Messages already sent are not changed.', action: 'Delete')) return;
                          messages.removeTemplate(session, t.id, now: ref.read(clockProvider)());
                          ref.read(dataVersionProvider.notifier).bump();
                        },
                        child: const Text('Delete'),
                      ),
                    ],
                  ]),
                ]),
              ),
            ),
        ]);

    return PageFrame(
      title: 'Messages & SMS',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Send your clients a note on WhatsApp (free, one press each) or by SMS', style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: Choice<String>(
            value: _tab,
            options: [('send', 'Send a message'), ('templates', 'Templates (${templates.length})')],
            onChanged: (v) => setState(() => _tab = keep('messages.tab', v)),
          ),
        ),
        const SizedBox(height: 14),
        Expanded(child: _tab == 'send' ? sendTab() : templatesTab()),
      ]),
    );
  }
}
