import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/stock.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/table.dart';
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/manager_pin.dart';
import '../../data/database.dart' show Settings;
import '../../core/money.dart';
import '../widgets/common.dart';
import '../screen_size.dart';

/// Takes stock off, or puts it back, for the batches of one medicine, with a reason.
Future<void> showAdjust(BuildContext context, WidgetRef ref, String productId) async {
  final db = ref.read(databaseProvider);
  final meds = Medicines(db);
  final p = meds.byId(productId);
  if (p == null) return;
  final batches = meds.batches(productId);
  final fields = {for (final b in batches) b.id: TextEditingController()};
  final note = TextEditingController();
  var reason = 'Damaged';
  var takeOff = true;
  final saved = await showGlass<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SaveDialog(
        title: 'Adjust ${p.name}',
        saveLabel: 'Save adjustment',
        onSave: () {
          final lines = <AdjustLine>[];
          for (final b in batches) {
            final t = fields[b.id]!.text.trim();
            if (t.isEmpty) continue;
            final n = int.tryParse(t);
            if (n == null || n < 0) return 'Enter whole numbers';
            if (n > 0) lines.add(AdjustLine(b.id, takeOff ? -n : n));
          }
          final control = StockControl(db);
          final session = ref.read(sessionProvider);
          String? save({String? approverId, String? pin}) {
            try {
              control.adjust(session, reason: reason, lines: lines, note: note.text, now: ref.read(clockProvider)(),
                  approverId: approverId, approverPin: pin);
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StockRefused catch (e) {
              return e.message;
            }
          }

          // A loss over the pharmacy's limit needs a manager's PIN; this dialog stays open behind theirs.
          if (control.adjustNeedsApproval(session, reason, lines) case final loss?) {
            if (lines.isEmpty || (reason == 'Correction' || reason == 'Lost or stolen') && note.text.trim().isEmpty) return save();
            withManagerPin(c,
                title: 'A manager must approve this',
                why: 'Taking off UGX ${shillings(loss)} at cost is over the limit of '
                    'UGX ${shillings(Settings.read(db).stockLossLimit)} for one line.',
                approvers: control.approvers(session.userId),
                action: 'Approve and save',
                attempt: (id, pin) => save(approverId: id, pin: pin)).then((ok) {
              if (ok && c.mounted) Navigator.pop(c, true);
            });
            return 'Waiting for a manager to approve';
          }
          return save();
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Segments(child: SegmentedButton<bool>(
            segments: const [ButtonSegment(value: true, label: Text('Take off')), ButtonSegment(value: false, label: Text('Put back'))],
            selected: {takeOff},
            showSelectedIcon: false,
            onSelectionChanged: (s) => set(() => takeOff = s.first),
          )),
          const SizedBox(height: 14),
          for (final b in batches)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Expanded(
                  child: Text(
                      '${b.batchNo.isEmpty ? 'No number' : b.batchNo} · '
                      '${b.expiry == null ? 'no expiry' : DateFormat('MMM yyyy').format(DateTime.parse(b.expiry!))} · ${units(b.qty, p.unit)}',
                      style: const TextStyle(fontSize: 15.5)),
                ),
                SizedBox(width: 110, child: Field('How many', fields[b.id]!, digits: true)),
              ]),
            ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
                      isExpanded: true,
            initialValue: reason,
            decoration: InputDecoration(labelText: 'Reason', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
            items: [for (final r in adjustReasons) DropdownMenuItem(value: r, child: Text(r))],
            onChanged: (v) => set(() => reason = v ?? reason),
          ),
          const SizedBox(height: 12),
          Field('Note', note, hint: 'What happened'),
          Text('The adjustment is kept for good, with your name, in the stock card and the audit log.',
              style: TextStyle(fontSize: 14, color: Palette.quiet)),
        ]),
      ),
    ),
  );
  for (final f in fields.values) {
    disposeLater(f.dispose);
  }
  disposeLater(note.dispose);
  if (saved == true && context.mounted) {
    notify(context, 'Stock of ${p.name} adjusted');
  }
}
