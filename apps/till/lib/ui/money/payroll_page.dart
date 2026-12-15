import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../data/payroll.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'money_widgets.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

/// Money > Expenses & Payroll > Payroll & HR: the people on the payroll, who came in each day, salary advances, and each month's pay with
/// PAYE and NSSF worked out. A paid month is locked.
class PayrollPage extends ConsumerStatefulWidget {
  const PayrollPage({super.key});
  @override
  ConsumerState<PayrollPage> createState() => _PayrollPageState();
}

class _PayrollPageState extends ConsumerState<PayrollPage> {
  int _tab = 0;
  String? _day;
  String? _month;

  Payroll get _payroll => Payroll(ref.read(databaseProvider));

  void _done(String message) {
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, message);
  }

  void _try(void Function() act) {
    try {
      act();
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  List<String> _months(DateTime now) => [
        for (var i = 0; i < 13; i++) dayOf(DateTime(now.year, now.month - i, 1)).substring(0, 7),
      ];

  Future<void> _editStaff([StaffRow? s]) async {
    final name = TextEditingController(text: s?.name ?? '');
    final job = TextEditingController(text: s?.job ?? '');
    final phone = TextEditingController(text: s?.phone ?? '');
    final basic = TextEditingController(text: s == null ? '' : '${s.basic}');
    final allowances = TextEditingController(text: s == null ? '0' : '${s.allowances}');
    final overtime = TextEditingController(text: s == null ? '0' : '${s.overtimeRate}');
    final nssfNo = TextEditingController(text: s?.nssfNo ?? '');
    final tin = TextEditingController(text: s?.tin ?? '');
    final payTo = TextEditingController(text: s?.payTo ?? '');
    var started = s?.started;
    var paye = s?.paye ?? true;
    var nssf = s?.nssf ?? true;
    var paidBy = s?.paidBy ?? 'cash';
    var active = s?.active ?? true;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: s == null ? 'Add someone to the payroll' : 'Change ${s.name}',
          width: 620,
          onSave: () {
            try {
              _payroll.saveStaff(
                  ref.read(sessionProvider),
                  StaffRow(
                    id: s?.id ?? '',
                    name: name.text,
                    job: job.text,
                    phone: phone.text,
                    started: started,
                    basic: amountOf(basic.text) ?? 0,
                    allowances: amountOf(allowances.text) ?? 0,
                    overtimeRate: amountOf(overtime.text) ?? 0,
                    paye: paye,
                    nssf: nssf,
                    nssfNo: nssfNo.text,
                    tin: tin.text,
                    paidBy: paidBy,
                    payTo: payTo.text,
                    active: active,
                  ),
                  now: ref.read(clockProvider)());
              _done(s == null ? '${name.text.trim()} added' : 'Saved');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(flex: 3, child: Field('Full name', name, required: true, autofocus: s == null)),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: Field('Job', job, hint: 'Pharmacist, cashier…')),
            ]),
            Row(children: [
              Expanded(child: Field('Phone', phone)),
              const SizedBox(width: 12),
              Expanded(child: DayField(label: 'Started', value: started, optional: true, last: ref.read(clockProvider)(), onChanged: (v) => set(() => started = v))),
            ]),
            Row(children: [
              Expanded(child: Field('Basic a month, UGX', basic, digits: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Allowances a month', allowances, digits: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Overtime a hour', overtime, digits: true)),
            ]),
            Row(children: [
              Expanded(child: tickField('Take off PAYE', paye, (v) => set(() => paye = v))),
              Expanded(child: tickField('Take off NSSF', nssf, (v) => set(() => nssf = v))),
            ]),
            Row(children: [
              Expanded(child: Field('NSSF number', nssfNo)),
              const SizedBox(width: 12),
              Expanded(child: Field('TIN', tin)),
            ]),
            Row(children: [
              Expanded(child: pickField('Paid by', paidBy, [for (final e in paidByWords.entries) (e.key, e.value)], (v) => set(() => paidBy = v))),
              const SizedBox(width: 12),
              Expanded(child: Field('Pay to', payTo, hint: 'Phone or account number')),
            ]),
            if (s != null) tickField('Still working here', active, (v) => set(() => active = v)),
          ]),
        ),
      ),
    );
    for (final t in [name, job, phone, basic, allowances, overtime, nssfNo, tin, payTo]) {
      disposeLater(t.dispose);
    }
  }

  Future<void> _advance() async {
    final people = _payroll.staff();
    if (people.isEmpty) {
      _try(() => throw StockRefused('Add the staff first'));
      return;
    }
    final money = Money(ref.read(databaseProvider));
    final amount = TextEditingController();
    final note = TextEditingController();
    var who = people.first.id;
    var method = 'cash';
    String? account;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final kind = accountForMethod(method);
        final choices = [for (final a in money.accounts()) if (a.kind == (kind == bankAccount ? 'bank' : 'mobile_money')) a];
        return SaveDialog(
          title: 'Give a salary advance',
          width: 500,
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final n = _payroll.giveAdvance(ref.read(sessionProvider), who,
                  amount: a, method: method, accountId: method == 'cash' ? null : account, note: note.text, now: ref.read(clockProvider)());
              _done('Advance $n saved. It comes off their next pay.');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            pickField('Who', who, [for (final p in people) (p.id, p.name)], (v) => set(() => who = v)),
            Field('Amount, UGX', amount, required: true, digits: true, autofocus: true),
            pickField('Paid by', method, const [('cash', 'Cash from the drawer'), ('mobile_money', 'Mobile money'), ('bank', 'Bank')],
                (v) => set(() {
                      method = v;
                      account = null;
                    })),
            if (method != 'cash' && choices.length > 1)
              pickField('Paid from', account ?? choices.first.id, [for (final a in choices) (a.id, a.name)], (v) => set(() => account = v)),
            Field('Note', note),
          ]),
        );
      }),
    );
    disposeLater(amount.dispose);
    disposeLater(note.dispose);
  }

  Future<void> _prepare(String month, PayrollRun? old) async {
    final days = TextEditingController(text: '${old?.workingDays ?? 26}');
    var deduct = old?.deductAbsence ?? false;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: old == null ? 'Work out pay for $month' : 'Work out $month again',
          width: 480,
          saveLabel: 'Work it out',
          onSave: () {
            try {
              _payroll.prepare(ref.read(sessionProvider), month,
                  workingDays: int.tryParse(days.text.trim()) ?? 0, deductAbsence: deduct, now: ref.read(clockProvider)());
              _done('Pay for $month worked out. Check it, then pay.');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field('Working days in the month', days, digits: true),
            tickField('Take off pay for days absent', deduct, (v) => set(() => deduct = v)),
            Text('Overtime, open advances, PAYE and NSSF come from the attendance and advances already recorded.',
                style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
          ]),
        ),
      ),
    );
    disposeLater(days.dispose);
  }

  Future<void> _pay(PayrollRun r) async {
    final money = Money(ref.read(databaseProvider));
    var method = 'bank';
    String? account;
    final t = r.totals;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final choices = [for (final a in money.accounts()) if (a.kind == (method == 'bank' ? 'bank' : 'mobile_money')) a];
        return SaveDialog(
          title: 'Pay ${r.month}',
          width: 500,
          saveLabel: 'Pay and lock the month',
          onSave: () {
            try {
              _payroll.pay(ref.read(sessionProvider), r.month,
                  method: method, accountId: method == 'cash' ? null : account, now: ref.read(clockProvider)());
              _done('${r.month} paid and locked');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Pay to staff: UGX ${shillings(t.net)}\nPAYE and NSSF owed: UGX ${shillings(t.statutory)}',
                style: const TextStyle(fontSize: 15, height: 1.5)),
            const SizedBox(height: 12),
            pickField('Paid from', method, const [('bank', 'Bank'), ('mobile_money', 'Mobile money'), ('cash', 'Cash from the drawer')],
                (v) => set(() {
                      method = v;
                      account = null;
                    })),
            if (method != 'cash' && choices.length > 1)
              pickField('Account', account ?? choices.first.id, [for (final a in choices) (a.id, a.name)], (v) => set(() => account = v)),
            Text('Both amounts go into the expenses. Attendance and advances for the month are locked after this.',
                style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
          ]),
        );
      }),
    );
  }

  Future<void> _saveCsv(String name, String csv) async {
    final path = await ref.read(returnsOutputProvider)(name, csv);
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final payroll = Payroll(ref.watch(databaseProvider));
    final now = ref.watch(clockProvider)();
    final tabs = Segments(child: SegmentedButton<int>(
      segments: const [
        ButtonSegment(value: 0, label: Text('Staff')),
        ButtonSegment(value: 1, label: Text('Attendance')),
        ButtonSegment(value: 2, label: Text('Advances')),
        ButtonSegment(value: 3, label: Text('Pay')),
      ],
      selected: {_tab},
      showSelectedIcon: false,
      onSelectionChanged: (s) => setState(() => _tab = s.first),
    ));
    final day = _day ?? dayOf(now);
    final month = _month ?? dayOf(now).substring(0, 7);
    return PageFrame(
      title: 'Payroll & HR',
      trailing: Row(children: [
        if (_tab == 1) SizedBox(width: 190, child: DayField(label: 'Day', value: day, last: now, onChanged: (v) => setState(() => _day = v))),
        if (_tab == 3) SizedBox(width: 150, child: pickField('Month', month, [for (final m in _months(now)) (m, m)], (v) => setState(() => _month = v))),
        if (_tab == 1 || _tab == 3) const SizedBox(width: 12),
        tabs,
        const SizedBox(width: 12),
        if (_tab == 0) FilledButton.icon(onPressed: _editStaff, icon: const Icon(Icons.person_add_alt), label: const Text('Add staff')),
        if (_tab == 2) FilledButton.icon(onPressed: _advance, icon: const Icon(Icons.add), label: const Text('Give an advance')),
      ]),
      child: AnimatedSwitcher(
        duration: Motion.fast,
        child: KeyedSubtree(
          key: ValueKey(_tab),
          child: switch (_tab) {
            0 => _staff(payroll),
            1 => _attendance(payroll, day),
            2 => _advances(payroll),
            _ => _run(payroll, month),
          },
        ),
      ),
    );
  }

  Widget _staff(Payroll payroll) {
    final rows = payroll.staff(withLeft: true);
    final on = rows.where((s) => s.active);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('On the payroll', '${on.length}'),
        Figure('Basic and allowances a month', 'UGX ${shillings(on.fold(0, (a, s) => a + s.basic + s.allowances))}'),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: RowList<StaffRow>(
          cols: const [Col('Name', flex: 3), Col('Job', flex: 2), Col('Phone', width: 130), Col('Basic', width: 120, right: true),
            Col('Allowances', width: 120, right: true), Col('Taken off', width: 130), Col('Paid by', width: 130)],
          rows: rows,
          onTap: _editStaff,
          emptyIcon: Icons.badge_outlined,
          emptyAction: OutlinedButton.icon(onPressed: _editStaff, icon: const Icon(Icons.person_add_alt), label: const Text('Add staff')),
          empty: 'Nobody on the payroll yet',
          footer: rows.isEmpty
              ? null
              : Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                      onPressed: () => _saveCsv('Staff ${dayOf(ref.read(clockProvider)())}.csv', payroll.staffCsv()),
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('Save the list as CSV')),
                ),
          cells: (s) => [
            Row(children: [Flexible(child: cellText(s.name, style: strongCell)), if (!s.active) ...[const SizedBox(width: 8), const Tag('left')]]),
            cellText(s.job),
            cellText(s.phone),
            cellText(shillings(s.basic), right: true),
            cellText(shillings(s.allowances), right: true),
            cellText(s.deductions, style: quietCell),
            cellText(paidByWords[s.paidBy] ?? s.paidBy),
          ],
        ),
      ),
    ]);
  }

  Widget _attendance(Payroll payroll, String day) {
    final people = payroll.staff();
    final marks = {for (final m in payroll.marks(from: day, to: day)) m.staffId: m};
    final session = ref.read(sessionProvider);
    final locked = payroll.run(day.substring(0, 7))?.paid ?? false;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text('${marks.length} of ${people.length} marked', style: TextStyle(fontSize: 15, color: Palette.quiet)),
        if (locked) ...[const SizedBox(width: 10), Tag('month paid, locked', colour: Palette.amber)],
        const Spacer(),
        if (!locked && marks.length < people.length)
          OutlinedButton(
            onPressed: () => _try(() {
              final n = payroll.everyoneElsePresent(session, day, now: ref.read(clockProvider)());
              _done('$n marked present');
            }),
            child: const Text('Mark everyone else present'),
          ),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: RowList<StaffRow>(
          cols: const [Col('Name', flex: 2), Col('Day', flex: 5), Col('Overtime hours', width: 150, right: true)],
          rows: people,
          rowHeight: 56,
          empty: 'Add the staff first',
          cells: (s) {
            final m = marks[s.id];
            return [
              cellText(s.name, style: strongCell),
              Wrap(spacing: 6, children: [
                for (final e in attendanceKinds.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: m?.status == e.key,
                    visualDensity: VisualDensity.compact,
                    onSelected: locked
                        ? null
                        : (_) => _try(() {
                              payroll.mark(session, s.id, day, e.key, overtimeHours: m?.overtimeHours ?? 0, now: ref.read(clockProvider)());
                              ref.read(dataVersionProvider.notifier).bump();
                            }),
                  ),
              ]),
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: 110,
                  child: _HoursBox(
                    key: ValueKey('${s.id}$day'),
                    hours: m?.overtimeHours ?? 0,
                    enabled: !locked && m != null,
                    onSave: (h) => _try(() {
                      payroll.mark(session, s.id, day, m!.status, overtimeHours: h, now: ref.read(clockProvider)());
                      ref.read(dataVersionProvider.notifier).bump();
                    }),
                  ),
                ),
              ),
            ];
          },
        ),
      ),
    ]);
  }

  Widget _advances(Payroll payroll) {
    final rows = payroll.advances();
    final open = rows.where((a) => a.takenBackIn == null);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Still to take back', 'UGX ${shillings(open.fold(0, (a, r) => a + r.amount))}', note: '${open.length} open'),
        Figure('Given in all', 'UGX ${shillings(rows.fold(0, (a, r) => a + r.amount))}'),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: RowList<AdvanceRow>(
          cols: const [Col('Number', width: 140), Col('Day', width: 110), Col('Who', flex: 2), Col('Note', flex: 3), Col('Taken back', width: 130),
            Col('UGX', width: 120, right: true)],
          rows: rows,
          emptyIcon: Icons.payments_outlined,
          empty: 'No salary advances given',
          cells: (a) => [
            cellText(a.number, style: strongCell),
            cellText(dayShown(a.day)),
            cellText(a.name),
            cellText(a.note, style: quietCell),
            a.takenBackIn == null ? Align(alignment: Alignment.centerLeft, child: Tag('open', colour: Palette.amber)) : cellText('in ${a.takenBackIn}'),
            cellText(shillings(a.amount), right: true, style: strongCell),
          ],
        ),
      ),
    ]);
  }

  Widget _run(Payroll payroll, String month) {
    final r = payroll.run(month);
    if (r == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Pay for $month is not worked out yet', style: TextStyle(fontSize: 16, color: Palette.quiet)),
          const SizedBox(height: 14),
          FilledButton(onPressed: () => _prepare(month, null), child: const Text('Work it out')),
        ]),
      );
    }
    final t = r.totals;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Gross pay', 'UGX ${shillings(t.gross)}', note: '${r.lines.length} staff'),
        Figure('PAYE', 'UGX ${shillings(t.paye)}'),
        Figure('NSSF', 'UGX ${shillings(t.nssfEmployee + t.nssfEmployer)}', note: '5% from staff, 10% from you'),
        Figure('Pay to staff', 'UGX ${shillings(t.net)}', tone: t.net < 0 ? Palette.bad : null),
        Figure('Cost to you', 'UGX ${shillings(t.cost)}'),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        if (r.paid)
          Tag('paid on ${r.paidDay}, locked', colour: Palette.good)
        else
          Text('${r.workingDays} working days${r.deductAbsence ? ', absent days taken off' : ''}',
              style: TextStyle(fontSize: 14, color: Palette.quiet)),
        const Spacer(),
        TextButton.icon(
            onPressed: () => _saveCsv('Payroll $month.csv', payroll.runCsv(r)), icon: const Icon(Icons.download_outlined, size: 18), label: const Text('Save as CSV')),
        if (!r.paid) ...[
          const SizedBox(width: 8),
          OutlinedButton(onPressed: () => _prepare(month, r), child: const Text('Work out again')),
          const SizedBox(width: 8),
          FilledButton(onPressed: () => _pay(r), child: const Text('Pay')),
        ],
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: RowList<PayLine>(
          cols: const [Col('Name', flex: 3), Col('Basic', width: 105, right: true), Col('Allow.', width: 95, right: true), Col('Overtime', width: 100, right: true),
            Col('Absence', width: 95, right: true), Col('Gross', width: 110, right: true), Col('PAYE', width: 95, right: true), Col('NSSF', width: 90, right: true),
            Col('Advances', width: 100, right: true), Col('Net', width: 115, right: true)],
          rows: r.lines,
          cells: (l) => [
            cellText(l.job.isEmpty ? l.name : '${l.name} · ${l.job}', style: strongCell),
            cellText(shillings(l.basic), right: true),
            cellText(shillings(l.allowances), right: true),
            cellText(l.overtime == 0 ? '' : shillings(l.overtime), right: true),
            cellText(l.absence == 0 ? '' : '−${shillings(l.absence)}', right: true),
            cellText(shillings(l.gross), right: true),
            cellText(shillings(l.paye), right: true),
            cellText(shillings(l.nssfEmployee), right: true),
            cellText(l.advances == 0 ? '' : shillings(l.advances), right: true),
            moneyText(l.net, strong: true),
          ],
        ),
      ),
    ]);
  }
}

/// Overtime hours for one person on one day, saved when the box loses focus or Enter is pressed.
class _HoursBox extends StatefulWidget {
  const _HoursBox({super.key, required this.hours, required this.enabled, required this.onSave});
  final double hours;
  final bool enabled;
  final ValueChanged<double> onSave;
  @override
  State<_HoursBox> createState() => _HoursBoxState();
}

class _HoursBoxState extends State<_HoursBox> {
  late final _text = TextEditingController(text: widget.hours == 0 ? '' : _show(widget.hours));
  final _focus = FocusNode();

  static String _show(double h) => h == h.roundToDouble() ? '${h.round()}' : '$h';

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _save();
    });
  }

  void _save() {
    final h = double.tryParse(_text.text.trim().isEmpty ? '0' : _text.text.trim());
    if (h != null && h != widget.hours) widget.onSave(h);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _text,
        focusNode: _focus,
        enabled: widget.enabled,
        textAlign: TextAlign.right,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(isDense: true, hintText: '0', border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
      );
}
