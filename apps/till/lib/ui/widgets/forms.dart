import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// A titled group of settings, drawn as one bordered block.
class FormSection extends StatelessWidget {
  const FormSection({super.key, required this.title, required this.children, this.note});
  final String title;
  final String? note;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 18),
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!, style: const TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ],
          const SizedBox(height: 8),
          ...children,
        ]),
      );
}

/// One setting: what it is on the left, the control on the right.
class FormRow extends StatelessWidget {
  const FormRow({super.key, required this.label, required this.child, this.help, this.controlWidth = 360});
  final String label;
  final String? help;
  final Widget child;
  final double controlWidth;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 16)),
              if (help != null) Text(help!, style: const TextStyle(fontSize: 14, color: Palette.quiet)),
            ]),
          ),
          const SizedBox(width: 20),
          SizedBox(width: controlWidth, child: Align(alignment: Alignment.centerRight, child: child)),
        ]),
      );
}

class FormSwitch extends StatelessWidget {
  const FormSwitch({super.key, required this.label, required this.value, required this.onChanged, this.help});
  final String label;
  final String? help;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) =>
      FormRow(label: label, help: help, controlWidth: 80, child: Switch(value: value, onChanged: onChanged));
}

class FormText extends StatelessWidget {
  const FormText({
    super.key,
    required this.controller,
    this.hint,
    this.digitsOnly = false,
    this.maxLines = 1,
    this.onChanged,
  });
  final TextEditingController controller;
  final String? hint;
  final bool digitsOnly;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        maxLines: maxLines,
        minLines: 1,
        onChanged: onChanged,
        inputFormatters: digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
}

/// A row of choices where exactly one is picked.
class Choice<T> extends StatelessWidget {
  const Choice({super.key, required this.options, required this.value, required this.onChanged});
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) => SegmentedButton<T>(
        segments: [for (final (v, label) in options) ButtonSegment(value: v, label: Text(label))],
        selected: {value},
        showSelectedIcon: false,
        onSelectionChanged: (s) => onChanged(s.first),
      );
}
