import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/database.dart';
import '../../data/day_checks.dart';
import '../../data/shifts.dart';
import '../../state/app_state.dart';
import '../stock/import_page.dart' show importFileProvider;
import '../theme.dart';
import '../widgets/glass.dart';
import 'shift_dialogs.dart' show readShillings;

/// What was found on the way through the day close, kept in the audit log once the day is closed.
class DayCheckResult {
  const DayCheckResult({required this.cashDiff, required this.momoTill, this.match, required this.cardTill, this.cardSettled, this.note = ''});
  final int cashDiff;
  final int momoTill;
  final MomoMatch? match;
  final int cardTill;
  final int? cardSettled;
  final String note;

  void record(AppDatabase db, {required String userId, required String day, DateTime? now}) => recordDayChecks(db,
      userId: userId,
      day: day,
      cashDiff: cashDiff,
      momoTill: momoTill,
      momoStatement: match?.statementTotal,
      momoOnlyTill: match?.onlyTill.length ?? 0,
      momoOnlyStatement: match?.onlyStatement.length ?? 0,
      cardTill: cardTill,
      cardSettled: cardSettled,
      note: note,
      now: now);
}

/// Closing the day in five steps: the cash each shift counted, mobile money against the statement, card against the
/// machine, the differences with a note, then the close. Null when the person stopped before the end.
Future<DayCheckResult?> showDayCloseSteps(BuildContext context, DayState day) =>
    showGlass<DayCheckResult>(context: context, builder: (_) => _DayCloseSteps(day: day));

const _steps = ['Cash', 'Mobile money', 'Card and bank', 'Differences', 'Close'];

class _DayCloseSteps extends ConsumerStatefulWidget {
  const _DayCloseSteps({required this.day});
  final DayState day;
  @override
  ConsumerState<_DayCloseSteps> createState() => _DayCloseStepsState();
}

class _DayCloseStepsState extends ConsumerState<_DayCloseSteps> {
  int _step = 0;
  MomoMatch? _match;
  String? _momoProblem;
  bool _momoByHand = false;
  final _card = TextEditingController();
  final _note = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _card.dispose();
    _note.dispose();
    super.dispose();
  }

  String get day => widget.day.day;
  late final List<ShiftCount> _shifts = shiftCounts(ref.read(databaseProvider), day);
  late final List<TillMomo> _momo = tillMomo(ref.read(databaseProvider), day);
  int get _cashDiff => _shifts.fold(0, (a, s) => a + s.diff);
  int get _momoTill => _momo.fold(0, (a, m) => a + m.amount);
  int get _cardTill => widget.day.snapshot.byMethod['card'] ?? 0;
  int? get _cardSettled => _card.text.trim().isEmpty ? null : readShillings(_card.text);
  int get _cardDiff => _cardSettled == null ? 0 : _cardSettled! - _cardTill;

  /// The things that do not match, in words, for the differences step.
  List<(String, Color)> get _differences => [
        for (final s in _shifts)
          if (s.diff != 0) ('${s.who} on ${s.till}: cash ${s.diff > 0 ? 'over' : 'short'} by UGX ${shillings(s.diff.abs())}', s.diff > 0 ? Palette.amber : Palette.bad),
        if (_match != null && _match!.onlyTill.isNotEmpty)
          ('${_match!.onlyTill.length} mobile money ${_match!.onlyTill.length == 1 ? 'payment' : 'payments'} on the till but not on the statement', Palette.bad),
        if (_match != null && _match!.onlyStatement.isNotEmpty)
          ('${_match!.onlyStatement.length} mobile money ${_match!.onlyStatement.length == 1 ? 'payment' : 'payments'} on the statement with no sale', Palette.amber),
        if (_match == null && !_momoByHand && _momo.isNotEmpty) ('Mobile money was not checked', Palette.amber),
        if (_cardDiff != 0) ('Card is off by UGX ${shillings(_cardDiff.abs())} against the machine', Palette.bad),
      ];

  Future<void> _loadStatement() async {
    final picked = await ref.read(importFileProvider)();
    if (picked == null || !mounted) return;
    final lines = parseMomoStatement(picked.$2);
    setState(() {
      if (lines == null) {
        _momoProblem = '${picked.$1} has no amount column. Save the statement from the MoMo or Airtel portal as CSV and try again.';
        _match = null;
      } else {
        _momoProblem = null;
        _match = matchMomo(_momo, lines, day: day);
      }
    });
  }

  void _next() {
    if (_step == 3 && _differences.isNotEmpty && _note.text.trim().length < 3) {
      setState(() => _problem = 'Say in a few words what happened, so the owner knows');
      return;
    }
    if (_step == 2 && _card.text.trim().isNotEmpty && _cardSettled == null) {
      setState(() => _problem = 'Type the card total in shillings, or leave it empty');
      return;
    }
    setState(() {
      _problem = null;
      _step++;
    });
  }

  void _finish() => Navigator.pop(
      context,
      DayCheckResult(
          cashDiff: _cashDiff, momoTill: _momoTill, match: _match, cardTill: _cardTill, cardSettled: _cardSettled, note: _note.text.trim()));

  @override
  Widget build(BuildContext context) {
    final name = DateFormat('EEEE d MMMM').format(DateTime.parse(day));
    return AlertDialog(
      title: Text('Close $name'),
      content: SizedBox(
        width: 700,
        height: 430,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _StepBar(step: _step),
          const SizedBox(height: 18),
          Expanded(child: SingleChildScrollView(child: _body())),
          if (_problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_problem!, style: TextStyle(color: Palette.bad, fontSize: 14.5))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not yet')),
        if (_step > 0) OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('Back')),
        if (_step < _steps.length - 1)
          FilledButton(onPressed: _next, child: const Text('Next'))
        else
          FilledButton(onPressed: _finish, child: const Text('Close the day')),
      ],
    );
  }

  Widget _body() => switch (_step) {
        0 => _cash(),
        1 => _mobileMoney(),
        2 => _cardAndBank(),
        3 => _review(),
        _ => _close(),
      };

  Widget _lead(String text) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(text, style: const TextStyle(fontSize: 15.5, height: 1.35)));

  Widget _row(List<String> cells, {bool head = false, Color? last, bool strong = false}) {
    final style = TextStyle(fontSize: head ? 13.5 : 15.5, color: head ? Palette.quiet : null, fontWeight: strong ? FontWeight.w600 : null);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Row(children: [
        for (var i = 0; i < cells.length; i++)
          Expanded(
            flex: i == 0 ? 3 : 2,
            child: Text(cells[i],
                textAlign: i == 0 ? TextAlign.left : TextAlign.right, style: i == cells.length - 1 && last != null ? style.copyWith(color: last) : style),
          ),
      ]),
    );
  }

  Widget _cash() {
    if (_shifts.isEmpty) return _lead('No shift was closed on this day, so there is no cash count to check.');
    Color tone(int d) => d == 0 ? Palette.good : (d > 0 ? Palette.amber : Palette.bad);
    String words(int d) => d == 0 ? 'Right' : '${d > 0 ? 'Over' : 'Short'} ${shillings(d.abs())}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _lead('Each shift counted its drawer when it closed. This is what they found.'),
      _row(['Shift', 'Expected', 'Counted', 'Difference'], head: true),
      for (final s in _shifts) _row(['${s.who} · ${s.till}', shillings(s.expected), shillings(s.counted), words(s.diff)], last: tone(s.diff)),
      _row(['The day', shillings(_shifts.fold(0, (a, s) => a + s.expected)), shillings(_shifts.fold(0, (a, s) => a + s.counted)), words(_cashDiff)],
          strong: true, last: tone(_cashDiff)),
    ]);
  }

  Widget _mobileMoney() {
    final m = _match;
    Widget chip(String label, int n, Color tone) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: tone.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
          child: Text('$n  $label', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: tone)),
        );
    final time = DateFormat('HH:mm');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _lead(_momo.isEmpty
          ? 'The till took no mobile money on this day.'
          : 'The till took UGX ${shillings(_momoTill)} by mobile money in ${_momo.length} ${_momo.length == 1 ? 'payment' : 'payments'}. '
              'Load the day\'s statement from the MoMo or Airtel portal (saved as CSV) to tick them off.'),
      Row(children: [
        OutlinedButton.icon(
          onPressed: _loadStatement,
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: Text(m == null ? 'Load the statement' : 'Load another'),
        ),
        const SizedBox(width: 12),
        if (m == null)
          Expanded(
            child: CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _momoByHand,
              onChanged: (v) => setState(() => _momoByHand = v ?? false),
              title: const Text('I checked it by hand on the phone', style: TextStyle(fontSize: 15)),
            ),
          ),
      ]),
      if (_momoProblem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_momoProblem!, style: TextStyle(color: Palette.bad))),
      if (m != null) ...[
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          chip('matched', m.matched.length, Palette.good),
          chip('on the till, not on the statement', m.onlyTill.length, m.onlyTill.isEmpty ? Palette.quiet : Palette.bad),
          chip('on the statement, no sale', m.onlyStatement.length, m.onlyStatement.isEmpty ? Palette.quiet : Palette.amber),
        ]),
        const SizedBox(height: 10),
        for (final t in m.onlyTill)
          _row(['${t.document} · ${time.format(t.at)}${t.reference.isEmpty ? '' : ' · ${t.reference}'}', 'Not on the statement', shillings(t.amount)],
              last: Palette.bad),
        for (final s in m.onlyStatement)
          _row([
            [if (s.at != null) time.format(s.at!), if (s.from.isNotEmpty) s.from, if (s.reference.isNotEmpty) s.reference].join(' · '),
            'No sale for it',
            shillings(s.amount),
          ], last: Palette.amber),
        for (final (t, _) in m.matched.take(40)) _row(['${t.document} · ${time.format(t.at)}', 'Matched', shillings(t.amount)], last: Palette.good),
      ],
    ]);
  }

  Widget _cardAndBank() {
    final settled = _cardSettled;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _lead(_cardTill == 0
          ? 'The till took no card payments on this day. Nothing to check here.'
          : 'The till took UGX ${shillings(_cardTill)} by card. Type the total from the card machine\'s end-of-day report to check it, '
              'or leave it empty.'),
      if (_cardTill > 0)
        Row(children: [
          SizedBox(
            width: 260,
            child: TextField(
              controller: _card,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d,]'))],
              textAlign: TextAlign.right,
              onChanged: (_) => setState(() => _problem = null),
              decoration: const InputDecoration(labelText: 'Card machine total, UGX', border: OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 16),
          if (settled != null)
            Text(_cardDiff == 0 ? 'Matches' : 'Off by ${shillings(_cardDiff.abs())}',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: _cardDiff == 0 ? Palette.good : Palette.bad)),
        ]),
      const SizedBox(height: 18),
      Text('Bank deposits are checked against the bank statement in Money > Bank and accounts.', style: TextStyle(fontSize: 14, color: Palette.quiet)),
    ]);
  }

  Widget _review() {
    final d = _differences;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.isEmpty)
        Row(children: [
          Icon(Icons.check_circle, color: Palette.good, size: 26),
          const SizedBox(width: 10),
          const Text('Everything matches.', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ])
      else ...[
        _lead('These do not match. Say what happened before closing: the note goes in the audit log with the day.'),
        for (final (text, tone) in d)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Icon(Icons.error_outline, color: tone, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: const TextStyle(fontSize: 15.5))),
            ]),
          ),
      ],
      const SizedBox(height: 14),
      TextField(
        controller: _note,
        maxLength: 300,
        maxLines: 2,
        onChanged: (_) => setState(() => _problem = null),
        decoration: InputDecoration(labelText: d.isEmpty ? 'Note (optional)' : 'What happened', border: const OutlineInputBorder()),
      ),
    ]);
  }

  Widget _close() {
    final s = widget.day.snapshot;
    final d = _differences;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _row(['Sales', '${s.salesCount}', 'UGX ${shillings(s.salesTotal)}']),
      if (s.returnsCount > 0) _row(['Returns', '${s.returnsCount}', 'UGX ${shillings(s.returnsTotal)}']),
      _row(['Cash for the day', '', 'UGX ${shillings(s.cashNet)}']),
      if (_momoTill > 0) _row(['Mobile money', '${_momo.length}', 'UGX ${shillings(_momoTill)}']),
      if (_cardTill > 0) _row(['Card', '', 'UGX ${shillings(_cardTill)}']),
      _row(['Checks', '', d.isEmpty ? 'All match' : '${d.length} to look at'], strong: true, last: d.isEmpty ? Palette.good : Palette.amber),
      const SizedBox(height: 16),
      Text('After closing, no sale, return or stock change can be saved on this day. The day report prints and a backup is made.',
          style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
    ]);
  }
}

/// The five steps across the top: done ones ticked, the current one filled.
class _StepBar extends StatelessWidget {
  const _StepBar({required this.step});
  final int step;
  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < _steps.length; i++) ...[
          if (i > 0) Expanded(child: Container(height: 2, color: i <= step ? Palette.accent : Palette.line)),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < step ? Palette.accent : (i == step ? Palette.ink : Palette.page),
                border: Border.all(color: i <= step ? Colors.transparent : Palette.line, width: 1.5),
              ),
              child: i < step
                  ? Icon(Icons.check, size: 17, color: Palette.onAccent)
                  : Text('${i + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: i == step ? Palette.card : Palette.quiet)),
            ),
            const SizedBox(height: 4),
            Text(_steps[i], style: TextStyle(fontSize: 12.5, color: i == step ? Palette.ink : Palette.quiet, fontWeight: i == step ? FontWeight.w600 : null)),
          ]),
        ],
      ]);
}
