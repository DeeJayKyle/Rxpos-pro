import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/money.dart';
import '../../data/stock.dart' show StockRefused, methodWords;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Money > Expenses: money paid out of the drawer or the bank, by what it was for. Cash from the drawer is taken off
/// what the cash-up expects.
class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});
  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  Period _period = Period.month;

  Future<void> _add() async {
    final amount = TextEditingController();
    final payee = TextEditingController();
    final reference = TextEditingController();
    final note = TextEditingController();
    final money = Money(ref.read(databaseProvider));
    final categories = [for (final c in money.categories()) c.name];
    final accounts = money.accounts();
    var category = categories.first;
    var method = 'cash';
    String? account;
    await showDialog<bool>(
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
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Expense $number recorded')));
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
              Expanded(child: Field('Amount, UGX', amount, digits: true, autofocus: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Paid to', payee)),
            ]),
            SegmentedButton<String>(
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
            ),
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
      t.dispose();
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
    final date = DateFormat('d MMM, HH:mm');
    return PageFrame(
      title: 'Expenses',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = p)),
        const SizedBox(width: 16),
        FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Record an expense')),
      ]),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: RowList<ExpenseRow>(
            cols: const [Col('Expense', width: 130), Col('When', width: 105), Col('What for', flex: 2), Col('Paid to', flex: 3),
              Col('How', width: 110), Col('UGX', width: 100, right: true)],
            rows: rows,
            empty: 'No expenses in this time',
            cells: (e) => [
              cellText(e.number, style: strongCell),
              cellText(date.format(e.at)),
              cellText(e.category),
              cellText([e.payee, e.note, 'by ${e.user}'].where((x) => x.isNotEmpty).join(' · ')),
              cellText(upFirst(methodWords(e.method))),
              cellText(shillings(e.amount), right: true, style: strongCell),
            ],
          ),
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: 300,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Figure('Spent', 'UGX ${shillings(total)}', note: '${rows.length} expenses'),
            const SizedBox(height: 14),
            for (final c in byCategory)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [Expanded(child: cellText(c.key)), cellText(shillings(c.value), style: strongCell)]),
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
