import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/invoice_read.dart';
import '../../scan/invoice_pages.dart';
import '../../state/app_state.dart';
import '../../sync/rxpos_link.dart' show RxposAccount;
import '../theme.dart';
import '../widgets/camera_scan.dart';

/// Chooses the photos or PDFs of an invoice. Tests swap it for one that gives files.
final invoiceFilesProvider = Provider<Future<List<InvoiceFile>> Function()>((ref) => () async {
      final files = await openFiles(acceptedTypeGroups: const [
        XTypeGroup(label: 'Invoice (photo or PDF)', extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'pdf']),
      ]);
      return [for (final f in files) (name: f.name, bytes: await f.readAsBytes())];
    });

/// What an Add Stock line read off an invoice carries: the words on the invoice, what to check, and the other
/// medicines it could be.
class InvoiceNote {
  InvoiceNote({required this.name, this.page = 1, this.unclear = false, Set<String>? check, this.note = '', this.suggest = const [],
      this.checked = false})
      : check = check ?? {};
  final String name;
  final int page;
  final bool unclear;
  final Set<String> check;
  final String note;
  final List<({String id, String name})> suggest;
  bool checked; // the person compared the line with the invoice

  bool get toCheck => !checked && (unclear || check.isNotEmpty);

  factory InvoiceNote.of(InvoiceLine l) => InvoiceNote(
        name: l.read.name,
        page: l.read.page,
        unclear: l.read.unclear,
        check: {...l.check},
        note: l.note,
        suggest: [for (final r in l.suggest) (id: r.item.id, name: r.item.name)],
      );

  /// What to check, in words: "check batch and expiry".
  String get checkText {
    final c = [for (final w in check) w == 'qty' ? 'quantity' : w == 'unitCost' || w == 'cost' ? 'cost' : w];
    if (unclear && !c.contains('name')) c.insert(0, 'name');
    if (c.isEmpty) return '';
    return 'check ${c.length == 1 ? c.first : '${c.sublist(0, c.length - 1).join(', ')} and ${c.last}'}';
  }

  Map<String, Object?> toJson() => {
        'name': name, 'page': page, 'unclear': unclear, 'check': check.toList(), 'note': note, 'checked': checked,
        'suggest': [for (final s in suggest) {'id': s.id, 'name': s.name}],
      };

  factory InvoiceNote.fromJson(Map<String, Object?> j) => InvoiceNote(
        name: '${j['name'] ?? ''}',
        page: (j['page'] as int?) ?? 1,
        unclear: j['unclear'] == true,
        check: {for (final c in (j['check'] as List?) ?? const []) '$c'},
        note: '${j['note'] ?? ''}',
        checked: j['checked'] == true,
        suggest: [
          for (final s in (j['suggest'] as List?) ?? const [])
            if (s is Map) (id: '${s['id']}', name: '${s['name']}'),
        ],
      );
}

/// "Read an invoice": a photo or PDF of the supplier's invoice, read by the pharmacy cloud. Only with the till linked
/// to the cloud, where the reading is done.
class ReadInvoiceButton extends ConsumerWidget {
  const ReadInvoiceButton({super.key, required this.onFiles, this.busy});
  final ValueChanged<List<InvoiceFile>> onFiles;
  final String? busy; // what is happening while it reads

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (busy != null) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: 10),
        Text(busy!, key: const Key('invoice-reading'), style: TextStyle(fontSize: 15, color: Palette.quiet)),
      ]);
    }
    final linked = RxposAccount.read(ref.watch(databaseProvider)).ready;
    final camera = ref.watch(cameraScanOnProvider);
    final look = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(border: Border.all(color: linked ? Palette.accent : Palette.line), borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.document_scanner_outlined, size: 19, color: linked ? Palette.accent : Palette.quiet),
        const SizedBox(width: 8),
        Text('Read an invoice', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: linked ? Palette.accent : Palette.quiet)),
      ]),
    );
    return PopupMenuButton<String>(
      key: const Key('read-invoice'),
      enabled: linked,
      tooltip: linked
          ? 'A photo or PDF of the supplier\'s invoice: its lines are read and matched to your medicines, for you to check'
          : 'Link this till to the cloud (Settings, Cloud & Backups) to read invoices: they are read there',
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'files', child: Text('Choose photos or a PDF')),
        if (camera) const PopupMenuItem(value: 'photo', child: Text('Photograph the invoice')),
      ],
      onSelected: (v) async {
        if (v == 'photo') {
          final bytes = await ref.read(cameraPhotoProvider)(context);
          if (bytes != null) onFiles([(name: 'photo.jpg', bytes: bytes)]);
          return;
        }
        final files = await ref.read(invoiceFilesProvider)();
        if (files.isNotEmpty) onFiles(files);
      },
      child: look,
    );
  }
}

/// Above the lines once an invoice was read: where they came from and what to do.
class InvoiceBanner extends StatelessWidget {
  const InvoiceBanner({super.key, required this.reading, required this.toCheck, required this.lines, required this.onClose});
  final InvoiceReading reading;
  final int toCheck, lines;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final off = !reading.totalMatches;
    return Container(
      key: const Key('invoice-banner'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: Palette.accent.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Palette.accent.withValues(alpha: 0.3))),
      child: Row(children: [
        Icon(Icons.document_scanner_outlined, color: Palette.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(
                text: 'Filled from the invoice${reading.invoiceNo.isEmpty ? '' : ' no. ${reading.invoiceNo}'}: check every line before saving',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            TextSpan(text: reading.readings > 1 ? ' · read twice and cross-checked' : ' · read once'),
            if (toCheck > 0) TextSpan(text: ' · ${counted(toCheck, 'line')} to check (marked)', style: TextStyle(color: Palette.amber, fontWeight: FontWeight.w600)),
            if (off)
              TextSpan(
                  text: ' · the lines read add up to ${shillings(reading.linesTotal)}, the invoice says ${shillings(reading.total)}',
                  style: TextStyle(color: Palette.bad)),
          ]), style: const TextStyle(fontSize: 15)),
        ),
        IconButton(tooltip: 'Hide', onPressed: onClose, icon: const Icon(Icons.close, size: 18)),
      ]),
    );
  }
}

/// Lines read off the invoice that are not matched to a medicine yet: the medicines each could be, or find it.
class UnmatchedLines extends StatelessWidget {
  const UnmatchedLines({super.key, required this.lines, required this.onPick, required this.onFind, required this.onLeave});
  final List<InvoiceLine> lines;
  final void Function(InvoiceLine line, String productId) onPick;
  final ValueChanged<InvoiceLine> onFind;
  final ValueChanged<InvoiceLine> onLeave;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('unmatched-lines'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: Palette.amber.withValues(alpha: 0.6))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Not matched to a medicine yet (${lines.length}): pick each one, or leave it out',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: Palette.amber)),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 190),
          child: ListView(shrinkWrap: true, children: [
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${l.read.page > 1 ? 'p.${l.read.page} ' : ''}${l.read.name}', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                  Text(
                      '${l.packs} × ${l.total > 0 ? shillings(l.total) : 'no cost read'}'
                      '${l.batch.isEmpty ? '' : ' · batch ${l.batch}'}${l.expiry.isEmpty ? '' : ' · expires ${l.expiry}'}',
                      style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                  if (l.suggest.isNotEmpty) Text('Is it:', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                  for (final s in l.suggest)
                    Tooltip(
                      message: s.why,
                      child: ActionChip(key: ValueKey('suggest-${s.item.id}'), label: Text(s.item.name), onPressed: () => onPick(l, s.item.id)),
                    ),
                  TextButton.icon(onPressed: () => onFind(l), icon: const Icon(Icons.search, size: 18), label: const Text('Find the medicine')),
                  TextButton(onPressed: () => onLeave(l), child: const Text('Leave out')),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}
