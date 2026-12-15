import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/clock.dart' show dayOf;
import '../sync/cloud.dart';
import '../sync/rxpos_link.dart' show RxposAccount;
import 'catalog.dart' show Pack, packsOf;
import 'database.dart';
import 'invoice_match.dart';
import 'stock.dart' show Medicines, ProductRow;

// Reading a supplier's invoice into Add Stock, as the RxPOS apps do (RxPOS src/invoiceScan.ts, src/pages/Purchases.tsx):
// a photo or PDF → pages as pictures → the pharmacy cloud reads each page with two AI models and cross-checks them →
// the lines matched to this pharmacy's medicines → Add Stock lines for a person to check. Nothing reaches stock until
// the delivery is saved. Only with the till linked to the cloud: the AI runs there, never on this computer.

/// At most this many pages of one invoice are read, each no bigger than [invoicePagePx] (the cloud takes pages up to 2 MB).
const invoiceMaxPages = 6;
const invoicePagePx = 2000;
const _maxDataUrl = 2000000; // characters of base64 the cloud takes for one page

/// A picture of a page → a JPEG data URL ready to read: no bigger than [invoicePagePx], a small photo enlarged a little
/// (the models read small handwriting better), smaller in quality until it is under the cloud's limit.
/// Null when the bytes are not a picture.
String? invoicePage(Uint8List bytes) {
  final photo = img.decodeImage(bytes);
  if (photo == null) return null;
  return invoicePageOf(img.bakeOrientation(photo));
}

String invoicePageOf(img.Image photo) {
  final long = math.max(photo.width, photo.height);
  final k = math.min(invoicePagePx / long, math.max(1.0, 1400 / long));
  var page = (k - 1).abs() < 0.01
      ? photo
      : img.copyResize(photo, width: math.max(1, (photo.width * k).round()), height: math.max(1, (photo.height * k).round()),
          interpolation: img.Interpolation.average);
  // a white page under a see-through picture (a PNG of a PDF page)
  if (page.hasAlpha) page = img.compositeImage(img.Image(width: page.width, height: page.height)..clear(img.ColorRgb8(255, 255, 255)), page);
  for (final q in [88, 78, 68, 58, 48]) {
    final url = 'data:image/jpeg;base64,${base64Encode(img.encodeJpg(page, quality: q))}';
    if (url.length - 23 <= _maxDataUrl) return url;
  }
  // still too big (a huge, busy photo): smaller
  return invoicePageOf(img.copyResize(page, width: (page.width * 0.7).round()));
}

/// One line as the cloud read it.
class InvoiceItem {
  const InvoiceItem({required this.name, this.batch = '', this.expiry = '', this.qty = 1, this.unitCost = 0, this.lineTotal = 0,
      this.unclear = false, this.note = '', this.why = '', this.check = const [], this.alt, this.page = 1});
  final String name, batch, expiry, note, why;
  final int qty, unitCost, lineTotal, page;
  final bool unclear;
  final List<String> check; // what to check: name, qty, cost, batch, expiry…
  final String? alt; // the other reading's name, when the two readings differed

  factory InvoiceItem.fromJson(Map<String, Object?> j, int page) => InvoiceItem(
        name: _s(j['name']),
        batch: _s(j['batch']),
        expiry: _s(j['expiry']),
        qty: math.max(1, _n(j['qty'])),
        unitCost: _n(j['unitCost']),
        lineTotal: _n(j['lineTotal']),
        unclear: j['unclear'] == true,
        note: _s(j['note']),
        why: _s(j['why']),
        check: [for (final c in (j['check'] is List ? j['check'] as List : const [])) '$c'],
        alt: switch (j['alt']) { final Map<String, Object?> a when _s(a['name']).isNotEmpty => _s(a['name']), _ => null },
        page: page,
      );
}

String _s(Object? v) => v == null ? '' : '$v'.trim();
int _n(Object? v) => v is num ? v.round() : (num.tryParse('$v'.replaceAll(RegExp(r'[^0-9.]'), ''))?.round() ?? 0);

/// The whole invoice as read: every page's lines in page order.
class InvoiceReading {
  const InvoiceReading({this.supplier = '', this.invoiceNo = '', this.date = '', this.total = 0, this.items = const [],
      this.linesTotal = 0, this.readings = 1});
  final String supplier, invoiceNo, date;
  final int total, linesTotal, readings;
  final List<InvoiceItem> items;

  /// The lines add up to the invoice's total (within 1%), or no total was read.
  bool get totalMatches => total == 0 || (linesTotal - total).abs() <= math.max(1, total * 0.01);

  /// Pages read one by one → one invoice. The total is printed once, usually on the last page that has one.
  factory InvoiceReading.merge(List<Map<String, Object?>> pages) {
    var supplier = '', no = '', date = '', total = 0, lines = 0, readings = 1;
    final items = <InvoiceItem>[];
    for (var i = 0; i < pages.length; i++) {
      final r = pages[i];
      if (supplier.isEmpty) supplier = _s(r['supplier']);
      if (no.isEmpty) no = _s(r['invoiceNo']);
      if (date.isEmpty) date = _s(r['date']);
      for (final it in (r['items'] is List ? r['items'] as List : const [])) {
        if (it is Map<String, Object?> && _s(it['name']).isNotEmpty) items.add(InvoiceItem.fromJson(it, i + 1));
      }
      lines += _n(r['linesTotal']);
      readings = math.max(readings, _n(r['readings']));
    }
    for (final r in pages.reversed) {
      if (_n(r['total']) > 0) {
        total = _n(r['total']);
        break;
      }
    }
    return InvoiceReading(supplier: supplier, invoiceNo: no, date: date, total: total, items: items, linesTotal: lines, readings: readings);
  }
}

/// Reads the pages (data URLs from [invoicePage]) through the pharmacy cloud, two at a time as the RxPOS apps do.
/// [texts] are a digital PDF's own words for each page, when there are any. Throws [CloudOffline] with the reason.
Future<InvoiceReading> readInvoice(AppDatabase db, CloudTransport transport, List<String> pages,
    {List<String> texts = const [], void Function(int page, int of)? onPage}) async {
  final account = RxposAccount.read(db);
  if (!account.ready) throw CloudOffline('Link this till to the cloud first (Settings, Cloud & Backups): the invoice is read there');
  if (pages.isEmpty) throw CloudOffline('Choose a photo or a PDF of the invoice');
  // an invoice page is two AI readings in the cloud: up to two minutes, more than an ordinary request
  final t = transport is HttpCloudTransport ? HttpCloudTransport(timeout: const Duration(seconds: 120)) : transport;
  final results = List<Map<String, Object?>?>.filled(pages.length, null);
  var next = 0, done = 0;
  onPage?.call(1, pages.length);
  Future<void> worker() async {
    while (next < pages.length) {
      final i = next++;
      final reply = await t.send('POST', account.syncEndpoint('/api/ai/invoice'),
          headers: {'authorization': 'Bearer ${account.token}', 'content-type': 'application/json'},
          body: utf8.encode(jsonEncode({'image': pages[i], if (i < texts.length && texts[i].isNotEmpty) 'text': texts[i]})));
      if (reply.status == 401) throw CloudOffline('Sign in to the cloud again (Settings, Cloud & Backups)');
      if (!reply.ok) throw CloudOffline(reply.error);
      results[i] = reply.json;
      done++;
      if (done < pages.length) onPage?.call(done + 1, pages.length);
    }
  }

  await Future.wait([for (var w = 0; w < math.min(2, pages.length); w++) worker()]);
  return InvoiceReading.merge([for (final r in results) r ?? const {}]);
}

/// One line of the invoice made ready for Add Stock: the medicine when it is safe to choose, else the ones it could be.
class InvoiceLine {
  InvoiceLine({required this.read, this.product, this.matchWhy = '', this.suggest = const [], required this.packs, this.size = 1,
      required this.total, this.batch = '', this.expiry = '', this.check = const {}, this.note = ''});
  final InvoiceItem read;
  ProductRow? product;
  final String matchWhy;
  final List<Ranked> suggest; // "Is it …?": the medicines it could be
  int packs, size, total;
  String batch, expiry; // expiry: YYYY-MM-DD or ''
  Set<String> check; // what the person must check before saving
  String note;

  /// Must be looked at before saving: no medicine yet, read unclearly, or something on it doubtful.
  bool get toCheck => product == null || read.unclear || check.isNotEmpty;

  Map<String, Object?> toJson() => {
        'name': read.name, 'unclear': read.unclear, 'page': read.page, 'why': read.why, 'check': check.toList(), 'note': note,
        'matchWhy': matchWhy, 'suggest': [for (final r in suggest) r.item.id],
      };
}

/// What was read, matched: the supplier, the invoice's number, date and total, and its lines.
class ScannedInvoice {
  const ScannedInvoice({required this.reading, this.supplierId, this.date = '', required this.lines});
  final InvoiceReading reading;
  final String? supplierId;
  final String date; // YYYY-MM-DD, '' when not read or later than today
  final List<InvoiceLine> lines;
  int get unmatched => lines.where((l) => l.product == null).length;
  int get toCheck => lines.where((l) => l.toCheck).length;
}

const _learnedKey = 'invoice.learned';

/// The invoice words each medicine was received as before (learned when a delivery read off an invoice is saved).
Map<String, String> learnedNames(AppDatabase db) {
  final v = db.setting(_learnedKey);
  return v is Map ? {for (final e in v.entries) '${e.key}': '${e.value}'} : const {};
}

/// Remembers that [invoiceName] was received as [productId], so the next invoice with those words is matched at once.
void learnName(AppDatabase db, String invoiceName, String productId) {
  final key = learnedKey(invoiceName);
  if (key == '|' || invoiceName.trim().isEmpty) return;
  final map = {...learnedNames(db)}..remove(key);
  map[key] = productId;
  // the newest 3000 are kept
  final keep = map.length > 3000 ? Map.fromEntries(map.entries.skip(map.length - 3000)) : map;
  db.setSetting(_learnedKey, keep);
}

/// A medicine's most recent batch with a number or expiry: offered when the invoice's could not be read well.
({String batch, String expiry})? lastBatchOf(AppDatabase db, String productId) {
  final r = db.select('''SELECT batch_no, expiry FROM batch WHERE product_id = ? AND (batch_no <> '' OR expiry IS NOT NULL)
      ORDER BY created_at DESC, rowid DESC LIMIT 1''', [productId]);
  return r.isEmpty ? null : (batch: r.first['batch_no'] as String? ?? '', expiry: r.first['expiry'] as String? ?? '');
}

/// The pharmacy's medicines as the matching sees them.
List<MatchItem> matchItems(List<ProductRow> meds) => [
      for (final p in meds)
        if (p.active) MatchItem(id: p.id, name: p.name, generic: p.generic, others: p.aliases, barcode: p.barcode ?? '', stock: p.stock),
    ];

/// What was read → lines for Add Stock: each medicine chosen only when it is safe (same strength, nothing as likely,
/// or received as this before); the others are offered on the line. Packs or single units: whichever puts the
/// invoice's price nearest the medicine's known cost a unit. A doubtful batch or expiry comes from the last delivery,
/// marked to check.
ScannedInvoice matchInvoice(AppDatabase db, InvoiceReading r, {required Map<String, String> suppliers, required DateTime now}) {
  final meds = Medicines(db);
  final rows = meds.list();
  final byId = {for (final p in rows) p.id: p};
  final items = matchItems(rows);
  final learned = learnedNames(db);
  final today = dayOf(now);
  final packs = packsOf(db, rows.map((p) => p.id));
  final lines = <InvoiceLine>[];
  for (final it in r.items) {
    final ranked = rankProducts(it.name, items, learned: learned, alt: it.alt);
    final p = ranked.isNotEmpty && ranked.first.sure ? byId[ranked.first.item.id] : null;
    final check = {...it.check};
    final notes = <String>[if (it.note.isNotEmpty) it.note];
    var batch = it.batch, expiry = normDate(it.expiry);
    if (it.expiry.isNotEmpty && expiry.isEmpty) check.add('expiry');
    if (p != null) {
      final f = fillFromLast(batch: batch, expiry: expiry, check: check.toList(), last: lastBatchOf(db, p.id), today: today);
      if (f.used.isNotEmpty) {
        batch = f.batch;
        expiry = f.expiry;
        check.addAll(f.used);
        notes.add('${f.used.join(' and ')} from the last delivery: check against the pack');
      }
    }
    final cost = it.unitCost > 0 ? it.unitCost : (it.lineTotal > 0 ? (it.lineTotal / it.qty).round() : 0);
    var size = 1;
    if (p != null && cost > 0 && p.cost > 0) {
      double off(int z) => (math.log(cost / z / p.cost)).abs();
      for (final k in packs[p.id] ?? const <Pack>[]) {
        if (off(k.size) < off(size)) size = k.size;
      }
      // still far from the medicine's cost a unit: the price may be a box's, never let it go in as one tablet's
      final unit = cost / size;
      if (unit > p.cost * 2.5 || unit < p.cost / 2.5) {
        check.add('pack');
        notes.add('the price is far from the last cost of ${p.cost} a ${p.unit}: check how many are in one pack');
      }
    }
    lines.add(InvoiceLine(
      read: it,
      product: p,
      matchWhy: p == null ? '' : ranked.first.why,
      suggest: [for (final x in ranked) if (x.item.id != p?.id) x].take(3).toList(),
      packs: it.qty,
      size: size,
      total: it.lineTotal > 0 ? it.lineTotal : it.unitCost * it.qty,
      batch: batch,
      expiry: expiry,
      check: check,
      note: notes.join(' · '),
    ));
  }
  // the lines to check first: the person sees what needs them before the lines read well
  lines.sort((a, b) => (b.toCheck ? 1 : 0) - (a.toCheck ? 1 : 0));
  final date = normDate(r.date, endOfMonth: false);
  return ScannedInvoice(
    reading: r,
    supplierId: matchSupplier(r.supplier, suppliers),
    date: date.isNotEmpty && date.compareTo(today) <= 0 ? date : '',
    lines: lines,
  );
}
