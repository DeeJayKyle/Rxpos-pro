// Do RxPos Pro's rules give the same answers as RxPOS 1.43's? tool/parity/react_cases_143.mjs runs the React rules
// (src/*.ts of DeeJayKyle/rxpos) on fixed, fictional cases and saves their answers in react_143_expected.json; every
// answer here must match. CI regenerates the answers from RXPOS_REF and fails when they differ from the saved file.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/entities/people.dart';
import 'package:rxpos/core/rules/landing.dart';
import 'package:rxpos/core/rules/permissions.dart';

Map<String, Object?> _m(Object? x) => (x as Map).cast<String, Object?>();
List<Role> _roles(Object? x) => [for (final r in x as List) Role.fromRecord(_m(r))];
List<String> _sorted(Iterable<String> s) => s.toList()..sort();

/// The RxPos Pro rule for a React rule name, on the same arguments.
Object? pro(String fn, List args) => switch (fn) {
      'upgradeRole' => _sorted([for (final p in upgradeRole(_m(args[0]))['permissions'] as List) '$p']),
      'permissionsOf' => _sorted(permissionsOf(_roles(args[0]), '${args[1]}')),
      'canApprove' => canApprove(_roles(args[0]), '${args[1]}'),
      'allPermissions' => allPermissions,
      'defaultRoles' => [for (final r in defaultRoles) [r.id, r.name, _sorted(r.permissions)]],
      'homeFor' => homeFor('${args[0]}', (p) => (args[1] as List).contains(p)),
      _ => throw UnsupportedError('no RxPos Pro rule for $fn'),
    };

void main() {
  final cases = (jsonDecode(File('test/parity/react_143_expected.json').readAsStringSync()) as Map)['cases'] as List;
  for (final c in cases.cast<Map>()) {
    final args = c['args'] as List;
    test('${c['fn']}(${jsonEncode(args)})', () {
      expect(c['error'], isNull, reason: 'React threw: ${c['error']}');
      expect(jsonEncode(pro('${c['fn']}', args)), jsonEncode(c['out']));
    });
  }
}
