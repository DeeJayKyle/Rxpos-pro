import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/clock.dart';
import '../core/money.dart';
import '../data/people.dart';
import '../data/sale_edit.dart';
import '../data/sales.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'sales/return_sheet.dart';
import 'sales/sale_detail.dart';
import 'widgets/tills_switch.dart';
import 'screen_size.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/glass.dart';
import 'widgets/page_frame.dart';
import 'widgets/record_link.dart';
import 'widgets/table.dart';
import 'widgets/dispose_later.dart';
import 'widgets/report_export.dart';
import 'stock/supplier_returns_page.dart' show returnsOutputProvider;

/// A page that is planned but not built yet: says what it will hold and when.
class PlannedPage extends StatelessWidget {
  const PlannedPage({super.key, required this.page});
  final NavPage page;
  @override
  Widget build(BuildContext context) => PageFrame(
        title: page.title,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(page.holds, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, height: 1.5)),
              const SizedBox(height: 12),
              Text('Not built yet · ${page.phase}', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ]),
          ),
        ),
      );
}

class HeldSalesPage extends ConsumerWidget {
  const HeldSalesPage({super.key});

  /// "12 min", "3 h", "2 days": how long a sale has been waiting.
  static String waited(Duration d) => d.inMinutes < 60
      ? '${d.inMinutes < 1 ? 1 : d.inMinutes} min'
      : d.inHours < 48
          ? '${d.inHours} h'
          : '${d.inDays} days';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final held = ref.watch(salesProvider).held();
    final time = DateFormat('HH:mm');
    final now = ref.read(clockProvider)();
    return PageFrame(
      title: 'Drafts',
      child: held.isEmpty
          ? const EmptyState('No held sales. Alt+H on the till holds a sale; its slip code opens it at any till.',
              icon: Icons.pause_circle_outline)
          : ListView(children: [
              for (final h in held)
                Builder(builder: (context) {
                  final age = now.difference(h.at);
                  // A sale left more than four hours is probably forgotten: it shows in red.
                  final old = age > const Duration(hours: 4);
                  return Container(
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      SizedBox(
                        width: 110,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(time.format(h.at), style: TextStyle(fontSize: 16, color: Palette.quiet)),
                          Text('${waited(age)} ago',
                              style: TextStyle(fontSize: 14, color: old ? Palette.bad : Palette.quiet, fontWeight: old ? FontWeight.w600 : null)),
                        ]),
                      ),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(h.label, style: const TextStyle(fontSize: 17)),
                          Text(
                              '${h.cart.lines.length} item${h.cart.lines.length == 1 ? '' : 's'} · UGX ${shillings(h.cart.figures.total)}'
                              '${h.by.isEmpty ? '' : ' · held by ${h.by}'}',
                              style: TextStyle(fontSize: 14, color: Palette.quiet)),
                          Text('Slip ${h.slip}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 1)),
                        ]),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: Palette.bad),
                        onPressed: () async {
                          final ok = await showGlass<bool>(
                            context: context,
                            builder: (d) => AlertDialog(
                              title: const Text('Throw this held sale away?'),
                              content: Text('"${h.label}": nothing was sold, so no stock or money moves. The audit log keeps a line.'),
                              actions: [
                                TextButton(autofocus: true, onPressed: () => Navigator.pop(d, false), child: const Text('Keep it')),
                                FilledButton(
                                  style: FilledButton.styleFrom(backgroundColor: Palette.bad),
                                  onPressed: () => Navigator.pop(d, true),
                                  child: const Text('Throw it away'),
                                ),
                              ],
                            ),
                          );
                          if (ok != true) return;
                          try {
                            ref.read(salesProvider).discardHeld(h.id, ref.read(sessionProvider), now: ref.read(clockProvider)());
                            ref.read(dataVersionProvider.notifier).bump();
                          } on SaleRefused catch (e) {
                            if (context.mounted) notify(context, e.message, problem: true);
                          }
                        },
                        child: const Text('Throw away'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.receipt_outlined, size: 18),
                        label: const Text('Print slip'),
                        onPressed: () async {
                          final out = await ref.read(printJobsProvider).slip(h);
                          if (context.mounted) notify(context, out.message, problem: out.failed);
                        },
                      ),
                      const SizedBox(width: 8),
                      TillButton(
                        label: 'Take back to the till',
                        height: 42,
                        onPressed: () {
                          if (ref.read(cartProvider).isNotEmpty) {
                            notify(context, 'Finish or hold the sale on the till first', problem: true);
                            return;
                          }
                          ref.read(cartProvider.notifier).set(ref.read(salesProvider).resume(h.id));
                          ref.read(dataVersionProvider.notifier).bump();
                          ref.read(pageProvider.notifier).open('sell.till');
                        },
                      ),
                    ]),
                  );
                }),
            ]),
    );
  }
}

class SalesHistoryPage extends ConsumerStatefulWidget {
  const SalesHistoryPage({super.key});
  @override
  ConsumerState<SalesHistoryPage> createState() => _SalesHistoryPageState();
}

class _SalesHistoryPageState extends ConsumerState<SalesHistoryPage> {
  final _search = TextEditingController();
  final _medicine = TextEditingController();
  Period _period = recall('history.period', Period.today);
  String _query = '';
  String _med = '';
  String? _userId;
  String? _method;
  String _status = 'all';
  final _ticked = <String>{}; // sale ids ticked for Print receipts or Export, as in RxPOS

  /// Prints a copy of each sale's receipt, one after another; says how many printed. Sales made at another till print there.
  Future<void> _printReceipts(List<String> ids) async {
    final elsewhere = ref.read(databaseProvider).select('SELECT id FROM sale WHERE id IN (${List.filled(ids.length, '?').join(', ')})', ids);
    final here = {for (final r in elsewhere) r['id']! as String};
    final skipped = ids.length - here.length;
    ids = [for (final id in ids) if (here.contains(id)) id];
    if (ids.isEmpty) {
      notify(context, 'Sales made at another till are printed at that till.', problem: true);
      return;
    }
    var done = 0;
    String? problem;
    for (final id in ids) {
      final o = await ref.read(printJobsProvider).sale(id, copy: true);
      if (o.ok) {
        done++;
      } else {
        problem ??= o.message;
      }
    }
    final also = skipped == 0 ? '' : ' ${counted(skipped, 'sale')} from another till left out.';
    if (mounted) notify(context, problem == null ? '${counted(done, 'receipt')} printed.$also' : '$done printed. $problem$also', problem: problem != null);
  }

  @override
  void dispose() {
    _search.dispose();
    _medicine.dispose();
    super.dispose();
  }

  Future<void> _correct(SaleSummary s) async {
    final edits = SaleEdits(ref.read(databaseProvider));
    final no = edits.whyNot(s.id);
    if (no != null) {
      notify(context, '${s.number} cannot be corrected: $no.', problem: true);
      return;
    }
    if (ref.read(cartProvider).isNotEmpty) {
      notify(context, 'Finish or clear the sale on the till first.', problem: true);
      return;
    }
    final why = TextEditingController();
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => SaveDialog(
        title: 'Correct ${s.number}',
        saveLabel: 'Open it on the till',
        onSave: () => why.text.trim().length < 3 ? 'Say why it is being corrected' : null,
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('The sale opens on the till with its medicines, prices and client. Change what was wrong and take payment. '
              'The old sale is then taken back in full on a credit note and the corrected one saved in its place. '
              'Discounts are not carried over.',
              style: TextStyle(fontSize: 15, color: Palette.quiet)),
          const SizedBox(height: 12),
          Field('Why', why, required: true, autofocus: true, hint: 'For example: paid by mobile money, not cash'),
        ]),
      ),
    );
    final reason = why.text.trim();
    disposeLater(why.dispose);
    if (ok != true || !mounted) return;
    final today = dayOf(ref.read(clockProvider)());
    ref.read(cartProvider.notifier).set(edits.cartFor(s.id, today, reason));
    ref.read(pageProvider.notifier).open('sell.till');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final now = ref.read(clockProvider)();
    final everyone = session.can('sales_view');
    // Without the sales history permission, a seller sees their own receipts of today only.
    final (from, to) = everyone ? _period.range(now) : (dayOf(now), dayOf(now));
    final sales = ref.watch(salesProvider).find(
          from: from,
          to: to,
          query: _query,
          medicine: _med,
          userId: everyone ? _userId : session.userId,
          method: _method,
          status: _status,
          allTills: everyone && ref.watch(allTillsProvider),
        );
    final total = sales.fold(0, (a, s) => a + s.counts);
    void open(SaleSummary s) => s.elsewhere ? showOtherTillSale(context, s.id) : showSaleDetail(context, s.id);
    final time = DateFormat(from == to ? 'HH:mm' : 'd MMM HH:mm');
    final canEdit = session.can('sales_edit') && session.can('refund');
    Widget pickBox<T>(String hint, T value, List<(T, String)> options, ValueChanged<T> onChanged, {double width = 170}) => SizedBox(
          width: width,
          child: DropdownButton<T>(
            isExpanded: true,
            value: value,
            items: [for (final (v, l) in options) DropdownMenuItem<T>(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => onChanged(v as T)),
            hint: Text(hint),
          ),
        );

    return PageFrame(
      title: 'Sales History',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (everyone) ...[
          const TillsSwitch(),
          PdfButton(
            onPressed: () => exportReportPdf(context, ref,
                    title: 'Sales history',
                    subtitle: from == to ? dayShown(from) : '${dayShown(from)} to ${dayShown(to)}',
                    figures: [('Sales', '${sales.length}'), ('Total', 'UGX ${shillings(total)}')],
                    tables: [
                      ReportTable(
                        heading: 'Sales',
                        columns: const ['Sale', 'Time', 'Paid by', 'Customer', 'Served by', 'Status', 'UGX'],
                        right: const {6},
                        rows: [
                          for (final s in sales)
                            [s.number, time.format(s.at), s.methods, s.customer ?? 'Walk-in', s.userName, s.status, shillings(s.total)],
                        ],
                        totals: ['Counted', '', '', '', '', '', shillings(total)],
                      ),
                    ]),
          ),
          const SizedBox(width: 8),
          BusyButton(
            onPressed: () async {
              if (sales.isEmpty) {
                notify(context, 'No sales to save');
                return;
              }
              final path = await ref.read(returnsOutputProvider)('Sales $from to $to.csv', Sales.csv(sales));
              if (context.mounted) notify(context, 'Saved $path');
            },
            icon: Icons.download_outlined,
            label: 'CSV',
            busyLabel: 'Saving…',
          ),
        ] else
          Text('Your sales today', style: TextStyle(fontSize: 16, color: Palette.quiet)),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (everyone)
          Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('history.period', p))),
            pickBox<String?>('Everyone', _userId, [(null, 'Everyone'), for (final p in People(db).all()) (p.id, p.name)], (v) => _userId = v),
            pickBox<String?>('Any payment', _method, [(null, 'Any payment'), for (final m in PayMethod.values) (m.code, m.label)],
                (v) => _method = v),
            pickBox<String>('Any status', _status,
                const [('all', 'Any status'), ('kept', 'Sold'), ('returned', 'Returned'), ('voided', 'Voided'), ('corrected', 'Corrected')],
                (v) => _status = v, width: 140),
          ]),
        const SizedBox(height: 6),
        ToolRow(children: [
          SearchBox(
            controller: _search,
            hint: 'Sale number or customer',
            width: 300,
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(width: 12),
          SearchBox(
            controller: _medicine,
            hint: 'A medicine on the sale',
            width: 300,
            onChanged: (v) => setState(() => _med = v),
          ),
        ]),
        const SizedBox(height: 8),
        Expanded(
          child: RowList<SaleSummary>(
            cols: const [
              Col('', width: 44),
              Col('Sale', width: 140),
              Col('Time', width: 120),
              Col('Items', width: 70, right: true),
              Col('Paid by', flex: 2),
              Col('Status', width: 120),
              Col('Customer', flex: 2),
              Col('Served by', width: 130),
              Col('UGX', width: 120, right: true),
            ],
            rows: sales,
            emptyIcon: Icons.receipt_long_outlined,
            empty: 'No sales match',
            onTap: open,
            menu: (s) => [
              RowAction('Open', open, icon: Icons.open_in_new),
              if (!s.elsewhere) ...[
                RowAction('Print receipt', (s) => _printReceipts([s.id]), icon: Icons.print_outlined),
                if (session.can('refund')) RowAction('Return items', (s) => showReturnSheet(context, s.id), icon: Icons.undo),
                if (canEdit && !s.voided && !s.corrected && s.returned == 0) RowAction('Correct the sale', _correct, icon: Icons.edit_note),
              ],
            ],
            cells: (s) => [
              Checkbox(
                value: _ticked.contains(s.id),
                semanticLabel: 'Tick sale ${s.number}',
                onChanged: (v) => setState(() => v == true ? _ticked.add(s.id) : _ticked.remove(s.id)),
              ),
              cellText(s.number, style: strongCell),
              cellText(time.format(s.at)),
              cellText('${s.lines}', right: true),
              cellText(s.methods),
              s.status == 'Sold' ? cellText('Completed', style: quietCell) : Tag(s.status, colour: Palette.bad),
              s.customer == null ? cellText('Walk-in', style: quietCell) : RecordLink(s.customer!, onTap: () => openCustomerNamed(ref, s.customer!)),
              cellText(s.elsewhere ? '${s.userName} · another till' : s.userName),
              cellText(shillings(s.total),
                  right: true,
                  style: s.voided || s.corrected ? strongCell.copyWith(color: Palette.faint, decoration: TextDecoration.lineThrough) : strongCell),
            ],
          ),
        ),
        if (_ticked.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key('sales-bulk-bar'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: Palette.softBox(),
            child: Row(children: [
              Text('${counted(_ticked.length, 'sale')} ticked', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                  onPressed: () => _printReceipts([for (final x in sales) if (_ticked.contains(x.id)) x.id]),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Print receipts')),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final rows = [for (final x in sales) if (_ticked.contains(x.id)) x];
                  final path = await ref.read(returnsOutputProvider)('Sales ticked $from to $to.csv', Sales.csv(rows));
                  if (context.mounted) notify(context, 'Saved $path');
                },
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Export'),
              ),
              const Spacer(),
              TextButton(onPressed: () => setState(_ticked.clear), child: const Text('Clear')),
            ]),
          ),
        ],
        const Divider(height: 18),
        Row(children: [
          Expanded(
            child: Text('Click a sale to see it, print a copy or take items back. The total leaves out voided and corrected sales '
                'and money given back.',
                style: TextStyle(color: Palette.quiet)),
          ),
          Text('${counted(sales.length, 'sale')} · UGX ${shillings(total)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }
}
