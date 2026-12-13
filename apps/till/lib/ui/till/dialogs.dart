import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../theme.dart';

/// F3: pick a customer, or walk-in. Returns a customer with an empty id for walk-in, or null when closed.
Future<Customer?> showCustomerPicker(BuildContext context, WidgetRef ref) {
  final db = ref.read(databaseProvider);
  return showDialog<Customer>(
    context: context,
    builder: (context) {
      var typed = '';
      return StatefulBuilder(builder: (context, setState) {
        final rows = db.select(
          'SELECT id, name, phone FROM customer WHERE name LIKE ?1 OR phone LIKE ?1 ORDER BY name LIMIT 30',
          ['%${typed.replaceAll('%', '')}%'],
        );
        final options = [
          const Customer('', 'Walk-in'),
          for (final r in rows) Customer(r['id']! as String, r['name']! as String),
        ];
        return AlertDialog(
          title: const Text('Customer'),
          content: SizedBox(
            width: 460,
            height: 380,
            child: Column(children: [
              TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Name or phone', prefixIcon: Icon(Icons.search)),
                onChanged: (v) => setState(() => typed = v),
                onSubmitted: (_) => Navigator.pop(context, options.length > 1 && typed.isNotEmpty ? options[1] : options.first),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(children: [
                  for (final c in options)
                    ListTile(
                      title: Text(c.name, style: const TextStyle(fontSize: 16)),
                      leading: Icon(c.id.isEmpty ? Icons.directions_walk : Icons.person_outline),
                      onTap: () => Navigator.pop(context, c),
                    ),
                ]),
              ),
              const Text('Adding customers comes with Customers and credit.', style: TextStyle(color: Palette.quiet)),
            ]),
          ),
        );
      });
    },
  );
}

/// F4: percent off the selected line, or an amount off the whole sale, within what this person's role allows.
Future<Cart?> showDiscountDialog(BuildContext context, Cart cart, int maxPct) {
  final pct = TextEditingController();
  final amount = TextEditingController();
  final line = cart.lastAdded ?? (cart.lines.length - 1);
  return showDialog<Cart>(
    context: context,
    builder: (context) {
      String? error;
      return StatefulBuilder(builder: (context, setState) {
        void apply() {
          var next = cart;
          final p = int.tryParse(pct.text.trim());
          final a = parseShillings(amount.text);
          if (p == null && a == null) {
            Navigator.pop(context);
            return;
          }
          if (p != null) {
            if (p > maxPct) {
              setState(() => error = 'Your role can give up to $maxPct% off');
              return;
            }
            next = next.setPctOff(line, p);
          }
          if (a != null) {
            final base = Cart(lines: next.lines, priceList: next.priceList).figures.total;
            final limit = percentOf(base, maxPct);
            if (a > limit) {
              setState(() => error = 'Your role can take up to UGX ${shillings(limit)} off this sale ($maxPct%)');
              return;
            }
            next = next.withSaleDiscount(a);
          }
          Navigator.pop(context, next);
        }

        return AlertDialog(
          title: const Text('Discount'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Percent off ${cart.lines[line].name}', style: const TextStyle(color: Palette.quiet)),
              TextField(
                controller: pct,
                autofocus: true,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                decoration: InputDecoration(hintText: '${cart.lines[line].pctOff}', suffixText: '%'),
                onSubmitted: (_) => apply(),
              ),
              const SizedBox(height: 18),
              const Text('Amount off the whole sale', style: TextStyle(color: Palette.quiet)),
              TextField(
                controller: amount,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(hintText: shillings(cart.saleDiscount), prefixText: 'UGX '),
                onSubmitted: (_) => apply(),
              ),
              const SizedBox(height: 12),
              Text(error ?? 'Your role can give up to $maxPct% off.',
                  style: TextStyle(color: error == null ? Palette.quiet : Palette.warn)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: apply, child: const Text('Apply (Enter)')),
          ],
        );
      });
    },
  );
}
