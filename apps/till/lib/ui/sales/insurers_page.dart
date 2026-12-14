import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/money.dart';
import '../../data/insurers.dart';
import '../../data/stock.dart' show StockRefused;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/memo.dart';
import '../widgets/page_frame.dart';
import '../widgets/record_link.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Where a claim file goes: saved in Documents and opened, so it can be checked and emailed. Tests swap it.
final claimOutputProvider = Provider<Future<String> Function(String name, String csv)>((ref) => (name, csv) async {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}RxPos Pro claims')..createSync(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsString(csv);
      await launchUrl(Uri.file(file.path));
      return file.path;
    });

/// "10" -> 1000, "12.5" -> 1250; null when it is not a percentage.
int? percentToBp(String text) {
  final t = text.trim().replaceAll('%', '');
  if (t.isEmpty) return 0;
  final v = double.tryParse(t);
  if (v == null) return null;
  return (v * 100).round();
}

String bpToPercent(int bp) => bp % 100 == 0 ? '${bp ~/ 100}' : (bp / 100).toString();

/// Sales and customers > Insurers: who pays part of insured sales, their schemes, what each owes and its payments.
class InsurersPage extends ConsumerStatefulWidget {
  const InsurersPage({super.key});
  @override
  ConsumerState<InsurersPage> createState() => _InsurersPageState();
}

class _InsurersPageState extends ConsumerState<InsurersPage> {
  final _search = TextEditingController();
  final _memo = Memo(); // the whole-list count, kept while a search is typed
  // A link on another page may have opened this one for a record.
  String? _picked = takeRecord('sales.insurers') ?? recall<String?>('insurers.picked', null);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit(InsurerRow? i) async {
    final name = TextEditingController(text: i?.name ?? '');
    final phone = TextEditingController(text: i?.phone ?? '');
    final email = TextEditingController(text: i?.email ?? '');
    var archived = i?.archived ?? false;
    final schemes = <_SchemeFields>[
      for (final s in i?.activeSchemes ?? const <SchemeRow>[]) _SchemeFields(s.id, s.name, bpToPercent(s.copayBp), s.copayFixed, s.limit),
    ];
    if (schemes.isEmpty) schemes.add(_SchemeFields(null, 'Standard', '10', 0, 0));
    String? id;
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: i == null ? 'New insurer' : 'Edit ${i.name}',
          width: 760,
          onSave: () {
            final input = <SchemeInput>[];
            for (final s in schemes) {
              if (s.name.text.trim().isEmpty) continue;
              final bp = percentToBp(s.pct.text);
              if (bp == null) return 'The co-pay of ${s.name.text.trim()} is not a percentage';
              final fixed = s.fixed.text.trim().isEmpty ? 0 : amountOf(s.fixed.text);
              if (fixed == null) return 'The fixed co-pay of ${s.name.text.trim()} is not an amount';
              final limit = s.limit.text.trim().isEmpty ? 0 : amountOf(s.limit.text);
              if (limit == null) return 'The cover limit of ${s.name.text.trim()} is not an amount';
              input.add(SchemeInput(id: s.id, name: s.name.text, copayBp: bp, copayFixed: fixed, limit: limit));
            }
            try {
              id = Insurers(ref.read(databaseProvider)).save(ref.read(sessionProvider),
                  id: i?.id, name: name.text, phone: phone.text, email: email.text, archived: archived, schemes: input,
                  now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field('Name', name, required: true, autofocus: i == null),
            Row(children: [
              Expanded(child: Field('Phone', phone)),
              const SizedBox(width: 12),
              Expanded(child: Field('Email for claims', email)),
            ]),
            const Text('Schemes', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('The client pays the greater of the co-pay percentage and the fixed co-pay. The insurer pays the rest, '
                'up to the cover limit a sale (leave it empty for no limit).', style: quietCell),
            const SizedBox(height: 10),
            for (var k = 0; k < schemes.length; k++)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 3, child: Field('Scheme', schemes[k].name)),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: Field('Co-pay %', schemes[k].pct)),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: Field('Fixed co-pay, UGX', schemes[k].fixed, digits: true)),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: Field('Cover limit, UGX', schemes[k].limit, digits: true)),
                IconButton(
                  tooltip: 'Remove this scheme',
                  onPressed: schemes.length == 1 ? null : () => set(() => schemes.removeAt(k)),
                  icon: const Icon(Icons.close),
                ),
              ]),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => set(() => schemes.add(_SchemeFields(null, '', '10', 0, 0))),
                icon: const Icon(Icons.add),
                label: const Text('Add a scheme'),
              ),
            ),
            if (i != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Archived: not offered at the till'),
                value: archived,
                onChanged: (v) => set(() => archived = v),
              ),
          ]),
        ),
      ),
    );
    for (final t in [name, phone, email]) {
      disposeLater(t.dispose);
    }
    if (id != null) setState(() => _picked = id);
  }

  Future<void> _pay(InsurerRow i) async {
    final amount = TextEditingController(text: '${i.owed}');
    final reference = TextEditingController();
    var method = 'bank';
    await showGlass<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SaveDialog(
          title: '${i.name} pays',
          saveLabel: 'Record the payment',
          onSave: () {
            final a = amountOf(amount.text);
            if (a == null) return 'Enter the amount';
            try {
              final number = Insurers(ref.read(databaseProvider)).receive(ref.read(sessionProvider),
                  insurerId: i.id, amount: a, method: method, reference: reference.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              notify(context, 'Payment $number recorded');
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Owes now: UGX ${shillings(i.owed)}', style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            Field('Amount, UGX', amount, required: true, digits: true, autofocus: true),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'bank', label: Text('Bank')),
                ButtonSegment(value: 'mobile_money', label: Text('Mobile money')),
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'card', label: Text('Card')),
              ],
              selected: {method},
              showSelectedIcon: false,
              onSelectionChanged: (v) => set(() => method = v.first),
            ),
            const SizedBox(height: 12),
            Field('Reference', reference, hint: 'Cheque or transfer number'),
          ]),
        ),
      ),
    );
    disposeLater(amount.dispose);
    disposeLater(reference.dispose);
  }

  Future<void> _claim(InsurerRow i) async {
    final csv = Insurers(ref.read(databaseProvider)).claimCsv(insurerId: i.id);
    final stamp = DateFormat('yyyy-MM-dd-HHmm').format(ref.read(clockProvider)());
    final safe = i.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-');
    try {
      final path = await ref.read(claimOutputProvider)('claim-$safe-$stamp.csv', csv);
      if (mounted) notify(context, 'Saved $path');
    } catch (e) {
      if (mounted) notify(context, 'The claim file could not be saved: $e', problem: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    keep('insurers.picked', _picked); // the row chosen is still chosen when the page is opened again
    final version = ref.watch(dataVersionProvider);
    final session = ref.watch(sessionProvider);
    final insurers = Insurers(ref.watch(databaseProvider));
    final rows = insurers.list(query: _search.text);
    final picked = rows.where((r) => r.id == _picked).firstOrNull;
    final mayChange = session.can('customers') || session.can('money');
    return PageFrame(
      title: 'Insurers',
      trailing: Row(children: [
        Text('Owed by insurers UGX ${shillings(insurers.totalOwed())}', style: const TextStyle(fontSize: 16.5)),
        const SizedBox(width: 20),
        if (mayChange) FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New insurer')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchBox(controller: _search, hint: 'Insurer', autofocus: true, onChanged: (_) => setState(() {})),
        const SizedBox(height: 12),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: RowList<InsurerRow>(
                cols: [
                  const Col('Insurer', flex: 2),
                  if (picked == null) const Col('Schemes', flex: 3),
                  const Col('Sales', width: 80, right: true),
                  const Col('Owes', width: 130, right: true),
                ],
                total: _search.text.trim().isEmpty ? null : _memo.of('total', (version, null), () => insurers.list().length),
                filters: [if (_search.text.trim().isNotEmpty) ListFilter('Search: ${_search.text.trim()}', () => setState(_search.clear))],
                rows: rows,
                selected: (r) => r.id == _picked,
                onTap: (r) => setState(() => _picked = _picked == r.id ? null : r.id),
                emptyIcon: Icons.health_and_safety_outlined,
                emptyAction: mayChange ? OutlinedButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('New insurer')) : null,
                empty: 'No insurers yet. Add one to bill part of a sale to it at the till (F6).',
                cells: (r) => [
                  cellText(r.archived ? '${r.name} (archived)' : r.name, style: r.archived ? quietCell : strongCell),
                  if (picked == null) cellText(r.activeSchemes.map((s) => '${s.name}: ${s.terms}').join('; '), style: quietCell),
                  cellText('${r.billedSales}', right: true, style: quietCell),
                  cellText(r.owed == 0 ? '–' : shillings(r.owed), right: true, style: strongCell),
                ],
              ),
            ),
            SidePanel(
              open: picked != null,
              width: 560,
              child: picked == null
                  ? const SizedBox()
                  : _Detail(
                      i: picked,
                      mayChange: mayChange,
                      onPay: () => _pay(picked),
                      onEdit: () => _edit(picked),
                      onClaim: () => _claim(picked),
                      onClose: () => setState(() => _picked = null),
                    ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _SchemeFields {
  _SchemeFields(this.id, String name, String pct, int fixed, int limit)
      : name = TextEditingController(text: name),
        pct = TextEditingController(text: pct),
        fixed = TextEditingController(text: fixed == 0 ? '' : '$fixed'),
        limit = TextEditingController(text: limit == 0 ? '' : '$limit');
  final String? id;
  final TextEditingController name;
  final TextEditingController pct;
  final TextEditingController fixed;
  final TextEditingController limit;
}

class _Detail extends ConsumerStatefulWidget {
  const _Detail({required this.i, required this.mayChange, required this.onPay, required this.onEdit, required this.onClaim,
      required this.onClose});
  final InsurerRow i;
  final bool mayChange;
  final VoidCallback onPay;
  final VoidCallback onEdit;
  final VoidCallback onClaim;
  final VoidCallback onClose;
  @override
  ConsumerState<_Detail> createState() => _DetailState();
}

class _DetailState extends ConsumerState<_Detail> {
  bool _payments = false;

  @override
  Widget build(BuildContext context) {
    final i = widget.i;
    final data = Insurers(ref.watch(databaseProvider));
    final date = DateFormat('d MMM yy');
    final billed = data.billed(insurerId: i.id);
    final payments = data.payments(i.id);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(i.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        IconButton(tooltip: 'Close', onPressed: widget.onClose, icon: const Icon(Icons.close)),
      ]),
      if (i.phone.isNotEmpty || i.email.isNotEmpty) Text([i.phone, i.email].where((x) => x.isNotEmpty).join(' · '), style: quietCell),
      const SizedBox(height: 6),
      for (final s in i.activeSchemes) Text('${s.name}: ${s.terms}', style: const TextStyle(fontSize: 15)),
      const SizedBox(height: 12),
      FigureRow([
        Figure('Owes', shillings(i.owed), tone: i.owed > 0 ? Palette.ink : Palette.good),
        Figure('Sales billed', '${i.billedSales}'),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (widget.mayChange) FilledButton(onPressed: i.owed > 0 ? widget.onPay : null, child: const Text('Receive a payment')),
        OutlinedButton.icon(
            onPressed: billed.isEmpty ? null : widget.onClaim, icon: const Icon(Icons.download_outlined), label: const Text('Claim file')),
        if (widget.mayChange) OutlinedButton(onPressed: widget.onEdit, child: const Text('Edit')),
      ]),
      const SizedBox(height: 16),
      SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: false, label: Text('Sales billed (${billed.length})')),
          ButtonSegment(value: true, label: Text('Payments (${payments.length})')),
        ],
        selected: {_payments},
        showSelectedIcon: false,
        onSelectionChanged: (v) => setState(() => _payments = v.first),
      ),
      const SizedBox(height: 8),
      Expanded(
        child: _payments
            ? (payments.isEmpty
                ? Text('No payments yet.', style: quietCell)
                : ListView(children: [
                    for (final p in payments)
                      _line([
                        SizedBox(width: 80, child: cellText(date.format(p.at), style: quietCell)),
                        Expanded(child: cellText('${p.number} · ${methodLabel(p.method)}${p.reference.isEmpty ? '' : ' · ${p.reference}'}')),
                        SizedBox(width: 100, child: cellText(shillings(p.amount), right: true, style: strongCell)),
                      ]),
                  ]))
            : (billed.isEmpty
                ? Text('Nothing billed yet. On the till, pick the client (F3), then the insurance (F6).', style: quietCell)
                : ListView(children: [
                    for (final b in billed)
                      _line([
                        SizedBox(width: 80, child: cellText(date.format(b.at), style: quietCell)),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            cellText('${b.number} · ${b.customer}'),
                            cellText('${b.scheme} · member ${b.memberNo}', style: quietCell),
                            cellText('Client paid ${shillings(b.clientPaid)}'
                                '${b.takenOff > 0 ? ' · ${shillings(b.takenOff)} off by returns' : ''}', style: quietCell),
                          ]),
                        ),
                        SizedBox(
                          width: 100,
                          child: cellText(shillings(b.stillBilled), right: true,
                              style: b.stillBilled == 0 ? quietCell : strongCell),
                        ),
                      ]),
                  ])),
      ),
    ]);
  }

  Widget _line(List<Widget> children) => Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
        child: Row(children: children),
      );
}

String methodLabel(String method) => switch (method) {
      'cash' => 'Cash',
      'mobile_money' => 'Mobile money',
      'card' => 'Card',
      'bank' => 'Bank',
      _ => method,
    };
