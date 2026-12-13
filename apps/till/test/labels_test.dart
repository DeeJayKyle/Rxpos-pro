import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/labels.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/print/labels_pdf.dart';

void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 13, 8, 0);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  String productId(String name) => db.select('SELECT id FROM product WHERE name = ?', [name]).first['id']! as String;

  test('EAN-13 check digits', () {
    expect(ean13Check('590123412345'), 7);
    expect(isEan13('5901234123457'), isTrue);
    expect(isEan13('5901234123458'), isFalse);
  });

  test('a medicine with no barcode gets a valid, unique one, once', () {
    final ids = [for (final r in db.select("SELECT id FROM product WHERE barcode IS NULL OR barcode = '' LIMIT 5")) r['id']! as String];
    expect(ids, isNotEmpty);
    final labels = ShelfLabels(db, random: Random(7));
    expect(() => labels.makeBarcodes(cashier, ids, now: now), throwsA(isA<StockRefused>()));
    expect(labels.makeBarcodes(owner, [...ids, ...ids], now: now), ids.length);
    final codes = [for (final id in ids) db.select('SELECT barcode FROM product WHERE id = ?', [id]).first['barcode']! as String];
    expect(codes.every(isEan13), isTrue);
    expect(codes.every((c) => c.startsWith('2')), isTrue);
    expect(codes.toSet().length, codes.length);
    expect(labels.makeBarcodes(owner, ids, now: now), 0, reason: 'nothing left without a barcode');
    expect(labels.makeBarcodes(cashier, ids, now: now), 0, reason: 'nothing to make, so nothing is refused');
    final rec = jsonDecode(db.select("SELECT payload FROM change_record WHERE entity = 'product' ORDER BY at DESC LIMIT 1").first['payload']! as String)
        as Map<String, Object?>;
    expect(codes, contains((rec['data']! as Map<String, Object?>)['barcode']));
    expect(db.select("SELECT COUNT(*) AS n FROM audit_log WHERE action = 'barcode_made'").first['n'], ids.length);
  });

  test('a label shows the expiry of the batch that sells next', () {
    final labels = ShelfLabels(db);
    final para = labels.item(productId('Paracetamol 500 mg'), today: today, copies: 3)!;
    final soonest = db.select('SELECT MIN(expiry) AS e FROM batch WHERE product_id = ? AND qty > 0', [para.productId]).first['e'];
    expect(para.expiry, soonest);
    expect(para.copies, 3);
    expect(labels.item('no such medicine', today: today), isNull);
    final stocked = labels.inStock(today: today);
    expect(stocked, contains(para.productId));
    expect(stocked, isNot(contains(productId('Amoxil 500 mg'))), reason: 'no stock');
    expect(labels.inStock(today: today, limit: 2), hasLength(2));
  });

  test('the PDF has one page a label on a roll, and 21 labels a page on A4', () async {
    final labels = ShelfLabels(db);
    ShelfLabels(db).makeBarcodes(owner, [productId('Paracetamol 500 mg')], now: now);
    final items = [
      labels.item(productId('Paracetamol 500 mg'), today: today, copies: 2)!,
      labels.item(productId('Zinc 20 mg'), today: today, copies: 23)!,
    ];
    int pages(List<int> pdf) => RegExp(r'/Type\s*/Page[^s]').allMatches(latin1.decode(pdf)).length;
    final roll = await labelsPdf(items, const LabelOptions(size: LabelSize.small, expiry: true), pharmacy: 'Sample Pharmacy');
    expect(latin1.decode(roll.sublist(0, 5)), '%PDF-');
    expect(pages(roll), 25);
    final sheet = await labelsPdf(items, const LabelOptions(size: LabelSize.sheet), pharmacy: 'Sample Pharmacy');
    expect(pages(sheet), 2);
    expect(labelsPerPage(LabelSize.sheet), 21);
  });
}
