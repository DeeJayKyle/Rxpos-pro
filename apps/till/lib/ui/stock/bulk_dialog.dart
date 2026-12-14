import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/table.dart' show Field, SaveDialog;

/// Changes the medicines on the list now, all at once: prices by a percent, the category, reorder level or VAT.
/// Empty boxes are left as they are.
Future<void> showBulkChange(BuildContext context, WidgetRef ref, List<ProductRow> rows) {
  final session = ref.read(sessionProvider);
  final mayPrice = session.can('price_set');
  final pct = TextEditingController(), category = TextEditingController(), reorder = TextEditingController(), vat = TextEditingController();
  final rules = ref.read(settingsProvider);
  return showGlass<void>(
    context: context,
    builder: (ctx) => SaveDialog(
      title: rows.length == 1 ? 'Change 1 medicine' : 'Change ${rows.length} medicines at once',
      saveLabel: 'Change them',
      width: 560,
      body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('These are the medicines on the list now: search or filter first to narrow it. Leave a box empty to keep what each has.',
            style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        const SizedBox(height: 12),
        if (mayPrice)
          Field('Prices up or down, %', pct, hint: '10 for 10% more, -5 for 5% less'),
        if (mayPrice) const SizedBox(height: 4),
        if (mayPrice)
          Text('Wholesale and pack prices move too, rounded to ${rules.priceRoundTo} shilling${rules.priceRoundTo == 1 ? '' : 's'}.',
              style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Field('Category', category)),
          const SizedBox(width: 12),
          Expanded(child: Field('Reorder level', reorder, digits: true)),
          const SizedBox(width: 12),
          Expanded(child: Field('VAT %', vat, hint: '0 or 18')),
        ]),
      ]),
      onSave: () {
        int? whole(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim().replaceAll('%', '').replaceAll('+', ''));
        if (pct.text.trim().isNotEmpty && whole(pct) == null) return 'Prices: type a whole number, such as 10 or -5';
        if (reorder.text.trim().isNotEmpty && whole(reorder) == null) return 'The reorder level is not a number';
        final vatPct = vat.text.trim().isEmpty ? null : double.tryParse(vat.text.trim().replaceAll('%', ''));
        if (vat.text.trim().isNotEmpty && vatPct == null) return 'VAT is not a number';
        try {
          final n = Medicines(ref.read(databaseProvider)).bulkChange(
            session,
            [for (final r in rows) r.id],
            pricePct: whole(pct),
            roundTo: rules.priceRoundTo,
            category: category.text.trim().isEmpty ? null : category.text,
            reorderLevel: whole(reorder),
            vatRateBp: vatPct == null ? null : (vatPct * 100).round(),
            now: ref.read(clockProvider)(),
          );
          ref.read(dataVersionProvider.notifier).bump();
          notify(ctx, n == 0 ? 'Nothing needed changing' : 'Changed $n medicine${n == 1 ? '' : 's'}');
          return null;
        } on StockRefused catch (e) {
          return e.message;
        }
      },
    ),
  ).whenComplete(() {
    for (final c in [pct, category, reorder, vat]) {
      c.dispose();
    }
  });
}
