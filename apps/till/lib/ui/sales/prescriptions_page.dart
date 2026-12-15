import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../data/backoffice.dart';
import '../../data/rx.dart';
import '../../data/sales.dart' show SaleRefused;
import '../../data/stock.dart' show ProductRow;
import '../widgets/medicine_finder.dart';
import '../widgets/report_export.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../widgets/common.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../money/money_widgets.dart';
import '../screen_size.dart';

/// Records the prescription behind a sale. Returns true when it was saved.
Future<bool> recordPrescription(BuildContext context, WidgetRef ref, {required String saleId, required String saleNumber, String items = ''}) async {
  final patient = TextEditingController();
  final prescriber = TextEditingController();
  final reg = TextEditingController();
  final facility = TextEditingController();
  final issued = TextEditingController(text: dayOf(ref.read(clockProvider)()));
  final note = TextEditingController();
  final refill = TextEditingController();
  final diagnosis = TextEditingController();
  final allowed = TextEditingController(text: '0');
  final rxNo = TextEditingController();
  final saved = await showGlass<bool>(
    context: context,
    builder: (c) => SaveDialog(
      title: 'Prescription for $saleNumber',
      saveLabel: 'Save the prescription',
      onSave: () {
        final every = refill.text.trim().isEmpty ? null : int.tryParse(refill.text.trim());
        if (refill.text.trim().isNotEmpty && every == null) return 'Refill every: write a number of days';
        final times = int.tryParse(allowed.text.trim().isEmpty ? '0' : allowed.text.trim());
        if (times == null) return 'Refills allowed: write a number';
        try {
          Prescriptions(ref.read(databaseProvider)).add(ref.read(sessionProvider),
              saleId: saleId, patient: patient.text, prescriber: prescriber.text, prescriberReg: reg.text, facility: facility.text,
              issuedOn: issued.text.trim(), note: note.text, refillDays: every, diagnosis: diagnosis.text, refillsAllowed: times,
              rxNo: rxNo.text, now: ref.read(clockProvider)());
          ref.read(dataVersionProvider.notifier).bump();
          return null;
        } on StockRefused catch (e) {
          return e.message;
        }
      },
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (items.isNotEmpty) ...[Text(items, style: quietCell), const SizedBox(height: 12)],
        Field("Patient's name", patient, autofocus: true),
        Row(children: [
          Expanded(flex: 3, child: Field('Prescriber', prescriber, hint: 'Dr ...', suggestions: namesUsed(ref.read(databaseProvider), 'prescription', 'prescriber'))),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Field('Registration number', reg)),
        ]),
        FieldRow(children: [
          Expanded(flex: 3, child: Field('Clinic or hospital', facility, suggestions: namesUsed(ref.read(databaseProvider), 'prescription', 'facility'))),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: StatefulBuilder(
              builder: (_, set) => DayField(
                label: 'Date on the prescription',
                value: issued.text,
                last: ref.read(clockProvider)(),
                onChanged: (v) => set(() => issued.text = v ?? issued.text),
              ),
            ),
          ),
        ]),
        FieldRow(children: [
          Expanded(flex: 3, child: Field('Diagnosis', diagnosis, hint: 'Optional')),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Field('Prescription number', rxNo)),
        ]),
        Row(children: [
          Expanded(child: Field('Note', note, hint: 'Dose or anything else')),
          const SizedBox(width: 12),
          SizedBox(width: 150, child: Field('Refills allowed', allowed, digits: true)),
          const SizedBox(width: 12),
          SizedBox(width: 170, child: Field('Refill every, days', refill, digits: true, hint: 'Empty: no reminder')),
        ]),
      ]),
    ),
  );
  for (final t in [patient, prescriber, reg, facility, issued, note, refill, diagnosis, allowed, rxNo]) {
    disposeLater(t.dispose);
  }
  return saved == true;
}

/// Brings in a prescription that is not dispensed yet: the patient, the prescriber and the medicines on it.
Future<bool> newPrescription(BuildContext context, WidgetRef ref) async {
  final db = ref.read(databaseProvider);
  final patient = TextEditingController();
  final patientId = TextEditingController();
  final prescriber = TextEditingController();
  final reg = TextEditingController();
  final rxNo = TextEditingController();
  final facility = TextEditingController();
  final diagnosis = TextEditingController();
  final allowed = TextEditingController(text: '0');
  final every = TextEditingController();
  final note = TextEditingController();
  var issued = dayOf(ref.read(clockProvider)());
  final items = <(ProductRow, TextEditingController qty, TextEditingController how)>[];
  final saved = await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: 'New prescription',
        saveLabel: 'Save it as waiting',
        width: 760,
        onSave: () {
          final times = int.tryParse(allowed.text.trim().isEmpty ? '0' : allowed.text.trim());
          if (times == null) return 'Refills allowed: write a number';
          final days = every.text.trim().isEmpty ? null : int.tryParse(every.text.trim());
          if (every.text.trim().isNotEmpty && days == null) return 'Refill every: write a number of days';
          final lines = <RxItem>[];
          for (final (p, q, how) in items) {
            final n = int.tryParse(q.text.trim());
            if (n == null || n <= 0) return '${p.name}: write how many';
            lines.add(RxItem(productId: p.id, qty: n, directions: how.text));
          }
          try {
            RxBook(db).addPending(ref.read(sessionProvider),
                patient: patient.text, patientId: patientId.text, prescriber: prescriber.text, prescriberReg: reg.text, rxNo: rxNo.text,
                facility: facility.text, issuedOn: issued, diagnosis: diagnosis.text, refillsAllowed: times, refillDays: days,
                note: note.text, items: lines, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on SaleRefused catch (e) {
            return e.message;
          }
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FieldRow(children: [
            Expanded(flex: 3, child: Field("Patient's name", patient, autofocus: true, required: true)),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: Field('ID or phone', patientId)),
          ]),
          FieldRow(children: [
            Expanded(flex: 3, child: Field('Prescriber', prescriber, hint: 'Dr ...', required: true,
                suggestions: namesUsed(db, 'prescription', 'prescriber'))),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: Field('Registration number', reg)),
          ]),
          FieldRow(children: [
            Expanded(flex: 3, child: Field('Clinic or hospital', facility, suggestions: namesUsed(db, 'prescription', 'facility'))),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: Field('Prescription number', rxNo)),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: DayField(label: 'Dated', value: issued, last: ref.read(clockProvider)(), onChanged: (v) => set(() => issued = v ?? issued)),
            ),
          ]),
          FieldRow(children: [
            Expanded(flex: 3, child: Field('Diagnosis', diagnosis, hint: 'Optional')),
            const SizedBox(width: 12),
            SizedBox(width: 140, child: Field('Refills allowed', allowed, digits: true)),
            const SizedBox(width: 12),
            SizedBox(width: 170, child: Field('Refill every, days', every, digits: true, hint: 'Empty: no reminder')),
          ]),
          Field('Note', note, hint: 'Waiting for stock, coming back on Friday ...'),
          const SizedBox(height: 6),
          Text('Medicines on the prescription', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Palette.ink)),
          const SizedBox(height: 6),
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(flex: 3, child: Text(items[i].$1.name, style: strongCell)),
                SizedBox(width: 110, child: Field('How many', items[i].$2, digits: true)),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: Field('Directions', items[i].$3, hint: '1 tablet 3 times a day')),
                IconButton(
                  tooltip: 'Take it off',
                  icon: const Icon(Icons.close),
                  onPressed: () => set(() {
                    final gone = items.removeAt(i);
                    disposeLater(gone.$2.dispose);
                    disposeLater(gone.$3.dispose);
                  }),
                ),
              ]),
            ),
          MedicineFinder(width: 700, onPick: (p) => set(() => items.add((p, TextEditingController(text: '1'), TextEditingController())))),
        ]),
      ),
    ),
  );
  for (final t in [patient, patientId, prescriber, reg, rxNo, facility, diagnosis, allowed, every, note]) {
    disposeLater(t.dispose);
  }
  for (final (_, q, how) in items) {
    disposeLater(q.dispose);
    disposeLater(how.dispose);
  }
  return saved == true;
}

/// Sales > Prescriptions: sales still waiting for their prescription, prescriptions brought in and waiting to be
/// dispensed, those with refills left, and every one with its state.
class PrescriptionsPage extends ConsumerStatefulWidget {
  const PrescriptionsPage({super.key});
  @override
  ConsumerState<PrescriptionsPage> createState() => _PrescriptionsPageState();
}

class _PrescriptionsPageState extends ConsumerState<PrescriptionsPage> {
  final _search = TextEditingController();
  String _view = 'waiting';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _tillFree() {
    if (ref.read(cartProvider).isEmpty) return true;
    notify(context, 'Finish or clear the sale on the till first.', problem: true);
    return false;
  }

  void _dispense(RxCard c) {
    if (!_tillFree()) return;
    try {
      final cart = RxBook(ref.read(databaseProvider)).dispenseCart(c.id, dayOf(ref.read(clockProvider)()));
      ref.read(cartProvider.notifier).set(cart);
      ref.read(pageProvider.notifier).open('sell.till');
    } on SaleRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  void _refill(RxCard c) {
    if (!_tillFree()) return;
    try {
      final cart = RxBook(ref.read(databaseProvider)).refillCart(c.id, dayOf(ref.read(clockProvider)()));
      ref.read(cartProvider.notifier).set(cart);
      ref.read(pageProvider.notifier).open('sell.till');
    } on SaleRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  Future<void> _close(RxCard c, {required bool cancel}) async {
    final why = TextEditingController();
    await showGlass<bool>(
      context: context,
      builder: (_) => SaveDialog(
        title: cancel ? 'Cancel the prescription for ${c.patient}' : 'Complete the prescription for ${c.patient}',
        saveLabel: cancel ? 'Cancel it' : 'Mark it completed',
        danger: cancel,
        onSave: () {
          try {
            RxBook(ref.read(databaseProvider)).close(ref.read(sessionProvider), c.id, cancel: cancel, reason: why.text, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on SaleRefused catch (e) {
            return e.message;
          }
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              cancel
                  ? 'Nothing more is dispensed on it. Sales already made stay as they are.'
                  : 'No more refills are given on it${c.refillsLeft > 0 ? ' (${c.refillsLeft} left)' : ''}.',
              style: TextStyle(fontSize: 15, color: Palette.quiet)),
          const SizedBox(height: 12),
          Field('Why', why, required: true, autofocus: true, hint: cancel ? 'The doctor changed it' : 'The patient is well'),
        ]),
      ),
    );
    disposeLater(why.dispose);
  }

  Color _colour(RxStatus s) => switch (s) {
        RxStatus.pending => Palette.amber,
        RxStatus.dispensed => Palette.accent,
        RxStatus.completed => Palette.good,
        RxStatus.cancelled => Palette.quiet,
      };

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final rx = Prescriptions(db);
    final book = RxBook(db);
    final missing = rx.missing();
    final all = book.list(query: _search.text);
    final waiting = all.where((c) => c.status == RxStatus.pending).toList();
    final open = all.where((c) => c.status == RxStatus.dispensed && c.refillsLeft > 0).toList();
    final today = dayOf(ref.watch(clockProvider)());
    final date = DateFormat('d MMM yyyy, HH:mm');
    final short = DateFormat('d MMM yy');
    final shown = switch (_view) { 'waiting' => waiting, 'open' => open, _ => all };
    return PageFrame(
      title: 'Prescriptions & Refills',
      trailing: FilledButton.icon(
        onPressed: () => newPrescription(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('New prescription'),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Segments(child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'needs', label: Text('Sales without one (${missing.length})')),
              ButtonSegment(value: 'waiting', label: Text('Waiting (${waiting.length})')),
              ButtonSegment(value: 'open', label: Text('Refills left (${open.length})')),
              const ButtonSegment(value: 'all', label: Text('All')),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _view = s.first),
          )),
          if (_view != 'needs')
            SearchBox(controller: _search, width: 400, hint: 'Patient, prescriber, diagnosis or number', onChanged: (_) => setState(() {})),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: _view == 'needs'
              ? RowList<(String, String, DateTime, String)>(
                  cols: const [Col('Sale', width: 150), Col('Sold', width: 180), Col('Prescription medicines', flex: 3), Col('', width: 200, right: true)],
                  rows: missing,
                  emptyIcon: Icons.task_alt,
                  empty: 'Every sale of a prescription medicine has its prescription',
                  cells: (m) => [
                    cellText(m.$2, style: strongCell),
                    cellText(date.format(m.$3)),
                    cellText(m.$4),
                    TextButton(
                      onPressed: () => recordPrescription(context, ref, saleId: m.$1, saleNumber: m.$2, items: m.$4),
                      child: const Text('Record the prescription'),
                    ),
                  ],
                )
              : RowList<RxCard>(
                  cols: const [Col('State', width: 110), Col('Patient', flex: 2), Col('Prescriber', flex: 2), Col('Diagnosis', flex: 2),
                    Col('Medicines', flex: 3), Col('Refills', width: 80), Col('Next due', width: 100), Col('', width: 180, right: true)],
                  rows: shown,
                  emptyIcon: Icons.description_outlined,
                  empty: switch (_view) {
                    'waiting' => 'No prescriptions waiting. Bring one in with New prescription.',
                    'open' => 'No prescriptions with refills left',
                    _ => 'No prescriptions yet',
                  },
                  cells: (c) {
                    final due = c.nextDue;
                    final late = due != null && due.compareTo(today) <= 0;
                    return [
                      Align(alignment: Alignment.centerLeft, child: Tag(c.status.label, colour: _colour(c.status))),
                      cellText(c.patient, style: strongCell),
                      cellText(c.prescriberReg.isEmpty ? c.prescriber : '${c.prescriber} (${c.prescriberReg})'),
                      cellText(c.diagnosis, style: quietCell),
                      cellText([if (c.saleNumber.isNotEmpty) c.saleNumber, c.items].join(' · '), style: quietCell),
                      cellText(c.pending ? (c.refillsAllowed == 0 ? '' : '${c.refillsAllowed}') : '${c.refillsUsed} of ${c.refillsAllowed}'),
                      cellText(due == null ? '' : short.format(DateTime.parse(due)),
                          style: TextStyle(fontSize: 14.5, color: late ? Palette.bad : Palette.quiet, fontWeight: late ? FontWeight.w600 : null)),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (c.status == RxStatus.pending) TextButton(onPressed: () => _dispense(c), child: const Text('Dispense')),
                        if (c.status == RxStatus.dispensed && c.refillsLeft > 0)
                          TextButton(onPressed: () => _refill(c), child: const Text('Refill')),
                        if (c.status == RxStatus.pending || c.status == RxStatus.dispensed)
                          PopupMenuButton<String>(
                            tooltip: 'More',
                            onSelected: (v) => _close(c, cancel: v == 'cancel'),
                            itemBuilder: (_) => [
                              if (!c.pending) const PopupMenuItem(value: 'complete', child: Text('Mark completed')),
                              const PopupMenuItem(value: 'cancel', child: Text('Cancel it')),
                            ],
                          ),
                      ]),
                    ];
                  },
                ),
        ),
      ]),
    );
  }
}

/// Sales > Controlled-drug register: every movement of a controlled medicine, with a running balance, ready to show
/// an inspector.
class ControlledPage extends ConsumerStatefulWidget {
  const ControlledPage({super.key});
  @override
  ConsumerState<ControlledPage> createState() => _ControlledPageState();
}

class _ControlledPageState extends ConsumerState<ControlledPage> {
  Period _period = recall('prescriptions.period1', Period.month);

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final lines = Prescriptions(ref.watch(databaseProvider)).register(from: from, to: to);
    final date = DateFormat('d MMM yy HH:mm');
    final medicines = lines.map((l) => l.medicine).toSet().length;
    return PageFrame(
      title: 'Controlled Drugs & Recalls',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('prescriptions.period1', p)),
            options: const [Period.week, Period.month, Period.lastMonth, Period.quarter]),
        const SizedBox(width: 10),
        PdfButton(onPressed: () async {
          if (lines.isEmpty) return notify(context, 'Nothing to save in this time');
          await exportReportPdf(context, ref,
              title: 'Controlled-drug register',
              subtitle: '${dayFormat().format(DateTime.parse(from))} to ${dayFormat().format(DateTime.parse(to))}',
              tables: [
                for (final m in lines.map((l) => l.medicine).toSet())
                  ReportTable(
                    heading: m,
                    columns: const ['When', 'Document', 'Batch', 'In', 'Out', 'Balance', 'Patient', 'Prescriber', 'By'],
                    right: const {3, 4, 5},
                    rows: [
                      for (final l in lines.where((l) => l.medicine == m))
                        [date.format(l.at), l.document.isEmpty ? l.kind : l.document, l.batch, l.qty > 0 ? '${l.qty}' : '',
                          l.qty < 0 ? '${-l.qty}' : '', '${l.balance}', l.patient, l.prescriber, l.who],
                    ],
                  ),
              ]);
        }),
        const SizedBox(width: 8),
        BusyButton(
          onPressed: () async {
            if (lines.isEmpty) return notify(context, 'Nothing to save in this time');
            final path = await ref.read(returnsOutputProvider)('Controlled register $from to $to.csv', registerCsv(lines));
            if (context.mounted) notify(context, 'Saved $path');
          },
          icon: Icons.download_outlined,
          label: 'CSV',
          busyLabel: 'Saving…',
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${medicines == 0 ? 'No' : '$medicines'} controlled ${medicines == 1 ? 'medicine' : 'medicines'} moved between ${dayFormat().format(DateTime.parse(from))} and '
            '${dayFormat().format(DateTime.parse(to))}. Mark a medicine as a controlled drug in Medicines and prices.',
            style: quietCell),
        const SizedBox(height: 12),
        Expanded(
          child: RowList<RegisterLine>(
            cols: const [Col('When', width: 130), Col('Medicine', flex: 2), Col('Document', width: 130), Col('Batch', width: 100),
              Col('In', width: 60, right: true), Col('Out', width: 60, right: true), Col('Balance', width: 80, right: true),
              Col('Patient and prescriber', flex: 3), Col('By', width: 100)],
            rows: lines,
            emptyIcon: Icons.lock_outline,
            empty: 'No controlled medicines moved in this time',
            cells: (l) => [
              cellText(date.format(l.at)),
              cellText(l.medicine, style: strongCell),
              cellText(l.document.isEmpty ? l.kind : l.document),
              cellText(l.batch, style: quietCell),
              cellText(l.qty > 0 ? '${l.qty}' : '', right: true),
              cellText(l.qty < 0 ? '${-l.qty}' : '', right: true),
              cellText('${l.balance}', right: true, style: strongCell),
              cellText(l.kind == 'sale' && l.patient.isEmpty ? 'No prescription recorded' : [l.patient, l.prescriber].where((x) => x.isNotEmpty).join(' · '),
                  style: TextStyle(fontSize: 14.5, color: l.kind == 'sale' && l.patient.isEmpty ? Palette.bad : Palette.quiet)),
              cellText(l.who, style: quietCell),
            ],
          ),
        ),
      ]),
    );
  }
}
