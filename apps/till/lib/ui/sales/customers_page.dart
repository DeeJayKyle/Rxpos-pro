import 'package:flutter/material.dart';
import '../../core/device.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';

import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/insurers.dart';
import '../money/money_widgets.dart' show DayField;
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/page_frame.dart';
import '../widgets/record_link.dart';
import '../widgets/table.dart';
import '../widgets/tills_switch.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../widgets/a4_out.dart';
import '../../print/a4.dart';
import '../../print/papers_pdf.dart';

/// Sales > Customers and credit: named customers, what each owes, payments against it and a statement.
class CustomersPage extends ConsumerStatefulWidget {
  const CustomersPage({super.key});
  @override
  ConsumerState<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends ConsumerState<CustomersPage> {
  final _search = TextEditingController();
  final _memo = Memo(); // the whole-list count, kept while a search is typed
  bool _owing = recall('customers.owing', false);
  // A link on another page may have opened this one for a record.
  String? _picked = takeRecord('sales.customers') ?? recall<String?>('customers.picked', null);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit(CustomerRow? c) async {
    final name = TextEditingController(text: c?.name ?? '');
    final phone = TextEditingController(text: c?.phone ?? '');
    final limit = TextEditingController(text: c == null || c.creditLimit == 0 ? '' : '${c.creditLimit}');
    final note = TextEditingController(text: c?.note ?? '');
    final insNo = TextEditingController(text: c?.insuranceNo ?? '');
    final allergies = TextEditingController(text: c?.allergies ?? '');
    final email = TextEditingController(text: c?.email ?? '');
    final address = TextEditingController(text: c?.address ?? '');
    String? born = c?.birthDate;
    var kind = c?.kind ?? 'person';
    var type = c?.clientType ?? '';
    String? insurerId = c?.insurerId;
    final insurers = Insurers(ref.read(databaseProvider)).list(withArchived: false);
    var active = c?.active ?? true;
    String? id;
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: c == null ? 'New customer' : 'Edit ${c.name}',
          onSave: () {
            final l = limit.text.trim().isEmpty ? 0 : amountOf(limit.text);
            if (l == null) return 'The credit limit is not a number';
            try {
              id = Customers(ref.read(databaseProvider)).save(ref.read(sessionProvider),
                  id: c?.id, name: name.text, phone: phone.text, creditLimit: l, note: note.text, active: active, insuranceNo: insNo.text,
                  allergies: allergies.text, email: email.text, address: address.text, birthDate: born, kind: kind, insurerId: insurerId, clientType: type,
                  now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FieldRow(children: [
              Expanded(flex: 3, child: Field('Name', name, required: true, autofocus: c == null)),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration: const InputDecoration(labelText: 'Kind', isDense: true, border: OutlineInputBorder()),
                    items: [for (final e in customerKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => set(() => kind = v ?? kind),
                  ),
                ),
              ),
            ]),
            Row(children: [
              Expanded(child: Field('Phone', phone, hint: '07xx xxx xxx')),
              const SizedBox(width: 12),
              Expanded(child: Field('Email', email)),
            ]),
            Row(children: [
              Expanded(flex: 3, child: Field('Address', address)),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DayField(
                  label: kind == 'person' ? 'Date of birth' : 'Date opened',
                  value: born,
                  optional: true,
                  first: DateTime(1900),
                  last: ref.read(clockProvider)(),
                  onChanged: (v) => set(() => born = v),
                ),
              ),
            ]),
            FieldRow(children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String>(
                    key: const Key('client-type'),
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('No type set')),
                      for (final e in clientTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => set(() => type = v ?? type),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Field('Credit limit, UGX', limit, digits: true, hint: 'Leave empty for no limit')),
            ]),
            FieldRow(children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String?>(
                    initialValue: insurers.any((i) => i.id == insurerId) ? insurerId : null,
                    decoration: const InputDecoration(labelText: 'Usual insurer', isDense: true, border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('None')),
                      for (final i in insurers) DropdownMenuItem<String?>(value: i.id, child: Text(i.name)),
                    ],
                    onChanged: (v) => set(() => insurerId = v),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Field('Insurance member number', insNo)),
            ]),
            Field('Allergies', allergies, hint: 'For example: penicillin, sulfa. Write "none known" when asked and there are none'),
            Field('Note', note),
            if (c != null)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Still a customer'), value: active, onChanged: (v) => set(() => active = v)),
          ]),
        ),
      ),
    );
    for (final t in [name, phone, limit, note, insNo, allergies, email, address]) {
      disposeLater(t.dispose);
    }
    if (id != null) setState(() => _picked = id);
  }

  Future<void> _pay(CustomerRow c) async {
    final amount = TextEditingController(text: '${c.owed}');
    final reference = TextEditingController();
    var method = 'cash';
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: '${c.name} pays',
          saveLabel: 'Record the payment',
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final number = Customers(ref.read(databaseProvider)).pay(ref.read(sessionProvider),
                  customerId: c.id, amount: a, method: method, reference: reference.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              notify(context, 'Payment $number recorded');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Owes now: UGX ${shillings(c.owed)}', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            Field('Amount, UGX', amount, required: true, digits: true, autofocus: true),
            Segments(child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'mobile_money', label: Text('Mobile money')),
                ButtonSegment(value: 'card', label: Text('Card')),
                ButtonSegment(value: 'bank', label: Text('Bank')),
              ],
              selected: {method},
              showSelectedIcon: false,
              onSelectionChanged: (v) => set(() => method = v.first),
            )),
            const SizedBox(height: 12),
            Field('Reference', reference),
          ]),
        ),
      ),
    );
    disposeLater(amount.dispose);
    disposeLater(reference.dispose);
  }

  @override
  Widget build(BuildContext context) {
    keep('customers.picked', _picked); // the row chosen is still chosen when the page is opened again
    final version = ref.watch(dataVersionProvider);
    final customers = Customers(ref.watch(databaseProvider));
    final allTills = ref.watch(allTillsProvider);
    final rows = customers.list(query: _search.text, owing: _owing, withInactive: true, allTills: allTills);
    final picked = rows.where((c) => c.id == _picked).firstOrNull;
    return PageFrame(
      title: 'Customers',
      trailing: Row(children: [
        const TillsSwitch(),
        Text('Owed to the pharmacy UGX ${shillings(customers.totalOwed())}', style: const TextStyle(fontSize: 16.5)),
        const SizedBox(width: 20),
        FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New customer')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ToolRow(children: [
          SearchBox(controller: _search, hint: 'Name or phone', autofocus: true, onChanged: (_) => setState(() {})),
          const SizedBox(width: 16),
          Segments(child: SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Everyone')), ButtonSegment(value: true, label: Text('Owing'))],
            selected: {_owing},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _owing = keep('customers.owing', s.first)),
          )),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<CustomerRow>(
                cols: const [Col('Customer', flex: 2), Col('Phone', width: 140), Col('Type', width: 130), Col('Allergies', flex: 1),
                  Col('Total bought', width: 130, right: true), Col('Owes', width: 110, right: true)],
                total: _search.text.trim().isEmpty ? null : _memo.of('total', (version, _owing), () => customers.list(owing: _owing, withInactive: true).length),
                filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
                rows: rows,
                selected: (c) => c.id == _picked,
                onTap: (c) => setState(() => _picked = _picked == c.id ? null : c.id),
                menu: (c) => [
                  RowAction('Open', (c) => setState(() => _picked = c.id), icon: Icons.open_in_new),
                  RowAction('Edit', (c) => _edit(c), icon: Icons.edit_outlined),
                  if (c.owed > 0) RowAction('Take a payment', (c) => _pay(c), icon: Icons.payments_outlined),
                ],
                emptyIcon: Icons.people_outline,
                emptyAction: _owing ? null : OutlinedButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New customer')),
                empty: _owing ? 'Nobody owes anything' : 'No customers yet',
                cells: (c) => [
                  cellText(c.active ? c.name : '${c.name} (closed)', style: c.active ? strongCell : quietCell),
                  cellText(c.phone.isEmpty ? '–' : c.phone, style: c.phone.isEmpty ? quietCell : cellStyle),
                  cellText(c.typeLabel.isEmpty ? '–' : c.typeLabel, style: c.typeLabel.isEmpty ? quietCell : cellStyle),
                  cellText(c.allergies.isEmpty ? '–' : c.allergies,
                      style: c.allergies.isEmpty ? quietCell : TextStyle(fontSize: 15.5, color: Palette.bad)),
                  cellText(c.bought == 0 ? '–' : shillings(c.bought), right: true),
                  cellText(c.owed == 0 ? '–' : shillings(c.owed), right: true,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600,
                          color: c.creditLimit > 0 && c.owed > c.creditLimit ? Palette.bad : Palette.ink)),
                ],
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 500,
              child: picked == null ? const SizedBox() : _Detail(c: picked, onPay: () => _pay(picked), onEdit: () => _edit(picked),
                  onClose: () => setState(() => _picked = null)),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Detail extends ConsumerStatefulWidget {
  const _Detail({required this.c, required this.onPay, required this.onEdit, required this.onClose});
  final CustomerRow c;
  final VoidCallback onPay;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  @override
  ConsumerState<_Detail> createState() => _DetailState();
}

class _DetailState extends ConsumerState<_Detail> {
  bool _purchases = recall<bool>('customers.purchases', false);

  @override
  Widget build(BuildContext context) {
    final (c, onPay, onEdit, onClose) = (widget.c, widget.onPay, widget.onEdit, widget.onClose);
    final oldest = Customers(ref.watch(databaseProvider)).statement(c.id);
    final lines = oldest.reversed.toList();
    final now = ref.watch(clockProvider)();
    final aged = ageing(oldest, now);
    final date = DateFormat('d MMM yy');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(c.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close)),
      ]),
      Text(
          [
            if (c.kind != 'person') c.kindLabel,
            c.typeLabel,
            c.phone,
            c.email,
            c.address,
            if (c.birthDate != null && c.kind == 'person') 'born ${dayFormat().format(DateTime.parse(c.birthDate!))}',
            if (c.insurer != null) 'insured with ${c.insurer}',
            c.note,
          ].where((x) => x.isNotEmpty).join(' · '),
          style: quietCell),
      const SizedBox(height: 12),
      FigureRow([
        Figure('Bought', shillings(c.bought), note: c.lastSale == null ? 'nothing yet' : 'last ${date.format(c.lastSale!)}'),
        Figure('Owes', shillings(c.owed), tone: c.owed > 0 ? Palette.ink : Palette.good),
        Figure('Credit limit', c.creditLimit == 0 ? 'None set' : shillings(c.creditLimit),
            note: c.creditLimit == 0 ? null : 'UGX ${shillings((c.creditLimit - c.owed).clamp(0, c.creditLimit))} left'),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        FilledButton(onPressed: c.owed > 0 ? onPay : null, child: const Text('Take a payment')),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: onEdit, child: const Text('Edit')),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.description_outlined, size: 18),
          label: const Text('A4 statement'),
          onPressed: () {
            final db = ref.read(databaseProvider);
            openA4(context, ref, folder: 'statements', file: 'statement-${c.name}-${DateFormat('yyyy-MM-dd').format(now)}.pdf',
                what: 'The statement for ${c.name}', make: () => statementPdf(c, oldest, readA4Style(db), asOf: now));
          },
        ),
      ]),
      if (c.owed > 0) ...[
        const SizedBox(height: 12),
        _Ageing(aged),
      ],
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<bool>(
          key: const Key('client-history'),
          segments: const [ButtonSegment(value: false, label: Text('Statement')), ButtonSegment(value: true, label: Text('Purchases'))],
          selected: {_purchases},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _purchases = keep('customers.purchases', v.first)),
        ),
      ),
      const SizedBox(height: 6),
      Expanded(
        child: _purchases
            ? _Purchases(Customers(ref.watch(databaseProvider)).purchases(c.id, allTills: ref.watch(allTillsProvider)))
            : lines.isEmpty
            ? Text(keyless('Nothing on credit yet. Pick the customer on the till (F3) and pay by Credit.'), style: quietCell)
            : ListView(children: [
                for (final l in lines)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
                    child: Row(children: [
                      SizedBox(width: 80, child: cellText(date.format(l.at), style: quietCell)),
                      Expanded(child: cellText('${l.what} ${l.document}')),
                      SizedBox(
                          width: 90,
                          child: cellText(l.debit > 0 ? '+${shillings(l.debit)}' : '-${shillings(l.credit)}', right: true,
                              style: TextStyle(fontSize: 15.5, color: l.debit > 0 ? Palette.ink : Palette.good))),
                      SizedBox(width: 90, child: cellText(shillings(l.balance), right: true, style: strongCell)),
                    ]),
                  ),
              ]),
      ),
    ]);
  }
}

/// A client's sales and credit notes, newest first; those made at another till say so.
class _Purchases extends StatelessWidget {
  const _Purchases(this.rows);
  final List<ClientPurchase> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return Text('Nothing bought yet under this name.', style: quietCell);
    final date = DateFormat('d MMM yy');
    return ListView(children: [
      for (final p in rows)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
          child: Row(children: [
            SizedBox(width: 80, child: cellText(date.format(p.at), style: quietCell)),
            Expanded(
                child: cellText('${p.isReturn ? 'Return' : 'Sale'} ${p.number} · ${p.items} item${p.items == 1 ? '' : 's'}'
                    '${p.elsewhere ? ' · another till' : ''}')),
            SizedBox(
                width: 110,
                child: cellText(shillings(p.total), right: true, style: TextStyle(fontSize: 15.5, color: p.total < 0 ? Palette.good : Palette.ink))),
          ]),
        ),
    ]);
  }
}

/// What the customer owes by age: four small figures, the older ones in amber and red when there is something in them.
class _Ageing extends StatelessWidget {
  const _Ageing(this.aged);
  final List<int> aged;
  @override
  Widget build(BuildContext context) {
    final tones = [Palette.ink, Palette.ink, Palette.amber, Palette.bad];
    return Row(children: [
      for (var i = 0; i < 4; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: aged[i] > 0 && i >= 2 ? tones[i].withValues(alpha: 0.1) : Palette.page,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(const ['0 to 30 days', '31 to 60', '61 to 90', 'Over 90'][i], maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Palette.quiet)),
              Text(shillings(aged[i]),
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: aged[i] > 0 ? tones[i] : Palette.quiet)),
            ]),
          ),
        ),
      ],
    ]);
  }
}
