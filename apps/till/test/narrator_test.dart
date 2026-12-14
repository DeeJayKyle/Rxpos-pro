import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/app.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/print/printer.dart';
import 'package:rxpos_pro/state/app_state.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/shell.dart';

import 'support/fonts.dart';

void main() {
  /// Item 102: every button, switch, tick box, list row and text box on every page has a name Narrator can read.
  testWidgets('every control on every page has a spoken name', (tester) async {
    await loadFonts();
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 13, 10, 42);
    final db = AppDatabase.memory();
    SampleData.install(db, now: now);
    await tester.pumpWidget(ProviderScope(overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
      printerServiceProvider.overrideWithValue(RecordingPrinterService()),
    ], child: const RxPosApp()));
    Future<void> settle() async { for (var i = 0; i < 8; i++) { await tester.pump(const Duration(milliseconds: 100)); } }
    await settle();
    final c = ProviderScope.containerOf(tester.element(find.byType(Shell)));
    c.read(sessionProvider.notifier).switchTo(SampleData.firstSession(db, role: 'owner').userId);
    final found = <String, int>{};
    for (final p in [for (final s in sections) ...s.pages]) {
      c.read(pageProvider.notifier).open(p.id);
      await settle();
      final root = tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!;
      void visit(SemanticsNode n) {
        final d = n.getSemanticsData();
        final tappable = d.hasAction(SemanticsAction.tap) || d.flagsCollection.isTextField;
        if (tappable && d.label.trim().isEmpty && d.tooltip.trim().isEmpty && d.hint.trim().isEmpty) {
          final kids = <String>[];
          n.visitChildren((ch) { kids.add(ch.getSemanticsData().label.replaceAll('\n', ' ')); return true; });
          final r = n.transform == null ? n.rect : MatrixUtils.transformRect(n.transform!, n.rect);
          final flags = [if (d.flagsCollection.isButton) 'button', if (d.flagsCollection.isLink) 'link'].join(',');
          final key = '${p.id} ${n.rect.size.width.round()}x${n.rect.size.height.round()} [$flags] at ${r.left.round()},${r.top.round()} kids:${kids.take(3).join(' | ')}';
          found[key] = (found[key] ?? 0) + 1;
        }
        n.visitChildren((ch) {
          visit(ch);
          return true;
        });
      }
      visit(root);
    }
    expect(found.keys.take(20).toList(), isEmpty, reason: 'controls Narrator cannot name');
    handle.dispose();
    await tester.pump(const Duration(seconds: 10));
  });
}
