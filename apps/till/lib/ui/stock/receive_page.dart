import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/clock.dart';
import '../../core/money.dart';
import '../../core/gs1.dart';
import '../../core/pricing.dart';
import '../../data/delivery_check.dart';
import '../../data/orders.dart';
import '../../data/delivery_drafts.dart';
import '../../data/stock.dart';
import '../../data/device_prefs.dart';
import '../../state/app_state.dart';
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/record_link.dart';
import '../widgets/table.dart';
import 'delivery_detail.dart';
import 'medicines_page.dart' show editMedicine;
import 'suppliers.dart';
import '../widgets/glass.dart';
import '../money/money_widgets.dart';
import '../widgets/common.dart';
import '../widgets/camera_scan.dart';
import '../../data/invoice_read.dart';
import '../../scan/invoice_pages.dart';
import '../../state/sync_state.dart' show cloudTransportProvider;
import '../../sync/cloud.dart' show CloudOffline;
import 'invoice_scan.dart';

/// Turns what was typed as an expiry into YYYY-MM-DD. Takes 2028-06-30, 30/06/2028, 06/2028 or 6/28 (the end of
/// that month). Null when it cannot be read.
String? readExpiry(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final iso = DateTime.tryParse(t);
  if (iso != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(t)) return dayOf(iso);
  final full = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})$').firstMatch(t);
  if (full != null) {
    final d = int.parse(full[1]!), m = int.parse(full[2]!), y = int.parse(full[3]!);
    if (m < 1 || m > 12 || d < 1 || d > DateTime(y, m + 1, 0).day) return null;
    return dayOf(DateTime(y, m, d));
  }
  final month = RegExp(r'^(\d{1,2})[/.-](\d{2}|\d{4})$').firstMatch(t);
  if (month != null) {
    final m = int.parse(month[1]!);
    var y = int.parse(month[2]!);
    if (y < 100) y += 2000;
    if (m < 1 || m > 12) return null;
    return dayOf(DateTime(y, m + 1, 0));
  }
  return null;
}

/// A purchase order to open on the receive page, set by the Purchase orders page.
class OrderToReceive extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

final orderToReceiveProvider = NotifierProvider<OrderToReceive, String?>(OrderToReceive.new);

class _Line {
  _Line(this.p, {this.ordered})
      : packs = TextEditingController(text: '1'),
        size = TextEditingController(text: '1'),
        total = TextEditingController(),
        batch = TextEditingController(),
        expiry = TextEditingController(),
        price = TextEditingController();
  final ProductRow p;
  final TextEditingController packs, size, total, batch, expiry, price;
  final int? ordered; // units on the purchase order, when the delivery fills one
  int scanned = 0; // packs checked by scanning
  InvoiceNote? read; // filled from a supplier's invoice read by the cloud
  void dispose() {
    for (final c in [packs, size, total, batch, expiry, price]) {
      c.dispose();
    }
  }

  int get qty => (int.tryParse(packs.text) ?? 0) * (int.tryParse(size.text) ?? 0);
  int get money => amountOf(total.text) ?? 0;

  ReceiveLine toLine() => ReceiveLine(
        productId: p.id,
        packs: int.tryParse(packs.text) ?? 0,
        packSize: int.tryParse(size.text) ?? 0,
        total: amountOf(total.text) ?? -1,
        batchNo: batch.text,
        expiry: readExpiry(expiry.text),
        newPrice: price.text.trim().isEmpty ? null : amountOf(price.text),
      );
}

/// A delivery draft to carry on with, set by Purchase History > Drafts.
class DraftToContinue extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) => state = id;
}

final draftToContinueProvider = NotifierProvider<DraftToContinue, String?>(DraftToContinue.new);

/// Stock > Receive a delivery: one supplier invoice, line by line with batch and expiry. Stock goes up when it is saved.
class ReceivePage extends ConsumerStatefulWidget {
  const ReceivePage({super.key, this.history = false});
  final bool history; // Purchase History: the deliveries received, its own entry as in the RxPOS apps
  @override
  ConsumerState<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends ConsumerState<ReceivePage> {
  late int _tab = widget.history ? 1 : 0; // new delivery, past deliveries, supplier prices
  // A new delivery starts on the supplier used last time on this computer.
  late String? _supplier = devicePref(ref.read(databaseProvider), 'last.supplier');
  final _invoice = TextEditingController();
  final _date = TextEditingController();
  final _paid = TextEditingController(text: '0');
  final _note = TextEditingController();
  final _invoiceTotal = TextEditingController();
  bool _checked = false; // "I have checked every line against the invoice"
  String _paidWith = 'cash';
  final _lines = <_Line>[];
  String? _problem;
  int _addKey = 0;
  String? _orderId;
  String _orderNumber = '';
  String? _draftId; // the draft being carried on with, taken away once the delivery is saved
  InvoiceReading? _reading; // the invoice the lines were read off, while its banner shows
  final _unmatched = <InvoiceLine>[]; // lines read off the invoice with no medicine yet
  String? _busy; // reading an invoice: what is happening

  @override
  void initState() {
    super.initState();
    _date.text = dayOf(ref.read(clockProvider)());
    final order = ref.read(orderToReceiveProvider);
    if (order != null) {
      _fillFromOrder(order);
      Future.microtask(() => ref.read(orderToReceiveProvider.notifier).set(null));
    }
    final draft = widget.history ? null : ref.read(draftToContinueProvider);
    if (draft != null) {
      _fillFromDraft(draft);
      Future.microtask(() => ref.read(draftToContinueProvider.notifier).set(null));
    }
  }

  Map<String, Object?> _draftData() => {
        'supplierId': _supplier,
        'invoiceNo': _invoice.text,
        'invoiceDate': _date.text,
        'paid': _paid.text,
        'paidWith': _paidWith,
        'note': _note.text,
        'invoiceTotal': _invoiceTotal.text,
        'orderId': _orderId,
        'orderNumber': _orderNumber,
        'lines': [
          for (final l in _lines)
            {
              'productId': l.p.id, 'name': l.p.name, 'packs': l.packs.text, 'size': l.size.text, 'total': l.total.text,
              'batch': l.batch.text, 'expiry': l.expiry.text, 'price': l.price.text, 'ordered': l.ordered, 'scanned': l.scanned,
              if (l.read != null) 'read': l.read!.toJson(),
            },
        ],
        if (_unmatched.isNotEmpty)
          'unmatched': [
            for (final u in _unmatched)
              {'name': u.read.name, 'page': u.read.page, 'packs': u.packs, 'total': u.total, 'batch': u.batch, 'expiry': u.expiry, 'note': u.note},
          ],
        if (_reading != null)
          'reading': {'invoiceNo': _reading!.invoiceNo, 'total': _reading!.total, 'linesTotal': _reading!.linesTotal, 'readings': _reading!.readings},
      };

  /// Carries on with a saved draft: everything typed comes back, line by line.
  void _fillFromDraft(String id) {
    final db = ref.read(databaseProvider);
    final d = DeliveryDrafts(db).byId(id);
    if (d == null) return;
    final meds = Medicines(db);
    _clear();
    final data = d.data;
    _supplier = data['supplierId'] as String?;
    _invoice.text = data['invoiceNo'] as String? ?? '';
    _date.text = data['invoiceDate'] as String? ?? _date.text;
    _paid.text = data['paid'] as String? ?? '0';
    _paidWith = data['paidWith'] as String? ?? 'cash';
    _note.text = data['note'] as String? ?? '';
    _invoiceTotal.text = data['invoiceTotal'] as String? ?? '';
    _orderId = data['orderId'] as String?;
    _orderNumber = data['orderNumber'] as String? ?? '';
    for (final l in d.lines) {
      final p = meds.byId(l['productId'] as String? ?? '');
      if (p == null) continue;
      final line = _Line(p, ordered: l['ordered'] as int?);
      line.packs.text = l['packs'] as String? ?? '';
      line.size.text = l['size'] as String? ?? line.size.text;
      line.total.text = l['total'] as String? ?? '';
      line.batch.text = l['batch'] as String? ?? '';
      line.expiry.text = l['expiry'] as String? ?? '';
      line.price.text = l['price'] as String? ?? '';
      line.scanned = l['scanned'] as int? ?? 0;
      if (l['read'] is Map<String, Object?>) line.read = InvoiceNote.fromJson(l['read']! as Map<String, Object?>);
      _lines.add(line);
    }
    for (final u in (data['unmatched'] as List?) ?? const []) {
      if (u is! Map<String, Object?>) continue;
      _unmatched.add(InvoiceLine(
        read: InvoiceItem(name: '${u['name'] ?? ''}', page: u['page'] as int? ?? 1),
        packs: u['packs'] as int? ?? 1,
        total: u['total'] as int? ?? 0,
        batch: '${u['batch'] ?? ''}',
        expiry: '${u['expiry'] ?? ''}',
        note: '${u['note'] ?? ''}',
      ));
    }
    if (data['reading'] case final Map<String, Object?> r) {
      _reading = InvoiceReading(invoiceNo: '${r['invoiceNo'] ?? ''}', total: r['total'] as int? ?? 0, linesTotal: r['linesTotal'] as int? ?? 0,
          readings: r['readings'] as int? ?? 1);
    }
    _draftId = d.id;
  }

  void _saveDraft() {
    try {
      DeliveryDrafts(ref.read(databaseProvider)).save(ref.read(sessionProvider), _draftData(), id: _draftId, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      setState(_clear);
      notify(context, 'Saved as a draft. Carry on from Purchase History > Drafts.');
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
    }
  }

  /// Starts the delivery from a purchase order: its supplier and lines, each at the expected cost.
  void _fillFromOrder(String id) {
    final db = ref.read(databaseProvider);
    final orders = PurchaseOrders(db);
    final o = orders.byId(id);
    if (o == null) return;
    final meds = Medicines(db);
    for (final l in _lines) {
      l.dispose();
    }
    _lines.clear();
    for (final l in orders.lines(id)) {
      final p = meds.byId(l.productId);
      if (p == null) continue;
      final line = _Line(p, ordered: l.qty)..packs.text = '${l.qty}';
      if (l.total != null) line.total.text = '${l.total}';
      _lines.add(line);
    }
    _supplier = o.supplierId;
    _orderId = o.id;
    _orderNumber = o.number;
    _problem = null;
  }

  /// A medicine picked or scanned. Against an order, a medicine already on it is checked off one pack at a time.
  /// A pack's GS1 2D code: the medicine with its product number, with the batch and expiry the code carries.
  void _scanned(String text) {
    final g = parseGs1(text);
    if (g == null) return;
    final forms = gtinForms(g.gtin);
    final db = ref.read(databaseProvider);
    final hit = db.select('SELECT id FROM product WHERE barcode IN (${List.filled(forms.length, '?').join(', ')}) AND merged_into IS NULL', forms);
    final p = hit.isEmpty ? null : Medicines(db).byId(hit.first['id']! as String);
    if (p == null) {
      notify(context, 'No medicine has the product number ${g.gtin}. Add it to the list with that barcode first.', problem: true);
      setState(() => _addKey++);
      return;
    }
    _pick(p);
    final line = _lines.lastWhere((l) => l.p.id == p.id);
    setState(() {
      if (g.batch.isNotEmpty) line.batch.text = g.batch;
      if (g.expiry.isNotEmpty) line.expiry.text = g.expiry;
    });
    notify(context, '${p.name}${g.batch.isEmpty ? '' : ', batch ${g.batch}'}${g.expiry.isEmpty ? '' : ', expires ${g.expiry}'}: from the pack\'s code');
  }

  /// A code read by the camera: a pack's GS1 code as a scan, else the medicine with that barcode.
  void _camera(String code) {
    if (parseGs1(code) != null) return _scanned(code);
    final db = ref.read(databaseProvider);
    final forms = gtinForms(code);
    final hit = db.select('SELECT id FROM product WHERE barcode IN (${List.filled(forms.length, '?').join(', ')}) AND merged_into IS NULL', forms);
    final p = hit.isEmpty ? null : Medicines(db).byId(hit.first['id']! as String);
    if (p == null) {
      notify(context, 'No medicine has the barcode $code. Add it to the list with that barcode first.', problem: true);
      return;
    }
    _pick(p);
    notify(context, '${p.name} added');
  }

  void _pick(ProductRow p) {
    setState(() {
      _addKey++;
      if (_orderId != null) {
        final on = _lines.where((l) => l.p.id == p.id).firstOrNull;
        if (on != null) {
          on.scanned++;
          return;
        }
        _lines.add(_Line(p)..scanned = 1);
        return;
      }
      _lines.add(_Line(p));
    });
  }

  @override
  void dispose() {
    for (final c in [_invoice, _date, _paid, _note, _invoiceTotal]) {
      c.dispose();
    }
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  Delivery _delivery() => Delivery(
        supplierId: _supplier ?? '',
        invoiceNo: _invoice.text,
        invoiceDate: _date.text.trim(),
        lines: [for (final l in _lines) l.toLine()],
        paid: amountOf(_paid.text) ?? -1,
        paidWith: _paidWith,
        note: _note.text,
        orderId: _orderId,
        invoiceTotal: _invoiceTotal.text.trim().isEmpty ? null : amountOf(_invoiceTotal.text),
      );

  void _clear() {
    for (final l in _lines) {
      l.dispose();
    }
    _lines.clear();
    _invoice.clear();
    _paid.text = '0';
    _note.clear();
    _invoiceTotal.clear();
    _checked = false;
    _problem = null;
    _orderId = null;
    _orderNumber = '';
    _draftId = null;
    _reading = null;
    _unmatched.clear();
  }

  /// A supplier's invoice (photos or a PDF) read by the pharmacy cloud: its lines go on the page for checking, the
  /// medicines matched where that is safe. Nothing is saved until the delivery is.
  Future<void> _readInvoice(List<InvoiceFile> files) async {
    final db = ref.read(databaseProvider);
    setState(() => _busy = 'Getting the pages ready…');
    try {
      final pages = await invoicePages(files);
      if (pages.isEmpty) throw const FormatException('Nothing to read in what was chosen');
      final r = await readInvoice(db, ref.read(cloudTransportProvider), pages,
          onPage: (n, of) => mounted ? setState(() => _busy = 'Reading${of > 1 ? ' page $n of $of' : ''} with two AI readings…') : null);
      if (!mounted) return;
      final scan = matchInvoice(db, r, suppliers: {for (final s in Purchasing(db).suppliers()) s.id: s.name}, now: ref.read(clockProvider)());
      if (scan.lines.isEmpty) {
        notify(context, 'No medicine lines could be read on the invoice. Try a sharper photo, or type the lines.', problem: true);
        return;
      }
      setState(() {
        if (scan.supplierId != null) _supplier = scan.supplierId;
        if (_invoice.text.trim().isEmpty) _invoice.text = r.invoiceNo;
        if (scan.date.isNotEmpty) _date.text = scan.date;
        if (_invoiceTotal.text.trim().isEmpty && r.total > 0) _invoiceTotal.text = '${r.total}';
        for (final l in scan.lines) {
          if (l.product == null) {
            _unmatched.add(l);
          } else {
            _lines.add(_lineOf(l, l.product!)..read = InvoiceNote.of(l));
          }
        }
        _reading = r;
        _checked = false;
        _problem = null;
      });
      notify(context, 'Read ${counted(scan.lines.length, 'line')}: ${scan.lines.length - scan.unmatched} matched'
          '${scan.unmatched > 0 ? ', ${scan.unmatched} to pick' : ''}. Check every line against the invoice before saving.');
    } on CloudOffline catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    } on FormatException catch (e) {
      if (mounted) notify(context, e.message, problem: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// An Add Stock line from a line read off the invoice.
  _Line _lineOf(InvoiceLine l, ProductRow p) {
    final line = _Line(p);
    line.packs.text = '${l.packs}';
    line.size.text = '${l.size}';
    if (l.total > 0) line.total.text = '${l.total}';
    line.batch.text = l.batch;
    // as people type it: 30/06/2028
    line.expiry.text = l.expiry.length == 10 ? '${l.expiry.substring(8)}/${l.expiry.substring(5, 7)}/${l.expiry.substring(0, 4)}' : l.expiry;
    return line;
  }

  /// The medicine for an invoice line not matched yet, as the person chose it.
  void _pickFor(InvoiceLine l, String productId) {
    final p = Medicines(ref.read(databaseProvider)).byId(productId);
    if (p == null) return;
    setState(() {
      _unmatched.remove(l);
      // the medicine is now the person's choice; any other doubt on the line stays to check
      _lines.add(_lineOf(l, p)
        ..read = InvoiceNote(name: l.read.name, page: l.read.page, check: {...l.check}..remove('name'), note: l.note));
    });
  }

  /// "Or is it …?" on a line read off the invoice: the line goes to the other medicine, with what was typed.
  void _swap(_Line old, String productId) {
    final p = Medicines(ref.read(databaseProvider)).byId(productId);
    if (p == null) return;
    setState(() {
      final line = _Line(p)
        ..read = old.read
        ..scanned = old.scanned;
      for (final (a, b) in [(line.packs, old.packs), (line.size, old.size), (line.total, old.total), (line.batch, old.batch),
        (line.expiry, old.expiry), (line.price, old.price)]) {
        a.text = b.text;
      }
      final i = _lines.indexOf(old);
      _lines[i] = line;
      old.dispose();
    });
  }

  Future<void> _findFor(InvoiceLine l) async {
    final p = await showGlass<ProductRow>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Which medicine is "${l.read.name}"?'),
        content: SizedBox(width: 540, child: _AddMedicine(onPick: (p) => Navigator.pop(c, p))),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel'))],
      ),
    );
    if (p != null) _pickFor(l, p.id);
  }

  Future<void> _save() async {
    if (_invoiceTotal.text.trim().isNotEmpty && amountOf(_invoiceTotal.text) == null) {
      setState(() => _problem = 'The invoice total is not a number');
      return;
    }
    if (_supplier == null) {
      setState(() => _problem = 'Pick the supplier');
      return;
    }
    if (_unmatched.isNotEmpty) {
      setState(() => _problem = '${counted(_unmatched.length, 'line')} from the invoice have no medicine yet: pick each one, or leave it out');
      return;
    }
    final unchecked = _lines.where((l) => l.read?.toCheck ?? false).length;
    if (unchecked > 0) {
      setState(() => _problem = '${counted(unchecked, 'line')} still to check: compare each marked line with the invoice and press Checked');
      return;
    }
    for (final l in _lines) {
      if (l.expiry.text.trim().isNotEmpty && readExpiry(l.expiry.text) == null) {
        setState(() => _problem = 'The expiry of ${l.p.name} cannot be read. Type it like 06/2028 or 30/06/2028.');
        return;
      }
    }
    final d = _delivery();
    final now = ref.read(clockProvider)();
    final buying = Purchasing(ref.read(databaseProvider));
    final warn = [
      if (_orderId != null)
        ...scanCheck([
          for (final l in _lines)
            ScannedLine(name: l.p.name, onOrder: l.ordered != null, packs: int.tryParse(l.packs.text) ?? 0, scanned: l.scanned),
        ]),
      if (_lines.isNotEmpty) ...buying.warnings(d, now: now),
    ];
    if (warn.isNotEmpty) {
      final go = await showGlass<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Look at these before saving'),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final w in warn) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $w', style: const TextStyle(fontSize: 15.5))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Go back')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save anyway')),
          ],
        ),
      );
      if (go != true) return;
    }
    try {
      final (_, number) = buying.receive(ref.read(sessionProvider), d, now: now);
      // the words on the invoice, so the next invoice with them is matched at once
      for (final l in _lines) {
        if (l.read != null) learnName(ref.read(databaseProvider), l.read!.name, l.p.id);
      }
      if (_draftId != null) DeliveryDrafts(ref.read(databaseProvider)).remove(ref.read(sessionProvider), _draftId!);
      ref.read(dataVersionProvider.notifier).bump();
      setState(_clear);
      if (mounted) {
        notify(context, 'Delivery $number saved. The stock is up.${d.orderId != null ? ' The purchase order is marked received.' : ''}');
      }
    } on StockRefused catch (e) {
      setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final buying = Purchasing(db);
    final suppliers = buying.suppliers();
    // A remembered supplier that is no longer on the list is not used.
    if (_supplier != null && !suppliers.any((s) => s.id == _supplier)) _supplier = null;
    final total = _lines.fold(0, (a, l) => a + l.money);
    return PageFrame(
      title: widget.history ? 'Purchase History' : 'Add Stock',
      trailing: Segments(child: widget.history
          ? SegmentedButton<int>(
              segments: [
                const ButtonSegment(value: 1, label: Text('Deliveries')),
                ButtonSegment(value: 3, label: Text(switch (DeliveryDrafts(db).list(ref.watch(sessionProvider)).length) { 0 => 'Drafts', final n => 'Drafts ($n)' })),
              ],
              selected: {_tab},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            )
          : SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 0, label: Text('New delivery')),
          ButtonSegment(value: 2, label: Text('Supplier prices')),
        ],
        selected: {_tab},
        showSelectedIcon: false,
        onSelectionChanged: (s) => setState(() => _tab = s.first),
      )),
      child: _tab == 3
          ? const DeliveryDraftsList()
          : _tab == 1
          ? const DeliveriesList()
          : _tab == 2
          ? const SupplierPricesView()
          : FillColumn(children: [
              ToolRow(children: [
                SizedBox(
                  width: 280,
                  child: DropdownButtonFormField<String>(
                      isExpanded: true,
                    initialValue: suppliers.any((s) => s.id == _supplier) ? _supplier : null,
                    decoration: InputDecoration(labelText: 'Supplier', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                    items: [for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() {
                      _supplier = v;
                      if (v != null) setDevicePref(db, 'last.supplier', v);
                      if (_orderId != null && PurchaseOrders(db).byId(_orderId!)?.supplierId != v) {
                        _orderId = null;
                        _orderNumber = '';
                      }
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () async {
                    final id = await editSupplier(context, ref, null);
                    if (id != null) setState(() => _supplier = id);
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('New supplier'),
                ),
                const SizedBox(width: 16),
                Flexible(child: SizedBox(width: 170, child: Field('Invoice number', _invoice))),
                const SizedBox(width: 12),
                Flexible(child: SizedBox(width: 200, child: Field('Invoice total, UGX', _invoiceTotal, digits: true, hint: 'As printed'))),
                const SizedBox(width: 12),
                SizedBox(
                  width: 170,
                  // Picked, never typed: the invoice date cannot be in the future.
                  child: DayField(
                    label: 'Invoice date',
                    value: _date.text,
                    last: ref.read(clockProvider)(),
                    onChanged: (v) => setState(() => _date.text = v ?? _date.text),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              ToolRow(children: [
                _AddMedicine(key: ValueKey(_addKey), onPick: _pick, onCode: _scanned, onCamera: _camera),
                const SizedBox(width: 8),
                ReadInvoiceButton(onFiles: _readInvoice, busy: _busy),
                if (ref.watch(sessionProvider).can('stock_edit')) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final id = await editMedicine(context, ref, null);
                      if (id == null || !mounted) return;
                      final p = Medicines(ref.read(databaseProvider)).byId(id);
                      if (p != null) _pick(p);
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('New medicine'),
                  ),
                ],
                const SizedBox(width: 16),
                Expanded(child: _OrderPicker(
                  supplierId: _supplier,
                  orderId: _orderId,
                  orderNumber: _orderNumber,
                  lines: _lines,
                  onPick: (id) => setState(() {
                    if (id == null) {
                      _orderId = null;
                      _orderNumber = '';
                    } else {
                      _fillFromOrder(id);
                    }
                  }),
                )),
              ]),
              const SizedBox(height: 10),
              if (_reading != null)
                InvoiceBanner(
                  reading: _reading!,
                  lines: _lines.length,
                  toCheck: _lines.where((l) => l.read?.toCheck ?? false).length + _unmatched.length,
                  onClose: () => setState(() => _reading = null),
                ),
              if (_unmatched.isNotEmpty)
                UnmatchedLines(
                  lines: _unmatched,
                  onPick: _pickFor,
                  onFind: _findFor,
                  onLeave: (l) => setState(() => _unmatched.remove(l)),
                ),
              Expanded(child: Sideways(width: 1000, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const _Head(), Expanded(
                child: _lines.isEmpty
                    ? Center(
                        child: Text('Find each medicine on the invoice above, then type the quantity, cost, batch and expiry.',
                            style: TextStyle(fontSize: 16, color: Palette.quiet)))
                    : ListView.builder(
                        itemCount: _lines.length,
                        itemBuilder: (_, i) => _LineRow(
                          key: ObjectKey(_lines[i]),
                          line: _lines[i],
                          markupPct: ref.read(settingsProvider).retailMarkupPct,
                          roundTo: ref.read(settingsProvider).priceRoundTo,
                          others: PurchaseOrders(ref.read(databaseProvider)).pricesFor(_lines[i].p.id)
                              .where((x) => x.supplierId != _supplier).toList(),
                          onChanged: () => setState(() {}),
                          onSwap: (id) => _swap(_lines[i], id),
                          onRemove: () => setState(() => _lines.removeAt(i).dispose()),
                        ),
                      ),
              )]))),
              const Divider(),
              ToolRow(children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: 'Total UGX ${shillings(total)}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                      TextSpan(text: '   ${counted(_lines.length, 'line')} · ${counted(_lines.fold(0, (a, l) => a + l.qty), 'unit')}',
                          style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(width: 150, child: Field('Paid now, UGX', _paid, digits: true)),
                const SizedBox(width: 10),
                SizedBox(
                  width: 180,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _paidWith,
                      decoration: InputDecoration(labelText: 'Paid with', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                      items: const [
                        DropdownMenuItem(value: 'cash', child: Text('Drawer cash')),
                        DropdownMenuItem(value: 'bank', child: Text('Bank')),
                        DropdownMenuItem(value: 'mobile_money', child: Text('Mobile money')),
                      ],
                      onChanged: (v) => setState(() => _paidWith = v ?? _paidWith),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Checkbox(value: _checked, onChanged: (v) => setState(() => _checked = v ?? false), semanticLabel: 'I checked every line'),
                  const Text('I checked every line', style: TextStyle(fontSize: 15)),
                ]),
                const SizedBox(width: 12),
                OutlinedButton(key: const Key('save-draft'), onPressed: _lines.isEmpty ? null : _saveDraft, child: const Text('Save as draft')),
                const SizedBox(width: 8),
                FilledButton(onPressed: _lines.isEmpty || !_checked ? null : _save, child: const Text('Save delivery')),
              ]),
              if (_problem != null) Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
            ]),
    );
  }
}

const _w = (packs: 80.0, size: 80.0, total: 120.0, batch: 130.0, expiry: 140.0, price: 110.0, unit: 90.0);

class _Head extends StatelessWidget {
  const _Head();
  @override
  Widget build(BuildContext context) {
    final s = TextStyle(fontSize: 14, color: Palette.quiet);
    Widget h(String t, double w, {bool right = false}) =>
        SizedBox(width: w, child: Text(t, textAlign: right ? TextAlign.right : TextAlign.left, style: s));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Row(children: [
        Expanded(child: Text('Medicine', style: s)),
        h('Packs', _w.packs),
        h('Per pack', _w.size),
        h('Line cost', _w.total),
        h('Batch', _w.batch),
        h('Expiry', _w.expiry),
        h('New price', _w.price),
        h('Unit cost', _w.unit, right: true),
        const SizedBox(width: 44),
      ]),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({super.key, required this.line, required this.onChanged, required this.onRemove, this.markupPct = 0, this.roundTo = 1,
      this.others = const [], this.onSwap});
  final ValueChanged<String>? onSwap; // "Or is it …?": another medicine for a line read off an invoice
  final _Line line;
  final int markupPct; // Settings: the retail markup the "Use" price is worked out with
  final int roundTo;
  final List<SupplierPrice> others; // what other suppliers last charged, cheapest first
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  Widget _box(TextEditingController c, double w, {String? hint, bool digits = false}) => SizedBox(
        width: w,
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextField(
            controller: c,
            onChanged: (_) => onChanged(),
            keyboardType: digits ? TextInputType.number : null,
            decoration: InputDecoration(isDense: true, hintText: hint, border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final qty = line.qty;
    final unitCost = qty == 0 ? 0 : (line.money / qty).round();
    final exp = readExpiry(line.expiry.text);
    final suggested = unitCost > 0 ? priceFromCost(unitCost, markupPct, roundTo: roundTo) : 0;
    final cheaper = others.where((o) => unitCost > 0 && o.unitCost < unitCost).firstOrNull;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            cellText(line.p.name, style: strongCell),
            if (line.ordered != null)
              cellText('Ordered ${line.ordered} · ${line.scanned} checked',
                  style: quietCell.copyWith(color: line.scanned >= (int.tryParse(line.packs.text) ?? 0) && line.scanned > 0 ? Palette.good : Palette.quiet))
            else if (line.scanned > 0)
              cellText('Not on the order · checked ${line.scanned}', style: quietCell.copyWith(color: Palette.amber)),
            if (line.read case final r?) _ReadNote(read: r, onChecked: () {
              r.checked = true;
              onChanged();
            }, onSwap: onSwap),
            Tooltip(
              message: 'Sells at ${shillings(line.p.retailPrice)} a ${line.p.unit}'
                  '${line.p.cost > 0 ? '; last cost ${shillings(line.p.cost)} a ${line.p.unit}' : ''}',
              child: cellText('Sells ${shillings(line.p.retailPrice)}${line.p.cost > 0 ? ' · cost ${shillings(line.p.cost)}' : ''}',
                  style: quietCell),
            ),
          ]),
        ),
        _box(line.packs, _w.packs, digits: true),
        _box(line.size, _w.size, digits: true),
        _box(line.total, _w.total, digits: true, hint: 'UGX'),
        _box(line.batch, _w.batch),
        _box(line.expiry, _w.expiry, hint: 'MM/YYYY'),
        SizedBox(
          width: _w.price,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _box(line.price, _w.price, digits: true, hint: 'Same'),
            // RxPOS: cost + markup is offered, never applied by itself
            if (suggested > 0 && suggested != (amountOf(line.price.text) ?? line.p.retailPrice))
              Tooltip(
                message: 'Cost ${shillings(unitCost)} + $markupPct% markup (Settings)',
                child: InkWell(
                  key: ValueKey('use-price-${line.p.id}'),
                  onTap: () {
                    line.price.text = '$suggested';
                    onChanged();
                  },
                  child: Text('Use ${shillings(suggested)}', style: TextStyle(fontSize: 13.5, color: Palette.accent, fontWeight: FontWeight.w600)),
                ),
              ),
          ]),
        ),
        SizedBox(
          width: _w.unit,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(qty == 0 ? '–' : shillings(unitCost), style: TextStyle(fontSize: 15.5, color: unitCost > line.p.retailPrice ? Palette.bad : Palette.ink)),
            if (cheaper != null)
              Tooltip(
                message: 'Last bought from ${cheaper.supplier} on ${DateFormat('d MMM yy').format(cheaper.at)}',
                child: Text('${cheaper.supplier}: ${shillings(cheaper.unitCost)}',
                    key: ValueKey('cheaper-${line.p.id}'), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Palette.amber)),
              ),
            if (exp != null) Text(DateFormat('d MMM yy').format(DateTime.parse(exp)), style: quietCell),
          ]),
        ),
        SizedBox(width: 44, child: IconButton(tooltip: 'Remove the line', onPressed: onRemove, icon: const Icon(Icons.close))),
      ]),
    );
  }
}

/// Which purchase order the delivery fills, if any. Lists the open orders that may be received.
class _OrderPicker extends ConsumerWidget {
  const _OrderPicker({required this.supplierId, required this.orderId, required this.orderNumber, required this.lines, required this.onPick});
  final String? supplierId;
  final String? orderId;
  final String orderNumber;
  final List<_Line> lines;
  final ValueChanged<String?> onPick;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = PurchaseOrders(ref.watch(databaseProvider))
        .list(supplierId: supplierId)
        .where((o) => o.status == 'draft' || o.status == 'sent')
        .toList();
    if (orderId != null) {
      final ordered = lines.where((l) => l.ordered != null).length;
      final checked = lines.where((l) => l.ordered != null && l.scanned > 0 && l.scanned >= (int.tryParse(l.packs.text) ?? 0)).length;
      return Row(children: [
        Icon(Icons.assignment_outlined, color: Palette.accent),
        const SizedBox(width: 8),
        Flexible(
          child: Tooltip(message: '$checked of the $ordered order lines checked by scanning', child: Text('$orderNumber · $checked of $ordered scanned',
              overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15))),
        ),
        TextButton(onPressed: () => onPick(null), child: const Text('Not from an order')),
      ]);
    }
    if (open.isEmpty) return const SizedBox();
    return Row(children: [
      Flexible(
        child: Text('${counted(open.length, 'open purchase order')}${supplierId == null ? '' : ' for this supplier'}',
            overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: Palette.quiet)),
      ),
      const SizedBox(width: 8),
      PopupMenuButton<String>(
        tooltip: 'Fill the delivery from a purchase order',
        onSelected: onPick,
        itemBuilder: (_) => [
          for (final o in open)
            PopupMenuItem(value: o.id, child: Text('${o.number} · ${o.supplier} · ${counted(o.lines, 'line')}')),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text('Fill from an order', style: TextStyle(fontSize: 15, color: Palette.accent, fontWeight: FontWeight.w600)),
        ),
      ),
    ]);
  }
}

/// Under a line read off an invoice: the words on the invoice, what to check, and "Checked" once it was compared.
class _ReadNote extends StatelessWidget {
  const _ReadNote({required this.read, required this.onChecked, this.onSwap});
  final InvoiceNote read;
  final VoidCallback onChecked;
  final ValueChanged<String>? onSwap;

  @override
  Widget build(BuildContext context) {
    final warn = read.toCheck;
    final text = [
      'Invoice${read.page > 1 ? ' p.${read.page}' : ''}: ${read.name}',
      if (warn && read.checkText.isNotEmpty) read.checkText,
      if (read.note.isNotEmpty) read.note,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Icon(warn ? Icons.warning_amber_rounded : Icons.check_circle_outline, size: 15, color: warn ? Palette.amber : Palette.good),
        Text(text, style: quietCell.copyWith(color: warn ? Palette.amber : Palette.quiet)),
        if (warn) ...[
          InkWell(
            key: ValueKey('line-checked-${read.name}'),
            onTap: onChecked,
            child: Text('Mark checked', style: TextStyle(fontSize: 13.5, color: Palette.accent, fontWeight: FontWeight.w600)),
          ),
          if (onSwap != null && read.suggest.isNotEmpty) ...[
            Text('Or is it:', style: quietCell),
            for (final s in read.suggest)
              InkWell(
                key: ValueKey('or-is-it-${s.id}'),
                onTap: () => onSwap!(s.id),
                child: Text(s.name, style: TextStyle(fontSize: 13.5, color: Palette.accent)),
              ),
          ],
        ],
      ]),
    );
  }
}

/// A search box that finds a medicine and adds it as a line.
class _AddMedicine extends ConsumerWidget {
  const _AddMedicine({super.key, required this.onPick, this.onCode, this.onCamera});
  final ValueChanged<ProductRow> onPick;
  final ValueChanged<String>? onCamera; // a code read by the camera
  final ValueChanged<String>? onCode; // a pack's GS1 code, read in place of a search
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = Medicines(ref.watch(databaseProvider));
    return Autocomplete<ProductRow>(
      displayStringForOption: (p) => p.name,
      optionsBuilder: (v) => v.text.trim().length < 2 || parseGs1(v.text) != null ? const <ProductRow>[] : meds.list(query: v.text).take(8),
      onSelected: onPick,
      fieldViewBuilder: (context, controller, focus, submit) => SizedBox(
        width: 520,
        child: TextField(
          controller: controller,
          focusNode: focus,
          onSubmitted: (t) => onCode != null && parseGs1(t) != null ? onCode!(t) : submit(),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Add a medicine: type its name or scan its barcode',
            prefixIcon: const Icon(Icons.add_box_outlined),
            suffixIcon: onCamera == null ? null : CameraScanButton(onCode: onCamera!),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      optionsViewBuilder: (context, select, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 520,
            child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
              for (final p in options)
                ListTile(
                  dense: true,
                  title: Text(p.name, style: const TextStyle(fontSize: 15.5)),
                  subtitle: Text('${units(p.stock, p.unit)} in stock · ${shillings(p.retailPrice)}'),
                  onTap: () => select(p),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Every delivery received, newest first.
class DeliveriesList extends ConsumerStatefulWidget {
  const DeliveriesList({super.key, this.supplierId});
  final String? supplierId;
  @override
  ConsumerState<DeliveriesList> createState() => _DeliveriesListState();
}

class _DeliveriesListState extends ConsumerState<DeliveriesList> {
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final rows = Purchasing(ref.watch(databaseProvider)).deliveries(supplierId: widget.supplierId, query: _search.text);
    final date = dayFormat();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.supplierId == null) ...[
        Align(alignment: Alignment.centerLeft, child: SearchBox(controller: _search, hint: 'Number, invoice or supplier', onChanged: (_) => setState(() {}))),
        const SizedBox(height: 12),
      ],
      Expanded(
        child: widget.supplierId != null
            ? RowList<PurchaseRow>(
                cols: const [Col('Delivery', width: 150), Col('Received'), Col('Total', width: 110, right: true)],
                rows: rows,
                rowHeight: 44,
                empty: 'No deliveries from them yet',
                onTap: (d) => showDelivery(context, d.id),
                cells: (d) => [cellText(d.number, style: strongCell), cellText(date.format(d.at)), cellText(shillings(d.total), right: true)],
              )
            : RowList<PurchaseRow>(
                cols: const [
                  Col('Delivery', width: 150),
                  Col('Received', width: 130),
                  Col('Supplier', flex: 2),
                  Col('Invoice', width: 140),
                  Col('Lines', width: 70, right: true),
                  Col('Total', width: 120, right: true),
                  Col('Paid then', width: 120, right: true),
                ],
                rows: rows,
                emptyIcon: Icons.local_shipping_outlined,
                empty: 'No deliveries yet',
                onTap: (d) => showDelivery(context, d.id),
                cells: (d) => [
                  cellText(d.number, style: strongCell),
                  cellText(date.format(d.at)),
                  RecordLink(d.supplier, onTap: () => openSupplierNamed(ref, d.supplier)),
                  cellText(d.invoiceNo.isEmpty ? '–' : d.invoiceNo),
                  cellText('${d.lines}', right: true),
                  cellText(shillings(d.total), right: true),
                  cellText(d.paid == 0 ? '–' : shillings(d.paid), right: true, style: quietCell),
                ],
              ),
      ),
    ]);
  }
}

/// Purchase History > Drafts: unfinished deliveries, newest first. Carry on with one, or discard it (asked first, and
/// written to the audit log). Supervisors see everyone's.
class DeliveryDraftsList extends ConsumerWidget {
  const DeliveryDraftsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final drafts = DeliveryDrafts(db);
    final rows = drafts.list(session);
    final names = {for (final s in Purchasing(db).suppliers()) s.id: s.name};
    final when = DateFormat('d MMM yyyy HH:mm');
    void carryOn(DeliveryDraft d) {
      ref.read(draftToContinueProvider.notifier).set(d.id);
      ref.read(pageProvider.notifier).open('stock.receive');
    }

    Future<void> discard(DeliveryDraft d) async {
      if (!await confirmDanger(context,
          title: 'Discard this delivery draft?',
          body: '${counted(d.lines.length, 'line')} · UGX ${shillings(d.total)}${d.userId == session.userId ? '' : ' · started by ${d.userName}'}. '
              'Nothing was added to stock, so nothing changes there.',
          action: 'Discard')) {
        return;
      }
      drafts.remove(session, d.id, discarded: true, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
    }

    return RowList<DeliveryDraft>(
      cols: const [
        Col('Started', width: 170),
        Col('By', width: 140),
        Col('Supplier', flex: 2),
        Col('Invoice', width: 120),
        Col('Lines', width: 80, right: true),
        Col('Total', width: 120, right: true),
      ],
      rows: rows,
      empty: 'No unfinished deliveries. On Add Stock, "Save as draft" keeps one to finish later.',
      emptyIcon: Icons.inventory_2_outlined,
      onTap: carryOn,
      menu: (d) => [
        RowAction('Carry on', carryOn, icon: Icons.play_arrow_outlined),
        RowAction('Discard', discard, icon: Icons.delete_outline),
      ],
      cells: (d) => [
        cellText(when.format(d.startedAt), style: quietCell),
        cellText(d.userName),
        cellText(names[d.supplierId] ?? 'No supplier yet', style: strongCell),
        cellText(d.invoiceNo.isEmpty ? '—' : d.invoiceNo),
        cellText('${d.lines.length}', right: true),
        cellText(shillings(d.total), right: true),
      ],
    );
  }
}
