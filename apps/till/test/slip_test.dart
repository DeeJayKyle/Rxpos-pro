import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/sales.dart';

void main() {
  test('slip codes are the ones the RxPOS apps work out from the same id', () {
    // Worked out by RxPOS's own slipCode (src/drafts.ts) for these ids.
    expect(slipCode('abc'), 'S-DAUH6F');
    expect(slipCode('01a27545-1991-7947-a655-9f88d8fa10e7'), 'S-Z8BZWB');
    expect(slipCode('x'), 'S-96NSJY');
    expect(slipCode('held-1'), 'S-ACGBNC');
    expect(slipCode('mf3k2z9q1'), 'S-BDVB8P');
  });

  test('a slip code is read however it was typed or scanned', () {
    expect(asSlipCode('s-dauh6f'), 'S-DAUH6F');
    expect(asSlipCode(' S DAUH6F '), 'S-DAUH6F');
    expect(asSlipCode('SDAUH6F'), 'S-DAUH6F');
    expect(asSlipCode('S-DAUH0F'), isNull); // 0 is never in a code
    expect(asSlipCode('Paracetamol'), isNull);
  });
}
