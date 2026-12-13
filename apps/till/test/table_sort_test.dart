import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/ui/widgets/table.dart';

void main() {
  List<String> sorted(List<Widget> cells) {
    final keyed = [for (final c in cells) (cellWords(c)!, sortKey(c))]..sort((a, b) => compareKeys(a.$2, b.$2));
    return [for (final k in keyed) k.$1];
  }

  test('money sorts as numbers, not as text', () {
    expect(sorted([const Text('12,000'), const Text('9,500'), const Text('UGX 100,000'), const Text('−2,000')]),
        ['−2,000', '9,500', '12,000', 'UGX 100,000']);
  });

  test('dates sort by day, not by their words', () {
    expect(sorted([const Text('2 Jan 2027'), const Text('13 Dec 2026'), const Text('1 Dec 2026')]), ['1 Dec 2026', '13 Dec 2026', '2 Jan 2027']);
  });

  test('counts with words sort by the number; text ignores case; blanks go last', () {
    expect(sorted([const Text('12 boxes'), const Text('3 strips'), const Text('')]), ['3 strips', '12 boxes', '']);
    expect(sorted([const Text('ors sachet'), const Text('Amoxicillin')]), ['Amoxicillin', 'ors sachet']);
  });

  test('a cell of two lines sorts by its first', () {
    final cell = Column(children: [const Text('Paracetamol'), const Text('generic')]);
    expect(cellWords(cell), 'Paracetamol');
    expect(cellWords(const Padding(padding: EdgeInsets.zero, child: Align(child: Text('x')))), 'x');
  });
}
