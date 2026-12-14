import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/ui/widgets/memo.dart';
import 'package:rxpos_pro/ui/widgets/table.dart';

void main() {
  testWidgets('a long list makes only the rows on screen', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var made = 0;
    final rows = List.generate(13000, (i) => i);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RowList<int>(
          cols: const [Col('Medicine'), Col('Price', width: 100, right: true)],
          rows: rows,
          cells: (r) {
            made++;
            return [Text('Medicine $r'), Text('${r * 100}')];
          },
        ),
      ),
    ));
    expect(find.text('Medicine 0'), findsOneWidget);
    expect(made, lessThan(40), reason: '13,000 rows, about 14 on screen');
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pump();
    expect(made, lessThan(120));
  });

  testWidgets('sorting a long list still works, making each row once', (tester) async {
    var made = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RowList<int>(
          cols: const [Col('Item'), Col('Cost', width: 100, right: true)],
          rows: List.generate(500, (i) => i),
          cells: (r) {
            made++;
            return [Text('Medicine $r'), Text('${(r * 37) % 500}')];
          },
        ),
      ),
    ));
    made = 0;
    await tester.tap(find.text('Cost'));
    await tester.pump();
    expect(made, 500, reason: 'every row once, to sort by its cell');
    expect(find.text('Medicine 0'), findsOneWidget, reason: 'price 0 comes first');
  });

  test('a memo keeps its answer until the key changes', () {
    final m = Memo();
    var runs = 0;
    int count() => ++runs;
    expect(m.of('total', (1, 'all'), count), 1);
    expect(m.of('total', (1, 'all'), count), 1);
    expect(m.of('total', (2, 'all'), count), 2, reason: 'the data changed');
    expect(m.of('worth', 2, count), 3, reason: 'a different slot');
    expect(m.of('total', (2, 'all'), count), 2);
  });
}
