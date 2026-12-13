import 'package:flutter/material.dart';

import '../theme.dart';

/// Text whose number counts up from zero once, when it first shows: "UGX 190,800", "32.1%", "11". Later changes
/// show at once. Text without a number, or with animations off in Windows, shows as it is.
class CountUp extends StatefulWidget {
  const CountUp(this.text, {super.key, this.style, this.maxLines = 1});
  final String text;
  final TextStyle? style;
  final int maxLines;

  @override
  State<CountUp> createState() => _CountUpState();
}

final _number = RegExp(r'(\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?');

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(vsync: this, duration: Motion.slow);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        _run.value = 1;
      } else {
        _run.forward();
      }
    });
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  String _at(double t) {
    final m = _number.firstMatch(widget.text);
    // only a figure that leads the text counts ("UGX 190,800", "−42,000", "11"); never a date such as "Mar 2027"
    if (m == null || t >= 1 || !RegExp(r'^(UGX )?[−-]?$').hasMatch(widget.text.substring(0, m.start))) return widget.text;
    final whole = m[1]!.replaceAll(',', '');
    final decimals = m[2] == null ? 0 : m[2]!.length - 1;
    final target = double.parse('$whole${m[2] ?? ''}');
    final now = target * Curves.easeOutCubic.transform(t);
    var digits = now.toStringAsFixed(decimals);
    final parts = digits.split('.');
    final grouped = m[1]!.contains(',') || whole.length > 3
        ? parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')
        : parts[0];
    digits = parts.length > 1 ? '$grouped.${parts[1]}' : grouped;
    return widget.text.replaceRange(m.start, m.end, digits);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _run,
        builder: (_, _) => Text(_at(_run.value), maxLines: widget.maxLines, style: widget.style),
      );
}
