import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/people.dart';
import '../theme.dart';
import 'glass.dart';

/// Asks for a manager and their PIN, then calls [attempt] with them. [attempt] does the change itself and returns a
/// problem to show (a wrong PIN, say), or null when it went through. True when it went through.
Future<bool> withManagerPin(BuildContext context,
    {required String title, required String why, required List<Person> approvers, required String action,
    required String? Function(String approverId, String pin) attempt}) async {
  final ok = await showGlass<bool>(
    context: context,
    builder: (_) => _ManagerPin(title: title, why: why, approvers: approvers, action: action, attempt: attempt),
  );
  return ok == true;
}

class _ManagerPin extends StatefulWidget {
  const _ManagerPin({required this.title, required this.why, required this.approvers, required this.action, required this.attempt});
  final String title;
  final String why;
  final List<Person> approvers;
  final String action;
  final String? Function(String approverId, String pin) attempt;
  @override
  State<_ManagerPin> createState() => _ManagerPinState();
}

class _ManagerPinState extends State<_ManagerPin> {
  final _pin = TextEditingController();
  String? _approver;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (widget.approvers.length == 1) _approver = widget.approvers.single.id;
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _go() {
    if (_approver == null || _pin.text.length < 4) return;
    final problem = widget.attempt(_approver!, _pin.text);
    if (problem == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _problem = problem;
        _pin.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _approver != null && _pin.text.length >= 4;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.why, style: const TextStyle(fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          if (widget.approvers.isEmpty)
            Text('Nobody else on this till may approve it. Ask the owner to give someone the right to approve.',
                style: TextStyle(fontSize: 15, color: Palette.bad))
          else
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _approver,
                  isExpanded: true,
                  hint: const Text('Manager'),
                  decoration: InputDecoration(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                  items: [for (final p in widget.approvers) DropdownMenuItem(value: p.id, child: Text('${p.name} · ${roleLabel(p.role)}'))],
                  onChanged: (v) => setState(() => _approver = v),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _pin,
                  autofocus: true,
                  obscureText: true,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _go(),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
                  decoration: InputDecoration(isDense: true, hintText: 'Their PIN', border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                ),
              ),
            ]),
          if (_problem != null) ...[
            const SizedBox(height: 10),
            Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: ready ? _go : null, child: Text(widget.action)),
      ],
    );
  }
}
