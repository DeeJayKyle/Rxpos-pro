import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../data/care.dart' show whatsAppLink;
import '../../data/crash_log.dart';
import '../../data/help.dart';
import '../../state/app_state.dart';
import '../shell.dart' show appVersion;
import '../nav.dart' show mayOpen;
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import 'reminders_page.dart' show linkOpenerProvider;
import '../widgets/common.dart';
import '../widgets/key_sheet.dart' show showKeySheet;
import '../widgets/tour.dart';

/// Get help: common questions with a search, how to reach support, remote help, the keys, and problems this device
/// met. Everyone may open it.
class HelpPage extends ConsumerStatefulWidget {
  const HelpPage({super.key});
  @override
  ConsumerState<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends ConsumerState<HelpPage> {
  final _search = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(Uri uri, String failed) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await ref.read(linkOpenerProvider)(uri);
    if (!ok) messenger.showSnackBar(noticeBar(failed));
  }

  Future<void> _editSupport(SupportDetails d) async {
    final phone = TextEditingController(text: d.phone);
    final email = TextEditingController(text: d.email);
    final hours = TextEditingController(text: d.hours);
    var remote = d.remoteHelp;
    await showGlass<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Support details',
          onSave: () {
            final err = SupportDetails.save(ref.read(databaseProvider),
                SupportDetails(phone: phone.text, email: email.text, hours: hours.text, remoteHelp: remote));
            if (err == null) setState(() {});
            return err;
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field('Phone and WhatsApp', phone, hint: '0772 123456', autofocus: true),
            Field('Email', email),
            Field('Opening hours', hours, hint: 'Mon to Sat, 8 am to 8 pm'),
            FormSwitch(label: 'Show remote help', value: remote, onChanged: (v) => set(() => remote = v)),
          ]),
        ),
      ),
    );
  }

  Future<void> _sendReport() async {
    final note = TextEditingController();
    await showGlass<void>(
      context: context,
      builder: (c) => SaveDialog(
        title: 'Send a problem report',
        saveLabel: 'Send',
        onSave: () {
          if (note.text.trim().isEmpty) return 'Say in a few words what happened';
          CrashLog(ref.read(databaseProvider)).sendByHand(note.text, now: ref.read(clockProvider)());
          setState(() {});
          return null;
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Field('What happened?', note, lines: 4, autofocus: true),
          Text('The report says which page was open and which version this is. It never holds customers, patients or sales.',
              style: TextStyle(fontSize: 14, color: Palette.quiet)),
        ]),
      ),
    );
    if (mounted && note.text.trim().isNotEmpty) {
      notify(context, 'Report kept on this computer. It goes to support when the cloud is connected.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final db = ref.watch(databaseProvider);
    final support = SupportDetails.read(db);
    final found = searchFaq(_query);
    return PageFrame(
      title: 'Get help',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (mayOpen(ref.watch(sessionProvider), 'sell.till')) ...[
          OutlinedButton.icon(
            onPressed: () => ref.read(tourRequestProvider.notifier).start(),
            icon: const Icon(Icons.tour_outlined, size: 20),
            label: const Text('Till tour'),
          ),
          const SizedBox(width: 12),
        ],
        SearchBox(
          controller: _search,
          hint: 'Search the common questions',
          onChanged: (v) => setState(() => _query = v),
        ),
      ]),
      child: Panes(labels: const ['Questions', 'Support'], crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: SingleChildScrollView(
            child: _Panel(
            title: 'Common questions',
            child: found.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('No question matches "$_query". Try fewer words, or ask support.',
                        style: TextStyle(fontSize: 15, color: Palette.quiet)),
                  )
                : Column(children: [
                    for (final f in found)
                      Theme(
                        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          key: ValueKey('${f.id}|${found.length <= 3}'),
                          initiallyExpanded: found.length <= 3,
                          tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                          childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                          expandedAlignment: Alignment.centerLeft,
                          title: Text(f.question, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          children: [Text(f.answer, style: const TextStyle(fontSize: 15, height: 1.45))],
                        ),
                      ),
                  ]),
            ),
          ),
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Panel(
                title: 'Talk to support',
                action: session.can('settings')
                    ? TextButton(onPressed: () => _editSupport(support), child: const Text('Edit'))
                    : null,
                child: support.isEmpty
                    ? Text(
                        session.can('settings')
                            ? 'No support details yet. Press Edit to add your provider\'s phone and email.'
                            : 'Your provider has not added support details yet. Ask the owner.',
                        style: TextStyle(fontSize: 15, color: Palette.quiet))
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (support.hours.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(support.hours, style: TextStyle(fontSize: 15, color: Palette.quiet)),
                          ),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          if (support.phone.isNotEmpty) ...[
                            FilledButton.icon(
                              onPressed: () => _open(
                                  whatsAppLink(intlPhone(support.phone),
                                      supportMessage(pharmacy: session.pharmacy, user: session.userName, version: appVersion)),
                                  'WhatsApp did not open. Is WhatsApp installed on this computer?'),
                              icon: const Icon(Icons.chat_outlined, size: 18),
                              label: const Text('WhatsApp'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _open(Uri(scheme: 'tel', path: '+${intlPhone(support.phone)}'), 'This computer cannot make calls.'),
                              icon: const Icon(Icons.call_outlined, size: 18),
                              label: Text(support.phone),
                            ),
                          ],
                          if (support.email.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () => _open(
                                  Uri(scheme: 'mailto', path: support.email, query: 'subject=${Uri.encodeComponent('RxPos Pro help: ${session.pharmacy}')}'),
                                  'No email app opened.'),
                              icon: const Icon(Icons.mail_outline, size: 18),
                              label: const Text('Email'),
                            ),
                        ]),
                      ]),
              ),
              if (support.remoteHelp)
                const _Panel(
                  title: 'Remote help',
                  child: Text(
                    'Install AnyDesk, open it and send support the 9-digit address it shows. Only accept a connection you '
                    'asked for. Support never asks for your PIN or password.',
                    style: TextStyle(fontSize: 15, height: 1.45),
                  ),
                ),
              _Panel(
                title: 'Keys',
                action: TextButton(onPressed: () => showKeySheet(context, ref.read(sessionProvider)), child: const Text('Every key (?)')),
                child: const _Keys(),
              ),
              _Problems(onSend: _sendReport),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.action});
  final String title;
  final Widget child;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        decoration: Palette.softBox(radius: 14),
        // Its own ink layer, so the answers' rows still show their hover on the card's colour.
        child: Material(type: MaterialType.transparency, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 36,
            child: Row(children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const Spacer(),
              ?action,
            ]),
          ),
          const SizedBox(height: 6),
          child,
        ])),
      );
}

class _Keys extends StatelessWidget {
  const _Keys();
  static const _rows = [
    ('F1', 'Open the till'),
    ('Ctrl+K', 'Find a page, medicine, customer or sale'),
    ('Ctrl+L', 'Lock the till'),
    ('F2 / F3', 'Till, retail or wholesale'),
    ('F4 · F6 · F7', 'Add stock · Sales history · Inventory'),
    ('F5', 'Sync now'),
    ('Alt+H', 'Hold the sale'),
    ('Alt+C', 'Pick the client'),
    ('Alt+D', 'Discount'),
    ('F8', 'Back to the search box'),
    ('F10', 'Save as a quotation'),
    ('F9, Ctrl+Enter', 'Charge'),
    ('Alt+1…9', 'Charge by that payment method'),
    ('Alt+R', 'Print the last receipt again'),
    ('Esc', 'Clear the sale'),
    ('N', 'On a list: add a new one'),
    ('/', 'On a list: search it'),
  ];
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final (k, what) in _rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Container(
                width: 70,
                padding: const EdgeInsets.symmetric(vertical: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Palette.keyCap, borderRadius: BorderRadius.circular(6), border: Border.all(color: Palette.line)),
                child: Text(k, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(what, style: const TextStyle(fontSize: 15))),
            ]),
          ),
      ]);
}

class _Problems extends ConsumerWidget {
  const _Problems({required this.onSend});
  final VoidCallback onSend;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = CrashLog(ref.watch(databaseProvider));
    final reports = log.list();
    final time = DateFormat('d MMM, HH:mm');
    return _Panel(
      title: 'Problems',
      action: TextButton(onPressed: onSend, child: const Text('Send a report')),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (reports.isEmpty)
          Text('None. Errors are kept here for support, without customers, patients or sales.',
              style: TextStyle(fontSize: 15, color: Palette.quiet)),
        for (final r in reports.take(6))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.kind == 'sent_by_hand' ? r.note : r.message,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5)),
              Text(
                [time.format(r.at), if (r.page.isNotEmpty) r.page, r.sent ? 'sent' : 'waiting for the cloud'].join('  ·  '),
                style: TextStyle(fontSize: 13.5, color: Palette.quiet),
              ),
            ]),
          ),
      ]),
    );
  }
}
