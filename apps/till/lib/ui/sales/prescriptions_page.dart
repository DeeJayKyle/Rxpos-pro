import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../data/backoffice.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../money/money_widgets.dart';

/// Records the prescription behind a sale. Returns true when it was saved.
Future<bool> recordPrescription(BuildContext context, WidgetRef ref, {required String saleId, required String saleNumber, String items = ''}) async {
  final patient = TextEditingController();
  final prescriber = TextEditingController();
  final reg = TextEditingController();
  final facility = TextEditingController();
  final issued = TextEditingController(text: dayOf(ref.read(clockProvider)()));
  final note = TextEditingController();
  final refill = TextEditingController();
  final saved = await showGlass<bool>(
    context: context,
    builder: (c) => SaveDialog(
      title: 'Prescription for $saleNumber',
      saveLabel: 'Save the prescription',
      onSave: () {
        final every = refill.text.trim().isEmpty ? null : int.tryParse(refill.text.trim());
        if (refill.text.trim().isNotEmpty && every == null) return 'Refill every: write a number of days';
        try {
          Prescriptions(ref.read(databaseProvider)).add(ref.read(sessionProvider),
              saleId: saleId, patient: patient.text, prescriber: prescriber.text, prescriberReg: reg.text, facility: facility.text,
              issuedOn: issued.text.trim(), note: note.text, refillDays: every, now: ref.read(clockProvider)());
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
        Row(children: [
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
        Row(children: [
          Expanded(child: Field('Note', note, hint: 'Dose or anything else')),
          const SizedBox(width: 12),
          SizedBox(width: 190, child: Field('Refill every, days', refill, digits: true, hint: 'Empty: no refills')),
        ]),
      ]),
    ),
  );
  for (final t in [patient, prescriber, reg, facility, issued, note, refill]) {
    disposeLater(t.dispose);
  }
  return saved == true;
}

/// Sales > Prescriptions: sales of prescription medicines still waiting for their prescription, and those recorded.
class PrescriptionsPage extends ConsumerStatefulWidget {
  const PrescriptionsPage({super.key});
  @override
  ConsumerState<PrescriptionsPage> createState() => _PrescriptionsPageState();
}

class _PrescriptionsPageState extends ConsumerState<PrescriptionsPage> {
  final _search = TextEditingController();
  bool _waiting = true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final rx = Prescriptions(ref.watch(databaseProvider));
    final missing = rx.missing();
    final date = DateFormat('d MMM yyyy, HH:mm');
    return PageFrame(
      title: 'Prescriptions',
      trailing: SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: true, label: Text('Waiting (${missing.length})')),
          const ButtonSegment(value: false, label: Text('Recorded')),
        ],
        selected: {_waiting},
        showSelectedIcon: false,
        onSelectionChanged: (s) => setState(() => _waiting = s.first),
      ),
      child: _waiting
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
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SearchBox(controller: _search, hint: 'Patient, prescriber or sale', onChanged: (_) => setState(() {})),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: RowList<PrescriptionRow>(
                  cols: const [Col('Sale', width: 140), Col('Patient', flex: 2), Col('Prescriber', flex: 2), Col('Clinic', flex: 2),
                    Col('Dated', width: 110), Col('Medicines', flex: 3)],
                  rows: rx.list(query: _search.text),
                  emptyIcon: Icons.description_outlined,
                  empty: 'No prescriptions recorded yet',
                  cells: (p) => [
                    cellText(p.saleNumber, style: strongCell),
                    cellText(p.patient),
                    cellText(p.prescriberReg.isEmpty ? p.prescriber : '${p.prescriber} (${p.prescriberReg})'),
                    cellText(p.facility, style: quietCell),
                    cellText(DateFormat('d MMM yy').format(DateTime.parse(p.issuedOn))),
                    cellText(p.items, style: quietCell),
                  ],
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
      title: 'Controlled-drug register',
      trailing: PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('prescriptions.period1', p)),
          options: const [Period.week, Period.month, Period.lastMonth, Period.quarter]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${medicines == 0 ? 'No' : '$medicines'} controlled ${medicines == 1 ? 'medicine' : 'medicines'} moved between ${DateFormat('d MMM yyyy').format(DateTime.parse(from))} and '
            '${DateFormat('d MMM yyyy').format(DateTime.parse(to))}. Mark a medicine as a controlled drug in Medicines and prices.',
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
