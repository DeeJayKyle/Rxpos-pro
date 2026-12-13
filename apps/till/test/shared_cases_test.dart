// The shared cases in packages/test-cases: every RxPos Pro app passes the same ones.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/allocate.dart';
import 'package:rxpos_pro/core/money.dart';

Map<String, Object?> _load(String name) =>
    jsonDecode(File('../../packages/test-cases/$name').readAsStringSync()) as Map<String, Object?>;

List<Map<String, Object?>> _cases(Map<String, Object?> file, String key) =>
    [for (final c in file[key]! as List<Object?>) (c! as Map<String, Object?>)];

Map<String, Object?> _m(Object? o) => o! as Map<String, Object?>;
List<int> _ints(Object? o) => [for (final v in o! as List<Object?>) v! as int];

void main() {
  final money = _load('money.json');
  final stock = _load('stock.json');

  group('VAT', () {
    for (final c in _cases(money, 'vat')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        expect(vatIncluded(i['total']! as int, i['rateBp']! as int), c['expect']);
      });
    }
  });

  group('percent off', () {
    for (final c in _cases(money, 'percentOff')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        expect(percentOf(i['gross']! as int, i['pct']! as int), c['expect']);
      });
    }
  });

  group('discount spread over lines', () {
    for (final c in _cases(money, 'spreadDiscount')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        expect(spreadDiscount(_ints(i['lines']), i['discount']! as int), _ints(c['expect']));
      });
    }
  });

  group('sale totals', () {
    for (final c in _cases(money, 'sale')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        final lines = [
          for (final l in i['lines']! as List<Object?>)
            LineInput(
              qty: _m(l)['qty']! as int,
              unitPrice: _m(l)['unitPrice']! as int,
              pctOff: _m(l)['pctOff']! as int,
              vatRateBp: _m(l)['vatRateBp']! as int,
            ),
        ];
        final f = saleFigures(lines, saleDiscount: i['saleDiscount']! as int);
        final e = _m(c['expect']);
        expect(f.subtotal, e['subtotal']);
        expect(f.discount, e['discount']);
        expect(f.vat, e['vat']);
        expect(f.total, e['total']);
        expect([for (final l in f.lines) l.total], _ints(e['lineTotals']));
      });
    }
  });

  group('insurance co-pay', () {
    for (final c in _cases(money, 'insurance')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        final r = insuranceSplit(i['total']! as int,
            copayBp: i['copayBp']! as int, copayFixed: i['copayFixed']! as int, limit: i['limit']! as int);
        final e = _m(c['expect']);
        expect(r.insurer, e['insurer']);
        expect(r.client, e['client']);
      });
    }
  });

  group('change', () {
    for (final c in _cases(money, 'change')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        final parts = [
          for (final p in i['payments']! as List<Object?>)
            PaymentPart(PayMethod.values.firstWhere((m) => m.code == _m(p)['method']), _m(p)['tendered']! as int),
        ];
        final t = Tender(i['total']! as int, parts);
        expect(t.change, _m(c['expect'])['change']);
        expect(t.paid, _m(c['expect'])['paid']);
        if (t.paid) expect(t.amounts().fold<int>(0, (a, b) => a + b), t.total);
      });
    }
  });

  group('which batches a sale takes', () {
    for (final c in _cases(stock, 'allocate')) {
      test(c['name']! as String, () {
        final i = _m(c['input']);
        final r = allocate(
          batches: [
            for (final b in i['batches']! as List<Object?>)
              BatchStock(id: _m(b)['id']! as String, expiry: _m(b)['expiry'] as String?, qty: _m(b)['qty']! as int),
          ],
          want: i['want']! as int,
          today: i['today']! as String,
          allowNegative: i['allowNegative']! as bool,
          allowExpired: i['allowExpired']! as bool,
        );
        final e = _m(c['expect']);
        if (e.containsKey('error')) {
          expect(r.error, e['error']);
          expect(r.available, e['available']);
        } else {
          expect(r.ok, isTrue);
          expect(r.allocations, [
            for (final a in e['allocations']! as List<Object?>) Allocation(_m(a)['batch']! as String, _m(a)['qty']! as int),
          ]);
          expect(r.short, (e['short'] as int?) ?? 0);
        }
      });
    }
  });

  test('money text', () {
    expect(shillings(11300), '11,300');
    expect(shillings(1234567), '1,234,567');
    expect(shillings(-200), '−200');
    expect(shillings(0), '0');
    expect(parseShillings('20,000'), 20000);
    expect(parseShillings(''), isNull);
    expect(parseShillings('12a'), isNull);
  });

  test('counts of a unit read as people say them', () {
    expect(units(1, 'strip'), '1 strip');
    expect(units(2, 'strip'), '2 strips');
    expect(units(3, 'box'), '3 boxes');
    expect(units(4, 'sachet'), '4 sachets');
    expect(units(0, 'tablet'), '0 tablets');
    expect(units(2, 'pouch'), '2 pouches');
    expect(units(5, 'ml'), '5 ml', reason: 'measures do not take an s');
    expect(units(2, 'tubes'), '2 tubes', reason: 'already plural');
    expect(units(2, 'eye drop bottle'), '2 eye drop bottles');
    expect(units(2, 'Ampoule'), '2 Ampoules');
    expect(units(1200, 'tablet'), '1,200 tablets');
    expect(units(-1, 'strip'), '−1 strip');
  });
}
