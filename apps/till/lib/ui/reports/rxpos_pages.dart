import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../core/money.dart' show shillings;
import '../../data/rxpos_records.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/table.dart';

/// Settings > Cloud & Backups > Everything in the cloud: each kind of record the pharmacy's cloud holds, how many, and
/// each record with all its fields. Nothing here can be changed: it is what the cloud holds.
class RxposEverything extends ConsumerStatefulWidget {
  const RxposEverything({super.key});
  @override
  ConsumerState<RxposEverything> createState() => _RxposEverythingState();
}

class _RxposEverythingState extends ConsumerState<RxposEverything> {
  String? _kind;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final records = RxposRecords(ref.watch(databaseProvider));
    final kinds = records.kinds();
    final kind = kinds.where((k) => k.t == _kind).firstOrNull ?? kinds.firstOrNull;
    final items = kind == null ? const <RxposItem>[] : records.items(kind.t, query: _search.text);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 330,
        child: RowList<RxposKind>(
          key: const Key('rxpos-kinds'),
          cols: const [Col('Kind', flex: 3), Col('Kept', width: 80, right: true)],
          rows: kinds,
          sortable: false,
          empty: 'Nothing from the cloud yet',
          emptyIcon: Icons.cloud_outlined,
          selected: (k) => k.t == kind?.t,
          onTap: (k) => setState(() {
            _kind = k.t;
            _search.clear();
          }),
          cells: (k) => [
            Row(children: [
              SizedBox(width: 22, child: k.usedHere ? Icon(Icons.check, size: 16, color: Palette.good) : null),
              Expanded(child: cellText(k.label, style: k.t == kind?.t ? strongCell : cellStyle)),
            ]),
            cellText('${k.count}', right: true),
          ],
        ),
      ),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (kind != null) ...[
            Row(children: [
              Expanded(
                child: Text(
                    '${kind.label}: ${kind.count} kept${kind.deleted > 0 ? ', ${kind.deleted} deleted' : ''}'
                    '${kind.usedHere ? ' · also on its own page' : ''}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              SearchBox(controller: _search, hint: 'Search ${kind.label.toLowerCase()}', width: 260, onChanged: (_) => setState(() {})),
            ]),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: RowList<RxposItem>(
              key: ValueKey('rxpos-items-${kind?.t}'),
              cols: const [Col('Record', flex: 3), Col('Details', flex: 3), Col('When', width: 190), Col('Amount', width: 130, right: true)],
              rows: items,
              empty: kind == null ? 'Nothing from the cloud yet' : 'None found',
              emptyIcon: Icons.cloud_outlined,
              onTap: (i) => _showRecord(context, i, kind?.label ?? i.t),
              cells: (i) => [
                cellText(i.title, style: strongCell),
                cellText(i.detail, style: quietCell),
                cellText('${dayShown(dayOf(i.when))} ${_hm(i.when)}'),
                cellText(i.amount == null ? '' : shillings(i.amount!), right: true),
              ],
            ),
          ),
          if (items.length >= 500) Padding(padding: const EdgeInsets.only(top: 6), child: Text('The newest 500 are shown: search to find others.', style: quietCell)),
          const SizedBox(height: 6),
          Text('Ticked kinds also have their own page here; the rest are kept as the cloud sent them.', style: quietCell),
        ]),
      ),
    ]);
  }
}

/// Opens Everything in the cloud over the page.
void showRxposEverything(BuildContext context) => showGlass<void>(
      context: context,
      builder: (c) => Dialog(
        child: SizedBox(
          width: 1180,
          height: 720,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(child: Text('Everything in the cloud', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600))),
                IconButton(key: const Key('rxpos-everything-close'), tooltip: 'Close', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
              ]),
              const SizedBox(height: 12),
              const Expanded(child: RxposEverything()),
            ]),
          ),
        ),
      ),
    );

void _showRecord(BuildContext context, RxposItem i, String kind) {
  final text = const JsonEncoder.withIndent('  ').convert(i.rec);
  showGlass<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('$kind: ${i.title}'),
      content: SizedBox(
        width: 620,
        height: 460,
        child: SingleChildScrollView(
          child: SelectableText(
            '${i.deleted ? 'Deleted\n\n' : ''}$text',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
    ),
  );
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
