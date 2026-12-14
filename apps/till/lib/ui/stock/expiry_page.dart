import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/device_prefs.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import 'adjust_dialog.dart';
import 'expiry_calendar.dart';
import 'recall_dialog.dart';
import 'expiry_timeline.dart';
import '../widgets/glass.dart';
import 'medicines_page.dart' show medicineToOpenProvider;
import 'supplier_returns_page.dart' show batchToReturnProvider;
import '../widgets/common.dart';

/// Stock > Expiry and adjustments: what expires soon, taking expired stock off in one step, and every adjustment made.
class ExpiryPage extends ConsumerStatefulWidget {
  const ExpiryPage({super.key});
  @override
  ConsumerState<ExpiryPage> createState() => _ExpiryPageState();
}

class _ExpiryPageState extends ConsumerState<ExpiryPage> {
  int _months = 3; // 0: already expired
  bool _history = false;
  String? _view; // list, calendar or timeline; remembered on this computer

  Future<void> _writeOff(List<ExpiryRow> expired) async {
    final value = expired.fold(0, (a, r) => a + r.value);
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Take expired stock off?'),
        content: Text('${expired.length} expired batches, worth UGX ${shillings(value)} at cost, come off the stock in one adjustment. '
            'Take them off the shelf too, and keep them aside for disposal.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Take them off')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final number = StockControl(ref.read(databaseProvider)).writeOffExpired(ref.read(sessionProvider), now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      if (mounted) notify(context, number == null ? 'Nothing has expired' : 'Taken off on $number');
    } on StockRefused catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final control = StockControl(ref.watch(databaseProvider));
    final now = ref.watch(clockProvider)();
    final today = dayOf(now);
    final yesterday = dayOf(now.subtract(const Duration(days: 1)));
    final until = _months == 0 ? yesterday : dayOf(DateTime(now.year, now.month + _months, now.day));
    final rows = control.expiring(until);
    final expired = control.expiring(yesterday);
    final canEdit = ref.watch(sessionProvider).can('stock_edit');
    final canReturn = (ref.watch(sessionProvider).can('receive') || ref.watch(sessionProvider).can('count')) &&
        !ref.watch(sessionProvider).modulesOff.contains('stock.returns');
    final month = dayFormat();
    final db = ref.watch(databaseProvider);
    final view = _view ??= switch (devicePref(db, 'expiry_view')) { 'calendar' => 'calendar', 'timeline' => 'timeline', _ => 'list' };
    final calendar = view == 'calendar';
    final timeline = view == 'timeline';
    void setView(String v) {
      setDevicePref(db, 'expiry_view', v);
      setState(() => _view = v);
    }
    void openMedicine(ExpiryRow r) {
      ref.read(medicineToOpenProvider.notifier).set(r.productId);
      ref.read(pageProvider.notifier).open('stock.medicines');
    }

    return PageFrame(
      title: 'Expiry and adjustments',
      trailing: Row(children: [
        OutlinedButton.icon(
            onPressed: () => findBatchToRecall(context, ref), icon: const Icon(Icons.campaign_outlined), label: const Text('Batch recall')),
        const SizedBox(width: 10),
        Segments(child: SegmentedButton<bool>(
          segments: const [ButtonSegment(value: false, label: Text('Expiring')), ButtonSegment(value: true, label: Text('Adjustments made'))],
          selected: {_history},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _history = s.first),
        )),
        if (!_history) ...[
          const SizedBox(width: 8),
          PdfButton(
            onPressed: () => exportReportPdf(context, ref,
                title: _months == 0 ? 'Expired stock' : 'Stock expiring',
                subtitle: _months == 0 ? 'Expired before ${dayShown(today)}' : '${dayShown(today)} to ${dayShown(until)}',
                figures: [('Batches', '${rows.length}'), ('Worth at cost', 'UGX ${shillings(rows.fold(0, (a, r) => a + r.value))}')],
                tables: [
                  ReportTable(
                    heading: 'Batches',
                    columns: const ['Medicine', 'Shelf', 'Batch', 'Expires', 'Left', 'Worth at cost'],
                    right: const {4, 5},
                    rows: [for (final r in rows) [r.name, r.shelf, r.batchNo, month.format(DateTime.parse(r.expiry)), units(r.qty, r.unit), shillings(r.value)]],
                    totals: ['Total', '', '', '', '', shillings(rows.fold(0, (a, r) => a + r.value))],
                  ),
                ]),
          ),
        ],
      ]),
      child: _history
          ? _Adjustments(rows: control.adjustments())
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ToolRow(children: [
                Segments(child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'list', icon: Icon(Icons.view_list_outlined, semanticLabel: 'List'), tooltip: 'List'),
                    ButtonSegment(value: 'calendar', icon: Icon(Icons.calendar_month_outlined, semanticLabel: 'Calendar'), tooltip: 'Calendar'),
                    ButtonSegment(value: 'timeline', icon: Icon(Icons.bar_chart, semanticLabel: 'Timeline'), tooltip: 'Timeline: value expiring each month'),
                  ],
                  selected: {view},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setView(s.first),
                )),
                const SizedBox(width: 12),
                if (view == 'list')
                Segments(child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Expired')),
                    ButtonSegment(value: 1, label: Text('1 month')),
                    ButtonSegment(value: 3, label: Text('3 months')),
                    ButtonSegment(value: 6, label: Text('6 months')),
                    ButtonSegment(value: 12, label: Text('12 months')),
                  ],
                  selected: {_months},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _months = s.first),
                )),
                const Spacer(),
                if (canEdit)
                  FilledButton.tonal(
                    onPressed: expired.isEmpty ? null : () => _writeOff(expired),
                    child: Text(expired.isEmpty ? 'Nothing expired' : 'Take ${expired.length} expired off'),
                  ),
              ]),
              const SizedBox(height: 12),
              if (view == 'list')
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('${counted(rows.length, 'batch', 'batches')} · UGX ${shillings(rows.fold(0, (a, r) => a + r.value))} at cost',
                      style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
                ),
              if (calendar)
                Expanded(
                  child: ExpiryCalendar(
                    rows: control.expiring('9999-12-31'),
                    today: now,
                    warnDays: ref.watch(settingsProvider).expiryWarnDays,
                    onPick: openMedicine,
                  ),
                )
              else if (timeline)
                Expanded(
                  child: ExpiryTimeline(
                    rows: control.expiring('9999-12-31'),
                    today: now,
                    warnDays: ref.watch(settingsProvider).expiryWarnDays,
                    onPick: openMedicine,
                  ),
                )
              else
              Expanded(
                child: RowList<ExpiryRow>(
                  cols: const [Col('Medicine', flex: 3), Col('Shelf', width: 80), Col('Batch', width: 100), Col('Expires', width: 175),
                    Col('Left', width: 90, right: true), Col('Worth at cost', width: 130, right: true), Col('', width: 190, right: true)],
                  rows: rows,
                  emptyIcon: Icons.event_available,
                  empty: _months == 0 ? 'Nothing on the shelves has expired' : 'Nothing expires in that time',
                  cells: (r) {
                    final gone = r.expiry.compareTo(today) < 0;
                    final days = DateTime.parse(r.expiry).difference(DateTime.parse(today)).inDays;
                    return [
                      cellText(r.name, style: strongCell),
                      cellText(r.shelf),
                      cellText(r.batchNo.isEmpty ? '–' : r.batchNo),
                      Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        cellText(month.format(DateTime.parse(r.expiry)), style: TextStyle(fontSize: 15.5, color: gone ? Palette.bad : Palette.ink)),
                        cellText(switch (days) { < -1 => 'expired ${-days} days ago', -1 => 'expired yesterday', 0 => 'expires today', 1 => 'tomorrow', _ => 'in $days days' }, style: quietCell),
                      ]),
                      cellText(units(r.qty, r.unit), right: true),
                      cellText(shillings(r.value), right: true),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (canReturn)
                          TextButton(
                            onPressed: () {
                              ref.read(batchToReturnProvider.notifier).set(r.batchId);
                              ref.read(pageProvider.notifier).open('stock.returns');
                            },
                            child: const Text('Return'),
                          ),
                        if (ref.watch(sessionProvider).can('stock_adjust')) TextButton(onPressed: () => showAdjust(context, ref, r.productId), child: const Text('Adjust')),
                      ]),
                    ];
                  },
                ),
              ),
            ]),
    );
  }
}

class _Adjustments extends StatelessWidget {
  const _Adjustments({required this.rows});
  final List<(String, DateTime, String, String, String, int, int)> rows;
  @override
  Widget build(BuildContext context) {
    final date = DateFormat('d MMM yyyy, HH:mm');
    return RowList<(String, DateTime, String, String, String, int, int)>(
      cols: const [Col('Adjustment', width: 150), Col('When', width: 170), Col('Reason', width: 170), Col('Note', flex: 2),
        Col('By', width: 120), Col('Batches', width: 80, right: true), Col('At cost', width: 120, right: true)],
      rows: rows,
      emptyIcon: Icons.tune,
      empty: 'No adjustments yet',
      cells: (a) => [
        cellText(a.$1, style: strongCell),
        cellText(date.format(a.$2)),
        cellText(a.$3),
        cellText(a.$4, style: quietCell),
        cellText(a.$5),
        cellText('${a.$6}', right: true),
        cellText(a.$7 < 0 ? '-${shillings(-a.$7)}' : '+${shillings(a.$7)}', right: true,
            style: TextStyle(fontSize: 15.5, color: a.$7 < 0 ? Palette.bad : Palette.good)),
      ],
    );
  }
}
