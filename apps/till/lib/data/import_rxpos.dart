import 'dart:convert';

import '../core/clock.dart';
import '../core/money.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';
import 'stock.dart' show productForms;

// Bringing a pharmacy's data over from today's RxPOS, from the backup file it downloads (Settings, Data and backup,
// Download a backup). The old app is only read: nothing is sent to it or changed in it.
//
// What comes over: medicines with their packs and prices, the stock on each batch, customers and suppliers with what
// they owe, staff (without PINs), the pharmacy's details, and the old sales as an archive to look up. Stock and
// balances are worked out with the same rules RxPOS itself uses (src/balances.ts), checked against its own test
// cases in test/import_test.dart.

class ImportRefused implements Exception {
  ImportRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------------------------------------------------
// RxPOS's balance rules, as in its src/balances.ts entriesOf: the entries one record puts on a stock, customer, supplier
// or insurer balance. Money accounts, loans and loyalty points are left out: this app does not carry them over.

class OldEntry {
  const OldEntry(this.kind, this.key, this.amount, this.date, {this.product, this.branch});
  final String kind; // stock, customer, supplier, insurer
  final String key; // stock: branch|batch (or branch|lb-product for stock kept without a batch)
  final double amount;
  final String date;
  final String? product;
  final String? branch;
}

double _n(Object? x) {
  if (x is num) return x.isFinite ? x.toDouble() : 0;
  if (x is bool) return x ? 1 : 0;
  if (x is String) return double.tryParse(x.trim().isEmpty ? '0' : x.trim()) ?? 0;
  return 0;
}

bool _truthy(Object? x) => x != null && x != false && x != '' && !(x is num && (x == 0 || x.isNaN));

String _str(Object? x) => x == null ? '' : (x is double && x == x.roundToDouble() ? x.toInt().toString() : x.toString());

Map<String, Object?> _map(Object? x) => x is Map ? x.cast<String, Object?>() : const {};

List<Map<String, Object?>> _list(Object? x) => [
      if (x is List)
        for (final e in x)
          if (e is Map) e.cast<String, Object?>(),
    ];

/// The insurer's share of a sale (insurance.ts insurerShare).
double oldInsurerShare(Map<String, Object?> s) {
  if (s['status'] == 'refunded' || !_truthy(s['insurance'])) return 0;
  final share = _n(_map(s['insurance'])['share']);
  return _truthy(s['returnOf']) ? (share < 0 ? share : 0) : (share > 0 ? share : 0);
}

/// What the customer still owes on a sale (insurance.ts clientOwes).
double oldClientOwes(Map<String, Object?> s) =>
    s['status'] == 'refunded' ? 0 : _n(s['total']) - _n(s['paid'] ?? s['total']) - oldInsurerShare(s);

List<OldEntry> oldEntriesOf(String t, Map<String, Object?> r) {
  if (_truthy(r['deleted'])) return const [];
  final date = _truthy(r['date']) ? _str(r['date']) : '';
  final out = <OldEntry>[];
  switch (t) {
    case 'movements':
      final branch = _truthy(r['branchId']) ? _str(r['branchId']) : 'main';
      final batch = _truthy(r['batchId']) ? _str(r['batchId']) : 'lb-${_str(r['productId'])}';
      out.add(OldEntry('stock', '$branch|$batch', _n(r['qty']), date, product: _str(r['productId']), branch: branch));
    case 'sales':
      final c = r['customerId'];
      if (c != null && c != '') {
        final owes = oldClientOwes(r);
        if (owes != 0) out.add(OldEntry('customer', _str(c), owes, date));
      }
      final ins = _map(r['insurance']);
      final share = _truthy(ins['insurerId']) ? oldInsurerShare(r) : 0.0;
      if (share != 0) out.add(OldEntry('insurer', _str(ins['insurerId']), share, date));
    case 'purchases':
      final owed = _n(r['total']) - _n(r['paid'] ?? r['total']);
      if (owed != 0 && _truthy(r['supplierId'])) out.add(OldEntry('supplier', _str(r['supplierId']), owed, date));
    case 'supplierReturns':
      if (r['settle'] == 'credit' && _truthy(r['supplierId']) && _n(r['total']) != 0) {
        out.add(OldEntry('supplier', _str(r['supplierId']), -_n(r['total']), date));
      }
    case 'payments':
      final a = _n(r['amount']);
      final kind = r['kind'];
      if ((kind == 'customer' || kind == 'supplier' || kind == 'insurer') && a != 0) {
        out.add(OldEntry(kind! as String, _str(r['partyId']), -a, date));
      }
  }
  return out;
}

/// Every balance in the backup: kind → key → amount. Brought-forward figures of a device keeping only recent history
/// (its _window) are added, as RxPOS itself does.
Map<String, Map<String, double>> oldBalances(Map<String, Object?> data) {
  final sums = <String, Map<String, double>>{'stock': {}, 'customer': {}, 'supplier': {}, 'insurer': {}};
  void add(String kind, String key, double amount) => sums[kind]![key] = (sums[kind]![key] ?? 0) + amount;
  for (final t in const ['movements', 'sales', 'purchases', 'supplierReturns', 'payments']) {
    for (final r in _list(data[t])) {
      for (final e in oldEntriesOf(t, r)) {
        add(e.kind, e.key, e.amount);
      }
    }
  }
  final win = _map(data['_window']);
  if (_truthy(win['W'])) {
    for (final s in _list(win['stock'])) {
      final branch = _truthy(s['branch']) ? _str(s['branch']) : 'main';
      final batch = _truthy(s['batch']) ? _str(s['batch']) : 'lb-${_str(s['product'])}';
      add('stock', '$branch|$batch', _n(s['qty']));
    }
    for (final kind in const ['customer', 'supplier', 'insurer']) {
      for (final e in _map(win[kind]).entries) {
        add(kind, e.key, _n(e.value));
      }
    }
  }
  return sums;
}

// ---------------------------------------------------------------------------------------------------------------------
// The plan: everything that would come over, worked out without writing anything, so the owner sees it first.

class _Med {
  _Med(this.id, this.values, this.packs);
  final String id;
  final Map<String, Object?> values; // product columns
  final List<Pack> packs;
}

class _Stock {
  _Stock(this.productId, this.batchNo, this.expiry, this.cost, this.qty);
  final String productId;
  final String batchNo;
  final String? expiry;
  final int cost;
  final int qty;
}

class _Party {
  _Party(this.id, this.values, this.owed);
  final String id;
  final Map<String, Object?> values;
  final int owed;
}

class ImportPreview {
  const ImportPreview({
    required this.pharmacy,
    required this.branches,
    required this.branch,
    required this.medicines,
    required this.packs,
    required this.batches,
    required this.units,
    required this.stockValue,
    required this.customers,
    required this.customersOwing,
    required this.customersOwe,
    required this.suppliers,
    required this.suppliersOwed,
    required this.oweSuppliers,
    required this.people,
    required this.oldSales,
    required this.firstSale,
    required this.lastSale,
    required this.warnings,
  });
  final String pharmacy;
  final List<(String id, String name)> branches;
  final String branch; // the branch whose stock and sales come over
  final int medicines;
  final int packs;
  final int batches;
  final int units;
  final int stockValue; // at cost
  final int customers;
  final int customersOwing;
  final int customersOwe;
  final int suppliers;
  final int suppliersOwed;
  final int oweSuppliers;
  final int people;
  final int oldSales;
  final String? firstSale;
  final String? lastSale;
  final List<String> warnings;

  Map<String, Object?> toJson() => {
        'pharmacy': pharmacy, 'branch': branch, 'medicines': medicines, 'packs': packs, 'batches': batches, 'units': units,
        'stockValue': stockValue, 'customers': customers, 'customersOwing': customersOwing, 'customersOwe': customersOwe,
        'suppliers': suppliers, 'suppliersOwed': suppliersOwed, 'oweSuppliers': oweSuppliers, 'people': people,
        'oldSales': oldSales, 'firstSale': firstSale, 'lastSale': lastSale, 'warnings': warnings,
      };
}

class ImportResult {
  const ImportResult(this.importId, this.preview);
  final String importId;
  final ImportPreview preview;
}

class _Plan {
  final meds = <_Med>[];
  final stock = <_Stock>[];
  final customers = <_Party>[];
  final suppliers = <_Party>[];
  final people = <Map<String, Object?>>[];
  final sales = <Map<String, Object?>>[];
  final settings = <String, Object?>{};
  String pharmacy = '';
  late ImportPreview preview;
}

class RxposImport {
  /// Reads the backup file's text. Refuses anything that is not an RxPOS backup.
  static Map<String, Object?> parse(String text) {
    Object? j;
    try {
      j = jsonDecode(text);
    } on FormatException {
      throw ImportRefused('That file is not an RxPOS backup');
    }
    if (j is! Map || j['products'] is! List || j['settings'] is! Map) {
      throw ImportRefused('That file is not an RxPOS backup: it has no medicines or settings');
    }
    return j.cast<String, Object?>();
  }

  static int _money(double x) => x.round();

  static String? _day(Object? x) {
    final s = _str(x).trim();
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
    if (m == null) return null;
    final d = DateTime.tryParse('${m.group(1)}-${m.group(2)}-${m.group(3)}');
    return d == null ? null : dayOf(d);
  }

  static String _form(Object? x) {
    final f = _str(x).trim();
    if (f.isEmpty) return '';
    for (final known in productForms) {
      final k = known.toLowerCase();
      final l = f.toLowerCase();
      if (l == k || l == '${k}s' || (l.endsWith('s') && l.substring(0, l.length - 1) == k)) return known;
    }
    return f;
  }

  /// The branches in the backup, the main one first.
  static List<(String, String)> branchesOf(Map<String, Object?> data) {
    final out = <(String, String)>[];
    for (final b in _list(data['branches'])) {
      if (_truthy(b['deleted'])) continue;
      final id = _str(b['id']);
      if (id.isEmpty) continue;
      out.add((id, _str(b['name']).trim().isEmpty ? id : _str(b['name']).trim()));
    }
    if (!out.any((b) => b.$1 == 'main')) out.insert(0, ('main', 'Main branch'));
    out.sort((a, b) => a.$1 == 'main' ? -1 : (b.$1 == 'main' ? 1 : 0));
    return out;
  }

  static _Plan _plan(Map<String, Object?> data, String? branchChoice) {
    final p = _Plan();
    final warn = <String>[];
    final settings = _map(data['settings']);
    final branches = branchesOf(data);
    final branch = branchChoice ?? branches.first.$1;
    if (!branches.any((b) => b.$1 == branch)) throw ImportRefused('That branch is not in the backup');
    p.pharmacy = _str(settings['name']).trim();

    // VAT: RxPOS added VAT on top of prices; here prices include it. Prices of standard-rated medicines are raised by
    // the rate so customers pay exactly what they paid before.
    final taxRate = _n(settings['taxRate']);
    final defaultCategory = settings['defaultTaxCategory'];
    var raised = 0;

    final bal = oldBalances(data);

    // Medicines.
    final seenBarcodes = <String>{};
    final productIds = <String>{};
    final costOf = <String, int>{};
    var noPrice = 0, dupBarcodes = 0, wholesaleOver = 0;
    for (final r in _list(data['products'])) {
      if (_truthy(r['deleted'])) continue;
      final id = _str(r['id']);
      final name = _str(r['name']).trim().replaceAll(RegExp(r'\s+'), ' ');
      if (id.isEmpty || name.isEmpty || productIds.contains(id)) continue;
      final cat = const {'standard', 'zero', 'exempt'}.contains(r['taxCategory'])
          ? r['taxCategory']
          : (const {'standard', 'zero', 'exempt'}.contains(defaultCategory) ? defaultCategory : 'standard');
      final factor = cat == 'standard' && taxRate > 0 ? 1 + taxRate / 100 : 1.0;
      if (factor != 1) raised++;
      int? price(Object? x) => _n(x) > 0 ? _money(_n(x) * factor) : null;
      final retail = price(r['price']) ?? 0;
      if (retail == 0) noPrice++;
      var wholesale = price(r['wholesale']);
      if (wholesale != null && wholesale > retail && retail > 0) wholesaleOver++;
      var barcode = _str(r['barcode']).trim();
      if (barcode.isNotEmpty && !seenBarcodes.add(barcode)) {
        dupBarcodes++;
        barcode = '';
      }
      final packs = <Pack>[];
      for (final k in _list(r['packs'])) {
        final size = _n(k['size']).round();
        final kname = _str(k['name']).trim();
        if (kname.isEmpty || size < 2 || packs.any((x) => x.size == size)) continue;
        packs.add(Pack(kname, size, retailPrice: price(k['price']), wholesalePrice: price(k['wholesale'])));
      }
      packs.sort((a, b) => a.size.compareTo(b.size));
      int? sellAs;
      if (_truthy(r['sellAs'])) {
        for (final k in packs) {
          if (k.name.toLowerCase() == _str(r['sellAs']).trim().toLowerCase()) sellAs = k.size;
        }
      }
      final cost = _money(_n(r['cost']));
      costOf[id] = cost;
      final unit = _str(r['unit']).trim().toLowerCase();
      p.meds.add(_Med(id, {
        'id': id,
        'name': name,
        'generic': _str(r['generic']).trim(),
        'form': _form(r['form']),
        'pack': _str(r['strength']).trim(),
        'unit': unit.isEmpty || unit == 'piece' ? 'pc' : unit,
        'barcode': barcode.isEmpty ? null : barcode,
        'retail_price': retail,
        'wholesale_price': wholesale,
        'vat_rate_bp': cat == 'standard' ? (taxRate * 100).round().clamp(0, 10000) : 0,
        'reorder_level': _n(r['reorder']).round().clamp(0, 1 << 31),
        'cost': cost < 0 ? 0 : cost,
        'shelf': _str(r['shelf']).trim(),
        'category': _str(r['category']).trim(),
        'rx_only': _truthy(r['rx']) || _truthy(r['controlled']) ? 1 : 0,
        'controlled': _truthy(r['controlled']) ? 1 : 0,
        'loose': r['loose'] == false && packs.isNotEmpty ? 0 : 1,
        'sell_as': sellAs,
        'active': _truthy(r['disabled']) || _truthy(r['archived']) ? 0 : 1,
      }, packs));
      productIds.add(id);
    }
    if (p.meds.isEmpty) throw ImportRefused('The backup has no medicines');
    if (raised > 0) {
      warn.add('RxPOS added ${_fmtRate(taxRate)}% VAT on top of prices; here prices include it. '
          '${counted(raised, 'medicine')} had their prices raised by ${_fmtRate(taxRate)}% so customers pay the same as before.');
    }
    if (noPrice > 0) warn.add('${counted(noPrice, 'medicine has', 'medicines have')} no price. Set one before selling them.');
    if (dupBarcodes > 0) warn.add('${counted(dupBarcodes, 'barcode was', 'barcodes were')} on two medicines; it was kept on the first only.');
    if (wholesaleOver > 0) warn.add('${counted(wholesaleOver, 'medicine has', 'medicines have')} a wholesale price above the retail price.');

    // Stock on each batch of the chosen branch.
    final batches = {for (final b in _list(data['batches'])) _str(b['id']): b};
    var negative = 0, fractions = 0, unknown = 0;
    for (final e in bal['stock']!.entries) {
      final sep = e.key.indexOf('|');
      if (e.key.substring(0, sep) != branch) continue;
      final batchKey = e.key.substring(sep + 1);
      final amount = e.value;
      if (amount.abs() < 1e-9) continue;
      if (amount != amount.roundToDouble()) fractions++;
      final qty = amount.round();
      if (qty == 0) continue;
      String productId;
      String batchNo = '';
      String? expiry;
      int? cost;
      if (batchKey.startsWith('lb-')) {
        productId = batchKey.substring(3);
      } else {
        final b = batches[batchKey];
        if (b == null) {
          unknown++;
          continue;
        }
        productId = _str(b['productId']);
        batchNo = _str(b['batch']).trim();
        expiry = _day(b['expiry']);
        cost = _n(b['cost']) > 0 ? _money(_n(b['cost'])) : null;
      }
      if (!productIds.contains(productId)) {
        unknown++;
        continue;
      }
      if (qty < 0) {
        negative++;
        continue;
      }
      p.stock.add(_Stock(productId, batchNo, expiry, cost ?? costOf[productId] ?? 0, qty));
    }
    if (negative > 0) {
      warn.add('${counted(negative, 'batch shows', 'batches show')} less than zero in RxPOS. '
          'They start at nothing here: count those medicines after the switch.');
    }
    if (fractions > 0) warn.add('${counted(fractions, 'batch has', 'batches have')} part of a unit in RxPOS; it was rounded to whole units.');
    if (unknown > 0) warn.add('${counted(unknown, 'stock line belongs', 'stock lines belong')} to a medicine or batch no longer in the backup; left out.');

    // Customers.
    var walkInOwes = 0;
    for (final r in _list(data['customers'])) {
      if (_truthy(r['deleted'])) continue;
      final id = _str(r['id']);
      final owed = _money(bal['customer']![id] ?? 0);
      if (id == 'walk-in') {
        walkInOwes = owed;
        continue;
      }
      final name = _str(r['name']).trim();
      if (id.isEmpty || name.isEmpty) continue;
      final notes = [
        _str(r['notes']).trim(),
        if (_str(r['allergies']).trim().isNotEmpty) 'Allergies: ${_str(r['allergies']).trim()}',
        if (_str(r['insurance']).trim().isNotEmpty)
          'Insurance: ${_str(r['insurance']).trim()}${_str(r['insuranceNo']).trim().isEmpty ? '' : ' ${_str(r['insuranceNo']).trim()}'}',
        if (_str(r['email']).trim().isNotEmpty) 'Email: ${_str(r['email']).trim()}',
        if (_str(r['address']).trim().isNotEmpty) 'Address: ${_str(r['address']).trim()}',
        if (_day(r['dob']) != null) 'Born ${_day(r['dob'])}',
      ].where((s) => s.isNotEmpty).join('. ');
      final limit = _money(_n(r['creditLimit']));
      p.customers.add(_Party(id, {
        'id': id,
        'name': name,
        'phone': _str(r['phone']).trim(),
        'credit_limit': limit < 0 ? 0 : limit,
        'note': notes.length > 500 ? notes.substring(0, 500) : notes,
        'active': _truthy(r['disabled']) || _truthy(r['archived']) ? 0 : 1,
      }, owed));
    }
    final missingCustomers = bal['customer']!.entries
        .where((e) => e.key != 'walk-in' && e.value.round() != 0 && !p.customers.any((c) => c.id == e.key))
        .length;
    if (missingCustomers > 0) {
      warn.add('${counted(missingCustomers, 'balance belongs', 'balances belong')} to a customer no longer in the backup; left out.');
    }
    if (walkInOwes != 0) warn.add('UGX ${shillings(walkInOwes)} is owed on walk-in sales with no customer named; it was left out.');

    // Suppliers: names are kept unique, as this app needs.
    final names = <String>{};
    for (final r in _list(data['suppliers'])) {
      if (_truthy(r['deleted'])) continue;
      final id = _str(r['id']);
      var name = _str(r['name']).trim();
      if (id.isEmpty || name.isEmpty) continue;
      if (names.contains(name.toLowerCase())) {
        var i = 2;
        while (names.contains('$name ($i)'.toLowerCase())) {
          i++;
        }
        warn.add('Two suppliers are called $name: the second is $name ($i) here.');
        name = '$name ($i)';
      }
      names.add(name.toLowerCase());
      final address = [
        _str(r['address']).trim(),
        if (_str(r['contact']).trim().isNotEmpty) 'Contact: ${_str(r['contact']).trim()}',
        if (_str(r['tin']).trim().isNotEmpty) 'TIN ${_str(r['tin']).trim()}',
      ].where((s) => s.isNotEmpty).join(' · ');
      p.suppliers.add(_Party(id, {
        'id': id,
        'name': name,
        'phone': _str(r['phone']).trim(),
        'email': _str(r['email']).trim(),
        'address': address,
        'active': _truthy(r['disabled']) || _truthy(r['archived']) ? 0 : 1,
      }, _money(bal['supplier']![id] ?? 0)));
    }
    final insurers = bal['insurer']!.values.fold(0.0, (a, v) => a + v).round();
    if (insurers != 0) {
      warn.add('Insurers owe UGX ${shillings(insurers)} in RxPOS. This app does not keep insurer accounts yet, '
          'so collect it from RxPOS records.');
    }

    // Staff, without PINs: the owner sets each one a PIN under People.
    for (final r in _list(data['users'])) {
      if (_truthy(r['deleted']) || _truthy(r['disabled'])) continue;
      final name = _str(r['name']).trim();
      if (name.isEmpty) continue;
      final role = switch (_str(r['role'])) {
        'admin' || 'manager' => 'admin',
        'pharmacist' => 'pharmacist',
        _ => 'cashier',
      };
      p.people.add({'name': name, 'role': role, 'phone': _str(r['phone']).trim()});
    }

    // Old sales of the chosen branch, to look up.
    String? first, last;
    for (final r in _list(data['sales'])) {
      if (_truthy(r['deleted'])) continue;
      if ((_truthy(r['branchId']) ? _str(r['branchId']) : 'main') != branch) continue;
      final at = DateTime.tryParse(_str(r['date']));
      if (at == null) continue;
      final day = dayOf(at.toLocal());
      if (first == null || day.compareTo(first) < 0) first = day;
      if (last == null || day.compareTo(last) > 0) last = day;
      final lines = [
        for (final i in _list(r['items']))
          () {
            final pack = _map(i['pack']);
            final size = _n(pack['size']).round();
            final qty = _n(i['qty']);
            final byPack = size > 1 && _str(pack['name']).isNotEmpty;
            return {
              'name': _str(i['name']),
              'qty': byPack ? _n(pack['count']) : qty,
              'unit': byPack ? _str(pack['name']) : '',
              'price': byPack ? _money(_n(pack['price'])) : _money(_n(i['price'])),
              'total': _money(_n(i['price']) * qty),
            };
          }(),
      ];
      final methods = <String>{
        for (final x in _list(r['payments'])) _str(x['method'] ?? x['type']),
        if (_list(r['payments']).isEmpty) _str(r['payment']),
      }..removeWhere((m) => m.isEmpty);
      p.sales.add({
        'id': _str(r['id']).isEmpty ? newId() : _str(r['id']),
        'number': _str(r['number']),
        'at': at.millisecondsSinceEpoch,
        'day': day,
        'customer': _str(r['customerName']) == 'Walk-in Customer' ? '' : _str(r['customerName']),
        'cashier': _str(r['cashier']),
        'total': _money(_n(r['total'])),
        'paid': _money(_n(r['paid'] ?? r['total'])),
        'methods': methods.join(', '),
        'status': r['status'] == 'refunded' ? 'refunded' : (_truthy(r['returnOf']) ? 'return' : ''),
        'lines': jsonEncode(lines),
      });
    }

    // The pharmacy's details for receipts.
    void set(String key, Object? v) {
      final s = _str(v).trim();
      if (s.isNotEmpty) p.settings[key] = s;
    }

    set('receipt.phone', settings['phone']);
    set('receipt.address', settings['address']);
    set('receipt.footer', settings['receiptFooter']);
    set('receipt.tin', settings['tin']);

    final owing = p.customers.where((c) => c.owed > 0).toList();
    final owed = p.suppliers.where((s) => s.owed > 0).toList();
    p.preview = ImportPreview(
      pharmacy: p.pharmacy,
      branches: branches,
      branch: branch,
      medicines: p.meds.length,
      packs: p.meds.fold(0, (a, m) => a + m.packs.length),
      batches: p.stock.length,
      units: p.stock.fold(0, (a, s) => a + s.qty),
      stockValue: p.stock.fold(0, (a, s) => a + s.qty * s.cost),
      customers: p.customers.length,
      customersOwing: owing.length,
      customersOwe: owing.fold(0, (a, c) => a + c.owed),
      suppliers: p.suppliers.length,
      suppliersOwed: owed.length,
      oweSuppliers: owed.fold(0, (a, s) => a + s.owed),
      people: p.people.length,
      oldSales: p.sales.length,
      firstSale: first,
      lastSale: last,
      warnings: warn,
    );
    return p;
  }

  static String _fmtRate(double r) => r == r.roundToDouble() ? r.round().toString() : r.toString();

  /// What would come over from [data], for the owner to check before anything is written.
  static ImportPreview preview(Map<String, Object?> data, {String? branch}) => _plan(data, branch).preview;

  /// Why this till cannot take an import, or null when it can: it must have no sales of its own.
  static String? blockedOn(AppDatabase current) {
    if (current.setting('sample_data') == true) return null;
    if (current.select('SELECT 1 FROM sale LIMIT 1').isNotEmpty) {
      return 'This till already has sales of its own, so data can only be brought over on a new till';
    }
    return null;
  }

  /// Builds [target], a new empty database, from this till's people, branch and settings in [current] and the old
  /// data. Everything is written in one transaction: all of it, or nothing. [current] is only read.
  static ImportResult build({
    required AppDatabase current,
    required AppDatabase target,
    required Map<String, Object?> data,
    required Session session,
    required String fileName,
    required String fileHash,
    String? branch,
    DateTime? now,
  }) {
    final why = blockedOn(current);
    if (why != null) throw ImportRefused(why);
    if (!session.can('settings')) throw ImportRefused('Only the owner or an administrator can bring data over');
    if (!target.isEmpty) throw ImportRefused('The new database is not empty');
    final plan = _plan(data, branch);
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);
    final importId = newId();

    target.transaction(() {
      // This till as it is: its branch, people with their PINs, and settings (not the sample data).
      final b = current.select('SELECT * FROM branch LIMIT 1').first;
      _insert(target, 'branch', {for (final k in b.keys) k: b[k]});
      if (plan.pharmacy.isNotEmpty) target.execute('UPDATE branch SET pharmacy = ?', [plan.pharmacy]);
      for (final u in current.select('SELECT * FROM app_user')) {
        _insert(target, 'app_user', {for (final k in u.keys) k: u[k]});
      }
      for (final s in current.select('SELECT * FROM setting')) {
        final key = s['key']! as String;
        if (const {'sample_data', 'cloud.last_sync', 'cloud.last_error', 'cloud.skipped'}.contains(key)) continue;
        _insert(target, 'setting', {for (final k in s.keys) k: s[k]});
      }
      final tillCode = target.select('SELECT till_code FROM branch LIMIT 1').first['till_code']! as String;

      target.execute('INSERT INTO import_run (id, at, day, user_id, source, file_hash, summary) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [importId, at, day, session.userId, fileName, fileHash, jsonEncode(plan.preview.toJson())]);

      for (final m in plan.meds) {
        _insert(target, 'product', {...m.values, 'favourite_rank': null, 'updated_at': at});
        if (m.packs.isNotEmpty) savePacks(target, m.id, m.packs);
        recordChange(target, t, tillCode, 'product', m.id, productRecord(target, m.id));
      }
      var created = 0;
      for (final s in plan.stock) {
        final bid = newId();
        target.execute('INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
            [bid, s.productId, s.batchNo, s.expiry, s.cost, at + created++]);
        target.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'receive', 'opening_stock', ?, ?, 'Brought over from RxPOS')",
            [newId(), at, day, bid, s.productId, s.qty, importId, session.userId]);
      }
      for (final c in plan.customers) {
        _insert(target, 'customer', {...c.values, 'updated_at': at});
        if (c.owed != 0) _opening(target, 'customer', c.id, c.owed, at, importId);
        recordChange(target, t, tillCode, 'customer', c.id, rowOf(target, 'customer', c.id));
      }
      for (final s in plan.suppliers) {
        _insert(target, 'supplier', {...s.values, 'updated_at': at});
        if (s.owed != 0) _opening(target, 'supplier', s.id, s.owed, at, importId);
        recordChange(target, t, tillCode, 'supplier', s.id, rowOf(target, 'supplier', s.id));
      }
      final have = {for (final r in target.select('SELECT name FROM app_user')) (r['name']! as String).toLowerCase()};
      for (final u in plan.people) {
        if (!have.add((u['name']! as String).toLowerCase())) continue;
        final id = newId();
        target.execute('INSERT INTO app_user (id, name, role, max_discount_pct, phone) VALUES (?, ?, ?, ?, ?)', [
          id, u['name'], u['role'], switch (u['role']) { 'admin' => 100, 'pharmacist' => 20, _ => 10 }, u['phone'],
        ]);
        shareUser(target, id, t);
      }
      for (final e in plan.settings.entries) {
        target.setSetting(e.key, e.value);
      }
      final insert = target.db.prepare('INSERT INTO old_sale (id, number, at, day, customer, cashier, total, paid, methods, status, '
          'lines, import_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO NOTHING');
      try {
        for (final s in plan.sales) {
          insert.execute([s['id'], s['number'], s['at'], s['day'], s['customer'], s['cashier'], s['total'], s['paid'],
            s['methods'], s['status'], s['lines'], importId]);
        }
      } finally {
        insert.dispose();
      }
      recordChange(target, t, tillCode, 'import', importId, {
        'id': importId, 'at': at, 'source': fileName, 'fileHash': fileHash, 'summary': plan.preview.toJson(),
        'openingBalances': [
          for (final r in target.select('SELECT party, party_id, amount FROM opening_balance'))
            {'party': r['party'], 'partyId': r['party_id'], 'amount': r['amount']},
        ],
      });
    });
    return ImportResult(importId, plan.preview);
  }

  static void _opening(AppDatabase db, String party, String id, int amount, int at, String importId) => db.execute(
      'INSERT INTO opening_balance (id, party, party_id, amount, at, import_id, note) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [newId(), party, id, amount, at, importId, 'Brought over from RxPOS']);

  static void _insert(AppDatabase db, String table, Map<String, Object?> values) {
    final columns = {for (final r in db.select('PRAGMA table_info($table)')) r['name']! as String};
    final names = values.keys.where(columns.contains).toList();
    db.execute('INSERT INTO $table (${names.join(', ')}) VALUES (${List.filled(names.length, '?').join(', ')})',
        [for (final n in names) values[n]]);
  }
}
