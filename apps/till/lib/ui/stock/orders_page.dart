import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../data/orders.dart';
import '../../data/stock.dart';
import '../../data/device_prefs.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/medicine_finder.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'receive_page.dart' show orderToReceiveProvider;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

Color statusColour(OrderRow o) => switch (o.status) {
      'requested' => Palette.amber,
      'received' when o.partReceived => Palette.amber,
      'draft' => Palette.quiet,
      'sent' => Palette.accent,
      'received' => Palette.good,
      _ => Palette.bad,
    };

/// Stock > Purchase orders: orders to suppliers, one supplier each. They are made here or from the reorder list, sent
/// by "Mark as sent", and become received when the delivery is received against them.
class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key});
  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  String show = 'open';
  String? openId;
  final search = TextEditingController();
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final orders = PurchaseOrders(ref.watch(databaseProvider));
    final session = ref.watch(sessionProvider);
    final rows = orders.list(show: show, query: query);
    final open = openId == null ? null : orders.byId(openId!);
    final day = DateFormat('d MMM y');
    return PageFrame(
      title: 'Purchase orders',
      trailing: Row(children: [
        SearchBox(controller: search, hint: 'Number or supplier', width: 260, onChanged: (v) => setState(() => query = v)),
        const SizedBox(width: 12),
        Segments(child: SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'open', label: Text('Open')),
            ButtonSegment(value: 'received', label: Text('Received')),
            ButtonSegment(value: 'deleted', label: Text('Deleted')),
          ],
          selected: {show},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() {
            show = s.first;
            openId = null;
          }),
        )),
        const SizedBox(width: 12),
        if (session.can('receive'))
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('New order'),
            onPressed: () async {
              final id = await editOrder(context, ref, null);
              if (id != null) setState(() => openId = id);
            },
          ),
      ]),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: RowList<OrderRow>(
            cols: [const Col('Order', width: 130), const Col('Supplier', flex: 3), const Col('Status', width: 120),
              if (open == null) ...const [Col('Lines', width: 70, right: true), Col('Made', width: 130)],
              const Col('UGX', width: 120, right: true)],
            rows: rows,
            empty: switch (show) {
              'open' => 'No open purchase orders.\nMake one here, or from the reorder list.',
              'received' => 'No order has been received yet',
              _ => 'No order has been deleted',
            },
            selected: (o) => o.id == openId,
            onTap: (o) => setState(() => openId = o.id == openId ? null : o.id),
            cells: (o) => [
              cellText(o.number, style: strongCell),
              cellText(o.supplier),
              Align(alignment: Alignment.centerLeft, child: Tag(o.statusLabel, colour: statusColour(o))),
              if (open == null) ...[
                cellText('${o.lines}', right: true),
                cellText('  ${day.format(o.createdAt)}', style: quietCell),
              ],
              cellText(o.unpriced > 0 && o.total == 0 ? 'No prices' : shillings(o.total), right: true, style: strongCell),
            ],
          ),
        ),
        SidePanel(
          open: open != null,
          width: 440,
          child: open == null ? const SizedBox() : _Detail(key: ValueKey(open.id), order: open, onGone: () => setState(() => openId = null)),
        ),
      ]),
    );
  }
}

class _Detail extends ConsumerWidget {
  const _Detail({super.key, required this.order, required this.onGone});
  final OrderRow order;
  final VoidCallback onGone;

  void _run(BuildContext context, WidgetRef ref, void Function() act, String done) {
    try {
      act();
      ref.read(dataVersionProvider.notifier).bump();
      notify(context, done);
    } on StockRefused catch (e) {
      notify(context, e.message, problem: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(databaseProvider);
    final orders = PurchaseOrders(db);
    final session = ref.watch(sessionProvider);
    final lines = orders.lines(order.id);
    final when = DateFormat('d MMM y, HH:mm');
    final o = order;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Order ${o.number}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600))),
        Tag(o.statusLabel, colour: statusColour(o)),
      ]),
      const SizedBox(height: 4),
      Text(o.supplier, style: TextStyle(fontSize: 15, color: Palette.quiet)),
      const SizedBox(height: 12),
      Expanded(
        child: ListView(children: [
          OrderTimeline(steps: orders.timeline(o.id), when: when, under: {
            if (o.partReceived)
              'Part received': [for (final l in orders.shortLines(o.id)) '${l.name}: ${l.got} of ${units(l.ordered, l.unit)} came'],
          }),
          const SizedBox(height: 14),
          Text('Lines', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Palette.quiet)),
          for (final l in lines)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
              child: Row(children: [
                SizedBox(width: 110, child: Text(units(l.qty, l.unit), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5))),
                Expanded(child: Text(l.name, style: const TextStyle(fontSize: 15.5))),
                l.total == null
                    ? Tag('No price', colour: Palette.amber)
                    : Text(shillings(l.total!), style: const TextStyle(fontSize: 15.5)),
              ]),
            ),
          const SizedBox(height: 10),
          Row(children: [
            const Expanded(child: Text('Expected total', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            Text('UGX ${shillings(o.total)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
          if (o.unpriced > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${counted(o.unpriced, 'line has', 'lines have')} no price yet, so the total leaves them out.',
                  style: TextStyle(fontSize: 14.5, color: Palette.amber)),
            ),
          if (o.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(o.note, style: const TextStyle(fontSize: 15))),
          if (o.status == 'requested')
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Someone who may approve has to approve this request before it is sent.', style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (o.status == 'requested' && session.can('approve'))
          FilledButton(
            onPressed: () => _run(context, ref, () => orders.approve(session, o.id, now: ref.read(clockProvider)()), 'Order ${o.number} approved'),
            child: const Text('Approve'),
          ),
        if (o.status == 'draft' && session.can('receive'))
          FilledButton(
            onPressed: () => _run(context, ref, () => orders.markSent(session, o.id, now: ref.read(clockProvider)()), 'Order ${o.number} marked as sent'),
            child: const Text('Mark as sent'),
          ),
        if ((o.status == 'draft' || o.status == 'sent') && session.can('receive'))
          OutlinedButton(
            onPressed: () {
              ref.read(orderToReceiveProvider.notifier).set(o.id);
              ref.read(pageProvider.notifier).open('stock.receive');
            },
            child: const Text('Receive the delivery'),
          ),
        if (o.partReceived && session.can('receive'))
          FilledButton(
            onPressed: () {
              try {
                final made = orders.orderRest(session, o.id, now: ref.read(clockProvider)());
                ref.read(dataVersionProvider.notifier).bump();
                notify(context, 'Order ${made.$2} made for the rest. Find it under Open.');
              } on StockRefused catch (e) {
                notify(context, e.message, problem: true);
              }
            },
            child: const Text('Order the rest'),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: orders.text(o.id, pharmacy: session.pharmacy)));
            notify(context, 'The order is copied. Paste it into WhatsApp or an email, then press Mark as sent once the supplier has it.');
          },
        ),
        if (o.editable && session.can('receive'))
          OutlinedButton(onPressed: () => editOrder(context, ref, o.id), child: const Text('Change')),
        if (o.open && session.can('receive'))
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Palette.bad),
            onPressed: () async {
              final yes = await showGlass<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text('Delete order ${o.number}?'),
                  content: Text('It stays in the list of deleted orders. If ${o.supplier} already has it, tell them it is cancelled.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
                    FilledButton(style: FilledButton.styleFrom(backgroundColor: Palette.bad), onPressed: () => Navigator.pop(c, true),
                        child: const Text('Delete the order')),
                  ],
                ),
              );
              if (yes == true && context.mounted) {
                _run(context, ref, () => orders.delete(session, o.id, now: ref.read(clockProvider)()), 'Order ${o.number} deleted');
                onGone();
              }
            },
            child: const Text('Delete'),
          ),
      ]),
    ]);
  }
}

/// An order's steps top to bottom: a filled dot for each step done, with its time and who did it, and hollow dots for
/// the steps still to come.
class OrderTimeline extends StatelessWidget {
  const OrderTimeline({super.key, required this.steps, required this.when, this.under = const {}});
  final List<OrderStep> steps;
  final DateFormat when;
  final Map<String, List<String>> under; // lines to show in amber under a step, by its name
  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < steps.length; i++)
        Semantics(
          container: true,
          label: [steps[i].name, if (!steps[i].done) 'not yet', if (steps[i].at != null) when.format(steps[i].at!), if (steps[i].by != null) 'by ${steps[i].by}',
            if (steps[i].detail.isNotEmpty) steps[i].detail, ...?under[steps[i].name]].join(', '),
          excludeSemantics: true,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 22,
                child: Column(children: [
                  const SizedBox(height: 4),
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: steps[i].done ? _dot(steps[i]) : Colors.transparent,
                      border: Border.all(color: steps[i].done ? _dot(steps[i]) : Palette.line, width: 2),
                    ),
                  ),
                  if (i < steps.length - 1)
                    Expanded(child: Container(width: 2, color: steps[i + 1].done ? Palette.accent.withValues(alpha: 0.5) : Palette.line)),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: i < steps.length - 1 ? 12 : 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(steps[i].name,
                        style: TextStyle(fontSize: 15, fontWeight: steps[i].done ? FontWeight.w600 : FontWeight.w400,
                            color: steps[i].done ? Palette.ink : Palette.quiet)),
                    if (steps[i].at != null)
                      Text('${when.format(steps[i].at!)}${steps[i].by == null ? '' : ' · ${steps[i].by}'}',
                          style: TextStyle(fontSize: 14, color: Palette.quiet)),
                    if (steps[i].detail.isNotEmpty) Text(steps[i].detail, style: TextStyle(fontSize: 14, color: Palette.quiet)),
                    for (final u in under[steps[i].name] ?? const <String>[]) Text(u, style: TextStyle(fontSize: 14, color: Palette.amber)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
    ]);
  }

  static Color _dot(OrderStep s) => switch (s.name) {
        'Part received' => Palette.amber,
        'Received' => Palette.good,
        'Deleted' => Palette.bad,
        _ => Palette.accent,
      };
}

class _EditLine {
  _EditLine(this.p, int qty, int? cost)
      : qty = TextEditingController(text: '$qty'),
        cost = TextEditingController(text: cost == null ? '' : '$cost');
  final ProductRow p;
  final TextEditingController qty, cost;
  void dispose() {
    qty.dispose();
    cost.dispose();
  }
}

/// Makes a new order ([id] null) or changes a request or draft. Returns the order's id once saved.
Future<String?> editOrder(BuildContext context, WidgetRef ref, String? id) async {
  final db = ref.read(databaseProvider);
  final orders = PurchaseOrders(db);
  final meds = Medicines(db);
  final existing = id == null ? null : orders.byId(id);
  final lines = <_EditLine>[
    if (id != null)
      for (final l in orders.lines(id))
        if (meds.byId(l.productId) case final p?) _EditLine(p, l.qty, l.unitCost),
  ];
  final gone = <_EditLine>[];
  final note = TextEditingController(text: existing?.note ?? '');
  String? supplier = existing?.supplierId ?? devicePref(db, 'last.supplier');
  String? saved;
  final suppliers = Purchasing(db).suppliers();
  if (supplier != null && !suppliers.any((s) => s.id == supplier)) supplier = null;
  await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: id == null ? 'New purchase order' : 'Change order ${existing!.number}',
        width: 680,
        saveLabel: id == null ? 'Make the order' : 'Save the order',
        onSave: () {
          final input = <OrderLineInput>[];
          for (final l in lines) {
            final q = int.tryParse(l.qty.text.trim());
            if (q == null) return 'Type a whole number for ${l.p.name}';
            final cost = l.cost.text.trim().isEmpty ? null : amountOf(l.cost.text);
            if (l.cost.text.trim().isNotEmpty && cost == null) return 'The cost of ${l.p.name} is not a number';
            input.add(OrderLineInput(l.p.id, q, cost));
          }
          final session = ref.read(sessionProvider);
          final now = ref.read(clockProvider)();
          try {
            if (id == null) {
              if (supplier == null) return 'Pick the supplier';
              saved = orders.create(session, supplier!, input, note: note.text, now: now).$1;
            } else {
              orders.edit(session, id, input, note: note.text, now: now);
              saved = id;
            }
          } on StockRefused catch (e) {
            return e.message;
          }
          ref.read(dataVersionProvider.notifier).bump();
          return null;
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (id == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: supplier,
                decoration: InputDecoration(labelText: 'Supplier', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                items: [for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => set(() {
                  supplier = v;
                  if (v != null) setDevicePref(db, 'last.supplier', v);
                }),
              ),
            )
          else
            Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(existing!.supplier, style: const TextStyle(fontSize: 16))),
          MedicineFinder(
            onPick: (p) => set(() {
              if (lines.any((l) => l.p.id == p.id)) return;
              final price = supplier == null ? null : orders.pricesFor(p.id).where((x) => x.supplierId == supplier).firstOrNull;
              lines.add(_EditLine(p, 1, price?.unitCost ?? (p.cost > 0 ? p.cost : null)));
            }),
          ),
          const SizedBox(height: 8),
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('Find each medicine to order above.', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(child: Text(l.p.name, style: const TextStyle(fontSize: 15.5), overflow: TextOverflow.ellipsis)),
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: l.qty,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(isDense: true, suffixText: l.p.unit, border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: l.cost,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(isDense: true, hintText: 'No price', labelText: 'Cost a unit',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
                  ),
                ),
                IconButton(tooltip: 'Remove', icon: const Icon(Icons.close), onPressed: () => set(() {
                  lines.remove(l);
                  gone.add(l);
                })),
              ]),
            ),
          const SizedBox(height: 8),
          Field('Note for the supplier', note, lines: 2),
        ]),
      ),
    ),
  );
  for (final l in [...lines, ...gone]) {
    disposeLater(l.dispose);
  }
  disposeLater(note.dispose);
  return saved;
}
