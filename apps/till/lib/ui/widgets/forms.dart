import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'common.dart';
import '../screen_size.dart';

/// The setting the search palette asked for: its row or section scrolls into view and glows once.
final settingToShow = ValueNotifier<String?>(null);

/// Glows once when [settingToShow] names [id], after scrolling it into view.
class Spotlight extends StatefulWidget {
  const Spotlight({super.key, required this.id, required this.child, this.radius = 10, this.outset = 10});
  final String id;
  final double outset;
  final Widget child;
  final double radius;
  @override
  State<Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<Spotlight> {
  bool _glow = false;
  Timer? _fade;

  @override
  void initState() {
    super.initState();
    settingToShow.addListener(_look);
    // the page usually opens just after the search set the name
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    settingToShow.removeListener(_look);
    _fade?.cancel();
    super.dispose();
  }

  void _look() {
    if (!mounted || settingToShow.value != widget.id) return;
    settingToShow.value = null;
    Scrollable.ensureVisible(context, alignment: 0.25, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    setState(() => _glow = true);
    _fade?.cancel();
    _fade = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _glow = false);
    });
  }

  // The glow reaches a little past the row on each side, so its text never touches the edge.
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: -widget.outset,
          right: -widget.outset,
          top: 0,
          bottom: 0,
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              decoration: BoxDecoration(
                color: _glow ? Palette.accentWash : Colors.transparent,
                borderRadius: BorderRadius.circular(widget.radius),
                border: Border.all(color: _glow ? Palette.accent.withValues(alpha: 0.45) : Colors.transparent, width: 2),
              ),
            ),
          ),
        ),
        widget.child,
      ]);
}

/// A titled group of settings, drawn as one bordered block.
/// [unsaved] marks a section with changes not saved yet; [onReset] offers to put it back to the usual settings.
class FormSection extends StatelessWidget {
  const FormSection({super.key, required this.title, required this.children, this.note, this.unsaved = false, this.onReset, this.resetBody});
  final String title;
  final String? note;
  final List<Widget> children;
  final bool unsaved;
  final VoidCallback? onReset;
  final String? resetBody;

  Future<void> _reset(BuildContext context) async {
    final yes = await confirmDanger(context,
        title: 'Reset “$title”?',
        body: resetBody ?? 'Every setting in this section goes back to how RxPos Pro comes. Nothing is saved until you press Save changes.',
        action: 'Reset');
    if (yes) onReset!();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Spotlight(
          id: title,
          radius: 14,
          outset: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
            decoration: BoxDecoration(
              border: Border.all(color: unsaved ? Palette.amber : Palette.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                  child: Row(children: [
                    Flexible(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                    if (unsaved) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(10)),
                        child: Text('Unsaved changes', style: TextStyle(fontSize: 13, color: Palette.amber, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ]),
                ),
                if (onReset != null)
                  TextButton.icon(
                    onPressed: () => _reset(context),
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: const Text('Reset to usual'),
                    style: TextButton.styleFrom(foregroundColor: Palette.quiet, visualDensity: VisualDensity.compact),
                  ),
              ]),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(note!, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
              ],
              const SizedBox(height: 8),
              ...children,
            ]),
          ),
        ),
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
  Widget build(BuildContext context) => Spotlight(
        id: label,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: LayoutBuilder(builder: (context, box) {
            // Narrator names the control by the words beside it.
            final child = Semantics(label: label, hint: help, child: this.child);
            final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 16)),
              if (help != null) Text(help!, style: TextStyle(fontSize: 14, color: Palette.quiet)),
            ]);
            // Too narrow for the words beside the control: the words go above it, so they are never squeezed.
            if (box.maxWidth < controlWidth + 220) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                words,
                const SizedBox(height: 6),
                Align(alignment: Alignment.centerLeft, child: SizedBox(width: box.maxWidth.clamp(0, controlWidth + 120), child: child)),
              ]);
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: words),
              const SizedBox(width: 20),
              SizedBox(width: controlWidth, child: Align(alignment: Alignment.centerRight, child: child)),
            ]);
          }),
        ),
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
    this.enabled = true,
  });
  final TextEditingController controller;
  final String? hint;
  final bool digitsOnly;
  final bool enabled;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        enabled: enabled,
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
  Widget build(BuildContext context) => Segments(child: SegmentedButton<T>(
        segments: [for (final (v, label) in options) ButtonSegment(value: v, label: Text(label))],
        selected: {value},
        showSelectedIcon: false,
        onSelectionChanged: (s) => onChanged(s.first),
      ));
}
