import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/clock.dart';
import '../../data/till_checks.dart';
import '../../state/app_state.dart';
import '../../state/cart.dart';
import '../money/money_widgets.dart';
import '../theme.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/table.dart';

/// Expired stock is sold only when the stock in date has run out, and only after the seller says why.
/// Returns the reason, or null when they chose not to.
Future<String?> askSellExpired(BuildContext context, List<(String, String)> items) async {
  final why = TextEditingController();
  final reason = await showGlass<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Sell expired stock?'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('The stock in date has run out. To sell all of this sale, these come from expired batches:',
                style: TextStyle(fontSize: 15, height: 1.4)),
            const SizedBox(height: 8),
            for (final (name, amount) in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('$amount of $name', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Palette.bad)),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: why,
              maxLength: 200,
              onChanged: (_) => set(() {}),
              decoration: InputDecoration(
                  labelText: 'Why', hintText: 'For example: the client insists, doctor agreed', isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
            ),
            Text('The reason goes in the audit log and the sale shows on the owner\'s safety check.',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
          ]),
        ),
        actions: [
          // the safe choice has the focus, so a scanner's Enter never sells expired stock
          TextButton(autofocus: true, onPressed: () => Navigator.pop(c), child: const Text('Do not sell it')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Palette.bad),
            onPressed: why.text.trim().length >= 3 ? () => Navigator.pop(c, why.text.trim()) : null,
            child: const Text('Sell expired'),
          ),
        ],
      ),
    ),
  );
  disposeLater(why.dispose);
  return reason;
}

/// Prescription-only medicines: the seller confirms a valid prescription was checked. Cancel has the focus.
Future<bool> askRxChecked(BuildContext context, List<String> names) async {
  final ok = await showGlass<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Prescription checked?'),
      content: SizedBox(
        width: 460,
        child: Text('${names.join(', ')} ${names.length == 1 ? 'is' : 'are'} prescription only. '
            'Confirm you have seen a valid prescription for this client.',
            style: const TextStyle(fontSize: 15, height: 1.4)),
      ),
      actions: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes, I checked it')),
      ],
    ),
  );
  return ok == true;
}

/// The controlled-drug register details, asked before charging. Filled from the client and from what was typed
/// before; null when the seller went back.
Future<CartRegister?> askRegister(BuildContext context, WidgetRef ref, Cart cart, List<String> names) async {
  final db = ref.read(databaseProvider);
  final was = cart.register;
  final patient = TextEditingController(text: was?.patient ?? cart.customer?.name ?? '');
  final patientId = TextEditingController(text: was?.patientId ?? clientPhone(db, cart.customer?.id));
  final prescriber = TextEditingController(text: was?.prescriber ?? '');
  final reg = TextEditingController(text: was?.prescriberReg ?? '');
  final rxNo = TextEditingController(text: was?.rxNo ?? '');
  final facility = TextEditingController(text: was?.facility ?? '');
  var issued = was?.issuedOn ?? dayOf(ref.read(clockProvider)());
  CartRegister? out;
  await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: 'Controlled drug: register details',
        saveLabel: 'Go on to payment',
        onSave: () {
          final r = CartRegister(
              patient: patient.text, patientId: patientId.text, prescriber: prescriber.text, prescriberReg: reg.text,
              rxNo: rxNo.text, facility: facility.text, issuedOn: issued);
          if (r.missing case final m?) return 'Enter $m';
          if (issued.compareTo(dayOf(ref.read(clockProvider)())) > 0) return 'The prescription date cannot be in the future';
          out = r;
          return null;
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${names.join(', ')}: the register needs these before the sale is charged.',
              style: TextStyle(fontSize: 15, color: Palette.quiet)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(flex: 3, child: Field("Patient's name", patient, autofocus: patient.text.isEmpty, required: true)),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: Field('ID or phone', patientId, required: true)),
          ]),
          Row(children: [
            Expanded(flex: 3, child: Field('Prescriber', prescriber, hint: 'Dr ...', autofocus: patient.text.isNotEmpty, required: true)),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: Field('Registration number', reg)),
          ]),
          Row(children: [
            Expanded(flex: 2, child: Field('Prescription number', rxNo, required: true)),
            const SizedBox(width: 12),
            Expanded(flex: 3, child: Field('Clinic or hospital', facility)),
          ]),
          DayField(
            label: 'Date on the prescription',
            value: issued,
            last: ref.read(clockProvider)(),
            onChanged: (v) => set(() => issued = v ?? issued),
          ),
        ]),
      ),
    ),
  );
  for (final t in [patient, patientId, prescriber, reg, rxNo, facility]) {
    disposeLater(t.dispose);
  }
  return out;
}
