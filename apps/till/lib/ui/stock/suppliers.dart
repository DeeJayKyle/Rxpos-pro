import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';

import '../../core/money.dart';
import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/page_frame.dart';
import '../widgets/record_link.dart';
import '../widgets/table.dart';
import 'receive_page.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

/// Adds or edits a supplier. Returns its id when saved.
Future<String?> editSupplier(BuildContext context, WidgetRef ref, SupplierRow? s) async {
  final name = TextEditingController(text: s?.name ?? '');
  final phone = TextEditingController(text: s?.phone ?? '');
  final email = TextEditingController(text: s?.email ?? '');
  final address = TextEditingController(text: s?.address ?? '');
  final contact = TextEditingController(text: s?.contact ?? '');
  final tin = TextEditingController(text: s?.tin ?? '');
  var active = s?.active ?? true;
  String? id;
  await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: s == null ? 'New supplier' : 'Edit ${s.name}',
        onSave: () {
          try {
            id = Purchasing(ref.read(databaseProvider)).saveSupplier(ref.read(sessionProvider),
                id: s?.id, name: name.text, phone: phone.text, email: email.text, address: address.text, active: active,
                contact: contact.text, tin: tin.text, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StockRefused catch (e) {
            return e.message;
          }
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Field('Name', name, required: true, autofocus: s == null),
          Row(children: [
            Expanded(child: Field('Phone', phone)),
            const SizedBox(width: 12),
            Expanded(child: Field('Email', email)),
          ]),
          Row(children: [
            Expanded(child: Field('Person to ask for', contact)),
            const SizedBox(width: 12),
            Expanded(child: Field('TIN', tin, digits: true, hint: '10 digits')),
          ]),
          Field('Address', address),
          if (s != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Still supplying'),
              value: active,
              onChanged: (v) => set(() => active = v),
            ),
        ]),
      ),
    ),
  );
  for (final t in [name, phone, email, address, contact, tin]) {
    disposeLater(t.dispose);
  }
  return id;
}

/// Money > Suppliers and payments: who is owed what, their deliveries and the payments made.
class SuppliersPage extends ConsumerStatefulWidget {
  const SuppliersPage({super.key});
  @override
  ConsumerState<SuppliersPage> createState() => _SuppliersPageState();
}

class _SuppliersPageState extends ConsumerState<SuppliersPage> {
  final _search = TextEditingController();
  final _memo = Memo(); // the whole-list count, kept while a search is typed
  // A link on another page may have opened this one for a record.
  String? _picked = takeRecord('money.suppliers') ?? recall<String?>('suppliers.picked', null);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _pay(SupplierRow s) async {
    final amount = TextEditingController(text: '${s.owed}');
    final reference = TextEditingController();
    var method = 'bank';
    final ok = await showGlass<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Pay ${s.name}',
          saveLabel: 'Record the payment',
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              Purchasing(ref.read(databaseProvider)).pay(ref.read(sessionProvider),
                  supplierId: s.id, amount: a, method: method, reference: reference.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Owed now: UGX ${shillings(s.owed)}', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            Field('Amount, UGX', amount, required: true, digits: true, autofocus: true),
            Segments(child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'bank', label: Text('Bank')),
                ButtonSegment(value: 'mobile_money', label: Text('Mobile money')),
                ButtonSegment(value: 'cash', label: Text('Cash from drawer')),
              ],
              selected: {method},
              showSelectedIcon: false,
              onSelectionChanged: (v) => set(() => method = v.first),
            )),
            const SizedBox(height: 12),
            Field('Reference', reference, hint: 'Cheque, transfer or transaction number'),
          ]),
        ),
      ),
    );
    disposeLater(amount.dispose);
    disposeLater(reference.dispose);
    if (ok == true && mounted) notify(context, 'Payment to ${s.name} recorded');
  }

  @override
  Widget build(BuildContext context) {
    keep('suppliers.picked', _picked); // the row chosen is still chosen when the page is opened again
    final version = ref.watch(dataVersionProvider);
    final buying = Purchasing(ref.watch(databaseProvider));
    final rows = buying.suppliers(query: _search.text, withInactive: true);
    final picked = rows.where((s) => s.id == _picked).firstOrNull;
    final owed = rows.fold(0, (a, s) => a + s.owed);
    final date = dayFormat();
    return PageFrame(
      title: 'Suppliers',
      trailing: Row(children: [
        Text('Owed to suppliers UGX ${shillings(owed)}', style: const TextStyle(fontSize: 16.5)),
        const SizedBox(width: 20),
        FilledButton.icon(
          onPressed: () async {
            final id = await editSupplier(context, ref, null);
            if (id != null) setState(() => _picked = id);
          },
          icon: const Icon(Icons.add),
          label: const Text('New supplier'),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft, child: SearchBox(controller: _search, hint: 'Supplier name', onChanged: (_) => setState(() {}))),
        const SizedBox(height: 12),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<SupplierRow>(
                cols: const [Col('Supplier', flex: 2), Col('Phone', width: 150), Col('Last delivery', width: 140), Col('Total purchased', width: 150, right: true), Col('Owed', width: 130, right: true)],
                total: _search.text.trim().isEmpty ? null : _memo.of('total', (version, null), () => buying.suppliers(withInactive: true).length),
                filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
                rows: rows,
                selected: (s) => s.id == _picked,
                onTap: (s) => setState(() => _picked = _picked == s.id ? null : s.id),
                emptyIcon: Icons.store_outlined,
                empty: 'No suppliers yet. Add one, or add it while receiving a delivery.',
                cells: (s) => [
                  cellText(s.active ? s.name : '${s.name} (not supplying)', style: s.active ? strongCell : quietCell),
                  cellText(s.phone),
                  cellText(s.lastDelivery == null ? '–' : date.format(s.lastDelivery!)),
                  cellText(s.bought == 0 ? '–' : shillings(s.bought), right: true),
                  cellText(s.owed == 0 ? '–' : s.owed < 0 ? 'Credit ${shillings(-s.owed)}' : shillings(s.owed), right: true, style: s.owed > 0 ? strongCell : quietCell),
                ],
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 520,
              child: picked == null
                  ? const SizedBox()
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(child: Text(picked.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
                        IconButton(tooltip: 'Close', onPressed: () => setState(() => _picked = null), icon: const Icon(Icons.close)),
                      ]),
                      Text(
                          [if (picked.contact.isNotEmpty) 'Ask for ${picked.contact}', picked.phone, picked.email, picked.address,
                            if (picked.tin.isNotEmpty) 'TIN ${picked.tin}'].where((x) => x.isNotEmpty).join(' · '),
                          style: quietCell),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(child: Figure('Bought from them', shillings(picked.bought))),
                        const SizedBox(width: 12),
                        Expanded(child: picked.owed < 0 ? Figure('They owe you in credit', shillings(-picked.owed), tone: Palette.good) : Figure('Owed', shillings(picked.owed), tone: picked.owed > 0 ? Palette.ink : Palette.good)),
                      ]),
                      const SizedBox(height: 12),
                      Row(children: [
                        FilledButton(onPressed: picked.owed > 0 ? () => _pay(picked) : null, child: const Text('Pay')),
                        const SizedBox(width: 8),
                        OutlinedButton(onPressed: () => editSupplier(context, ref, picked), child: const Text('Edit')),
                      ]),
                      const SizedBox(height: 16),
                      const Text('Payments', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      for (final (number, at, amount, method) in buying.payments(picked.id).take(6))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(children: [
                            SizedBox(width: 140, child: cellText(number)),
                            Expanded(child: cellText('${date.format(at)} · ${methodWords(method)}', style: quietCell)),
                            cellText(shillings(amount), right: true),
                          ]),
                        ),
                      const SizedBox(height: 16),
                      const Text('Deliveries', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Expanded(child: DeliveriesList(key: ValueKey(picked.id), supplierId: picked.id)),
                    ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
