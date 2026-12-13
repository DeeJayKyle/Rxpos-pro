import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/old_sales.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';

/// Sales > Sales from RxPOS: the sales made before the switch to RxPos Pro, to look up when a customer asks. They are
/// only kept to read: stock and money in RxPos Pro start from what was brought over.
class OldSalesPage extends ConsumerStatefulWidget {
  const OldSalesPage({super.key});
  @override
  ConsumerState<OldSalesPage> createState() => _OldSalesPageState();
}

class _OldSalesPageState extends ConsumerState<OldSalesPage> {
  final search = TextEditingController();
  String query = '';
  String? openId;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final old = OldSales(ref.watch(databaseProvider));
    final rows = old.search(query: query);
    final open = rows.where((s) => s.id == openId).firstOrNull;
    final when = DateFormat('d MMM y, HH:mm');
    return PageFrame(
      title: 'Sales from RxPOS',
      trailing: SearchBox(
        controller: search,
        hint: 'Sale number, customer, cashier or medicine',
        width: 380,
        autofocus: true,
        onChanged: (v) => setState(() => query = v),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: RowList<OldSale>(
            cols: [const Col('Sale', width: 110), const Col('When', width: 165), const Col('Customer', flex: 3),
              if (open == null) ...const [Col('Paid by', flex: 2), Col('Served by', flex: 2)],
              const Col('UGX', width: 100, right: true)],
            rows: rows,
            empty: old.any ? 'No sale matches that' : 'No sales have come over from RxPOS.\nSettings, then Bring over from RxPOS, brings them.',
            selected: (s) => s.id == openId,
            onTap: (s) => setState(() => openId = s.id == openId ? null : s.id),
            cells: (s) => [
              cellText(s.number, style: strongCell),
              cellText(when.format(s.at)),
              cellText(s.customer.isEmpty ? 'Walk-in' : s.customer),
              if (open == null) ...[
                cellText(s.refunded ? 'Refunded' : (s.isReturn ? 'Return' : upFirst(s.methods)),
                    style: s.refunded || s.isReturn ? cellStyle.copyWith(color: Palette.bad) : cellStyle),
                cellText(s.cashier),
              ],
              cellText(shillings(s.total), right: true, style: strongCell),
            ],
            footer: rows.length >= 500
                ? const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Showing the newest 500. Search to find older ones.', style: TextStyle(color: Palette.quiet)))
                : null,
          ),
        ),
        SidePanel(
          open: open != null,
          width: 400,
          child: open == null ? const SizedBox() : _Detail(sale: open, when: when.format(open.at)),
        ),
      ]),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.sale, required this.when});
  final OldSale sale;
  final String when;
  @override
  Widget build(BuildContext context) {
    String qty(OldSaleLine l) {
      final n = l.qty == l.qty.roundToDouble() ? l.qty.round().toString() : l.qty.toString();
      return l.unit.isEmpty ? n : '$n ${l.unit}';
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Sale ${sale.number}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        if (sale.refunded) const Tag('Refunded', colour: Palette.bad),
        if (sale.isReturn) const Tag('Return', colour: Palette.bad),
      ]),
      const SizedBox(height: 4),
      Text([when, sale.customer.isEmpty ? 'Walk-in' : sale.customer, if (sale.cashier.isNotEmpty) 'served by ${sale.cashier}'].join(' · '),
          style: const TextStyle(fontSize: 14.5, color: Palette.quiet)),
      const SizedBox(height: 14),
      Expanded(
        child: ListView(children: [
          if (sale.lines.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('RxPOS kept no items for this sale.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ),
          for (final l in sale.lines)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontSize: 15.5)),
                    Text('${qty(l)} at ${shillings(l.price)}', style: const TextStyle(fontSize: 13.5, color: Palette.quiet)),
                  ]),
                ),
                Text(shillings(l.total), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              ]),
            ),
        ]),
      ),
      const Divider(),
      _Sum('Total', 'UGX ${shillings(sale.total)}', strong: true),
      _Sum('Paid', 'UGX ${shillings(sale.paid)}${sale.methods.isEmpty ? '' : ' · ${sale.methods}'}'),
      if (sale.owed > 0) _Sum('Left on credit', 'UGX ${shillings(sale.owed)}'),
      const SizedBox(height: 8),
      const Text('Kept from RxPOS to look up. It does not change stock or money here.',
          style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
    ]);
  }
}

class _Sum extends StatelessWidget {
  const _Sum(this.label, this.value, {this.strong = false});
  final String label;
  final String value;
  final bool strong;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15, color: Palette.quiet))),
          Text(value, style: TextStyle(fontSize: 15.5, fontWeight: strong ? FontWeight.w600 : FontWeight.w400)),
        ]),
      );
}
