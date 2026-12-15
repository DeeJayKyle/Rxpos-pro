import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/money.dart';
import '../../data/stock.dart' show StockRefused, methodWords;
import '../../data/device_prefs.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../../data/report_summary.dart';
import '../widgets/report_line.dart';

/// Money > Expenses: money paid out of the drawer or the bank, by what it was for. Cash from the drawer is taken off
/// what the cash-up expects.
class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});
  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  Period _period = recall('expenses.period1', Period.month);

  Future<void> _add() async {
    final amount = TextEditingController();
    final payee = TextEditingController();
    final reference = TextEditingController();
    final note = TextEditingController();
    final money = Money(ref.read(databaseProvider));
    final categories = [for (final c in money.categories()) c.name];
    final accounts = money.accounts();
    // The form starts on the kind and way of paying used last time on this computer.
    final db = ref.read(databaseProvider);
    final lastKind = devicePref(db, 'last.expense.category');
    var category = categories.contains(lastKind) ? lastKind! : categories.first;
    var method = const ['cash', 'mobile_money', 'bank'].contains(devicePref(db, 'last.expense.method')) ? devicePref(db, 'last.expense.method')! : 'cash';
    String? account;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Record an expense',
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final number = Expenses(ref.read(databaseProvider)).add(ref.read(sessionProvider),
                  category: category, amount: a, method: method, payee: payee.text, reference: reference.text, note: note.text, accountId: account,
                  now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              setDevicePref(db, 'last.expense.category', category);
              setDevicePref(db, 'last.expense.method', method);
              notify(context, 'Expense $number recorded');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: category,
              decoration: InputDecoration(labelText: 'What for', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
              items: [for (final x in categories) DropdownMenuItem(value: x, child: Text(x))],
              onChanged: (v) => set(() => category = v ?? category),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Field('Amount, UGX', amount, required: true, digits: true, autofocus: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Paid to', payee, suggestions: namesUsed(db, 'expense', 'payee'))),
            ]),
            Segments(child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash from drawer')),
                ButtonSegment(value: 'mobile_money', label: Text('Mobile money')),
                ButtonSegment(value: 'bank', label: Text('Bank')),
              ],
              selected: {method},
              showSelectedIcon: false,
              onSelectionChanged: (v) => set(() {
                method = v.first;
                account = null;
              }),
            )),
            const SizedBox(height: 12),
            if (method != 'cash' && accounts.where((a) => a.kind == method).length > 1) ...[
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: account ?? accountForMethod(method),
                decoration: InputDecoration(labelText: 'Paid from', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                items: [for (final a in accounts.where((a) => a.kind == method)) DropdownMenuItem(value: a.id, child: Text(a.name))],
                onChanged: (v) => set(() => account = v),
              ),
              const SizedBox(height: 12),
            ],
            Field('Receipt or reference', reference),
            Field('Note', note, hint: category == 'Other' ? 'Say what it was for' : null),
          ]),
        ),
      ),
    );
    for (final t in [amount, payee, reference, note]) {
      disposeLater(t.dispose);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final expenses = Expenses(ref.watch(databaseProvider));
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final rows = expenses.list(from: from, to: to);
    final byCategory = expenses.byCategory(from: from, to: to).entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final total = rows.fold(0, (a, e) => a + e.amount);
    final (bFrom, bTo) = daysBefore(from, to);
    final before = expenses.list(from: bFrom, to: bTo).fold(0, (a, e) => a + e.amount);
    final date = DateFormat('d MMM, HH:mm');
    return PageFrame(
      title: 'Expenses',
      trailing: Row(children: [
        // Yesterday is left out to make room; the dates button picks any single day.
        PeriodPicker(
            value: _period,
            options: const [Period.today, Period.week, Period.month, Period.lastMonth, Period.quarter],
            onChanged: (p) => setState(() => _period = keep('expenses.period1', p))),
        const SizedBox(width: 8),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Expenses',
              subtitle: '${dayShown(from)} to ${dayShown(to)}',
              figures: [('Spent', 'UGX ${shillings(total)}'), for (final c in byCategory.take(3)) (c.key, 'UGX ${shillings(c.value)}')],
              tables: [
                ReportTable(
                  heading: counted(rows.length, 'expense'),
                  columns: const ['Expense', 'When', 'What for', 'Paid to', 'How', 'UGX'],
                  right: const {5},
                  rows: [for (final e in rows) [e.number, date.format(e.at), e.category, e.payee, upFirst(methodWords(e.method)), shillings(e.amount)]],
                  totals: ['Total', '', '', '', '', shillings(total)],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('New expense')),
      ]),
      child: Panes(labels: const ['Expenses', 'By what for'], children: [
        Expanded(
          child: RowList<ExpenseRow>(
            cols: const [Col('Expense', width: 125), Col('When', width: 130), Col('What for, and to whom', flex: 3),
              Col('How', width: 115), Col('UGX', width: 95, right: true)],
            rowHeight: 58,
            rows: rows,
            emptyIcon: Icons.receipt_outlined,
            emptyAction: OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Record an expense')),
            empty: 'No expenses in this time',
            totals: [
              cellText('Total', style: strongCell),
              const SizedBox(),
              cellText(counted(rows.length, 'expense'), style: quietCell),
              const SizedBox(),
              cellText(shillings(total), right: true, style: strongCell),
            ],
            cells: (e) => [
              cellText(e.number, style: strongCell),
              cellText(date.format(e.at)),
              // What it was for on top, who was paid (and the note, and who recorded it) under it.
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                cellText(e.category),
                cellText([e.payee, e.note, 'by ${e.user}'].where((x) => x.isNotEmpty).join(' · '), style: quietCell),
              ]),
              cellText(upFirst(methodWords(e.method))),
              cellText(shillings(e.amount), right: true, style: strongCell),
            ],
          ),
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: 300,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ReportLine(expensesSummary(spent: total, topCategory: byCategory.isEmpty ? null : byCategory.first.key)),
            Figure('Spent', 'UGX ${shillings(total)}', note: counted(rows.length, 'expense'), change: (total, before), upIsGood: false),
            const SizedBox(height: 14),
            for (final c in byCategory)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: cellText(c.key)),
                    cellText(shillings(c.value), style: strongCell),
                    SizedBox(width: 48, child: cellText(total == 0 ? '0%' : '${(c.value * 100 / total).round()}%', right: true, style: quietCell)),
                  ]),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: total == 0 ? 0 : c.value / total,
                      minHeight: 6,
                      backgroundColor: Palette.rail,
                      color: Palette.accent,
                    ),
                  ),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Money > Expenses > Expense Categories, as in RxPOS: each category with what was spent under it in all. Add, rename,
/// or stop using one; Salaries and Other always stay.
class ExpenseCategoriesPage extends ConsumerWidget {
  const ExpenseCategoriesPage({super.key});

  static const _fixed = {'cat-salaries', 'cat-other'};

  String? _save(WidgetRef ref, {String? id, required String name, bool active = true}) {
    try {
      Money(ref.read(databaseProvider)).saveCategory(ref.read(sessionProvider), id: id, name: name, active: active, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      return null;
    } on StockRefused catch (e) {
      return e.message;
    }
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, CategoryRow? c) async {
    final name = TextEditingController(text: c?.name ?? '');
    await showGlass<bool>(
      context: context,
      builder: (_) => SaveDialog(
        title: c == null ? 'Add a category' : 'Rename ${c.name}',
        width: 440,
        onSave: () => _save(ref, id: c?.id, name: name.text, active: c?.active ?? true),
        body: Field('Name', name, autofocus: true, required: true),
      ),
    );
    disposeLater(name.dispose);
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, CategoryRow c) async {
    if (c.active &&
        !await confirmDanger(context,
            title: 'Stop using ${c.name}?',
            body: 'It leaves the list of kinds to pick from. Expenses already recorded under it stay as they are.',
            action: 'Stop using')) {
      return;
    }
    final problem = _save(ref, id: c.id, name: c.name, active: !c.active);
    if (problem != null && context.mounted) notify(context, problem, problem: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final rows = Money(ref.watch(databaseProvider)).categories(withRetired: true);
    return PageFrame(
      title: 'Expense Categories',
      trailing: FilledButton.icon(onPressed: () => _edit(context, ref, null), icon: const Icon(Icons.add), label: const Text('Add a category')),
      child: RowList<CategoryRow>(
        cols: const [Col('Name', flex: 3), Col('Total spent', width: 160, right: true), Col('', width: 140, right: true)],
        rows: rows,
        empty: 'No categories yet',
        onTap: (c) => _fixed.contains(c.id) ? null : _edit(context, ref, c),
        menu: (c) => _fixed.contains(c.id)
            ? []
            : [
                RowAction('Rename', (c) => _edit(context, ref, c), icon: Icons.edit_outlined),
                RowAction(c.active ? 'Stop using' : 'Use again', (c) => _toggle(context, ref, c), icon: c.active ? Icons.block : Icons.undo),
              ],
        cells: (c) => [
          cellText(c.name, style: c.active ? strongCell : quietCell),
          cellText(c.spent == 0 ? '—' : shillings(c.spent), right: true),
          c.active ? (_fixed.contains(c.id) ? cellText('Always kept', right: true, style: quietCell) : const SizedBox()) : Tag('Not used', colour: Palette.quiet),
        ],
      ),
    );
  }
}
