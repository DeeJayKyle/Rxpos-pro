import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/care.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart';
import '../../sync/rxpos_link.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

/// Opens an outside address (WhatsApp, Google Calendar) in its own app; tests replace it.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>((ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

/// Sales > Reminders: refills that fall due and customers who owe, each a WhatsApp message away.
class RemindersPage extends ConsumerStatefulWidget {
  const RemindersPage({super.key});
  @override
  ConsumerState<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends ConsumerState<RemindersPage> {
  bool _refills = true;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _send(
      {required String customerId, required String name, required String phone, required String kind, required String text, bool sms = false}) async {
    final number = normalisePhone(phone);
    final messenger = ScaffoldMessenger.of(context);
    if (sms && number != null) {
      // Through the RxPOS cloud's SMS account: sent straight away, nothing to press.
      try {
        await rxposSendSms(ref.read(databaseProvider), ref.read(cloudTransportProvider), phone: number, message: text);
      } on CloudOffline catch (e) {
        messenger.showSnackBar(noticeBar('The SMS to $name was not sent: ${e.message}', problem: true));
        return;
      }
      Reminders(ref.read(databaseProvider))
          .record(ref.read(sessionProvider), customerId: customerId, kind: kind, channel: 'sms', now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      messenger.showSnackBar(noticeBar('SMS sent to $name.'));
      return;
    }
    if (number == null) {
      messenger.showSnackBar(noticeBar('$name has no phone number WhatsApp can reach. Add one on Customers and credit.', problem: true));
      return;
    }
    final opened = await ref.read(linkOpenerProvider)(whatsAppLink(number, text));
    if (!opened) {
      messenger.showSnackBar(noticeBar('WhatsApp did not open. Is WhatsApp installed on this computer?', problem: true));
      return;
    }
    Reminders(ref.read(databaseProvider))
        .record(ref.read(sessionProvider), customerId: customerId, kind: kind, channel: 'whatsapp', now: ref.read(clockProvider)());
    ref.read(dataVersionProvider.notifier).bump();
    messenger.showSnackBar(noticeBar('WhatsApp opened for $name with the message typed in. Press send there.'));
  }

  Future<void> _texts() async {
    final db = ref.read(databaseProvider);
    final now = ReminderTexts.read(db);
    final refill = TextEditingController(text: now.refill);
    final debt = TextEditingController(text: now.debt);
    await showGlass<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Reminder messages',
          width: 620,
          onSave: () {
            ReminderTexts.save(db, refill: refill.text, debt: debt.text);
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('These words fill in for each customer: {name} {pharmacy} {medicine} {date} {amount} {phone}',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
            const SizedBox(height: 12),
            Field('Refill reminder', refill, lines: 3),
            Text('${refill.text.length} letters, ${smsParts(refill.text)} SMS', style: TextStyle(fontSize: 13, color: Palette.quiet)),
            const SizedBox(height: 12),
            Field('Balance reminder', debt, lines: 3),
            Text('${debt.text.length} letters, ${smsParts(debt.text)} SMS', style: TextStyle(fontSize: 13, color: Palette.quiet)),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => set(() {
                  refill.text = defaultRefillText;
                  debt.text = defaultDebtText;
                }),
                child: const Text('Use the standard messages'),
              ),
            ),
          ]),
        ),
      ),
    );
    disposeLater(refill.dispose);
    disposeLater(debt.dispose);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final reminders = Reminders(db);
    final texts = ReminderTexts.read(db);
    final today = dayOf(ref.watch(clockProvider)());
    final q = _search.text.trim().toLowerCase();
    bool hit(String a, [String b = '']) => q.isEmpty || a.toLowerCase().contains(q) || b.toLowerCase().contains(q);
    final refills = reminders.refillsDue(today).where((r) => hit(r.customer, r.medicine)).toList();
    final debtors = reminders.debtors().where((d) => hit(d.name, d.phone)).toList();
    final when = DateFormat('d MMM');
    String last(DateTime? t) => t == null ? 'Never' : when.format(t);

    final canSms = RxposAccount.read(db).ready;
    Widget whatsApp(void Function({bool sms})? send) => Row(mainAxisSize: MainAxisSize.min, children: [
          Tooltip(
            message: send == null ? 'No phone number' : 'Open WhatsApp with the message typed in',
            child: OutlinedButton.icon(
                onPressed: send == null ? null : () => send(), icon: const Icon(Icons.chat_outlined, size: 18), label: const Text('WhatsApp')),
          ),
          if (canSms)
            IconButton(
              tooltip: 'Send by SMS now, through the cloud',
              onPressed: send == null ? null : () => send(sms: true),
              icon: const Icon(Icons.sms_outlined),
            ),
        ]);

    return PageFrame(
      title: 'Reminders',
      trailing: Row(children: [
        SearchBox(controller: _search, hint: 'Customer or medicine', width: 260, onChanged: (_) => setState(() {})),
        const SizedBox(width: 12),
        Segments(child: SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: true, label: Text('Refills due (${refills.length})')),
            ButtonSegment(value: false, label: Text('Money owed (${debtors.length})')),
          ],
          selected: {_refills},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _refills = s.first),
        )),
        if (session.can('settings')) ...[
          const SizedBox(width: 8),
          IconButton(tooltip: 'Reminder messages', onPressed: _texts, icon: const Icon(Icons.edit_note)),
        ],
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            _refills
                ? 'Refills from 30 days overdue to 7 days ahead. Set "Repeat every" on a chronic medicine, or refills on a prescription, to see them here.'
                : 'Customers with a balance, largest first. SMS sending comes with the shared cloud connection; WhatsApp works now.',
            style: TextStyle(fontSize: 14, color: Palette.quiet),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.fast,
            child: _refills
                ? RowList<RefillDue>(
                    key: const ValueKey('refills'),
                    cols: const [Col('Customer', flex: 3), Col('Medicine', flex: 3), Col('Due', width: 180), Col('Last reminded', width: 120),
                      Col('', width: 190)],
                    rows: refills,
                    emptyIcon: Icons.event_repeat,
                    empty: 'No refills due this week',
                    cells: (r) => [
                      cellText(r.customer, style: strongCell),
                      cellText(r.fromPrescription ? '${r.medicine} (prescription)' : r.medicine),
                      Row(children: [
                        cellText(when.format(DateTime.parse(r.due))),
                        const SizedBox(width: 8),
                        if (r.daysLate > 0)
                          Tag(r.daysLate == 1 ? '1 day late' : '${r.daysLate} days late', colour: Palette.bad)
                        else if (r.daysLate == 0)
                          Tag('Today', colour: Palette.amber)
                        else
                          Tag(r.daysLate == -1 ? 'Tomorrow' : 'In ${-r.daysLate} days'),
                      ]),
                      cellText(last(r.lastReminded), style: quietCell),
                      whatsApp(normalisePhone(r.phone) == null
                          ? null
                          : ({bool sms = false}) => _send(
                              sms: sms,
                              customerId: r.customerId,
                              name: r.customer,
                              phone: r.phone,
                              kind: 'refill',
                              text: reminders.refillMessage(r, pharmacy: session.pharmacy, texts: texts))),
                    ],
                  )
                : RowList<Debtor>(
                    key: const ValueKey('debts'),
                    cols: const [Col('Customer', flex: 3), Col('Phone', width: 150), Col('Owes, UGX', width: 130, right: true),
                      Col('Last reminded', width: 120), Col('', width: 190)],
                    rows: debtors,
                    emptyIcon: Icons.handshake_outlined,
                    empty: 'Nobody owes the pharmacy',
                    cells: (d) => [
                      cellText(d.name, style: strongCell),
                      cellText(d.phone.isEmpty ? 'No phone' : d.phone, style: quietCell),
                      cellText(shillings(d.owed), right: true, style: strongCell),
                      cellText(last(d.lastReminded), style: quietCell),
                      whatsApp(normalisePhone(d.phone) == null
                          ? null
                          : ({bool sms = false}) => _send(
                              sms: sms,
                              customerId: d.customerId,
                              name: d.name,
                              phone: d.phone,
                              kind: 'debt',
                              text: reminders.debtMessage(d, pharmacy: session.pharmacy, texts: texts))),
                    ],
                  ),
          ),
        ),
      ]),
    );
  }
}
