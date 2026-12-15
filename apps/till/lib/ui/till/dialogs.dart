import 'package:flutter/material.dart';
import '../../core/device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/backoffice.dart';
import '../../data/insurers.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// Alt+C: pick a customer, or walk-in. Returns a customer with an empty id for walk-in, or null when closed.
Future<Customer?> showCustomerPicker(BuildContext context, WidgetRef ref) {
  final db = ref.read(databaseProvider);
  return showGlass<Customer>(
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
              if (ref.read(sessionProvider).can('customers'))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Add a new client'),
                    onPressed: () async {
                      final added = await showAddClient(context, ref, typed);
                      if (added != null && context.mounted) Navigator.pop(context, added);
                    },
                  ),
                )
              else
                Text('Your role may not add clients.', style: TextStyle(color: Palette.quiet)),
            ]),
          ),
        );
      });
    },
  );
}

/// A new client from the till: name, phone and allergies. Returns the new client, or null when closed.
Future<Customer?> showAddClient(BuildContext context, WidgetRef ref, [String typed = '']) {
  final digits = RegExp(r'^[+0-9\s-]+$').hasMatch(typed.trim());
  final name = TextEditingController(text: digits ? '' : typed.trim());
  final phone = TextEditingController(text: digits ? typed.trim() : '');
  final allergies = TextEditingController();
  return showGlass<Customer>(
    context: context,
    builder: (context) {
      String? error;
      return StatefulBuilder(builder: (context, setState) {
        void save() {
          try {
            final id = Customers(ref.read(databaseProvider))
                .save(ref.read(sessionProvider), name: name.text, phone: phone.text, allergies: allergies.text);
            Navigator.pop(context, Customer(id, name.text.trim().replaceAll(RegExp(r'\s+'), ' ')));
          } on BackOfficeRefused catch (e) {
            setState(() => error = e.message);
          }
        }

        return AlertDialog(
          title: const Text('New client'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onSubmitted: (_) => save()),
              TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone (optional)'),
                  onSubmitted: (_) => save()),
              TextField(
                  controller: allergies,
                  decoration: const InputDecoration(labelText: 'Allergies (optional)', hintText: 'For example penicillin'),
                  onSubmitted: (_) => save()),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(error!, style: TextStyle(color: Palette.bad)),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: save, child: const Text('Add and use')),
          ],
        );
      });
    },
  );
}

/// Alt+D: percent off the selected line, or an amount off the whole sale, within what this person's role allows.
Future<Cart?> showDiscountDialog(BuildContext context, Cart cart, int maxPct) {
  final pct = TextEditingController();
  final amount = TextEditingController();
  final line = cart.lastAdded ?? (cart.lines.length - 1);
  return showGlass<Cart>(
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
              Text('Percent off ${cart.lines[line].name}', style: TextStyle(color: Palette.quiet)),
              TextField(
                controller: pct,
                autofocus: true,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                decoration: InputDecoration(hintText: '${cart.lines[line].pctOff}', suffixText: '%'),
                onSubmitted: (_) => apply(),
              ),
              const SizedBox(height: 18),
              Text('Amount off the whole sale', style: TextStyle(color: Palette.quiet)),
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
            FilledButton(onPressed: apply, child: Text(keyless('Apply (Enter)'))),
          ],
        );
      });
    },
  );
}

/// Alt+I: bill the sale to an insurer's scheme, with the client's member number, or take the insurance off. Returns the
/// cart to use, or null when closed without a change.
Future<Cart?> showInsuranceDialog(BuildContext context, WidgetRef ref, Cart cart) {
  final db = ref.read(databaseProvider);
  final schemes = Insurers(db).forTill();
  // The client's usual insurer comes first, and is picked when the sale has none yet.
  final usual = cart.customer == null
      ? null
      : db.select('SELECT insurer_id FROM customer WHERE id = ?', [cart.customer!.id]).firstOrNull?['insurer_id'] as String?;
  if (usual != null) {
    final theirs = schemes.where((x) => x.insurerId == usual).toList();
    schemes
      ..removeWhere((x) => x.insurerId == usual)
      ..insertAll(0, theirs);
  }
  String savedNo() {
    final id = cart.customer?.id;
    if (id == null) return '';
    final r = db.select('SELECT insurance_no FROM customer WHERE id = ?', [id]);
    return r.isEmpty ? '' : r.first['insurance_no']! as String;
  }

  final member = TextEditingController(text: cart.insurance?.memberNo.isNotEmpty == true ? cart.insurance!.memberNo : savedNo());
  var picked = cart.insurance == null ? null : schemes.indexWhere((s) => s.schemeId == cart.insurance!.schemeId);
  if (picked != null && picked < 0) picked = null;
  if (picked == null && usual != null && schemes.isNotEmpty && schemes.first.insurerId == usual) picked = 0;
  String? error;
  return showGlass<Cart>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, setState) {
      final total = cart.figures.total;
      final choice = picked == null ? null : schemes[picked!];
      final split = choice == null
          ? null
          : insuranceSplit(total, copayBp: choice.copayBp, copayFixed: choice.copayFixed, limit: choice.limit);
      void apply() {
        if (choice == null) {
          Navigator.pop(context, cart.copyWith(notInsured: true));
          return;
        }
        if (cart.customer == null) {
          setState(() => error = keyless('Choose the insured client for this sale first (Alt+C)'));
          return;
        }
        if (member.text.trim().isEmpty) {
          setState(() => error = "Enter the client's ${choice.insurerName} member number");
          return;
        }
        Navigator.pop(context, cart.copyWith(insurance: choice.withMemberNo(member.text.trim())));
      }

      return AlertDialog(
        title: const Text('Insurance'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(shrinkWrap: true, children: [
                ListTile(
                  dense: true,
                  leading: Icon(picked == null ? Icons.radio_button_checked : Icons.radio_button_off, color: Palette.accent),
                  title: const Text('Not insured', style: TextStyle(fontSize: 16)),
                  onTap: () => setState(() => picked = null),
                ),
                for (var i = 0; i < schemes.length; i++)
                  ListTile(
                    dense: true,
                    leading: Icon(picked == i ? Icons.radio_button_checked : Icons.radio_button_off, color: Palette.accent),
                    title: Text('${schemes[i].insurerName} · ${schemes[i].schemeName}', style: const TextStyle(fontSize: 16)),
                    subtitle: Text(schemeTerms(schemes[i].copayBp, schemes[i].copayFixed, schemes[i].limit)),
                    onTap: () => setState(() => picked = i),
                  ),
              ]),
            ),
            if (choice != null) ...[
              const SizedBox(height: 10),
              TextField(
                controller: member,
                autofocus: true,
                decoration: InputDecoration(labelText: '${choice.insurerName} member number'),
                onSubmitted: (_) => apply(),
              ),
              const SizedBox(height: 12),
              Text(
                cart.customer == null
                    ? keyless('Choose the client (Alt+C) before billing an insurer.')
                    : 'For ${cart.customer!.name}: ${choice.insurerName} pays UGX ${shillings(split!.insurer)}, '
                        'the client pays UGX ${shillings(split.client)}.',
                style: TextStyle(fontSize: 15, color: cart.customer == null ? Palette.amber : Palette.quiet),
              ),
            ],
            if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: TextStyle(color: Palette.bad))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: apply, child: const Text('Use this')),
        ],
      );
    }),
  ).whenComplete(member.dispose);
}

/// Alt+H: a short name for the sale being held, so it is easy to find in Held sales. Returns the name (may be empty), or
/// null when the hold is called off.
Future<String?> showHoldNameDialog(BuildContext context, String suggested) {
  final name = TextEditingController(text: suggested);
  return showGlass<String>(
    context: context,
    builder: (context) {
      void keep() => Navigator.pop(context, name.text.trim());
      return AlertDialog(
        title: const Text('Hold this sale'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('A short name to find it by, such as the client\'s name or "lady in red".', style: TextStyle(color: Palette.quiet)),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('hold name'),
              controller: name,
              autofocus: true,
              inputFormatters: [LengthLimitingTextInputFormatter(40)],
              decoration: const InputDecoration(hintText: 'Walk-in'),
              onSubmitted: (_) => keep(),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: keep, child: Text(keyless('Hold (Enter)'))),
        ],
      );
    },
  );
}
