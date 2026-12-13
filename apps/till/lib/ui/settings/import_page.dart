import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/import_rxpos.dart';
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/import_stage.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Opens the file chooser for a RxPOS backup. Replaced in tests.
final backupPickerProvider = Provider<Future<PickedBackup?> Function()>((ref) => () async {
      final f = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'RxPOS backup', extensions: ['json']),
      ]);
      if (f == null) return null;
      return PickedBackup.fromBytes(f.name, await f.readAsBytes());
    });

/// Settings > Bring over from RxPOS: medicines with their packs and prices, stock by batch, customers and suppliers
/// with what they owe, staff, the receipt details and past sales, from a backup downloaded in today's RxPOS.
/// RxPOS itself is only read. The new database is built beside this till's own and swapped in when RxPos Pro next
/// opens, so the owner checks everything first and today's data is kept to go back to.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});
  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  PickedBackup? backup;
  ImportPreview? preview;
  String? branch;
  bool busy = false;
  String? message;
  bool messageOk = true;
  bool staged = false;

  Future<void> _choose() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final b = await ref.read(backupPickerProvider)();
      if (!mounted) return;
      if (b == null) {
        setState(() => busy = false);
        return;
      }
      final p = RxposImport.preview(b.data);
      setState(() {
        backup = b;
        preview = p;
        branch = p.branch;
        staged = false;
        busy = false;
      });
    } on ImportRefused catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        message = e.message;
        messageOk = false;
      });
    }
  }

  void _pickBranch(String id) {
    final b = backup;
    if (b == null) return;
    setState(() {
      branch = id;
      preview = RxposImport.preview(b.data, branch: id);
    });
  }

  Future<void> _bring() async {
    final b = backup;
    final p = preview;
    final path = ref.read(databasePathProvider);
    if (b == null || p == null) return;
    if (path == null) {
      setState(() {
        message = 'This copy of RxPos Pro has no database file to replace';
        messageOk = false;
      });
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Bring this data over?'),
        content: SizedBox(
          width: 460,
          child: Text(
              'RxPos Pro will start fresh with ${p.medicines} medicines, ${p.customers} customers and ${p.suppliers} suppliers '
              'from ${p.pharmacy.isEmpty ? 'RxPOS' : p.pharmacy}, plus this till\'s own staff and settings. '
              'The sample medicines and sales go. Today\'s database is kept beside the new one, so this can be undone.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bring it over')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => busy = true);
    await Future<void>.delayed(const Duration(milliseconds: 30)); // let the spinner draw before the work starts
    try {
      stageRxposImport(
        current: ref.read(databaseProvider),
        dbPath: path,
        backup: b,
        session: ref.read(sessionProvider),
        branch: branch,
        now: ref.read(clockProvider)(),
      );
      if (!mounted) return;
      setState(() {
        busy = false;
        staged = true;
        message = 'Ready. Close RxPos Pro and open it again to start with the data from RxPOS.';
        messageOk = true;
      });
    } on ImportRefused catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        message = e.message;
        messageOk = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final blocked = RxposImport.blockedOn(db);
    final done = db.select('SELECT at, source, summary FROM import_run ORDER BY at DESC LIMIT 1');
    final p = preview;
    final day = DateFormat('d MMM y');
    final at = DateFormat('d MMM y, HH:mm');

    return PageFrame(
      title: 'Bring over from RxPOS',
      trailing: FilledButton.tonalIcon(
        onPressed: busy || blocked != null ? null : _choose,
        icon: const Icon(Icons.file_open_outlined),
        label: Text(p == null ? 'Choose the backup file' : 'Choose another file'),
      ),
      child: ListView(children: [
        const Text(
            'Bring medicines with their packs and prices, stock by batch and expiry, customers and suppliers with what they owe, '
            'staff, receipt details and past sales over from today\'s RxPOS. RxPOS itself is only read, never changed.',
            style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
        const SizedBox(height: 16),
        if (done.isNotEmpty)
          _Note(
            colour: Palette.good,
            wash: Palette.goodSoft,
            text: 'Data came over from RxPOS on ${at.format(DateTime.fromMillisecondsSinceEpoch(done.first['at']! as int))}, '
                'from ${done.first['source']}.',
          ),
        if (blocked != null) _Note(colour: Palette.bad, wash: Palette.badSoft, text: blocked),
        if (p == null && blocked == null) ...[
          const _Step(1, 'In today\'s RxPOS, open Settings, then Data and backup, and choose Download a backup.'),
          const _Step(2, 'Choose that file here. It is named like rxpos-backup-2026-12-13.json.'),
          const _Step(3, 'Check what will come over, then bring it over. RxPos Pro starts with it when you open it again.'),
        ],
        if (p != null) ...[
          Row(children: [
            Expanded(
              child: Text(p.pharmacy.isEmpty ? backup!.name : '${p.pharmacy} · ${backup!.name}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            if (p.branches.length > 1) ...[
              const Text('Branch', style: TextStyle(fontSize: 15, color: Palette.quiet)),
              const SizedBox(width: 10),
              DropdownButton<String>(
                value: branch,
                items: [for (final (id, name) in p.branches) DropdownMenuItem(value: id, child: Text(name))],
                onChanged: busy || staged ? null : (v) => v == null ? null : _pickBranch(v),
              ),
            ],
          ]),
          const SizedBox(height: 14),
          FigureRow([
            Figure('Medicines', '${p.medicines}', note: p.packs == 0 ? 'sold one at a time' : '${p.packs} packs'),
            Figure('Stock at cost', 'UGX ${shillings(p.stockValue)}', note: '${p.batches} batches, ${p.units} units'),
            Figure('Customers', '${p.customers}',
                note: p.customersOwing == 0 ? 'nobody owes' : '${p.customersOwing} owe UGX ${shillings(p.customersOwe)}'),
          ]),
          const SizedBox(height: 14),
          FigureRow([
            Figure('Suppliers', '${p.suppliers}',
                note: p.suppliersOwed == 0 ? 'nothing owed' : 'owed UGX ${shillings(p.oweSuppliers)} by ${p.suppliersOwed}'),
            Figure('Staff', '${p.people}', note: 'new staff choose a PIN'),
            Figure('Past sales', '${p.oldSales}',
                note: p.firstSale == null ? 'none' : '${day.format(DateTime.parse(p.firstSale!))} to ${day.format(DateTime.parse(p.lastSale!))}'),
          ]),
          const SizedBox(height: 18),
          if (p.warnings.isNotEmpty) ...[
            const Text('Worth knowing', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            for (final w in p.warnings)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.info_outline, size: 18, color: Palette.amber)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(w, style: const TextStyle(fontSize: 15))),
                ]),
              ),
            const SizedBox(height: 18),
          ],
          Row(children: [
            FilledButton.icon(
              onPressed: busy || staged || blocked != null ? null : _bring,
              icon: const Icon(Icons.download_done_outlined),
              label: const Text('Bring it over'),
            ),
            const SizedBox(width: 16),
            if (busy) const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
            if (!busy && message != null)
              Expanded(child: Text(message!, style: TextStyle(fontSize: 15.5, color: messageOk ? Palette.good : Palette.bad))),
          ]),
        ],
        if (p == null && message != null) ...[
          const SizedBox(height: 10),
          Text(message!, style: TextStyle(fontSize: 15.5, color: messageOk ? Palette.good : Palette.bad)),
        ],
      ]),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.n, this.text);
  final int n;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Palette.accentWash, shape: BoxShape.circle),
            child: Text('$n', style: const TextStyle(fontWeight: FontWeight.w600, color: Palette.accent)),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
        ]),
      );
}

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.colour, required this.wash});
  final String text;
  final Color colour;
  final Color wash;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(color: wash, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(fontSize: 15.5, color: colour)),
      );
}
