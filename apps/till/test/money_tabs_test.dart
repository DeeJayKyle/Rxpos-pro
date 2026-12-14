import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';
import 'package:rxpos_pro/ui/widgets/table.dart' show SaveDialog;

import 'support/fonts.dart';

/// Expenses > Expense Categories and Shifts & Cash-up's My shifts / All staff, as in RxPOS (batch 36).
void main() {
  final now = DateTime(2026, 12, 14, 9);

  test('Expenses holds Expense Categories as its second tab', () {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    SampleData.install(db, now: now);
    final owner = SampleData.firstSession(db, role: 'owner');
    final expenses = visibleSections(owner).firstWhere((s) => s.title == 'Expenses & Payroll');
    expect([for (final p in expenses.pages) p.title], ['Expenses', 'Expense Categories', 'Payroll & HR']);
  });

  testWidgets('Expense Categories adds a category; Shifts & Cash-up switches between my shifts and all staff', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    addTearDown(db.close);
    final owner = SampleData.firstSession(db, role: 'owner');
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(owner.userId);
    await tester.pump();
    Future<void> settle() => tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    c.read(pageProvider.notifier).open('money.categories');
    await settle();
    expect(find.text('Total spent'), findsOneWidget);
    expect(find.text('Always kept'), findsNWidgets(2), reason: 'Salaries and Other');
    await tester.tap(find.text('Add a category'));
    await settle();
    await tester.enterText(find.descendant(of: find.byType(SaveDialog), matching: find.byType(TextField)), 'Generator fuel');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(SaveDialog), matching: find.text('Save')));
    await settle();
    expect(db.select("SELECT 1 FROM expense_category WHERE name = 'Generator fuel' AND active = 1"), isNotEmpty);
    expect(find.text('Generator fuel'), findsOneWidget);

    c.read(pageProvider.notifier).open('money.shifts');
    await settle();
    expect(find.text('Shifts & Cash-up'), findsWidgets);
    expect(find.text('My past shifts'), findsOneWidget);
    await tester.tap(find.text('All staff'));
    await settle();
    expect(find.text('Past shifts of all staff'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
