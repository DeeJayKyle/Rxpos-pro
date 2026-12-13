import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../print/pdf_output.dart';
import '../../print/receipt.dart' show readReceiptStyle;
import '../../print/report_pdf.dart';
import '../../state/app_state.dart';

export '../../print/report_pdf.dart' show ReportTable;

/// Saves a report as a PDF with the pharmacy's details on top, opens it, and says where it went.
Future<void> exportReportPdf(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  String subtitle = '',
  List<(String, String)> figures = const [],
  List<ReportTable> tables = const [],
}) async {
  final session = ref.read(sessionProvider);
  final style = readReceiptStyle(ref.read(databaseProvider), width: 48);
  final now = ref.read(clockProvider)();
  final pdf = await reportPdf(
    header: ReportHeader(pharmacy: session.pharmacy, branch: session.branch, address: style.address, phone: style.phone),
    title: title,
    subtitle: subtitle,
    figures: figures,
    tables: tables,
    printed: now,
  );
  final name = '${title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')} ${now.millisecondsSinceEpoch}.pdf';
  final path = await ref.read(pdfOutputProvider)('reports', name, pdf);
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved $path')));
}

/// The small PDF button the report pages share.
class PdfButton extends StatelessWidget {
  const PdfButton({super.key, required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) =>
      OutlinedButton.icon(onPressed: onPressed, icon: const Icon(Icons.picture_as_pdf_outlined, size: 18), label: const Text('PDF'));
}
