import 'package:flutter/material.dart';

import '../theme.dart';

/// The plain line a report opens with: what it shows, in words (RxPOS src/reportSummary.ts).
class ReportLine extends StatelessWidget {
  const ReportLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text, key: const Key('report-line'), style: TextStyle(fontSize: 16, color: Palette.ink)),
      );
}
