// Role-based landing (lib/core/rules/landing.dart), the same rule as RxPOS 1.43's src/landing.ts. The full table of
// answers is checked against RxPOS itself in test/parity/react_143_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos/core/rules/landing.dart';

void main() {
  bool Function(String) has(Set<String> p) => p.contains;
  test('administrators and anyone who approves land on the dashboard', () {
    expect(homeFor('admin', has({'pos.sell', 'dashboard'})), '/');
    expect(homeFor('night', has({'pos.sell', 'dashboard', 'approve'})), '/');
  });
  test('pharmacists, dispensers and cashiers land on the till', () {
    for (final r in ['pharmacist', 'dispenser', 'cashier']) {
      expect(homeFor(r, has({'pos.sell', 'dashboard'})), '/pos');
    }
  });
  test('without "See the Dashboard" a seller lands on the till; never the till without pos.sell', () {
    expect(homeFor('manager', has({'pos.sell', 'reports'})), '/pos');
    expect(homeFor('front-desk', has({'pos.sell', 'dashboard'})), '/pos');
    expect(homeFor('supervisor', has({'pos.sell', 'dashboard', 'reports'})), '/');
    expect(homeFor('cashier', has({})), '/');
  });
}
