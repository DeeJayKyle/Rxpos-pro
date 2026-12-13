import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/directions.dart';
import '../../print/label_pdf.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// What the directions window gave back: the new directions, or null when they were cleared.
class DirectionsResult {
  const DirectionsResult(this.value);
  final Directions? value;
}

/// Writes how a line is to be taken, with a live preview of its label. Null when the window was closed unchanged.
Future<DirectionsResult?> editDirections(
  BuildContext context, {
  required String medicine,
  required int qty,
  required String unit,
  required Directions? current,
  required String patient,
  required String pharmacy,
  required String phone,
  required DateTime now,
  required Future<String?> Function(LabelInfo label) onPrint,
}) {
  return showGlass<DirectionsResult>(
    context: context,
    builder: (_) => _DirectionsDialog(
        medicine: medicine, qty: qty, unit: unit, current: current, patient: patient, pharmacy: pharmacy, phone: phone,
        now: now, onPrint: onPrint),
  );
}

class _DirectionsDialog extends StatefulWidget {
  const _DirectionsDialog({required this.medicine, required this.qty, required this.unit, required this.current, required this.patient,
      required this.pharmacy, required this.phone, required this.now, required this.onPrint});
  final String medicine;
  final int qty;
  final String unit;
  final Directions? current;
  final String patient;
  final String pharmacy;
  final String phone;
  final DateTime now;
  final Future<String?> Function(LabelInfo label) onPrint;
  @override
  State<_DirectionsDialog> createState() => _DirectionsDialogState();
}

class _DirectionsDialogState extends State<_DirectionsDialog> {
  late final dose = TextEditingController(text: widget.current?.dose ?? '');
  late final often = TextEditingController(text: widget.current?.often ?? '');
  late final days = TextEditingController(text: widget.current?.days?.toString() ?? '');
  late final patient = TextEditingController(text: widget.current?.patient ?? widget.patient);
  late final note = TextEditingController(text: widget.current?.note ?? '');
  late final warnings = <String>{...?widget.current?.warnings};
  String? error;
  String? printed;
  bool printing = false;

  @override
  void dispose() {
    for (final c in [dose, often, days, patient, note]) {
      c.dispose();
    }
    super.dispose();
  }

  Directions get draft => Directions(
        dose: dose.text,
        often: often.text,
        days: int.tryParse(days.text.trim()),
        patient: patient.text,
        warnings: [for (final w in directionWarnings) if (warnings.contains(w.$1)) w.$1],
        note: note.text,
      );

  (Directions?, String?) checked() {
    if (days.text.trim().isNotEmpty && int.tryParse(days.text.trim()) == null) return (null, 'Days must be a whole number');
    return draft.tidy();
  }

  void done() {
    final (d, problem) = checked();
    if (problem != null) return setState(() => error = problem);
    Navigator.pop(context, DirectionsResult(d));
  }

  Future<void> printLabel() async {
    final (d, problem) = checked();
    if (problem != null) return setState(() => error = problem);
    if (d == null) return setState(() => error = 'Write the directions first');
    setState(() {
      printing = true;
      error = null;
    });
    final failed = await widget.onPrint(_label(d));
    if (!mounted) return;
    setState(() {
      printing = false;
      error = failed;
      printed = failed == null ? 'Label sent to print' : null;
    });
  }

  LabelInfo _label(Directions d) => LabelInfo(
      pharmacy: widget.pharmacy, phone: widget.phone, medicine: widget.medicine, qty: widget.qty, unit: widget.unit,
      directions: d, date: widget.now);

  Widget _suggest(List<String> options, TextEditingController into) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 12),
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final o in options)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => into.text = o),
              child: AnimatedContainer(
                duration: Motion.fast,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: into.text == o ? Palette.accentWash : null,
                  border: Border.all(color: into.text == o ? Palette.accent : Palette.line),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(o, style: TextStyle(fontSize: 13, color: into.text == o ? Palette.accent : Palette.quiet)),
              ),
            ),
        ]),
      );

  InputDecoration _box(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)));

  @override
  Widget build(BuildContext context) {
    final preview = labelLines(_label(draft));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): done},
      child: AlertDialog(
        title: Text('Directions for ${widget.medicine}'),
        content: SizedBox(
          width: 860,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: 3,
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox(height: 6),
                  TextField(controller: dose, autofocus: true, decoration: _box('Dose', hint: '1 tablet'), onChanged: (_) => setState(() {})),
                  _suggest(doseSuggestions, dose),
                  TextField(controller: often, decoration: _box('How often', hint: '3 times a day'), onChanged: (_) => setState(() {})),
                  _suggest(oftenSuggestions, often),
                  Row(children: [
                    SizedBox(
                      width: 150,
                      child: TextField(
                        controller: days,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: _box('For how many days'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: patient, decoration: _box('Patient'), onChanged: (_) => setState(() {}))),
                  ]),
                  const SizedBox(height: 14),
                  Text('Warnings', style: TextStyle(fontSize: 13, color: Palette.quiet, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final (key, text) in directionWarnings)
                      FilterChip(
                        label: Text(text, style: const TextStyle(fontSize: 13)),
                        selected: warnings.contains(key),
                        showCheckmark: true,
                        visualDensity: VisualDensity.compact,
                        onSelected: (on) => setState(() => on ? warnings.add(key) : warnings.remove(key)),
                      ),
                  ]),
                  const SizedBox(height: 14),
                  TextField(controller: note, decoration: _box('Note', hint: 'Anything else for the label'), onChanged: (_) => setState(() {})),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(error!, style: TextStyle(color: Palette.bad, fontSize: 14)),
                  ] else if (printed != null) ...[
                    const SizedBox(height: 10),
                    Text(printed!, style: TextStyle(color: Palette.good, fontSize: 14)),
                  ],
                ]),
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              flex: 2,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 6),
                Text('Label', style: TextStyle(fontSize: 13, color: Palette.quiet, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                AnimatedSize(
                  duration: Motion.fast,
                  alignment: Alignment.topCenter,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Palette.page,
                      border: Border.all(color: Palette.line),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 3))],
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      for (var i = 0; i < preview.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(preview[i],
                              style: TextStyle(
                                fontSize: i == 0 ? 12 : (preview[i].startsWith('Take ') ? 15 : 13),
                                fontWeight: i == 1 || preview[i].startsWith('Take ') ? FontWeight.w600 : FontWeight.w400,
                                color: i == 0 ? Palette.quiet : Palette.ink,
                              )),
                        ),
                    ]),
                  ),
                ),
                const SizedBox(height: 8),
                Text('The directions also print on the receipt, under this medicine.',
                    style: TextStyle(fontSize: 12, color: Palette.faint)),
              ]),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: widget.current == null ? null : () => Navigator.pop(context, const DirectionsResult(null)),
            child: const Text('Clear'),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          OutlinedButton.icon(
            onPressed: printing ? null : printLabel,
            icon: const Icon(Icons.print_outlined, size: 18),
            label: Text(printing ? 'Printing…' : 'Print label'),
          ),
          FilledButton(onPressed: done, child: const Text('Done')),
        ],
      ),
    );
  }
}
