import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/shifts.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_frame.dart';
import 'shift_dialogs.dart';

const _methodNames = {'cash': 'Cash', 'mobile_money': 'Mobile money', 'card': 'Card', 'credit': 'On credit', 'insurance': 'Billed to insurers'};

/// Money > Shifts and day close: the shift on this till, cash in and out, closing with a count, past shifts and closing days.
class ShiftsPage extends ConsumerWidget {
  const ShiftsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final shifts = Shifts(db);
    final open = shifts.openOn(session.tillCode);
    return PageFrame(
      title: 'Shifts and day close',
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            open == null ? const _NoShift() : _OpenShift(shift: open),
            const SizedBox(height: 18),
            const Text('Past shifts', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Expanded(child: _ShiftList()),
          ]),
        ),
        const SizedBox(width: 24),
        if (session.can('day_close')) const SizedBox(width: 340, child: _Days()),
      ]),
    );
  }
}

class _NoShift extends ConsumerWidget {
  const _NoShift();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Panel(
        child: Row(children: [
          const Icon(Icons.lock_clock_outlined, size: 30, color: Palette.quiet),
          const SizedBox(width: 14),
          const Expanded(
            child: Text('No shift is open on this till. Start one with the cash already in the drawer.',
                style: TextStyle(fontSize: 16)),
          ),
          SizedBox(
            width: 170,
            child: TillButton(
              label: 'Start shift',
              primary: true,
              onPressed: ref.watch(sessionProvider).can('shifts') ? () => showStartShift(context, ref) : null,
            ),
          ),
        ]),
      );
}

class _OpenShift extends ConsumerWidget {
  const _OpenShift({required this.shift});
  final ShiftInfo shift;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(settingsProvider);
    final blind = settings.blindCashUp && !session.can('money');
    final f = Shifts(ref.watch(databaseProvider)).figures(shift.id);
    final time = DateFormat('HH:mm');
    Widget tile(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: Palette.rail, borderRadius: BorderRadius.circular(10)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 13.5, color: Palette.quiet)),
              const SizedBox(height: 2),
              Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            ]),
          ),
        );
    Widget row(String l, int v, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(l, style: TextStyle(fontSize: 15, fontWeight: strong ? FontWeight.w600 : FontWeight.w400))),
            Text(shillings(v), style: TextStyle(fontSize: 15, fontWeight: strong ? FontWeight.w600 : FontWeight.w400)),
          ]),
        );
    final cashRows = [
      row('Opening float', f.float),
      row('Cash sales', f.cashSales),
      if (f.cashRefunds > 0) row('Cash given back', -f.cashRefunds),
      if (f.paidIn > 0) row('Paid in', f.paidIn),
      if (f.paidOut > 0) row('Paid out', -f.paidOut),
      const Divider(height: 10),
      row('Expected in the drawer', f.expected, strong: true),
    ];
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 10, height: 10, decoration: const BoxDecoration(color: Palette.good, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Shift open since ${time.format(shift.openedAt)} · ${shift.userName} · float UGX ${shillings(shift.float)}',
                overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 12),
        // The buttons sit on their own line so the title never pushes them off a narrow screen.
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          SizedBox(width: 130, child: TillButton(label: 'Pay cash in', onPressed: () => showCashMove(context, paidIn: true))),
          const SizedBox(width: 8),
          SizedBox(width: 140, child: TillButton(label: 'Pay cash out', onPressed: () => showCashMove(context, paidIn: false))),
          const SizedBox(width: 8),
          SizedBox(
            width: 140,
            child: TillButton(
              label: 'Close shift',
              primary: true,
              onPressed: () async {
                final closed = await showCloseShift(context, shift, blind: blind);
                if (closed == null || !context.mounted) return;
                final o = await ref.read(printJobsProvider).shiftReport(closed.id, money: !blind);
                if (!context.mounted) return;
                notify(context, blind
                    ? 'Shift closed. ${o.ok ? 'Report printed.' : o.message}'
                    : 'Shift closed, ${balanceWords(closed.difference ?? 0)}. ${o.ok ? 'Report printed.' : o.message}');
              },
            ),
          ),
        ]),
        const SizedBox(height: 14),
        if (blind)
          Text('Blind cash-up: count the cash when you close. ${counted(f.salesCount, 'sale')} so far.',
              style: const TextStyle(fontSize: 15.5, color: Palette.quiet))
        else ...[
          Row(children: [
            tile('Sales this shift', '${f.salesCount}'),
            const SizedBox(width: 10),
            tile('Taken, UGX', shillings(f.salesTotal)),
            const SizedBox(width: 10),
            tile('Returns, UGX', shillings(f.refundsTotal)),
            const SizedBox(width: 10),
            tile('In the drawer, UGX', shillings(f.expected)),
          ]),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('By payment method', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                const SizedBox(height: 4),
                if (f.byMethod.isEmpty) const Text('No sales yet', style: TextStyle(fontSize: 15)),
                for (final m in const ['cash', 'mobile_money', 'card', 'credit', 'insurance'])
                  if ((f.byMethod[m] ?? 0) > 0) row(_methodNames[m]!, f.byMethod[m]!),
                if (f.discounts > 0) row('Discounts given', f.discounts),
              ]),
            ),
            const SizedBox(width: 32),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Cash in the drawer', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                const SizedBox(height: 4),
                ...cashRows,
              ]),
            ),
          ]),
        ],
      ]),
    );
  }
}

class _ShiftList extends ConsumerWidget {
  const _ShiftList();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final seeMoney = session.can('money') || !ref.watch(settingsProvider).blindCashUp;
    final all = Shifts(ref.watch(databaseProvider)).recent().where((s) => !s.open).toList();
    final mine = session.can('money') ? all : all.where((s) => s.userId == session.userId).toList();
    final date = DateFormat('d MMM HH:mm');
    final time = DateFormat('HH:mm');
    const head = TextStyle(fontSize: 14, color: Palette.quiet);
    if (mine.isEmpty) {
      return const Center(child: Text('Closed shifts show here.', style: TextStyle(fontSize: 15, color: Palette.quiet)));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const SizedBox(width: 140, child: Text('Cashier', style: head)),
        const SizedBox(width: 170, child: Text('Open', style: head)),
        if (seeMoney) ...[
          const Expanded(child: Text('Expected', textAlign: TextAlign.right, style: head)),
          const Expanded(child: Text('Counted', textAlign: TextAlign.right, style: head)),
          const SizedBox(width: 150, child: Text('Over or short', textAlign: TextAlign.right, style: head)),
        ] else
          const Expanded(child: Text('Counted', textAlign: TextAlign.right, style: head)),
        const SizedBox(width: 60),
      ]),
      const Divider(),
      Expanded(
        child: ListView.builder(
          itemCount: mine.length,
          itemExtent: 46,
          itemBuilder: (_, i) {
            final s = mine[i];
            final d = s.difference ?? 0;
            return Row(children: [
              SizedBox(width: 140, child: Text(s.userName, style: const TextStyle(fontSize: 15))),
              SizedBox(width: 170, child: Text('${date.format(s.openedAt)}–${time.format(s.closedAt!)}', style: const TextStyle(fontSize: 15))),
              if (seeMoney) ...[
                Expanded(child: Text(shillings(s.expected ?? 0), textAlign: TextAlign.right, style: const TextStyle(fontSize: 15))),
                Expanded(child: Text(shillings(s.counted ?? 0), textAlign: TextAlign.right, style: const TextStyle(fontSize: 15))),
                SizedBox(
                  width: 150,
                  child: Text(d == 0 ? 'Balanced' : (d > 0 ? '+${shillings(d)}' : '−${shillings(-d)}'),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 15, color: d == 0 ? Palette.good : (d > 0 ? Palette.accent : Palette.bad))),
                ),
              ] else
                Expanded(child: Text(shillings(s.counted ?? 0), textAlign: TextAlign.right, style: const TextStyle(fontSize: 15))),
              SizedBox(
                width: 60,
                child: IconButton(
                  tooltip: 'Print the shift report',
                  icon: const Icon(Icons.print_outlined, size: 20),
                  onPressed: () async {
                    final o = await ref.read(printJobsProvider).shiftReport(s.id, money: seeMoney);
                    if (context.mounted) notify(context, o.message, problem: !o.ok);
                  },
                ),
              ),
            ]);
          },
        ),
      ),
    ]);
  }
}

class _Days extends ConsumerWidget {
  const _Days();

  Future<void> _close(BuildContext context, WidgetRef ref, DayState d) async {
    final s = d.snapshot;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Close ${_dayName(d.day)}?'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${counted(s.salesCount, 'sale')}, UGX ${shillings(s.salesTotal)}', style: const TextStyle(fontSize: 16)),
            if (s.returnsCount > 0) Text('${s.returnsCount} returns, UGX ${shillings(s.returnsTotal)}', style: const TextStyle(fontSize: 16)),
            Text('Cash for the day: UGX ${shillings(s.cashNet)}', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            const Text('After closing, no sale, return or stock change can be saved on this day.',
                style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Close the day')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      DayClose(ref.read(databaseProvider)).close(ref.read(sessionProvider), d.day, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      final o = await ref.read(printJobsProvider).dayReport(DayClose(ref.read(databaseProvider)).state(d.day));
      if (context.mounted) notify(context, '${_dayName(d.day)} closed. ${o.ok ? 'Day report printed.' : o.message}');
      // A closed day is a good moment for a full copy: made here, and sent to the cloud when connected.
      unawaited(ref.read(syncProvider.notifier).backupNow());
    } on ShiftRefused catch (e) {
      if (context.mounted) notify(context, e.message, problem: true);
    }
  }

  Future<void> _reopen(BuildContext context, WidgetRef ref, DayState d) async {
    final reason = TextEditingController();
    String? problem;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('Reopen ${_dayName(d.day)}?'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Sales, returns and stock changes can be saved on this day again until it is closed again. '
                  'The figures it was closed with are kept, and the reason goes in the audit log.',
                  style: TextStyle(fontSize: 15, height: 1.4)),
              const SizedBox(height: 14),
              TextField(
                controller: reason,
                autofocus: true,
                maxLength: 200,
                onChanged: (_) => set(() {}),
                decoration: InputDecoration(labelText: 'Why', hintText: 'For example: closed before the last customer paid',
                    isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
              ),
              if (problem != null) Text(problem!, style: const TextStyle(fontSize: 15, color: Palette.bad)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep it closed')),
            FilledButton(
              onPressed: reason.text.trim().length < 3
                  ? null
                  : () {
                      try {
                        DayClose(ref.read(databaseProvider))
                            .reopen(ref.read(sessionProvider), d.day, reason: reason.text, now: ref.read(clockProvider)());
                        ref.read(dataVersionProvider.notifier).bump();
                        Navigator.pop(c);
                        notify(context, '${_dayName(d.day)} is open again');
                      } on ShiftRefused catch (e) {
                        set(() => problem = e.message);
                      }
                    },
              child: const Text('Reopen the day'),
            ),
          ],
        ),
      ),
    );
    reason.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = dayOf(ref.watch(clockProvider)());
    final dayClose = DayClose(ref.watch(databaseProvider));
    final days = dayClose.recent(today);
    final lastClosed = dayClose.lastClosed();
    final mayReopen = ref.watch(sessionProvider).can('day_reopen');
    final time = DateFormat('HH:mm');
    return Panel(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Close the day', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        const Text('Close every shift first. A closed day keeps its figures.', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(children: [
            for (final d in days)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.day == today ? 'Today' : _dayName(d.day), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      Text(
                        '${d.snapshot.salesCount} ${d.snapshot.salesCount == 1 ? 'sale' : 'sales'} · UGX ${shillings(d.snapshot.net)}'
                        '${d.closed ? ' · closed ${time.format(d.closedAt!)}${d.closedBy == null ? '' : ' by ${d.closedBy}'}' : ''}'
                        '${!d.closed && d.reopens.isNotEmpty ? ' · reopened by ${d.reopens.last.by}' : ''}',
                        style: const TextStyle(fontSize: 13.5, color: Palette.quiet),
                      ),
                    ]),
                  ),
                  if (d.closed && mayReopen && d.day == lastClosed)
                    TextButton(onPressed: () => _reopen(context, ref, d), child: const Text('Reopen')),
                  if (d.closed)
                    IconButton(
                      tooltip: 'Print the day report',
                      icon: const Icon(Icons.print_outlined, size: 20),
                      onPressed: () async {
                        final o = await ref.read(printJobsProvider).dayReport(d);
                        if (context.mounted) notify(context, o.message, problem: !o.ok);
                      },
                    )
                  else if (d.snapshot.salesCount > 0 || d.day == today)
                    TextButton(
                      onPressed: d.snapshot.openShifts > 0 ? null : () => _close(context, ref, d),
                      child: Text(d.snapshot.openShifts > 0 ? 'Shift open' : 'Close'),
                    ),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

String _dayName(String day) => DateFormat('EEE d MMM').format(DateTime.parse(day));
