import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/returns.dart';
import '../../print/invoice_pdf.dart';
import '../../print/pdf_output.dart';
import '../../print/receipt.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'return_sheet.dart';
import 'void_dialog.dart';
import '../widgets/glass.dart';

/// One saved sale: what was sold, how it was paid, what came back, with a reprint and a return.
Future<void> showSaleDetail(BuildContext context, String saleId) =>
    showGlass<void>(context: context, builder: (_) => SaleDetail(saleId: saleId));

class SaleDetail extends ConsumerWidget {
  const SaleDetail({super.key, required this.saleId});
  final String saleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final r = ReceiptData.load(db, saleId);
    final sale = SaleForReturn.load(db, saleId);
    if (r == null || sale == null) return const AlertDialog(content: Text('That sale was not found'));
    final session = ref.watch(sessionProvider);
    final when = DateFormat('EEE d MMM yyyy, HH:mm');
    final quiet = TextStyle(fontSize: 15, color: Palette.quiet);

    Future<void> reprint() async {
      final outcome = await ref.read(printJobsProvider).sale(saleId, copy: true);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.message)));
    }

    Future<void> invoice() async {
      final data = InvoiceData.load(db, saleId);
      if (data == null) return;
      try {
        final pdf = await invoicePdf(data, readReceiptStyle(db, width: 48));
        final path = await ref.read(pdfOutputProvider)('invoices', 'invoice-${r.number}.pdf', pdf);
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Invoice ${r.number} opened to print. Saved at $path')));
      } catch (e) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('The invoice could not be made: $e')));
      }
    }

    return AlertDialog(
      title: Row(children: [
        Text('Sale ${r.number}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
        const SizedBox(width: 14),
        if (sale.voided) const _Tag('Voided', bad: true),
        if (!sale.voided && !sale.anythingLeft) const _Tag('All returned', bad: true),
        if (!sale.voided && sale.anythingLeft && sale.earlier.isNotEmpty) const _Tag('Part returned'),
        const Spacer(),
        Text(when.format(r.at), style: quiet),
      ]),
      content: SizedBox(
        width: 720,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Sold by ${r.cashier} · ${r.customer ?? 'Walk-in customer'}', style: quiet),
          for (final v in db.select('SELECT v.reason, u.name, a.name AS approver FROM sale_void v JOIN app_user u ON u.id = v.user_id '
              'LEFT JOIN app_user a ON a.id = v.approver_id WHERE v.sale_id = ?', [saleId]))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Voided by ${v['name']}${v['approver'] == null ? '' : ', approved by ${v['approver']}'}: ${v['reason']}',
                  style: TextStyle(fontSize: 15, color: Palette.bad)),
            ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView(shrinkWrap: true, children: [
              for (final l in sale.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(child: Text(l.name, style: const TextStyle(fontSize: 16))),
                    SizedBox(width: 150, child: Text('${units(l.sold, l.unit)} × ${shillings(l.unitPrice)}', style: quiet)),
                    SizedBox(width: 90, child: Text(l.returned > 0 ? '${l.returned} back' : '', style: TextStyle(fontSize: 15, color: Palette.bad))),
                    SizedBox(width: 110, child: Text(shillings(l.total), textAlign: TextAlign.right, style: const TextStyle(fontSize: 16))),
                  ]),
                ),
            ]),
          ),
          const Divider(height: 20),
          Row(children: [
            const Expanded(child: Text('Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
            Text('UGX ${shillings(r.total)}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          for (final p in r.payments)
            Text('${p.method.label}: ${shillings(p.amount)}${p.reference.isEmpty ? '' : ' · Ref ${p.reference}'}', style: quiet),
          if (r.insurer != null)
            Text('Billed to ${r.insurer}: ${shillings(r.insurerShare)} · member no. ${r.memberNo}', style: quiet),
          if (sale.earlier.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Returns', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            for (final e in sale.earlier)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Expanded(child: Text('${e.number} · ${DateFormat('d MMM, HH:mm').format(e.at)} · ${e.userName}', style: quiet)),
                  Text('−${shillings(e.amount)}', style: TextStyle(fontSize: 15.5, color: Palette.bad)),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Print the credit note again',
                    icon: const Icon(Icons.print_outlined, size: 20),
                    onPressed: () async {
                      final o = await ref.read(printJobsProvider).creditNote(e.id, copy: true);
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(o.message)));
                    },
                  ),
                ]),
              ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        OutlinedButton.icon(onPressed: reprint, icon: const Icon(Icons.print_outlined), label: const Text('Print a copy')),
        OutlinedButton.icon(onPressed: invoice, icon: const Icon(Icons.description_outlined), label: const Text('A4 invoice')),
        if (session.can('refund') && Returns.whyNoVoid(sale, dayOf(ref.read(clockProvider)())) == null)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Palette.bad),
            onPressed: () async {
              final number = await showVoidDialog(context, saleId);
              if (number == null) return;
              final settings = ref.read(settingsProvider);
              final o = await ref.read(printJobsProvider).creditNote(
                  db.select('SELECT return_id FROM sale_void WHERE sale_id = ?', [saleId]).first['return_id']! as String,
                  print: settings.printReceipt, drawer: settings.openDrawer);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sale voided with $number. ${o.message}')));
              }
            },
            icon: const Icon(Icons.block),
            label: const Text('Void'),
          ),
        if (session.can('refund') && sale.anythingLeft)
          FilledButton.icon(
            onPressed: () => showReturnSheet(context, saleId),
            icon: const Icon(Icons.undo),
            label: Text(sale.earlier.isEmpty ? 'Return or refund' : 'Return more'),
          ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.bad = false});
  final String text;
  final bool bad;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: bad ? Palette.badSoft : Palette.accentWash, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: bad ? Palette.bad : Palette.ink)),
      );
}
