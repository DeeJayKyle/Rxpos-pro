import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/money.dart';
import '../../state/app_state.dart';
import '../stock/supplier_returns_page.dart' show returnsOutputProvider;
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import 'money_widgets.dart';
import '../widgets/common.dart';

/// Money > Banks & Cash > Cash Book: every shilling in and out of one account, with the balance after each line.
class CashBookPage extends ConsumerStatefulWidget {
  const CashBookPage({super.key});
  @override
  ConsumerState<CashBookPage> createState() => _CashBookPageState();
}

class _CashBookPageState extends ConsumerState<CashBookPage> {
  String _account = cashAccount;
  Period _period = recall('cash_book.period1', Period.month);

  Future<void> _save(Money money, CashBook book) async {
    final path = await ref.read(returnsOutputProvider)('Cash book ${book.account.name} ${_period.range(ref.read(clockProvider)()).$1}.csv',
        money.cashBookCsv(book));
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final money = Money(ref.watch(databaseProvider));
    final accounts = money.accounts(withRetired: true);
    if (!accounts.any((a) => a.id == _account)) _account = cashAccount;
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final book = money.cashBook(_account, from: from, to: to);
    final lines = book.lines.reversed.toList();
    return PageFrame(
      title: 'Cash Book',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('cash_book.period1', p))),
        const SizedBox(width: 12),
        PdfButton(
          onPressed: () => exportReportPdf(context, ref,
              title: 'Cash book · ${book.account.name}',
              subtitle: '${dayShown(from)} to ${dayShown(to)}',
              figures: [
                ('Opening', 'UGX ${shillings(book.opening)}'),
                ('Money in', 'UGX ${shillings(book.moneyIn)}'),
                ('Money out', 'UGX ${shillings(book.moneyOut)}'),
                ('Closing', 'UGX ${shillings(book.closing)}'),
              ],
              tables: [
                ReportTable(
                  heading: '',
                  columns: const ['Date', 'Description', 'Type', 'Money in', 'Money out', 'Balance'],
                  right: const {3, 4, 5},
                  rows: [
                    ['', 'Opening balance', '', '', '', shillings(book.opening)],
                    for (final l in book.lines)
                      [l.entry.day, l.entry.description, l.entry.kind, l.entry.moneyIn == 0 ? '' : shillings(l.entry.moneyIn),
                        l.entry.moneyOut == 0 ? '' : shillings(l.entry.moneyOut), shillings(l.balance)],
                  ],
                  totals: ['', 'Totals', '', shillings(book.moneyIn), shillings(book.moneyOut), shillings(book.closing)],
                ),
              ]),
        ),
        const SizedBox(width: 8),
        BusyButton(onPressed: () => _save(money, book), icon: Icons.download_outlined, label: 'CSV', busyLabel: 'Saving…'),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The account sits above its figures: the header has room only for the period and the exports.
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(width: 260, child: pickField('Account', _account, [for (final a in accounts) (a.id, a.name)], (v) => setState(() => _account = v))),
        ),
        const SizedBox(height: 14),
        FigureRow([
          Figure('Opening', 'UGX ${shillings(book.opening)}', note: 'before ${dayShown(from)}'),
          Figure('Money in', 'UGX ${shillings(book.moneyIn)}', tone: Palette.good),
          Figure('Money out', 'UGX ${shillings(book.moneyOut)}'),
          Figure('Closing', 'UGX ${shillings(book.closing)}', note: 'at the end of ${dayShown(to)}', tone: book.closing < 0 ? Palette.bad : null),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: RowList<BookLine>(
            cols: const [Col('Day', width: 120), Col('What', flex: 4), Col('Kind', width: 150), Col('In', width: 120, right: true),
              Col('Out', width: 120, right: true), Col('Balance', width: 130, right: true)],
            rows: lines,
            emptyIcon: Icons.menu_book_outlined,
            empty: 'Nothing went in or out of ${book.account.name} in this time',
            // The balance runs down the page in date order, so this list keeps its order.
            sortable: false,
            totals: [
              cellText('Total', style: strongCell),
              const SizedBox(),
              const SizedBox(),
              cellText(shillings(lines.fold<int>(0, (s, l) => s + l.entry.moneyIn)), right: true, style: strongCell),
              cellText(shillings(lines.fold<int>(0, (s, l) => s + l.entry.moneyOut)), right: true, style: strongCell),
              moneyText(book.closing, strong: true),
            ],
            cells: (l) => [
              cellText(dayShown(l.entry.day), style: quietCell),
              Tooltip(message: l.entry.description, waitDuration: const Duration(milliseconds: 500), child: cellText(l.entry.description)),
              cellText(l.entry.kind, style: quietCell),
              cellText(l.entry.moneyIn == 0 ? '' : shillings(l.entry.moneyIn), right: true, style: strongCell),
              cellText(l.entry.moneyOut == 0 ? '' : shillings(l.entry.moneyOut), right: true),
              moneyText(l.balance, strong: true),
            ],
          ),
        ),
      ]),
    );
  }
}
