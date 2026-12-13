import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../theme.dart';
import '../widgets/day_picker.dart';

/// A labelled drop-down in the same style as the text fields.
Widget pickField<T>(String label, T value, List<(T, String)> items, ValueChanged<T> onChanged, {Key? key}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<T>(
        key: key,
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(labelText: label, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
        items: [for (final (v, text) in items) DropdownMenuItem<T>(value: v, child: Text(text, overflow: TextOverflow.ellipsis))],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );

/// A tick box with its words, for forms.
Widget tickField(String label, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
      value: value,
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(label, style: const TextStyle(fontSize: 15)),
      onChanged: (v) => onChanged(v ?? false),
    );

/// UGX with a minus sign in red when below zero.
Widget moneyText(int amount, {bool strong = false, bool right = true}) => Align(
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      child: Text(
        amount < 0 ? '−${shillings(-amount)}' : shillings(amount),
        maxLines: 1,
        style: TextStyle(fontSize: 15, fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: amount < 0 ? Palette.bad : Palette.ink),
      ),
    );

/// "2026-12-13" as people read it: "13 Dec 2026". Anything that is not a date is shown as it is.
String _shown(String day) {
  final d = DateTime.tryParse(day);
  return d == null ? day : DateFormat('d MMM yyyy').format(d);
}

/// Picks a day with the date picker; shows it as a field.
class DayField extends StatelessWidget {
  const DayField({super.key, required this.label, required this.value, required this.onChanged, this.first, this.last, this.optional = false});
  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;
  final DateTime? first;
  final DateTime? last;
  final bool optional;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () async {
            final now = DateTime.now();
            final picked = await pickDay(
              context,
              title: label,
              initial: DateTime.tryParse(value ?? '') ?? (last != null && last!.isBefore(now) ? last! : now),
              first: first ?? DateTime(now.year - 5),
              last: last ?? DateTime(now.year + 10),
            );
            if (picked != null) {
              onChanged('${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
            }
          },
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              suffixIcon: optional && value != null
                  ? IconButton(icon: const Icon(Icons.close, size: 18), tooltip: 'Clear', onPressed: () => onChanged(null))
                  : const Icon(Icons.event_outlined, size: 18),
            ),
            child: Text(value == null || value!.isEmpty ? (optional ? 'None' : 'Pick a day') : _shown(value!), style: const TextStyle(fontSize: 15)),
          ),
        ),
      );
}
