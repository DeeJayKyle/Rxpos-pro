import 'package:rxpos/core/theme/themes.dart' show TonesOfContext;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../core/data/pharmacy_providers.dart';
import '../../../core/data/record_store.dart';
import '../../../core/entities/sale.dart';
import '../../../core/entities/settings.dart';
import '../../../core/entities/shift.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/rules/cash_moves.dart' show payInReasons, payOutReasons;
import '../../auth/application/session_controller.dart';
import '../domain/shifts.dart';
import 'day_close_card.dart';
import 'shift_prompts.dart' show PastSalesShifts;

/// Shifts & cash-up: open a shift with a float, see it live, close it by counting the drawer; past shifts.
class ShiftsScreen extends ConsumerWidget {
  const ShiftsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(tableProvider('shifts')).value;
    final sales = (ref.watch(tableProvider('sales')).value ?? const []).map(Sale.fromRecord).toList();
    final st = ref.watch(settingsProvider).value ?? const PharmacySettings();
    final session = ref.watch(sessionControllerProvider).value;
    final can = ref.watch(permissionsProvider).value ?? const <String>{};
    if (rows == null || session == null) return const PageSkeleton();
    // 11 Dec 2026: whoever may edit closed shifts finds everyone's
    final seeAll = can.contains('shifts.all') || can.contains('shifts.edit');
    final shifts = rows.map(Shift.fromRecord).where((s) => seeAll || s.userId == session.userId).toList()
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    final open = shifts.where((s) => s.userId == session.userId && s.isOpen).firstOrNull;
    final live = open == null
        ? null
        : shiftSummary(open, sales, payments: ref.watch(tableProvider('payments')).value ?? const [], expenses: ref.watch(tableProvider('expenses')).value ?? const [],
            cashMoves: ref.watch(tableProvider('cashMoves')).value ?? const []);
    // step 20: blind cash-up (Settings): while a shift is open its money figures are hidden from whoever may not see
    // everyone's shifts, so the cash is counted before anyone sees what the drawer should hold
    // roles review (30 Nov 2026): without "See the cash expected in the drawer" the cash-up is always blind
    final hideMoney = blindCashUp(st, can) && !can.contains('shifts.all');
    return PageFrame(
      title: 'Shifts & cash-up',
      actions: [
        if (open == null)
          FilledButton.icon(onPressed: () async {
            final v = await editRecord(context, title: 'Open a shift', save: 'Open shift', fields: const [FormFieldSpec('float', 'Float in the drawer', kind: FieldKind.number, required: true)]);
            if (v == null) return;
            await openShift(ref.read(recordStoreProvider), userId: session.userId, user: session.userName, float: (v['float'] as num).toDouble(),
                branchId: (await ref.read(pharmacyProvider.future)).branch);
          }, icon: const Icon(Icons.play_arrow), label: const Text('Open shift'))
        else ...[
          // RxPOS 1.25: cash paid into or out of the drawer, so the cash-up expects it
          OutlinedButton.icon(onPressed: () => _cashMove(context, ref, open, 'in', st, session.userName), icon: const Icon(Icons.add_card), label: const Text('Pay cash in')),
          OutlinedButton.icon(onPressed: () => _cashMove(context, ref, open, 'out', st, session.userName), icon: const Icon(Icons.payments_outlined), label: const Text('Pay cash out')),
          FilledButton.icon(onPressed: () => closeShiftFlow(context, ref, open, sales, st), icon: const Icon(Icons.lock_outline), label: const Text('Close shift')),
        ],
      ],
      scroll: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (live != null && hideMoney) ...[
          Text('Blind cash-up: count the cash when you close the shift; what the drawer should hold is shown after you count. ${live.count} sale${live.count == 1 ? '' : 's'} so far.'),
          const SizedBox(height: 16),
        ],
        if (live != null && !hideMoney) ...[
          StatGrid(children: [
            StatCard(label: 'Sales this shift', value: st.money(live.total), sub: '${live.count} sales'),
            StatCard(label: 'Expected cash', value: st.money(live.expectedCash), sub: cashRows(live.cash).skip(1).map((r) => '${r.$1} ${st.money(r.$2)}').join(' · ')),
            StatCard(label: 'On credit', value: st.money(live.credit)),
            if (live.insured > 0) StatCard(label: 'Billed to insurers', value: st.money(live.insured)),
            for (final e in live.byMethod.entries) StatCard(label: e.key, value: st.money(e.value)),
          ]),
          const SizedBox(height: 16),
        ],
        if (can.contains('day.close') || session.role == 'admin') ...[const DayCloseCard(), const SizedBox(height: 16)],
        if (session.role == 'admin') PastSalesShifts(sales: sales, shifts: rows.map(Shift.fromRecord).toList(), approvedBy: session.userName),
        Text('Shifts', style: Theme.of(context).textTheme.titleMedium),
        if (shifts.isEmpty) const Text('No shifts yet.'),
        for (final x in shifts)
          ListTile(
            title: Text('${x.user} · ${x.openedAt.replaceFirst('T', ' ').split('.').first}${x.isOpen ? ' · OPEN' : ''}'),
            subtitle: Text(x.isOpen ? 'Float ${st.money(x.float)}' : x.raw['rebuilt'] == true ? 'Rebuilt from sales (no cash count) · ${st.money(x.expected)} expected' : 'Counted ${st.money(x.counted)} · expected ${st.money(x.expected)}'),
            trailing: x.isOpen
                ? null
                : x.raw['rebuilt'] == true
                ? TextButton.icon(onPressed: () => Printing.layoutPdf(name: 'Shift report', onLayout: (_) => shiftReportPdf(x, st)), icon: const Icon(Icons.print_outlined, size: 18), label: const Text('Report'))
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(x.variance == 0 ? 'Balanced' : '${x.variance >= 0 ? '+' : ''}${st.money(x.variance)}',
                        style: TextStyle(fontWeight: FontWeight.w700, color: x.variance.abs() < 1 ? context.tones.ok : x.variance < 0 ? Theme.of(context).colorScheme.error : context.tones.warn)),
                    TextButton.icon(onPressed: () => Printing.layoutPdf(name: 'Shift report', onLayout: (_) => shiftReportPdf(x, st)), icon: const Icon(Icons.print_outlined, size: 18), label: const Text('Report')),
                  ]),
          ),
      ]),
    );
  }
}

/// Is the cash-up blind for this person? The pharmacy's setting, or anyone without "See the cash expected in the
/// drawer" (or "See and close everyone's shifts"), src/pages/Shifts.tsx.
bool blindCashUp(PharmacySettings st, Set<String> can) =>
    st.raw['blindCashUp'] == true || !(can.contains('shifts.expected') || can.contains('shifts.all'));

/// Close a shift by counting the drawer (the Shifts page, and "End shift" on signing out); true once it is closed.
Future<bool> closeShiftFlow(BuildContext context, WidgetRef ref, Shift open, List<Sale> sales, PharmacySettings st) async {
  final v = await editRecord(context, title: 'Count the drawer', save: 'Close shift', fields: [
    for (final n in notes) FormFieldSpec('$n', '${st.money(n)} notes / coins (how many)', kind: FieldKind.number),
    const FormFieldSpec('coins', 'Other coins (amount)', kind: FieldKind.number),
    const FormFieldSpec('note', 'Note'),
  ]);
  if (v == null) return false;
  final rec = await closeShift(ref.read(recordStoreProvider), open, sales,
      counts: {for (final e in v.entries) if (e.value is num) e.key: e.value as num}, note: '${v['note'] ?? ''}',
      blind: blindCashUp(st, ref.read(permissionsProvider).value ?? const <String>{}));
  if (context.mounted) say(context, 'Shift closed: counted ${st.money(rec['counted'] as num)}, ${((rec['variance'] as num) >= 0) ? 'over' : 'short'} ${st.money((rec['variance'] as num).abs())}');
  return true;
}

/// The close-of-day (Z) report of a closed shift, on an 80 mm roll (src/pages/Shifts.jsx).
Future<Uint8List> shiftReportPdf(Shift x, PharmacySettings st) {
  final sum = (x.raw['summary'] as Map?)?.cast<String, Object?>() ?? const {};
  double n(Object? v) => (v as num?)?.toDouble() ?? 0;
  pw.Widget row(String a, String b, {bool bold = false}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(a, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null))),
        pw.Text(b, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : null)),
      ]);
  final doc = pw.Document()
    ..addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Text(st.name, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Text('SHIFT REPORT (Z)', textAlign: pw.TextAlign.center),
        pw.Text(x.user, textAlign: pw.TextAlign.center),
        pw.Text('${x.openedAt.replaceFirst('T', ' ').split('.').first} – ${(x.closedAt ?? '').replaceFirst('T', ' ').split('.').first}', textAlign: pw.TextAlign.center),
        pw.Divider(),
        row('Sales (${n(sum['count']).round()})', st.money(n(sum['total']))),
        for (final e in ((sum['byMethod'] as Map?) ?? const {}).entries) row('  ${e.key}', st.money(n(e.value))),
        row('On credit', st.money(n(sum['credit']))),
        if (n(sum['insured']) > 0) row('Billed to insurers', st.money(n(sum['insured']))),
        row('Discounts', st.money(n(sum['discounts']))),
        row('Refunds (${n(sum['refunds']).round()})', st.money(n(sum['refundTotal']))),
        pw.Divider(),
        // RxPOS 1.25: the drawer's cash flows when the shift kept them (src/shiftreport.ts)
        if (sum['cash'] is Map)
          for (final r in cashRows({for (final e in (sum['cash'] as Map).entries) '${e.key}': n(e.value)})) row(r.$1, st.money(r.$2))
        else
          row('Opening float', st.money(x.float)),
        row('Expected cash', st.money(x.expected)),
        if (x.raw['rebuilt'] == true)
          row('Cash count', 'none (rebuilt from sales)')
        else ...[
          row('Counted cash', st.money(x.counted)),
          row(x.variance == 0 ? 'BALANCED' : x.variance > 0 ? 'OVER' : 'SHORT', st.money(x.variance.abs()), bold: true),
        ],
        if (x.note.isNotEmpty) pw.Text('Note: ${x.note}'),
        pw.SizedBox(height: 16),
        pw.Text('Cashier signature ____________', textAlign: pw.TextAlign.center),
        pw.SizedBox(height: 12),
        pw.Text('Supervisor ____________', textAlign: pw.TextAlign.center),
      ]),
    ));
  return doc.save();
}

/// The lines of the drawer's cash, as on the open shift and the report (RxPOS 1.43 src/shiftreport.ts cashRows).
List<(String, double)> cashRows(Map<String, double> c) {
  final rows = <(String, double)>[
    ('Opening float', c['float'] ?? 0), ('Cash sales', c['sales'] ?? 0), ('Cash refunds and returns', -((c['refunds'] ?? 0) + (c['returns'] ?? 0))),
    ('Debts paid in cash', c['debts'] ?? 0), ('Paid in', c['paidIn'] ?? 0), ('Paid out', -(c['paidOut'] ?? 0)), ('Expenses and payments in cash', -(c['spent'] ?? 0)),
  ];
  return [for (var i = 0; i < rows.length; i++) if (i < 2 || rows[i].$2 != 0) rows[i]];
}

Future<void> _cashMove(BuildContext context, WidgetRef ref, Shift open, String kind, PharmacySettings st, String user) async {
  final out = kind == 'out';
  final v = await editRecord(context, title: out ? 'Pay cash out of the drawer' : 'Pay cash into the drawer', save: out ? 'Pay out' : 'Pay in', fields: [
    const FormFieldSpec('amount', 'Amount', kind: FieldKind.money, required: true),
    FormFieldSpec('reason', 'Reason', kind: FieldKind.choice, required: true, options: [for (final r in out ? payOutReasons : payInReasons) (r, r)]),
    const FormFieldSpec('note', 'Note (what it was for, if "Other")'),
  ]);
  if (v == null) return;
  try {
    final amount = moneyValue('${v['amount'] ?? ''}');
    await recordCashMove(ref.read(recordStoreProvider), open, kind: kind, amount: amount, reason: '${v['reason'] ?? ''}', note: '${v['note'] ?? ''}', user: user, money: st.money);
    if (context.mounted) say(context, out ? '${st.money(amount)} paid out of the drawer' : '${st.money(amount)} paid into the drawer');
  } on CashMoveProblem catch (e) {
    if (context.mounted) say(context, e.message, error: true);
  } catch (e) {
    if (context.mounted) say(context, 'Nothing was recorded: $e', error: true);
  }
}
