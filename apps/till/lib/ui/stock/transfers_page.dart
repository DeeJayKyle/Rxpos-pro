import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../data/stock.dart';
import '../../data/transfers.dart';
import '../../state/app_state.dart';
import '../../print/a4.dart';
import '../../print/papers_pdf.dart';
import '../widgets/a4_out.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/medicine_finder.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import '../widgets/glass.dart';
import '../screen_size.dart';

final _when = DateFormat('d MMM yyyy, HH:mm');

/// Stock > Transfers: stock sent to the pharmacy's other branches, and stock they sent here, received once.
class TransfersPage extends ConsumerStatefulWidget {
  const TransfersPage({super.key});
  @override
  ConsumerState<TransfersPage> createState() => _TransfersPageState();
}

class _TransfersPageState extends ConsumerState<TransfersPage> {
  bool _sent = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final transfers = Transfers(ref.watch(databaseProvider));
    final branches = transfers.branches();
    final canMove = ref.watch(sessionProvider).can('receive');
    final rows = _sent ? transfers.sent() : transfers.incoming();
    final waiting = transfers.inTransitHere();
    return PageFrame(
      title: 'Transfers between branches',
      trailing: Row(children: [
        Segments(child: SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(waiting == 0 ? 'Incoming' : 'Incoming ($waiting)')),
            const ButtonSegment(value: true, label: Text('Sent')),
          ],
          selected: {_sent},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _sent = s.first),
        )),
        const SizedBox(width: 12),
        if (canMove)
          Tooltip(
            message: branches.isEmpty ? 'The pharmacy\'s other branches show here once this till is connected to the shared cloud' : '',
            child: FilledButton.icon(
              onPressed: branches.isEmpty ? null : () => showGlass<void>(context: context, builder: (_) => const _NewTransfer()),
              icon: const Icon(Icons.local_shipping_outlined),
              label: const Text('New transfer'),
            ),
          ),
      ]),
      child: RowList<TransferRow>(
        cols: [
          const Col('Transfer', width: 140),
          const Col('Sent', width: 170),
          Col(_sent ? 'To' : 'From', flex: 2),
          const Col('Units', width: 90, right: true),
          const Col('At cost', width: 120, right: true),
          const Col('Status', width: 190),
          const Col('', width: 110, right: true),
        ],
        rows: rows,
        empty: _sent
            ? (branches.isEmpty ? 'No transfers sent. Other branches show once this till is connected to the shared cloud.' : 'No transfers sent yet')
            : 'Nothing has been sent to this branch',
        onTap: (r) => showGlass<void>(context: context, builder: (_) => _TransferView(transferId: r.id, canReceive: canMove && !_sent)),
        cells: (r) => [
          cellText(r.number, style: strongCell),
          cellText(_when.format(r.at), style: quietCell),
          cellText(_sent ? r.toName : r.fromName),
          cellText('${r.units}', right: true),
          cellText(shillings(r.value), right: true),
          Align(
            alignment: Alignment.centerLeft,
            child: switch (r.state) {
              TransferState.inTransit => Tag('In transit', colour: Palette.amber),
              TransferState.received => Tag('Received', colour: Palette.good),
              TransferState.short => Tag('Received (short)', colour: Palette.bad),
            },
          ),
          if (!_sent && r.state == TransferState.inTransit && canMove)
            TextButton(
                onPressed: () => showGlass<void>(context: context, builder: (_) => _TransferView(transferId: r.id, canReceive: true)),
                child: const Text('Receive'))
          else
            const SizedBox.shrink(),
        ],
      ),
    );
  }
}

class _Pick {
  _Pick(this.row) : qty = TextEditingController(text: '1');
  final ProductRow row;
  final TextEditingController qty;
}

class _NewTransfer extends ConsumerStatefulWidget {
  const _NewTransfer();
  @override
  ConsumerState<_NewTransfer> createState() => _NewTransferState();
}

class _NewTransferState extends ConsumerState<_NewTransfer> {
  String? _to;
  final _note = TextEditingController();
  final _lines = <_Pick>[];
  String? _problem;

  @override
  void dispose() {
    _note.dispose();
    for (final l in _lines) {
      l.qty.dispose();
    }
    super.dispose();
  }

  void _send() {
    final to = _to;
    if (to == null) return setState(() => _problem = 'Pick the branch to send to');
    try {
      final number = Transfers(ref.read(databaseProvider)).send(
        ref.read(sessionProvider),
        toBranch: to,
        lines: [for (final l in _lines) SendLine(l.row.id, int.tryParse(l.qty.text.trim()) ?? 0)],
        note: _note.text,
        now: ref.read(clockProvider)(),
      );
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context);
      notify(context, 'Sent on $number. The stock has left this branch and shows as in transit');
    } on StockRefused catch (e) {
      setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final transfers = Transfers(ref.watch(databaseProvider));
    final today = dayOf(ref.watch(clockProvider)());
    return AlertDialog(
      title: const Text('Send stock to another branch'),
      content: SizedBox(
        width: 640,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String>(
            initialValue: _to,
            decoration: const InputDecoration(labelText: 'Send to', border: OutlineInputBorder()),
            items: [for (final b in transfers.branches()) DropdownMenuItem(value: b.id, child: Text(b.name))],
            onChanged: (v) => setState(() => _to = v),
          ),
          const SizedBox(height: 12),
          MedicineFinder(
            width: 640,
            onPick: (p) => setState(() {
              if (_lines.every((l) => l.row.id != p.id)) _lines.add(_Pick(p));
            }),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView(shrinkWrap: true, children: [
              for (final l in _lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: cellText(l.row.name, style: strongCell)),
                    SizedBox(width: 150, child: cellText('${units(transfers.sellable(l.row.id, today), l.row.unit)} here', style: quietCell)),
                    SizedBox(
                      width: 90,
                      child: TextField(
                        controller: l.qty,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Take off',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                        _lines.remove(l);
                        l.qty.dispose();
                      }),
                    ),
                  ]),
                ),
            ]),
          ),
          if (_lines.isEmpty) Text('Find medicines to send. Batches go by expiry, never expired ones.', style: quietCell),
          const SizedBox(height: 10),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)', isDense: true, border: OutlineInputBorder())),
          if (_problem != null) ...[
            const SizedBox(height: 10),
            Text(_problem!, style: TextStyle(color: Palette.bad, fontSize: 15)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _lines.isEmpty ? null : _send, child: const Text('Send')),
      ],
    );
  }
}

class _TransferView extends ConsumerStatefulWidget {
  const _TransferView({required this.transferId, required this.canReceive});
  final String transferId;
  final bool canReceive;
  @override
  ConsumerState<_TransferView> createState() => _TransferViewState();
}

class _TransferViewState extends ConsumerState<_TransferView> {
  final _arrived = <String, TextEditingController>{};
  String? _problem;

  @override
  void dispose() {
    for (final c in _arrived.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _receive() {
    try {
      final full = Transfers(ref.read(databaseProvider)).receive(
        ref.read(sessionProvider),
        widget.transferId,
        arrived: {for (final e in _arrived.entries) e.key: int.tryParse(e.value.text.trim()) ?? -1},
        now: ref.read(clockProvider)(),
      );
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context);
      notify(context, full ? 'Received. The stock is on the shelves here' : 'Received short. What arrived is on the shelves here');
    } on StockRefused catch (e) {
      setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final transfers = Transfers(ref.watch(databaseProvider));
    final all = [...transfers.incoming(), ...transfers.sent()];
    final head = all.where((t) => t.id == widget.transferId).firstOrNull;
    if (head == null) return const AlertDialog(content: Text('That transfer is not on this till'));
    final lines = transfers.lines(widget.transferId);
    final open = widget.canReceive && head.state == TransferState.inTransit;
    for (final l in lines) {
      _arrived.putIfAbsent(l.id, () => TextEditingController(text: '${l.qty}'));
    }
    final date = DateFormat('MMM yyyy');
    return AlertDialog(
      title: Text('${head.number} · ${head.fromName} to ${head.toName}'),
      content: SizedBox(
        width: 680,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'Sent by ${head.userName}, ${_when.format(head.at)}'
            '${head.receivedAt == null ? '' : ' · received by ${head.receivedBy}, ${_when.format(head.receivedAt!)}'}'
            '${head.note.isEmpty ? '' : '\n${head.note}'}',
            style: quietCell,
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: ListView(shrinkWrap: true, children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: cellText(l.name, style: strongCell)),
                    SizedBox(width: 100, child: cellText(l.batchNo.isEmpty ? '–' : l.batchNo, style: quietCell)),
                    SizedBox(width: 90, child: cellText(l.expiry == null ? 'No expiry' : date.format(DateTime.parse(l.expiry!)), style: quietCell)),
                    SizedBox(width: 90, child: cellText('${l.qty} sent', right: true)),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 100,
                      child: open
                          ? TextField(
                              controller: _arrived[l.id],
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.right,
                              decoration: const InputDecoration(isDense: true, labelText: 'Arrived', border: OutlineInputBorder()),
                            )
                          : cellText(l.arrived == null ? 'on the way' : '${l.arrived} arrived', right: true,
                              style: TextStyle(fontSize: 15.5, color: (l.arrived ?? l.qty) < l.qty ? Palette.bad : Palette.quiet)),
                    ),
                  ]),
                ),
            ]),
          ),
          if (_problem != null) ...[
            const SizedBox(height: 10),
            Text(_problem!, style: TextStyle(color: Palette.bad, fontSize: 15)),
          ],
        ]),
      ),
      actions: [
        BusyButton(
          icon: Icons.local_shipping_outlined,
          label: 'Delivery note',
          busyLabel: 'Saving…',
          onPressed: () async {
            final db = ref.read(databaseProvider);
            final note = DeliveryNote.transfer(db, widget.transferId);
            if (note == null) return;
            await openA4(context, ref, folder: 'delivery notes', file: 'delivery-${note.number}.pdf', what: 'Delivery note ${note.number}',
                make: () => deliveryNotePdf(note, readA4Style(db)));
          },
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(open ? 'Not now' : 'Close')),
        if (open) FilledButton(onPressed: _receive, child: const Text('Receive')),
      ],
    );
  }
}
