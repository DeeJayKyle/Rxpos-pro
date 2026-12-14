import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/import.dart';
import '../../data/stock.dart';
import '../../print/pdf_output.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/forms.dart' show Choice;
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../screen_size.dart';

/// Opens a spreadsheet saved as CSV: its name and text, or null when nothing was chosen. Tests swap in their own.
final importFileProvider = Provider<Future<(String, String)?> Function()>((ref) => () async {
      final f = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV (comma or semicolon)', extensions: ['csv', 'txt']),
      ]);
      if (f == null) return null;
      final bytes = await f.readAsBytes();
      String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        text = latin1.decode(bytes); // Excel's "CSV" on Windows is often not UTF-8
      }
      return (f.name, text);
    });

/// Stock > Import medicines: a spreadsheet saved as CSV becomes medicines, prices and opening stock.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});
  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  String? _file;
  List<List<String>> _rows = const [];
  List<String> _headings = const [];
  Map<ImportField, int> _map = {};
  ImportMode _mode = ImportMode.update;
  bool _withExpired = false;
  ImportPlan? _plan;
  String? _error;
  ImportDone? _done;
  bool _busy = false;
  bool _problemsOnly = false;

  void _replan() {
    final today = dayOf(ref.read(clockProvider)());
    setState(() {
      _plan = _map.containsKey(ImportField.name) ? MedicineImport(ref.read(databaseProvider)).plan(_rows, _map, today: today) : null;
      _error = _map.containsKey(ImportField.name) ? null : 'Pick the column that holds the medicine names';
    });
  }

  Future<void> _choose() async {
    final picked = await ref.read(importFileProvider)();
    if (picked == null || !mounted) return;
    final rows = parseCsv(picked.$2);
    if (rows.length < 2) {
      setState(() {
        _file = picked.$1;
        _rows = const [];
        _plan = null;
        _done = null;
        _error = 'That file has no rows to import. In Excel, use File, Save As, CSV.';
      });
      return;
    }
    final h = headerRow(rows);
    _file = picked.$1;
    _rows = rows;
    _headings = rows[h];
    _map = autoMap(_headings);
    _done = null;
    _replan();
  }

  Future<void> _saveTemplate() async {
    await ref.read(pdfOutputProvider)('imports', 'medicines-template.csv', Uint8List.fromList(utf8.encode(MedicineImport.template)));
  }

  void _import() {
    final plan = _plan;
    if (plan == null) return;
    setState(() => _busy = true);
    try {
      final done = MedicineImport(ref.read(databaseProvider))
          .apply(ref.read(sessionProvider), plan, mode: _mode, withExpired: _withExpired, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      setState(() {
        _done = done;
        _busy = false;
        _plan = null;
        _rows = const [];
        _file = null;
      });
    } on StockRefused catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return PageFrame(
      title: 'Import medicines',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        TextButton.icon(onPressed: _saveTemplate, icon: const Icon(Icons.download_outlined, size: 18), label: const Text('Save the template')),
        const SizedBox(width: 8),
        FilledButton.icon(onPressed: _choose, icon: const Icon(Icons.upload_file_outlined, size: 18), label: Text(_file == null ? 'Choose a CSV file' : 'Choose another file')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_done case final d?)
          _Banner(
            colour: Palette.good,
            text: 'Imported: ${d.added} added, ${d.updated} updated${d.skipped > 0 ? ', ${d.skipped} left as they were' : ''}'
                '${d.adjustNumber == null ? '' : '. Opening stock for ${d.stockRows} medicines is on ${d.adjustNumber}'}.',
          ),
        if (_error != null) _Banner(colour: Palette.bad, text: _error!),
        if (_file == null && _done == null)
          Expanded(
            child: Center(
              child: SizedBox(
                width: 560,
                child: Text(
                  'Choose a spreadsheet saved as CSV. Each row is a medicine, with columns such as name, generic name, form, '
                  'price, cost, stock, batch and expiry. The columns are matched by their headings, and you can change the match '
                  'before anything is saved. In Excel, use File, Save As, CSV.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, color: Palette.quiet, height: 1.5),
                ),
              ),
            ),
          ),
        if (_file != null && _rows.isNotEmpty) ...[
          Text('$_file · ${_rows.length - headerRow(_rows) - 1} rows', style: TextStyle(fontSize: 14, color: Palette.quiet)),
          const SizedBox(height: 12),
          _Mapping(
            headings: _headings,
            map: _map,
            onChanged: (f, i) {
              _map = {..._map}..removeWhere((k, v) => k == f || (i != null && v == i));
              if (i != null) _map[f] = i;
              _replan();
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            const Text('Medicines already on the list:', style: TextStyle(fontSize: 14)),
            const SizedBox(width: 8),
            Segments(child: SegmentedButton<ImportMode>(
              segments: const [
                ButtonSegment(value: ImportMode.update, label: Text('Update them')),
                ButtonSegment(value: ImportMode.skip, label: Text('Leave them as they are')),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            )),
            const Spacer(),
            if (plan != null && plan.expiredRows > 0)
              Row(children: [
                Checkbox(value: _withExpired, onChanged: (v) => setState(() => _withExpired = v ?? false)),
                Text('Also put up the stock of ${plan.expiredRows} expired rows', style: const TextStyle(fontSize: 14)),
              ]),
          ]),
          const SizedBox(height: 12),
          if (plan != null) ...[
            Wrap(spacing: 18, children: [
              _Count('New medicines', plan.newOnes, Palette.accent),
              _Count(_mode == ImportMode.update ? 'To update' : 'Left as they are', plan.existing, Palette.quiet),
              _Count('With stock', plan.withStock, Palette.good),
              if (plan.expiredRows > 0) _Count('Already expired', plan.expiredRows, Palette.amber),
              if (plan.bad > 0) _Count('Rows with a problem, left out', plan.bad, Palette.bad),
            ]),
            if (plan.good.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('On the till they will look like this', style: TextStyle(fontSize: 14, color: Palette.quiet)),
              const SizedBox(height: 6),
              Row(children: [
                for (final (i, r) in plan.good.take(3).indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: _TillCard(r)),
                ],
                for (var i = plan.good.take(3).length; i < 3; i++) ...[const SizedBox(width: 12), const Expanded(child: SizedBox())],
              ]),
            ],
            const SizedBox(height: 10),
            if (plan.bad > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Choice<bool>(
                    options: [(false, 'Every row'), (true, 'Only the ${plan.bad} with a problem')],
                    value: _problemsOnly,
                    onChanged: (v) => setState(() => _problemsOnly = v),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Rows with a problem are left out. Fix them in the spreadsheet and choose the file again.',
                        style: TextStyle(fontSize: 14, color: Palette.quiet)),
                  ),
                ]),
              ),
            Expanded(
              child: RowList<ImportRow>(
                cols: const [Col('Row', width: 56), Col('Medicine', flex: 3), Col('Price', width: 100, right: true), Col('Stock', width: 80, right: true),
                  Col('Expiry', width: 110), Col('What happens', flex: 3)],
                rows: _problemsOnly ? [for (final r in plan.rows) if (!r.ok) r] : plan.rows,
                rowHeight: 44,
                cells: (r) => [
                  cellText('${r.line}', style: r.ok ? quietCell : TextStyle(fontSize: 14.5, color: Palette.bad, fontWeight: FontWeight.w600)),
                  r.ok
                      ? cellText(r.name.isEmpty ? '(no name)' : r.name)
                      : Row(children: [
                          Icon(Icons.error_outline, size: 17, color: Palette.bad),
                          const SizedBox(width: 6),
                          Expanded(child: cellText(r.name.isEmpty ? '(no name)' : r.name, style: TextStyle(fontSize: 15.5, color: Palette.bad))),
                        ]),
                  cellText(r.price == null ? '' : shillings(r.price!), right: true),
                  cellText(r.stock == 0 ? '' : '${r.stock}', right: true),
                  cellText(r.expiry ?? '', style: r.expired ? TextStyle(fontSize: 14.5, color: Palette.amber) : quietCell),
                  r.ok
                      ? Tag(r.matchId == null
                          ? 'New'
                          : (_mode == ImportMode.update ? 'Updates ${r.matchName}' : 'Already there: left'),
                          colour: r.matchId == null ? Palette.accent : Palette.quiet)
                      : cellText(r.problems.join(' · '), style: TextStyle(fontSize: 14, color: Palette.bad)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _busy || plan.good.isEmpty ? null : _import,
                child: Text(plan.good.isEmpty ? 'Nothing to import' : 'Import ${counted(plan.good.length, 'medicine')}'),
              ),
            ),
          ] else
            const Spacer(),
        ] else if (_done != null)
          const Spacer(),
      ]),
    );
  }
}

class _Mapping extends StatelessWidget {
  const _Mapping({required this.headings, required this.map, required this.onChanged});
  final List<String> headings;
  final Map<ImportField, int> map;
  final void Function(ImportField field, int? column) onChanged;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 10, runSpacing: 10, children: [
        for (final f in ImportField.values)
          SizedBox(
            width: 196,
            child: DropdownButtonFormField<int?>(
              key: ValueKey('${f.name}/${map[f]}'),
              isExpanded: true,
              initialValue: map[f],
              decoration: InputDecoration(
                labelText: f == ImportField.name ? '${f.label} (needed)' : f.label,
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: [
                DropdownMenuItem<int?>(value: null, child: Text('Not in the file', style: TextStyle(color: Palette.faint))),
                for (var i = 0; i < headings.length; i++)
                  if (headings[i].isNotEmpty) DropdownMenuItem<int?>(value: i, child: Text(headings[i], overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => onChanged(f, v),
            ),
          ),
      ]);
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.n, this.colour);
  final String label;
  final int n;
  final Color colour;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$n', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: colour)),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 14, color: Palette.quiet)),
      ]);
}

class _Banner extends StatelessWidget {
  const _Banner({required this.colour, required this.text});
  final Color colour;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: colour.withValues(alpha: 0.08), border: Border.all(color: colour.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontSize: 15, color: colour)),
      );
}

/// One row of the file drawn the way the till's search shows a medicine: name, form and generic, price, stock and
/// expiry.
class _TillCard extends StatelessWidget {
  const _TillCard(this.r);
  final ImportRow r;
  @override
  Widget build(BuildContext context) {
    final form = r.cells[ImportField.form] ?? '';
    final generic = r.cells[ImportField.generic] ?? '';
    final strength = r.cells[ImportField.strength] ?? '';
    final sub = [form, generic, strength].where((x) => x.trim().isNotEmpty).join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: Palette.softBox(radius: 12, fill: Palette.card),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
          const SizedBox(width: 10),
          Text(r.price == null ? 'No price' : shillings(r.price!),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: r.price == null ? Palette.amber : Palette.ink)),
        ]),
        const SizedBox(height: 2),
        Row(children: [
          if (sub.isNotEmpty) ...[
            Expanded(child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Palette.quiet))),
            const SizedBox(width: 10),
          ] else
            const Spacer(),
          Text(r.stock == 0 ? 'No stock' : '${r.stock} in stock${r.expiry == null ? '' : ' · expires ${DateFormat('MMM yyyy').format(DateTime.parse(r.expiry!))}'}',
              style: TextStyle(fontSize: 13.5, color: r.expired ? Palette.amber : Palette.quiet)),
        ]),
      ]),
    );
  }
}
