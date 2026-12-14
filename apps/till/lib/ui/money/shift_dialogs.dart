import 'package:flutter/material.dart';
import '../screen_size.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/day_checks.dart';
import '../../data/shifts.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// "50,000" or "50000" -> 50000. Null when it is not a whole number of shillings.
int? readShillings(String text) {
  final t = text.replaceAll(',', '').replaceAll(' ', '').trim();
  if (t.isEmpty) return null;
  return RegExp(r'^\d{1,10}$').hasMatch(t) ? int.parse(t) : null;
}

final _digits = FilteringTextInputFormatter.allow(RegExp(r'[\d,]'));

/// Asks for the opening float and opens a shift on this till. True when a shift was opened.
Future<bool> showStartShift(BuildContext context, WidgetRef ref) async {
  final ok = await showGlass<bool>(context: context, builder: (_) => const _StartShift());
  return ok == true;
}

class _StartShift extends ConsumerStatefulWidget {
  const _StartShift();
  @override
  ConsumerState<_StartShift> createState() => _StartShiftState();
}

class _StartShiftState extends ConsumerState<_StartShift> {
  final _float = TextEditingController();
  final _ticked = <String>{};
  String? _error;

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  void _open() {
    final f = readShillings(_float.text.isEmpty ? '0' : _float.text);
    if (f == null) {
      setState(() => _error = 'Type the cash in the drawer in shillings');
      return;
    }
    try {
      final db = ref.read(databaseProvider);
      final now = ref.read(clockProvider)();
      Shifts(db).start(ref.read(sessionProvider), float: f, now: now);
      recordChecklist(db, userId: ref.read(sessionProvider).userId, opening: true, ticked: _ticked, now: now);
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context, true);
    } on ShiftRefused catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final who = ref.watch(sessionProvider).userName;
    return AlertDialog(
      title: Text('Start your shift, $who'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('How much cash is in the drawer now? This is your opening float.', style: TextStyle(fontSize: 15.5)),
          const SizedBox(height: 14),
          TextField(
            controller: _float,
            autofocus: true,
            inputFormatters: [_digits],
            onSubmitted: (_) => _open(),
            style: const TextStyle(fontSize: 22),
            decoration: InputDecoration(prefixText: 'UGX ', hintText: '0', errorText: _error, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          ShiftChecklist(title: 'Before you start', items: openingChecklist, ticked: _ticked, onChanged: () => setState(() {})),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
        FilledButton(onPressed: _open, child: const Text('Start shift')),
      ],
    );
  }
}

/// Pay cash into ([paidIn]) or out of the drawer during the open shift.
Future<bool> showCashMove(BuildContext context, {required bool paidIn}) async {
  final ok = await showGlass<bool>(context: context, builder: (_) => _CashMove(paidIn: paidIn));
  return ok == true;
}

class _CashMove extends ConsumerStatefulWidget {
  const _CashMove({required this.paidIn});
  final bool paidIn;
  @override
  ConsumerState<_CashMove> createState() => _CashMoveState();
}

class _CashMoveState extends ConsumerState<_CashMove> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _reason;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final a = readShillings(_amount.text);
    if (a == null || a == 0) {
      setState(() => _error = 'Type the amount in shillings');
      return;
    }
    if (_reason == null) {
      setState(() => _error = 'Pick a reason');
      return;
    }
    try {
      Shifts(ref.read(databaseProvider)).cash(ref.read(sessionProvider),
          paidIn: widget.paidIn, amount: a, reason: _reason!, note: _note.text, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context, true);
    } on ShiftRefused catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reasons = widget.paidIn ? cashInReasons : cashOutReasons;
    return AlertDialog(
      title: Text(widget.paidIn ? 'Pay cash in' : 'Pay cash out'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _amount,
            autofocus: true,
            inputFormatters: [_digits],
            style: const TextStyle(fontSize: 20),
            decoration: const InputDecoration(prefixText: 'UGX ', labelText: 'Amount', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in reasons)
              ChoiceChip(label: Text(r), selected: _reason == r, onSelected: (_) => setState(() => _reason = r)),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            maxLength: 200,
            decoration: InputDecoration(
              labelText: _reason == 'Other' ? 'What was it for?' : 'Note (optional)',
              border: const OutlineInputBorder(),
            ),
          ),
          if (_error != null) Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 14.5)),
          const SizedBox(height: 4),
          Text('An expense paid from the drawer is recorded here, once.', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: Text(widget.paidIn ? 'Pay in' : 'Pay out')),
      ],
    );
  }
}

/// Count the drawer and close the shift. Returns the closed shift, or null if it stayed open.
Future<ShiftInfo?> showCloseShift(BuildContext context, ShiftInfo shift, {required bool blind}) =>
    showGlass<ShiftInfo>(context: context, builder: (_) => _CloseShift(shift: shift, blind: blind));

class _CloseShift extends ConsumerStatefulWidget {
  const _CloseShift({required this.shift, required this.blind});
  final ShiftInfo shift;
  final bool blind;
  @override
  ConsumerState<_CloseShift> createState() => _CloseShiftState();
}

class _CloseShiftState extends ConsumerState<_CloseShift> {
  late final Map<int, TextEditingController> _counts = {for (final v in ugxCount) v: TextEditingController()};
  final _coins = TextEditingController();
  final _note = TextEditingController();
  final _handover = TextEditingController();
  String? _error;
  bool _askedNote = false;
  final _ticked = <String>{};

  @override
  void dispose() {
    for (final c in _counts.values) {
      c.dispose();
    }
    _coins.dispose();
    _note.dispose();
    _handover.dispose();
    super.dispose();
  }

  int? get _counted {
    final pieces = <int, int>{};
    for (final e in _counts.entries) {
      final n = readShillings(e.value.text.isEmpty ? '0' : e.value.text);
      if (n == null) return null;
      pieces[e.key] = n;
    }
    final other = readShillings(_coins.text.isEmpty ? '0' : _coins.text);
    return other == null ? null : countedFrom(pieces, other);
  }

  void _close(int expected) {
    final counted = _counted;
    if (counted == null) {
      setState(() => _error = 'Counts are whole numbers');
      return;
    }
    if (!widget.blind && counted != expected && _note.text.trim().isEmpty && !_askedNote) {
      setState(() {
        _askedNote = true;
        _error = 'Cash is ${balanceWords(counted - expected)}. Add a note, or press Close shift again to close without one.';
      });
      return;
    }
    try {
      final db = ref.read(databaseProvider);
      final now = ref.read(clockProvider)();
      final closed = Shifts(db).close(ref.read(sessionProvider),
          shiftId: widget.shift.id, counted: counted, note: _note.text, blind: widget.blind, now: now);
      recordChecklist(db, userId: ref.read(sessionProvider).userId, opening: false, ticked: _ticked, now: now);
      writeHandover(db, userId: ref.read(sessionProvider).userId, text: _handover.text, now: now);
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context, closed);
    } on ShiftRefused catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final expected = Shifts(ref.watch(databaseProvider)).figures(widget.shift.id).expected;
    final counted = _counted;
    final diff = counted == null ? null : counted - expected;
    Widget countBox(String label, TextEditingController c) => SizedBox(
          width: 150,
          child: TextField(
            controller: c,
            inputFormatters: [_digits],
            textAlign: TextAlign.right,
            onChanged: (_) => setState(() => _askedNote = false),
            decoration: InputDecoration(isDense: true, labelText: label, border: const OutlineInputBorder()),
          ),
        );
    return AlertDialog(
      // On a phone the count is taller than the screen: the whole pop-up scrolls.
      scrollable: true,
      title: const Text('Count the drawer and close the shift'),
      content: SizedBox(
        width: 660,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('How many of each note and coin are in the drawer?', style: TextStyle(fontSize: 15.5)),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 12, children: [
            for (final v in ugxCount) countBox('${shillings(v)} ×', _counts[v]!),
            countBox('Other, UGX', _coins), // any coins not listed, as one amount
          ]),
          const SizedBox(height: 18),
          Wrap(alignment: WrapAlignment.spaceBetween, spacing: 16, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Counted  UGX ${counted == null ? '—' : shillings(counted)}',
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
            if (!widget.blind) ...[
              Text('Expected  UGX ${shillings(expected)}', style: TextStyle(fontSize: 16, color: Palette.quiet)),
              if (diff != null)
                Text(diff == 0 ? 'Balanced' : (diff > 0 ? 'Over ${shillings(diff)}' : 'Short ${shillings(-diff)}'),
                    style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: diff == 0 ? Palette.good : (diff > 0 ? Palette.accent : Palette.bad))),
            ] else
              Text('A manager sees whether the drawer balances', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ]),
          const SizedBox(height: 14),
          // A pop-up measures its own width, so this goes by the screen: on a phone the two notes go one under the other.
          Flex(direction: context.isCompact ? Axis.vertical : Axis.horizontal, crossAxisAlignment: context.isCompact ? CrossAxisAlignment.stretch : CrossAxisAlignment.start, children: [
            _part(context, TextField(
                controller: _note,
                maxLength: 300,
                decoration: const InputDecoration(labelText: 'Note on the count (optional)', border: OutlineInputBorder()),
              )),
            const SizedBox(width: 12, height: 4),
            _part(context, TextField(
                controller: _handover,
                maxLength: 500,
                decoration: const InputDecoration(
                    labelText: 'Note for the next person (optional)', hintText: 'Shown once when they sign in', border: OutlineInputBorder()),
              )),
          ]),
          ShiftChecklist(title: 'Before you close', items: closingChecklist, ticked: _ticked, onChanged: () => setState(() {})),
          if (_error != null) Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 14.5)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep the shift open')),
        FilledButton(onPressed: () => _close(expected), child: const Text('Close shift')),
      ],
    );
  }
}

/// A short list to tick when a shift opens or closes. Nothing is required; what was left goes in the audit log.
class ShiftChecklist extends StatelessWidget {
  const ShiftChecklist({super.key, required this.title, required this.items, required this.ticked, required this.onChanged});
  final String title;
  final List<String> items;
  final Set<String> ticked;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        decoration: BoxDecoration(color: Palette.accentWash, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
            Text('${ticked.length} of ${items.length}', style: TextStyle(fontSize: 13.5, color: ticked.length == items.length ? Palette.good : Palette.quiet)),
          ]),
          const SizedBox(height: 2),
          for (final i in items)
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () {
                ticked.contains(i) ? ticked.remove(i) : ticked.add(i);
                onChanged();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Icon(ticked.contains(i) ? Icons.check_box : Icons.check_box_outline_blank,
                      size: 20, color: ticked.contains(i) ? Palette.accent : Palette.quiet),
                  const SizedBox(width: 10),
                  Expanded(child: Text(i, style: const TextStyle(fontSize: 14.5))),
                ]),
              ),
            ),
        ]),
      );
}

/// Fills its share of a row on a wide screen; on a phone, where the row stands as a column, it takes its own height.
Widget _part(BuildContext context, Widget child) => context.isCompact ? child : Expanded(child: child);
