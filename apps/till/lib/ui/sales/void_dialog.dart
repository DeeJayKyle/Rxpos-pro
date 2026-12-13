import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/people.dart';
import '../../data/returns.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/glass.dart';

/// Voids a sale made today: everything back on the shelf and back the way it was paid, with a reason, and a manager's
/// PIN for someone who may not approve. Returns the credit note's number when it was saved.
Future<String?> showVoidDialog(BuildContext context, String saleId) =>
    showGlass<String>(context: context, builder: (_) => _VoidDialog(saleId: saleId));

class _VoidDialog extends ConsumerStatefulWidget {
  const _VoidDialog({required this.saleId});
  final String saleId;
  @override
  ConsumerState<_VoidDialog> createState() => _VoidDialogState();
}

class _VoidDialogState extends ConsumerState<_VoidDialog> {
  final _reason = TextEditingController();
  final _pin = TextEditingController();
  String? _approver;
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _reason.dispose();
    _pin.dispose();
    super.dispose();
  }

  void _save() {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final saved = Returns(ref.read(databaseProvider)).voidSale(
        saleId: widget.saleId,
        reason: _reason.text,
        session: ref.read(sessionProvider),
        settings: ref.read(settingsProvider),
        approverId: _approver,
        approverPin: _pin.text,
        now: ref.read(clockProvider)(),
      );
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context, saved.number);
    } on ReturnRefused catch (e) {
      setState(() {
        _busy = false;
        _problem = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final sale = SaleForReturn.load(db, widget.saleId);
    if (sale == null) return const AlertDialog(content: Text('That sale was not found'));
    final needsManager = !session.can('approve');
    final approvers = needsManager ? Returns(db).approvers(session.userId) : const <Person>[];
    final ready = _reason.text.trim().length >= 3 && (!needsManager || (_approver != null && _pin.text.length >= 4));
    final back = [for (final (m, a) in sale.paid) '${m.label} ${shillings(a)}'].join(', ');
    return AlertDialog(
      title: Text('Void sale ${sale.number}?'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Everything goes back on the shelf and UGX ${shillings(sale.total)} goes back the way it was paid ($back). '
              'A credit note is printed. The sale stays in the history, marked voided.',
              style: const TextStyle(fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          TextField(
            controller: _reason,
            autofocus: true,
            maxLength: 200,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: 'Why', hintText: 'For example: rang up the wrong customer', isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
          ),
          if (needsManager) ...[
            const SizedBox(height: 4),
            const Text('A void needs a manager', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            if (approvers.isEmpty)
              Text('Ask a manager to void this sale.', style: TextStyle(fontSize: 15, color: Palette.bad))
            else
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _approver,
                    isExpanded: true,
                    hint: const Text('Manager'),
                    decoration: InputDecoration(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                    items: [for (final p in approvers) DropdownMenuItem(value: p.id, child: Text('${p.name} · ${roleLabel(p.role)}'))],
                    onChanged: (v) => setState(() => _approver = v),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _pin,
                    obscureText: true,
                    onChanged: (_) => setState(() {}),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
                    decoration: InputDecoration(isDense: true, hintText: 'Their PIN', border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  ),
                ),
              ]),
          ],
          if (_problem != null) ...[
            const SizedBox(height: 10),
            Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep the sale')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Palette.bad),
          onPressed: ready && !_busy ? _save : null,
          child: const Text('Void the sale'),
        ),
      ],
    );
  }
}
