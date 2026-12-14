import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/recall.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/report_export.dart';
import '../widgets/table.dart';
import 'supplier_returns_page.dart' show returnsOutputProvider;

/// A batch to recall: what is left on the shelf, who has the rest, and every movement, ready to print or save.
Future<void> showRecall(BuildContext context, WidgetRef ref, String batchId) async {
  final r = Recalls(ref.read(databaseProvider)).of(batchId);
  if (r == null) return;
  final date = DateFormat('d MMM yy HH:mm');
  final title = 'Batch recall: ${r.medicine}, batch ${r.batchNo.isEmpty ? '(no number)' : r.batchNo}';
  final expiry = r.expiry == null ? 'no expiry' : 'expires ${DateFormat('MMM yyyy').format(DateTime.parse(r.expiry!))}';
  final holders = r.holders;
  await showGlass<void>(
    context: context,
    builder: (c) => Dialog(
      child: SizedBox(
        width: 900,
        height: 640,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
              PdfButton(
                onPressed: () => exportReportPdf(context, ref,
                    title: title,
                    subtitle: expiry,
                    figures: [
                      ('Received', units(r.received, r.unit)),
                      ('Sold', units(r.sold, r.unit)),
                      ('Brought back', units(r.broughtBack, r.unit)),
                      ('On the shelf', units(r.left, r.unit)),
                    ],
                    tables: [
                      ReportTable(
                        heading: 'Clients and patients who have some',
                        columns: const ['Who', 'Phone or ID', 'How many'],
                        right: const {2},
                        rows: [for (final h in holders) [h.$1, h.$2, '${h.$3}']],
                      ),
                      ReportTable(
                        heading: 'Every movement',
                        columns: const ['When', 'What', 'Document', 'In', 'Out', 'Who'],
                        right: const {3, 4},
                        rows: [
                          for (final l in r.lines)
                            [date.format(l.at), l.kindLabel, l.document, l.qty > 0 ? '${l.qty}' : '', l.qty < 0 ? '${-l.qty}' : '', l.who],
                        ],
                      ),
                    ]),
              ),
              const SizedBox(width: 8),
              BusyButton(
                onPressed: () async {
                  final path = await ref.read(returnsOutputProvider)('Recall ${r.medicine} ${r.batchNo}.csv', r.csv());
                  if (context.mounted) notify(context, 'Saved $path');
                },
                icon: Icons.download_outlined,
                label: 'CSV',
                busyLabel: 'Saving…',
              ),
              IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 4),
            Text(expiry, style: quietCell),
            const SizedBox(height: 14),
            FigureRow([
              Figure('Received', '${r.received}', note: r.unit),
              Figure('Sold', '${r.sold}', note: r.unit),
              Figure('Brought back', '${r.broughtBack}', note: r.unit),
              Figure('On the shelf', '${r.left}', note: r.left > 0 ? 'take it off the shelf' : r.unit, tone: r.left > 0 ? Palette.bad : null),
            ]),
            const SizedBox(height: 14),
            Text(
                holders.isEmpty
                    ? 'No client has any of this batch.'
                    : '${counted(holders.length, 'client or patient has', 'clients or patients have')} some: '
                        '${holders.map((h) => '${h.$1}${h.$2.isEmpty ? '' : ' (${h.$2})'} ${h.$3}').join(', ')}.',
                style: TextStyle(fontSize: 15, color: holders.isEmpty ? Palette.quiet : Palette.ink)),
            const SizedBox(height: 12),
            Expanded(
              child: RowList<RecallLine>(
                cols: const [Col('When', width: 130), Col('What', width: 140), Col('Document', width: 130), Col('In', width: 60, right: true),
                  Col('Out', width: 60, right: true), Col('Who', flex: 2), Col('Phone or ID', flex: 1)],
                rows: r.lines,
                emptyIcon: Icons.inventory_2_outlined,
                empty: 'Nothing moved on this batch',
                cells: (l) => [
                  cellText(date.format(l.at)),
                  cellText(l.kindLabel),
                  cellText(l.document, style: strongCell),
                  cellText(l.qty > 0 ? '${l.qty}' : '', right: true),
                  cellText(l.qty < 0 ? '${-l.qty}' : '', right: true),
                  cellText(l.who),
                  cellText(l.phone, style: quietCell),
                ],
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

/// Finds a batch by its number, then shows its recall.
Future<void> findBatchToRecall(BuildContext context, WidgetRef ref) async {
  final typed = TextEditingController();
  final recalls = Recalls(ref.read(databaseProvider));
  final picked = await showGlass<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final found = recalls.find(typed.text);
        return AlertDialog(
          title: const Text('Batch recall'),
          content: SizedBox(
            width: 560,
            height: 380,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Type the batch number from the recall notice.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
              const SizedBox(height: 10),
              SearchBox(controller: typed, hint: 'Batch number', autofocus: true, onChanged: (_) => set(() {})),
              const SizedBox(height: 10),
              Expanded(
                child: typed.text.trim().isEmpty
                    ? const SizedBox()
                    : found.isEmpty
                        ? Text('No batch with that number', style: quietCell)
                        : ListView(children: [
                            for (final b in found)
                              ListTile(
                                dense: true,
                                title: Text('${b.$2} · batch ${b.$3}', style: const TextStyle(fontSize: 15.5)),
                                subtitle: Text('${b.$4 == null ? 'No expiry' : 'Expires ${b.$4}'} · ${b.$5} left'),
                                onTap: () => Navigator.pop(c, b.$1),
                              ),
                          ]),
              ),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        );
      },
    ),
  );
  disposeLater(typed.dispose);
  if (picked != null && context.mounted) await showRecall(context, ref, picked);
}
