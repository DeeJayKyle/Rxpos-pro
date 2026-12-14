import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/labels.dart';
import '../../data/stock.dart';
import '../../print/labels_pdf.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/medicine_finder.dart';
import 'label_face.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Saves the labels PDF and opens it in the PC's PDF viewer, which prints it. Returns where it was saved.
final labelsOutputProvider = Provider<Future<String> Function(Uint8List pdf, DateTime at)>((ref) => (pdf, at) async {
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}RxPos Pro labels');
      await dir.create(recursive: true);
      final stamp = '${dayOf(at)}-${at.hour.toString().padLeft(2, '0')}${at.minute.toString().padLeft(2, '0')}${at.second.toString().padLeft(2, '0')}';
      final file = File('${dir.path}${Platform.pathSeparator}labels-$stamp.pdf');
      await file.writeAsBytes(pdf, flush: true);
      await launchUrl(Uri.file(file.path));
      return file.path;
    });

/// Medicines picked elsewhere (the medicines page) to start the labels page with.
class LabelsToPrint extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void set(List<String> ids) => state = ids;
}

final labelsToPrintProvider = NotifierProvider<LabelsToPrint, List<String>>(LabelsToPrint.new);

/// Stock > Shelf labels: pick medicines and copies, choose the label size and what shows, and make a PDF to print.
class LabelsPage extends ConsumerStatefulWidget {
  const LabelsPage({super.key});
  @override
  ConsumerState<LabelsPage> createState() => _LabelsPageState();
}

class _LabelsPageState extends ConsumerState<LabelsPage> {
  final _items = <String, int>{}; // medicine id -> copies, in the order picked
  late var _options = LabelOptions(
    size: LabelSize.values.asNameMap()[ref.read(databaseProvider).setting('labels.size')] ?? LabelSize.medium,
    layout: LabelLayout.values.asNameMap()[ref.read(databaseProvider).setting('labels.layout')] ?? LabelLayout.barcode,
  );
  bool _busy = false;
  String? _message;
  int _finderKey = 0;

  @override
  void initState() {
    super.initState();
    final start = ref.read(labelsToPrintProvider);
    if (start.isNotEmpty) {
      for (final id in start) {
        _items[id] = 1;
      }
      Future.microtask(() => ref.read(labelsToPrintProvider.notifier).set(const []));
    }
  }

  Future<void> _make() async {
    final db = ref.read(databaseProvider);
    final session = ref.read(sessionProvider);
    final now = ref.read(clockProvider)();
    final labels = ShelfLabels(db);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      var made = 0;
      if (_options.barcode && session.can('stock_edit')) made = labels.makeBarcodes(session, _items.keys, now: now);
      final items = [
        for (final e in _items.entries)
          if (labels.item(e.key, today: dayOf(now), copies: e.value) case final i?) i,
      ];
      final pdf = await labelsPdf(items, _options, pharmacy: session.pharmacy);
      final path = await ref.read(labelsOutputProvider)(pdf, now);
      labels.markPrinted(items, now);
      ref.read(dataVersionProvider.notifier).bump();
      setState(() => _message = '${counted(items.fold(0, (a, i) => a + i.copies), 'label')} ready${made > 0 ? ', ${counted(made, 'new barcode')} made' : ''}. '
          'The PDF opened to print; it is saved at $path');
    } on StockRefused catch (e) {
      setState(() => _message = e.message);
    } catch (e) {
      setState(() => _message = 'The labels could not be made: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final today = dayOf(ref.watch(clockProvider)());
    final labels = ShelfLabels(db);
    final rows = [
      for (final e in _items.entries)
        if (labels.item(e.key, today: today, copies: e.value) case final i?) i,
    ];
    final total = rows.fold(0, (a, i) => a + i.copies);
    final changed = labels.priceChanged();
    final all = [for (final i in rows) for (var n = 0; n < i.copies; n++) i];
    final noCode = rows.where((i) => i.barcode == null || i.barcode!.isEmpty).length;
    final pages = _options.size == LabelSize.sheet ? (total / 21).ceil() : total;
    return PageFrame(
      title: 'Shelf labels',
      trailing: Row(children: [
        if (changed.isNotEmpty)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.sell_outlined),
            label: Text('Prices changed since the last print (${changed.length})'),
            onPressed: () => setState(() {
              for (final id in changed) {
                _items.putIfAbsent(id, () => 1);
              }
            }),
          ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: () => setState(() {
            for (final id in labels.inStock(today: today)) {
              _items.putIfAbsent(id, () => 1);
            }
          }),
          child: const Text('Add everything in stock'),
        ),
        if (_items.isNotEmpty) TextButton(onPressed: () => setState(_items.clear), child: const Text('Clear')),
      ]),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: MedicineFinder(
                key: ValueKey(_finderKey),
                onPick: (p) => setState(() {
                  _items[p.id] = (_items[p.id] ?? 0) + 1;
                  _finderKey++;
                }),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: RowList<LabelItem>(
                cols: const [Col('Medicine', flex: 3), Col('Price', width: 110, right: true), Col('Barcode', width: 170),
                  Col('Copies', width: 150, right: true)],
                rows: rows,
                emptyIcon: Icons.label_outline,
                empty: 'Find the medicines to label above, or add everything in stock (up to 60).',
                cells: (i) => [
                  cellText(i.name, style: strongCell),
                  cellText(shillings(i.price), right: true),
                  cellText('  ${i.barcode ?? 'Made when printed'}', style: i.barcode == null ? quietCell : cellStyle),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    IconButton(
                      tooltip: 'One fewer',
                      icon: const Icon(Icons.remove),
                      onPressed: () => setState(() => i.copies <= 1 ? _items.remove(i.productId) : _items[i.productId] = i.copies - 1),
                    ),
                    SizedBox(width: 28, child: Text('${i.copies}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15.5))),
                    IconButton(
                      tooltip: 'One more',
                      icon: const Icon(Icons.add),
                      onPressed: () => setState(() => _items[i.productId] = i.copies < 500 ? i.copies + 1 : 500),
                    ),
                  ]),
                ],
              ),
            ),
          ]),
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: 330,
          child: ListView(children: [
            const Text('Layout', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final l in LabelLayout.values)
                ChoiceChip(
                  label: Text(l.title),
                  selected: _options.layout == l,
                  onSelected: (_) => setState(() {
                    _options = _options.copyWith(layout: l);
                    ref.read(databaseProvider).setSetting('labels.layout', l.name);
                  }),
                ),
            ]),
            const SizedBox(height: 12),
            const Text('Label size', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final sz in LabelSize.values)
                ChoiceChip(
                  label: Text(sz.title),
                  selected: _options.size == sz,
                  onSelected: (_) => setState(() {
                    _options = _options.copyWith(size: sz);
                    ref.read(databaseProvider).setSetting('labels.size', sz.name);
                  }),
                ),
            ]),
            const SizedBox(height: 6),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _options.showsPrice,
              title: const Text('Show the price', style: TextStyle(fontSize: 15)),
              checkboxSemanticLabel: 'Show the price',
              onChanged: _options.layout == LabelLayout.price ? null : (v) => setState(() => _options = _options.copyWith(price: v ?? true)),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _options.expiry,
              title: const Text('Show the next expiry', style: TextStyle(fontSize: 15)),
              checkboxSemanticLabel: 'Show the next expiry',
              onChanged: (v) => setState(() => _options = _options.copyWith(expiry: v ?? false)),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _options.pharmacy,
              title: const Text('Show the pharmacy name', style: TextStyle(fontSize: 15)),
              checkboxSemanticLabel: 'Show the pharmacy name',
              onChanged: (v) => setState(() => _options = _options.copyWith(pharmacy: v ?? true)),
            ),
            const SizedBox(height: 12),
            if (rows.isNotEmpty) _preview(context, all, session.pharmacy),
            const SizedBox(height: 12),
            Text(
              total == 0
                  ? 'No labels yet'
                  : _options.size == LabelSize.sheet
                      ? '${counted(total, 'label')} on ${counted(pages, 'A4 page')}'
                      : '${counted(total, 'label')} to print',
              style: TextStyle(fontSize: 15, color: Palette.quiet),
            ),
            if (noCode > 0 && _options.barcode)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  session.can('stock_edit')
                      ? '${counted(noCode, 'medicine has', 'medicines have')} no barcode. One is made for each when you print, so it scans at the till.'
                      : '${counted(noCode, 'medicine has', 'medicines have')} no barcode, so ${noCode == 1 ? 'its label has' : 'their labels have'} none.',
                  style: TextStyle(fontSize: 14, color: Palette.amber),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.print_outlined),
              label: Text(_busy ? 'Making the labels…' : 'Make the labels'),
              onPressed: rows.isEmpty || _busy ? null : _make,
            ),
            if (_message != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_message!, style: const TextStyle(fontSize: 14.5))),
          ]),
        ),
      ]),
    );
  }

  /// The labels at their real size: a few from a roll, or the first A4 page small with a button to see it larger.
  Widget _preview(BuildContext context, List<LabelItem> all, String pharmacy) {
    final sheet = _options.size == LabelSize.sheet;
    void larger() => showGlass<void>(
          context: context,
          builder: (c) => Dialog(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                LabelSheet(items: all, options: _options, pharmacy: pharmacy,
                    pxPerMm: ((MediaQuery.sizeOf(c).height - 160) / 297).clamp(1.0, realPxPerMm)),
                const SizedBox(height: 10),
                Row(children: [
                  Text('${counted(all.length > 21 ? 21 : all.length, 'label')} on page 1 of ${(all.length / 21).ceil()}',
                      style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
                  const Spacer(),
                  FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
                ]),
              ]),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Palette.paperSurround, borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        if (sheet)
          Tooltip(
            message: 'See the sheet larger',
            child: GestureDetector(onTap: larger, child: LabelSheet(items: all, options: _options, pharmacy: pharmacy, pxPerMm: 1.0)),
          )
        else
          for (final (n, i) in all.take(3).indexed) ...[
            if (n > 0) const SizedBox(height: 6),
            LabelFace(item: i, options: _options, pharmacy: pharmacy),
          ],
        const SizedBox(height: 8),
        Text(sheet ? 'Page 1, small' : 'Real size on a screen at 100% scale', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        if (sheet) TextButton.icon(icon: const Icon(Icons.zoom_in), label: const Text('See the sheet larger'), onPressed: larger),
      ]),
    );
  }
}
