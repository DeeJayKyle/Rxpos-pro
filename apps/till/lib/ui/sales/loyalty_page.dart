import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/loyalty.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import '../widgets/day_picker.dart';
import '../widgets/common.dart';

String _day(String? day) => day == null ? 'No end' : dayFormat().format(DateTime.parse(day));

/// Sales and customers > Loyalty and vouchers: the points rules, who has the most points, and the vouchers.
class LoyaltyPage extends ConsumerStatefulWidget {
  const LoyaltyPage({super.key});
  @override
  ConsumerState<LoyaltyPage> createState() => _LoyaltyPageState();
}

class _LoyaltyPageState extends ConsumerState<LoyaltyPage> {
  VoucherState? _only = VoucherState.active;

  void _say(String text, {bool problem = false}) => notify(context, text, problem: problem);

  Future<void> _rules() async {
    final st = ref.read(settingsProvider);
    var on = st.loyaltyOn;
    final spend = TextEditingController(text: shillings(st.loyaltySpend));
    final worth = TextEditingController(text: shillings(st.loyaltyWorth));
    final min = TextEditingController(text: '${st.loyaltyMin}');
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final s = amountOf(spend.text) ?? 0;
          final w = amountOf(worth.text) ?? 0;
          final example = s > 0 && w > 0 ? 'A client who pays UGX 100,000 earns ${100000 ~/ s} points, worth UGX ${shillings(100000 ~/ s * w)} off a later sale.' : '';
          return SaveDialog(
            title: 'Loyalty rules',
            onSave: () {
              final m = int.tryParse(min.text.trim());
              if (amountOf(spend.text) == null || amountOf(worth.text) == null || m == null) return 'Each one is a whole number';
              try {
                Loyalty(ref.read(databaseProvider)).saveRules(
                    session: ref.read(sessionProvider), on: on, spend: amountOf(spend.text)!, worth: amountOf(worth.text)!, min: m,
                    now: ref.read(clockProvider)());
                ref.read(dataVersionProvider.notifier).bump();
                return null;
              } on LoyaltyRefused catch (e) {
                return e.message;
              }
            },
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Registered clients earn and spend points'),
                value: on,
                onChanged: (v) => set(() => on = v),
              ),
              const SizedBox(height: 8),
              _Num('Shillings spent for 1 point', spend, () => set(() {})),
              _Num('What 1 point is worth off a sale, UGX', worth, () => set(() {})),
              _Num('Fewest points a client can spend at once', min, () => set(() {})),
              if (example.isNotEmpty) Text(example, style: quietCell),
            ]),
          );
        },
      ),
    );
  }

  Future<void> _issue() async {
    final db = ref.read(databaseProvider);
    final now = ref.read(clockProvider)();
    final worth = TextEditingController();
    final count = TextEditingController(text: '1');
    final note = TextEditingController();
    var expires = DateTime(now.year, now.month, now.day).add(const Duration(days: 90));
    var noEnd = false;
    CustomerRow? client;
    final clients = Customers(db).list();
    List<String> codes = const [];
    final saved = await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: 'Issue vouchers',
          saveLabel: 'Issue',
          onSave: () {
            final w = amountOf(worth.text);
            final n = int.tryParse(count.text.trim());
            if (w == null || w <= 0) return 'Give the voucher a worth';
            if (n == null) return 'How many is a whole number from 1 to 50';
            try {
              codes = Loyalty(db).issue(
                  session: ref.read(sessionProvider), worth: w, count: n, expires: noEnd ? null : dayOf(expires),
                  customerId: client?.id, note: note.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on LoyaltyRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FieldRow(children: [
              Expanded(child: Field('Worth, UGX', worth, digits: true, autofocus: true)),
              const SizedBox(width: 12),
              SizedBox(width: 150, child: Field('How many (1 to 50)', count, digits: true)),
            ]),
            Wrap(spacing: 0, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Valid until', style: TextStyle(fontSize: 15.5)),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: noEnd
                    ? null
                    : () async {
                        final d = await pickDay(ctx,
                            title: 'Valid until', initial: expires, first: DateTime(now.year, now.month, now.day), last: DateTime(now.year + 5));
                        if (d != null) set(() => expires = d);
                      },
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(_day(dayOf(expires))),
              ),
              const SizedBox(width: 12),
              Checkbox(value: noEnd, onChanged: (v) => set(() => noEnd = v ?? false)),
              const Text('No end'),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<CustomerRow?>(
              initialValue: client,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'For one client only (optional)',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('Anyone')),
                for (final c in clients) DropdownMenuItem(value: c, child: Text(c.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => set(() => client = v),
            ),
            const SizedBox(height: 12),
            Field('Note', note, hint: 'For example: Christmas offer'),
          ]),
        ),
      ),
    );
    if (saved == true && mounted) {
      await showGlass<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(codes.length == 1 ? 'Voucher issued' : '${codes.length} vouchers issued'),
          content: SizedBox(width: 420, child: SelectableText(codes.join('\n'), style: const TextStyle(fontSize: 18, fontFamily: 'monospace'))),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: codes.join('\n')));
                Navigator.pop(d);
              },
              child: const Text('Copy codes'),
            ),
            FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Done')),
          ],
        ),
      );
    }
  }

  Future<void> _cancel(VoucherRow v) async {
    final ok = await showGlass<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Cancel ${v.code}?'),
        content: Text('UGX ${shillings(v.worth)}${v.customerName == null ? '' : ' for ${v.customerName}'}. It can never be used after this.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep it')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.bad),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Cancel voucher'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      Loyalty(ref.read(databaseProvider)).cancel(v.id, session: ref.read(sessionProvider), now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      _say('${v.code} cancelled');
    } on LoyaltyRefused catch (e) {
      _say(e.message, problem: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final st = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final l = Loyalty(db);
    final leaders = l.leaders();
    final vouchers = l.vouchers(only: _only, today: today);
    final canIssue = session.can('vouchers');
    return PageFrame(
      title: 'Loyalty and vouchers',
      trailing: canIssue ? FilledButton.icon(onPressed: _issue, icon: const Icon(Icons.add), label: const Text('Issue vouchers')) : null,
      child: Panes(labels: const ['Points', 'Vouchers'], children: [
        SizedBox(
          width: 380,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: Palette.softBox(radius: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Points rules', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Tag(st.loyaltyOn ? 'On' : 'Off', colour: st.loyaltyOn ? Palette.good : Palette.quiet),
                ]),
                const SizedBox(height: 10),
                Text(
                  st.loyaltyOn
                      ? '1 point for every UGX ${shillings(st.loyaltySpend)} spent (credit too; not what an insurer pays). Each point takes UGX ${shillings(st.loyaltyWorth)} '
                          'off a later sale, from ${st.loyaltyMin} points. Walk-in sales earn nothing.'
                      : 'Clients do not earn or spend points. Vouchers still work.',
                  style: const TextStyle(fontSize: 15, height: 1.35),
                ),
                if (session.can('settings')) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _rules, child: const Text('Change rules')),
                ],
              ]),
            ),
            const SizedBox(height: 18),
            const Text('Clients with the most points', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Expanded(
              child: RowList<PointsLeader>(
                cols: const [Col('Client', flex: 3), Col('Points', width: 90, right: true), Col('Worth', width: 110, right: true)],
                rows: leaders,
                emptyIcon: Icons.loyalty_outlined,
                empty: 'No client has points yet',
                rowHeight: 46,
                cells: (p) => [
                  cellText(p.name),
                  cellText(shillings(p.points), right: true),
                  cellText(shillings(p.points * st.loyaltyWorth), right: true, style: quietCell),
                ],
              ),
            ),
          ]),
        ),
        const SizedBox(width: 28),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Choice<VoucherState?>(
                options: [for (final s in VoucherState.values) (s, s.label), (null, 'All')],
                value: _only,
                onChanged: (v) => setState(() => _only = v),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: RowList<VoucherRow>(
                rowHeight: 58,
                cols: const [
                  Col('Voucher', flex: 3),
                  Col('Worth', width: 80, right: true),
                  Col('Valid until', width: 104),
                  Col('Client', flex: 2),
                  Col('Status', width: 112),
                  Col('', width: 96),
                ],
                rows: vouchers,
                emptyIcon: Icons.confirmation_number_outlined,
                empty: _only == VoucherState.active ? 'No vouchers can be used now. Issue some with the button above.' : 'No vouchers here',
                cells: (v) => [
                  Tooltip(
                    message: v.note.isEmpty ? v.code : '${v.code}: ${v.note}',
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      cellText(v.code, style: strongCell),
                      if (v.note.isNotEmpty) cellText(v.note, style: quietCell),
                    ]),
                  ),
                  cellText(shillings(v.worth), right: true),
                  cellText(_day(v.expires), style: quietCell),
                  Tooltip(
                    message: v.customerName ?? 'Any client may use it',
                    child: cellText(v.customerName ?? 'Anyone', style: v.customerName == null ? quietCell : cellStyle),
                  ),
                  switch (v.state) {
                    VoucherState.active => Tag('Active', colour: Palette.good),
                    VoucherState.used => Tooltip(message: 'Used on sale ${v.saleNumber}', child: Tag('Used', colour: Palette.accent)),
                    VoucherState.expired => Tag('Expired', colour: Palette.amber),
                    VoucherState.cancelled => Tag('Cancelled', colour: Palette.bad),
                  },
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Copy code',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: v.code));
                        _say('${v.code} copied');
                      },
                    ),
                    if (v.state == VoucherState.active && canIssue)
                      IconButton(visualDensity: VisualDensity.compact, tooltip: 'Cancel this voucher', icon: const Icon(Icons.block, size: 18), onPressed: () => _cancel(v)),
                  ]),
                ],
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Num extends StatelessWidget {
  const _Num(this.label, this.controller, this.onChanged);
  final String label;
  final TextEditingController controller;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(labelText: label, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
        ),
      );
}
