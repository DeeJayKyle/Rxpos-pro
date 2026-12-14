import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'money_widgets.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

/// Money > Banks and accounts: where the money sits and what each account holds now, the deposits, withdrawals and
/// transfers between them, and loans with what is left to repay.
class AccountsPage extends ConsumerStatefulWidget {
  const AccountsPage({super.key});
  @override
  ConsumerState<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends ConsumerState<AccountsPage> {
  int _tab = 0;
  Period _period = recall('accounts.period1', Period.month);

  Money get _money => Money(ref.read(databaseProvider));

  void _done(String message) {
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, message);
  }

  Future<void> _editAccount([AccountRow? a]) async {
    final name = TextEditingController(text: a?.name ?? '');
    final number = TextEditingController(text: a?.number ?? '');
    final branch = TextEditingController(text: a?.bankBranch ?? '');
    final opening = TextEditingController(text: a == null ? '' : '${a.opening}');
    var kind = a?.kind ?? 'bank';
    var active = a?.active ?? true;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: a == null ? 'Add an account' : 'Change ${a.name}',
          width: 480,
          onSave: () {
            try {
              _money.saveAccount(ref.read(sessionProvider),
                  id: a?.id, name: name.text, kind: kind, number: number.text, bankBranch: branch.text,
                  opening: amountOf(opening.text) ?? 0,
                  active: active, now: ref.read(clockProvider)());
              _done(a == null ? 'Account ${name.text.trim()} added' : 'Account saved');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field('Bank or account name', name, autofocus: a == null),
            if (a == null || !a.main)
              pickField('Kind', kind, [('bank', 'Bank'), ('mobile_money', 'Mobile money')], (v) => set(() => kind = v)),
            Row(children: [
              Expanded(child: Field('Account number', number)),
              const SizedBox(width: 12),
              Expanded(child: Field('Branch', branch)),
            ]),
            Field('Opening balance, UGX', opening, hint: 'What was in it before RxPos Pro'),
            if (a != null && !a.main) tickField('In use', active, (v) => set(() => active = v)),
          ]),
        ),
      ),
    );
    for (final t in [name, number, branch, opening]) {
      disposeLater(t.dispose);
    }
  }

  Future<void> _move() async {
    final accounts = _money.accounts();
    final amount = TextEditingController();
    final reference = TextEditingController();
    final note = TextEditingController();
    var kind = 'deposit';
    var from = cashAccount;
    var to = accounts.firstWhere((a) => a.kind == 'bank').id;
    List<(String, String)> list(bool Function(AccountRow) keep) => [for (final a in accounts.where(keep)) (a.id, a.name)];
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Move money between accounts',
          width: 520,
          saveLabel: 'Save',
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final n = _money.move(ref.read(sessionProvider),
                  kind: kind, from: from, to: to, amount: a, reference: reference.text, note: note.text, now: ref.read(clockProvider)());
              _done('$n saved');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Segments(child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'deposit', label: Text('Deposit')),
                ButtonSegment(value: 'withdrawal', label: Text('Withdrawal')),
                ButtonSegment(value: 'transfer', label: Text('Transfer')),
              ],
              selected: {kind},
              showSelectedIcon: false,
              onSelectionChanged: (v) => set(() {
                kind = v.first;
                from = kind == 'deposit' ? cashAccount : accounts.firstWhere((x) => x.id != cashAccount).id;
                to = kind == 'withdrawal' ? cashAccount : accounts.firstWhere((x) => x.kind == 'bank').id;
              }),
            )),
            const SizedBox(height: 14),
            if (kind == 'deposit')
              pickField('Into', to, list((x) => x.id != cashAccount), (v) => set(() => to = v), key: const ValueKey('dep'))
            else if (kind == 'withdrawal')
              pickField('From', from, list((x) => x.id != cashAccount), (v) => set(() => from = v), key: const ValueKey('wd'))
            else ...[
              pickField('From', from, list((_) => true), (v) => set(() => from = v), key: const ValueKey('tf')),
              pickField('To', to, list((_) => true), (v) => set(() => to = v), key: const ValueKey('tt')),
            ],
            Row(children: [
              Expanded(child: Field('Amount, UGX', amount, required: true, digits: true, autofocus: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Slip or reference', reference)),
            ]),
            Field('Note', note),
            if (kind != 'transfer' || from == cashAccount || to == cashAccount)
              Text('Cash comes from or goes into the drawer of the open shift, so the cash-up expects it.',
                  style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
          ]),
        ),
      ),
    );
    for (final t in [amount, reference, note]) {
      disposeLater(t.dispose);
    }
  }

  Future<void> _loan() async {
    final accounts = _money.accounts();
    final lender = TextEditingController();
    final amount = TextEditingController();
    final interest = TextEditingController(text: '0');
    final purpose = TextEditingController();
    var account = bankAccount;
    String? due;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final a = amountOf(amount.text) ?? 0;
          final bp = ((double.tryParse(interest.text.trim()) ?? 0) * 100).round();
          return SaveDialog(
            title: 'Record a loan received',
            width: 520,
            onSave: () {
              if (a <= 0) return 'Enter the amount received';
              try {
                final n = _money.takeLoan(ref.read(sessionProvider),
                    lender: lender.text, amount: a, interestBp: bp, dueDay: due, accountId: account, purpose: purpose.text, now: ref.read(clockProvider)());
                _done('Loan $n saved');
                return null;
              } on StockRefused catch (e) {
                return e.message;
              }
            },
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Field('Lender', lender, autofocus: true),
              Row(children: [
                Expanded(child: TextField(controller: amount, onChanged: (_) => set(() {}), keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Amount received, UGX', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))))),
                const SizedBox(width: 12),
                Expanded(child: TextField(controller: interest, onChanged: (_) => set(() {}), keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Total interest, %', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))))),
              ]),
              const SizedBox(height: 12),
              pickField('Received into', account, [for (final x in accounts) (x.id, x.name)], (v) => set(() => account = v)),
              DayField(label: 'Due', value: due, optional: true, first: ref.read(clockProvider)(), onChanged: (v) => set(() => due = v)),
              Field('What it is for', purpose),
              Text(a > 0 ? 'To repay in all: UGX ${shillings(loanTotal(a, bp))}' : 'Interest is flat, on the whole loan.',
                  style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          );
        },
      ),
    );
    for (final t in [lender, amount, interest, purpose]) {
      disposeLater(t.dispose);
    }
  }

  Future<void> _repay(LoanRow loan) async {
    final accounts = _money.accounts();
    final amount = TextEditingController(text: '${loan.balance}');
    final reference = TextEditingController();
    var account = bankAccount;
    await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Repay ${loan.lender}',
          width: 480,
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final n = _money.repay(ref.read(sessionProvider), loan.id, amount: a, accountId: account, reference: reference.text,
                  now: ref.read(clockProvider)());
              _done('Repayment $n saved');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('UGX ${shillings(loan.balance)} left of ${shillings(loan.total)}', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            const SizedBox(height: 12),
            Field('Amount, UGX', amount, required: true, digits: true, autofocus: true),
            pickField('Paid from', account, [for (final x in accounts) (x.id, x.name)], (v) => set(() => account = v)),
            Field('Reference', reference),
          ]),
        ),
      ),
    );
    disposeLater(amount.dispose);
    disposeLater(reference.dispose);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final money = Money(ref.watch(databaseProvider));
    final mayEdit = ref.watch(sessionProvider).can('money');
    final tabs = Segments(child: SegmentedButton<int>(
      segments: const [
        ButtonSegment(value: 0, label: Text('Accounts')),
        ButtonSegment(value: 1, label: Text('Moves')),
        ButtonSegment(value: 2, label: Text('Loans')),
      ],
      selected: {_tab},
      showSelectedIcon: false,
      onSelectionChanged: (s) => setState(() => _tab = s.first),
    ));
    return PageFrame(
      title: 'Banks and accounts',
      trailing: Row(children: [
        tabs,
        const SizedBox(width: 12),
        if (mayEdit)
          FilledButton.icon(
            onPressed: switch (_tab) { 0 => () => _editAccount(), 1 => _move, _ => _loan },
            icon: const Icon(Icons.add),
            label: Text(switch (_tab) { 0 => 'Add an account', 1 => 'Move money', _ => 'Loan received' }),
          ),
      ]),
      child: AnimatedSwitcher(
        duration: Motion.fast,
        child: KeyedSubtree(
          key: ValueKey(_tab),
          child: switch (_tab) {
            0 => _accounts(money, mayEdit),
            1 => _moves(money),
            _ => _loans(money, mayEdit),
          },
        ),
      ),
    );
  }

  Widget _accounts(Money money, bool mayEdit) {
    final rows = money.accounts(withRetired: true);
    final total = rows.fold(0, (a, r) => a + r.balance);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('All accounts', 'UGX ${shillings(total)}', note: '${rows.where((r) => r.active).length} in use'),
        for (final a in rows.where((r) => r.main)) Figure(a.name, 'UGX ${shillings(a.balance)}', tone: a.balance < 0 ? Palette.bad : null),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: RowList<AccountRow>(
          cols: const [Col('Account', flex: 3), Col('Kind', width: 120), Col('Number', width: 150), Col('Branch', flex: 2),
            Col('Opening', width: 120, right: true), Col('Now, UGX', width: 130, right: true)],
          rows: rows,
          onTap: mayEdit ? _editAccount : null,
          cells: (a) => [
            Row(children: [Flexible(child: cellText(a.name, style: strongCell)), if (!a.active) ...[const SizedBox(width: 8), const Tag('not in use')]]),
            cellText(accountKinds[a.kind]!),
            cellText(a.number),
            cellText(a.bankBranch),
            cellText(shillings(a.opening), right: true),
            moneyText(a.balance, strong: true),
          ],
        ),
      ),
    ]);
  }

  Widget _moves(Money money) {
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final rows = money.moves(from: from, to: to);
    // The period sits above the moves: the header holds the tabs and the button.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerLeft,
        child: PeriodPicker(value: _period, options: const [Period.week, Period.month, Period.lastMonth, Period.quarter],
            onChanged: (p) => setState(() => _period = keep('accounts.period1', p))),
      ),
      const SizedBox(height: 14),
      Expanded(child: RowList<BankMoveRow>(
      cols: const [Col('Number', width: 140), Col('Day', width: 110), Col('What', width: 110), Col('From', flex: 2), Col('To', flex: 2),
        Col('Slip, note', flex: 3), Col('UGX', width: 120, right: true)],
      rows: rows,
      emptyIcon: Icons.swap_horiz,
      empty: 'No money moved between accounts in this time',
      cells: (m) => [
        cellText(m.number, style: strongCell),
        cellText(dayShown(m.day)),
        cellText(upFirst(m.kind)),
        cellText(m.fromName),
        cellText(m.toName),
        cellText([m.reference, m.note, 'by ${m.user}'].where((x) => x.isNotEmpty).join(' · ')),
        cellText(shillings(m.amount), right: true, style: strongCell),
      ],
      )),
    ]);
  }

  Widget _loans(Money money, bool mayEdit) {
    final rows = money.loans();
    final left = rows.fold(0, (a, l) => a + (l.balance > 0 ? l.balance : 0));
    final today = ref.watch(clockProvider)();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FigureRow([
        Figure('Still to repay', 'UGX ${shillings(left)}', note: '${rows.where((l) => l.balance > 0).length} loans open'),
        Figure('Borrowed in all', 'UGX ${shillings(rows.fold(0, (a, l) => a + l.amount))}'),
        Figure('Repaid in all', 'UGX ${shillings(rows.fold(0, (a, l) => a + l.repaid))}'),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: RowList<LoanRow>(
          cols: const [Col('Lender', flex: 3), Col('Received', width: 110), Col('Due', width: 110), Col('Into', flex: 2),
            Col('To repay', width: 120, right: true), Col('Repaid', width: 110, right: true), Col('Left', width: 110, right: true), Col('', width: 96)],
          rows: rows,
          emptyIcon: Icons.account_balance_outlined,
          empty: 'No loans recorded',
          cells: (l) {
            final late = l.balance > 0 && l.dueDay != null && l.dueDay!.compareTo(dayOf(today)) < 0;
            return [
              cellText([l.lender, if (l.purpose.isNotEmpty) l.purpose].join(' · '), style: strongCell),
              cellText(dayShown(l.day)),
              Row(children: [cellText(l.dueDay ?? '—'), if (late) ...[const SizedBox(width: 6), Tag('late', colour: Palette.bad)]]),
              cellText(l.accountName),
              cellText(shillings(l.total), right: true),
              cellText(shillings(l.repaid), right: true),
              moneyText(l.balance, strong: true),
              if (mayEdit && l.balance > 0)
                Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => _repay(l), child: const Text('Repay')))
              else
                const SizedBox(),
            ];
          },
        ),
      ),
    ]);
  }
}
