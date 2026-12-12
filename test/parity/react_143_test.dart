// Do RxPos Pro's rules give the same answers as RxPOS 1.43's? tool/parity/react_cases_143.mjs runs the React rules
// (src/*.ts of DeeJayKyle/rxpos) on fixed, fictional cases and saves their answers in react_143_expected.json; every
// answer here must match. CI regenerates the answers from RXPOS_REF and fails when they differ from the saved file.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/entities/people.dart';
import 'package:rxpos/core/entities/product.dart';
import 'package:rxpos/core/entities/settings.dart';
import 'package:rxpos/core/rules/cash_moves.dart';
import 'package:rxpos/core/rules/landing.dart';
import 'package:rxpos/core/rules/packs.dart';
import 'package:rxpos/core/rules/permissions.dart';
import 'package:rxpos/core/rules/returns.dart';
import 'package:rxpos/core/rules/tax.dart';
import 'package:rxpos/core/rules/tenders.dart';

Map<String, Object?> _m(Object? x) => (x as Map).cast<String, Object?>();
List<Role> _roles(Object? x) => [for (final r in x as List) Role.fromRecord(_m(r))];
List<String> _sorted(Iterable<String> s) => s.toList()..sort();
List<Map<String, Object?>> _rows(Object? x) => [for (final r in (x as List?) ?? const []) _m(r)];
CashBook _book(Object? db) => (sales: _rows(_m(db)['sales']), payments: _rows(_m(db)['payments']), expenses: _rows(_m(db)['expenses']), cashMoves: _rows(_m(db)['cashMoves']));
String _dayOf(String d) => d.length > 10 ? d.substring(0, 10) : d;
List<({int line, num qty})> _picks(Object? x) => [for (final p in (x as List?) ?? const []) (line: (_m(p)['line'] as num).toInt(), qty: _m(p)['qty'] as num)];
Map<String, Object?>? _mOrNull(Object? x) => x == null ? null : _m(x);
Map<String, Object?> _tender(Tender t) => {'method': t.method, 'type': t.type, 'amount': t.amount, if (t.bankId != null) 'bankId': t.bankId};

/// The RxPos Pro rule for a React rule name, on the same arguments.
Object? pro(String fn, List args) => switch (fn) {
      'upgradeRole' => _sorted([for (final p in upgradeRole(_m(args[0]))['permissions'] as List) '$p']),
      'permissionsOf' => _sorted(permissionsOf(_roles(args[0]), '${args[1]}')),
      'canApprove' => canApprove(_roles(args[0]), '${args[1]}'),
      'allPermissions' => allPermissions,
      'defaultRoles' => [for (final r in defaultRoles) [r.id, r.name, _sorted(r.permissions)]],
      'homeFor' => homeFor('${args[0]}', (p) => (args[1] as List).contains(p)),
      'soldLoose' => soldLoose(Product.fromRecord(_m(args[0]))),
      'startPack' => startPack(Product.fromRecord(_m(args[0])), PharmacySettings.fromRecord(_m(args[1])), wholesale: args[2] == true,
          stock: ((_m(args[0])['stock'] as num?) ?? 0).toDouble())?.name,
      'unitPresets' => [for (final x in unitPresets(Product.fromRecord(_m(args[0])))) [x.name, x.size, x.note]],
      'unitScaleAt' => unitScaleAt(Product.fromRecord(_m(args[0])), args[1]),
      'unitChangedSince' => unitChangedSince(Product.fromRecord(_m(args[0])), args[1]),
      'unitChange' => () {
          final r = unitChange(_m(args[0]), to: '${args[1]}', factor: args[2] as num,
              lots: [for (final l in args[3] as List) (branchId: _m(l)['branchId'] as String?, batchId: _m(l)['batchId'] as String?, qty: ((_m(l)['qty'] as num?) ?? 0).toDouble())],
              batches: [for (final b in args[4] as List) _m(b)], at: '2026-12-01T09:00:00.000Z', by: args[1] == 'Half tablet' ? '' : 'Ann', decimals: (args[5] as num).toInt());
          return {'product': r.product, 'moves': r.moves, 'batches': r.batches};
        }(),
      'tendersOf' => [for (final t in tendersOf(_m(args[0]))) _tender(t)],
      'cashOf' => cashOf(_m(args[0])),
      'totalByMethod' => [for (final (k, v) in totalByMethod(_m(args[0]))) [k, v]],
      'payLabel' => payLabel(_m(args[0])),
      'paidWith' => paidWith(_m(args[0]), '${args[1]}'),
      'isReturn' => isReturn(_m(args[0])),
      'byMethod' => byMethod([for (final s in args[0] as List) _m(s)]),
      'settleSplit' => settleSplit([for (final p in args[0] as List) _m(p)], args[1] as num, decimals: (args[2] as num).toInt(), fmt: (n) => 'UGX $n').toJson(),
      'shiftCash' => shiftCash(_book(args[0]), _m(args[1]), '${args[2]}', _dayOf),
      'dayCash' => dayCash(_book(args[0]), args[1] as String?, '${args[2]}', _dayOf),
      'saleTax' => () {
          final r = saleTax(_rows(args[0]), discount: args[1] as num, standardRate: args[2] as num, decimals: (args[3] as num).toInt());
          return {'lines': [for (final l in r.lines) {'taxCategory': l.taxCategory, 'taxable': l.taxable, 'tax': l.tax}], 'tax': r.tax, 'breakdown': r.breakdown};
        }(),
      'shareDiscount' => shareDiscount([for (final n in args[0] as List) (n as num).toDouble()], args[1] as num, (args[2] as num).toInt()),
      'categoryOf' => categoryOf(_mOrNull(args[0]), _m(args[1])),
      'categoryOptions' => [for (final o in categoryOptions(args[0] as num)) {'value': o.value, 'label': o.label}],
      'breakdownOf' => breakdownOf(_m(args[0])),
      'showsVat' => showsVat(_m(args[0])),
      'receiptVatRows' => [for (final (a, b) in receiptVatRows(_m(args[0]), (n) => 'UGX ${n == n.roundToDouble() ? n.toInt() : n}')) [a, b]],
      'lineMark' => lineMark(_m(args[0]), _m(args[1])),
      'sumBreakdowns' => sumBreakdowns([for (final (i, x) in (args[0] as List).indexed) (_m(x), i == 2 ? -1 : 1)]),
      'breakdownLabel' => breakdownLabel(_m(args[0])),
      'planReturn' => planReturn(_m(args[0]), _rows(args[1]), _picks(args[2]), (args[3] as num).toInt()).toJson(),
      'returnRecord' => {'id': 'r1', 'number': 'CN-1', ...returnRecord(_m(args[0]), planReturn(_m(args[0]), const [], _picks(args[1])), reason: 'Wrong strength', approvedBy: 'Mo')},
      'returnable' => [for (final x in returnable(_m(args[0]), _rows(args[1]))) [x.line, x.sold, x.returned, x.left, x.step]],
      'fullyReturned' => fullyReturned(_m(args[0]), _rows(args[1])),
      'returnFindings' => returnFindings(_m(args[0]), _mOrNull(args[1]), _rows(args[2])),
      'returnsOf' => [for (final x in returnsOf(_m(args[0]), [{'id': 'a', 'returnOf': 's1'}, {'id': 'b', 'returnOf': 's2'}, {'id': 'c', 'returnOf': 's1', 'deleted': true}, null, {'id': 'd'}])) x['id']],
      _ => throw UnsupportedError('no RxPos Pro rule for $fn'),
    };

void main() {
  final cases = (jsonDecode(File('test/parity/react_143_expected.json').readAsStringSync()) as Map)['cases'] as List;
  for (final c in cases.cast<Map>()) {
    final args = c['args'] as List;
    test('${c['fn']}(${jsonEncode(args)})', () {
      if (c.containsKey('error')) {
        // RxPOS refuses: so must RxPos Pro, with the same words
        expect(() => pro('${c['fn']}', args), throwsA(predicate((e) => '$e' == c['error'], 'refuses with "${c['error']}"')));
        return;
      }
      // compared as data: key order and 15 vs 15.0 don't matter
      expect(jsonDecode(jsonEncode(pro('${c['fn']}', args))), equals(c['out']));
    });
  }
}
