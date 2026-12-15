// The cloud's list keys (lib/ui/list_keys.dart): N presses the page's own "New …" or "Add …" button, / goes to its
// search box, and Esc lets go of a row in a list.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/ui/list_keys.dart';
import 'package:rxpos_pro/ui/widgets/table.dart';

void main() {
  testWidgets('N presses the page\'s New button and / goes to its search', (tester) async {
    var added = 0;
    final search = TextEditingController();
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (c) {
          page = c;
          return Column(children: [
            OutlinedButton(onPressed: () {}, child: const Text('Export')),
            FilledButton.icon(onPressed: () => added++, icon: const Icon(Icons.add), label: const Text('New supplier')),
            SearchBox(controller: search, hint: 'Search suppliers', onChanged: (_) {}),
          ]);
        }),
      ),
    ));
    expect(pressNewButton(page), isTrue);
    expect(added, 1);
    expect(focusPageSearch(page), isTrue);
    await tester.pump();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasPrimaryFocus, isTrue);
  });

  testWidgets('a page without them leaves the keys alone', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        page = c;
        return FilledButton(onPressed: () {}, child: const Text('Save'));
      }),
    ));
    expect(pressNewButton(page), isFalse);
    expect(focusPageSearch(page), isFalse);
  });
}
