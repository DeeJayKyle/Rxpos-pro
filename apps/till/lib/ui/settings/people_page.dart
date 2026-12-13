import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/pin.dart';
import '../../data/audit.dart';
import '../../data/people.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Settings > Branches, users and roles: the pharmacy's name, staff and their PINs, and what each role may do.
class PeoplePage extends ConsumerStatefulWidget {
  const PeoplePage({super.key});
  @override
  ConsumerState<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends ConsumerState<PeoplePage> {
  late final _pharmacy = TextEditingController(text: ref.read(sessionProvider).pharmacy);
  late final _branch = TextEditingController(text: ref.read(sessionProvider).branch);
  late int _lockAfter = _lockChoice(ref.read(settingsProvider).lockAfterMinutes);

  /// An older setting such as 2 or 10 minutes shows as the nearest choice offered now.
  static int _lockChoice(int m) {
    if (m <= 0) return 0;
    const offered = [5, 15, 30, 60, 120, 240];
    return offered.firstWhere((o) => o >= m, orElse: () => 240);
  }
  bool _dirty = false;

  @override
  void dispose() {
    _pharmacy.dispose();
    _branch.dispose();
    super.dispose();
  }

  void _saveNames() {
    final db = ref.read(databaseProvider);
    final s = ref.read(sessionProvider);
    final p = _pharmacy.text.trim();
    final b = _branch.text.trim();
    if (p.isEmpty || b.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Give both the pharmacy and the branch a name')));
      return;
    }
    db.transaction(() {
      db.execute('UPDATE branch SET pharmacy = ?, name = ? WHERE id = ?', [p, b, s.branchId]);
      db.setSetting('lock.after_minutes', _lockAfter);
      audit(db, userId: s.userId, action: 'settings', summary: 'Changed the pharmacy name, branch name or lock time');
    });
    ref.read(sessionProvider.notifier).refresh();
    ref.read(dataVersionProvider.notifier).bump();
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved')));
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final people = People(db).all();
    final now = ref.watch(clockProvider)();
    return PageFrame(
      title: 'Branches, users and roles',
      trailing: SizedBox(width: 160, child: TillButton(label: _dirty ? 'Save changes' : 'Saved', primary: _dirty, onPressed: _dirty ? _saveNames : null)),
      child: ListView(children: [
        FormSection(title: 'Pharmacy', children: [
          FormRow(label: 'Pharmacy name', help: 'At the top of every receipt', child: FormText(controller: _pharmacy, onChanged: (_) => setState(() => _dirty = true))),
          FormRow(label: 'Branch', child: FormText(controller: _branch, onChanged: (_) => setState(() => _dirty = true))),
          FormRow(
            label: 'Lock the till when nobody uses it',
            help: 'Never in the middle of a sale. Anyone can lock it at once with Ctrl+L',
            controlWidth: 600,
            child: Choice<int>(
              options: const [(0, 'Never'), (5, '5 min'), (15, '15 min'), (30, '30 min'), (60, '1 hour'), (120, '2 hours'), (240, '4 hours')],
              value: _lockAfter,
              onChanged: (v) => setState(() {
                _lockAfter = v;
                _dirty = true;
              }),
            ),
          ),
        ]),
        FormSection(
          title: 'Staff',
          note: 'Each person signs in with their own PIN, so every sale, refund and change shows who did it.',
          children: [
            for (final p in people)
              _PersonRow(
                person: p,
                locked: p.lockedUntil != null && p.lockedUntil!.isAfter(now),
                onTap: () => _editPerson(p),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: OutlinedButton.icon(onPressed: () => _editPerson(null), icon: const Icon(Icons.add), label: const Text('Add a person')),
              ),
            ),
          ],
        ),
        const _RoleMatrix(),
      ]),
    );
  }

  Future<void> _editPerson(Person? p) async {
    await showGlass<void>(context: context, builder: (_) => _PersonDialog(person: p));
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.locked, required this.onTap});
  final Person person;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = person;
    final pin = !p.hasPin ? 'No PIN yet' : (locked ? 'Locked after wrong PINs' : 'PIN set');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(children: [
          SizedBox(
            width: 260,
            child: Text(p.name,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: p.active ? Palette.ink : Palette.faint)),
          ),
          SizedBox(width: 140, child: Text(roleLabel(p.role), style: const TextStyle(fontSize: 15.5))),
          SizedBox(width: 200, child: Text('Discount up to ${p.maxDiscountPct}%', style: TextStyle(fontSize: 15, color: Palette.quiet))),
          Expanded(
            child: Text(p.active ? pin : 'Turned off',
                style: TextStyle(fontSize: 15, color: !p.active || !p.hasPin || locked ? Palette.bad : Palette.quiet)),
          ),
          Icon(Icons.chevron_right, color: Palette.quiet),
        ]),
      ),
    );
  }
}

class _PersonDialog extends ConsumerStatefulWidget {
  const _PersonDialog({required this.person});
  final Person? person;
  @override
  ConsumerState<_PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends ConsumerState<_PersonDialog> {
  late final _name = TextEditingController(text: widget.person?.name ?? '');
  late final _phone = TextEditingController(text: widget.person?.phone ?? '');
  late final _discount = TextEditingController(text: '${widget.person?.maxDiscountPct ?? 0}');
  final _pin = TextEditingController();
  late String _role = widget.person?.role ?? 'cashier';
  late bool _active = widget.person?.active ?? true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _discount.dispose();
    _pin.dispose();
    super.dispose();
  }

  void _save() {
    final db = ref.read(databaseProvider);
    final me = ref.read(sessionProvider);
    final people = People(db);
    final pin = _pin.text.trim();
    if (widget.person == null && pin.isEmpty) {
      setState(() => _error = 'Give the new person a PIN to sign in with');
      return;
    }
    if (pin.isNotEmpty) {
      final problem = weakPin(pin);
      if (problem != null) {
        setState(() => _error = problem);
        return;
      }
    }
    try {
      db.transaction(() {
        final id = people.save(
          id: widget.person?.id,
          name: _name.text,
          role: _role,
          maxDiscountPct: int.tryParse(_discount.text) ?? 0,
          active: _active,
          phone: _phone.text,
          byUserId: me.userId,
        );
        if (pin.isNotEmpty) people.setPin(id, pin, byUserId: me.userId);
      });
    } on ArgumentError catch (e) {
      setState(() => _error = '${e.message}');
      return;
    }
    if (widget.person?.id == me.userId) ref.read(sessionProvider.notifier).refresh();
    ref.read(dataVersionProvider.notifier).bump();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.person != null;
    return AlertDialog(
      title: Text(editing ? widget.person!.name : 'Add a person'),
      content: SizedBox(
        width: 620,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          FormRow(label: 'Name', child: FormText(controller: _name)),
          FormRow(
            label: 'Role',
            controlWidth: 420,
            child: Choice<String>(
              options: [for (final r in roles) (r, roleLabel(r))],
              value: _role,
              onChanged: (v) => setState(() => _role = v),
            ),
          ),
          FormRow(label: 'Largest discount they may give', help: 'Percent of the sale', controlWidth: 120, child: FormText(controller: _discount, digitsOnly: true)),
          FormRow(label: 'Phone', child: FormText(controller: _phone)),
          FormRow(
            label: editing ? 'New PIN' : 'PIN',
            help: editing ? 'Leave empty to keep the PIN. A new PIN also lifts a lock after wrong tries.' : '4 to 8 digits',
            controlWidth: 200,
            child: TextField(
              controller: _pin,
              obscureText: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
          if (editing) FormSwitch(label: 'Can sign in', help: 'Turn off for someone who has left; their history stays', value: _active, onChanged: (v) => setState(() => _active = v)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 15)),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// Which role may do what: a tick for each permission and role. The owner always has every permission.
class _RoleMatrix extends ConsumerWidget {
  const _RoleMatrix();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    const editable = ['admin', 'pharmacist', 'cashier'];
    final current = {for (final r in editable) r: permissionsOf(db, r)};
    void toggle(String role, String code, bool on) {
      final next = {...current[role]!};
      on ? next.add(code) : next.remove(code);
      People(db).setPermissions(role, next, byUserId: ref.read(sessionProvider).userId, now: ref.read(clockProvider)());
      ref.read(sessionProvider.notifier).refresh();
      ref.read(dataVersionProvider.notifier).bump();
    }

    final head = TextStyle(fontSize: 15, color: Palette.quiet, fontWeight: FontWeight.w500);
    return FormSection(
      title: 'What each role may do',
      note: 'Changes apply at once. Pages a person may not use are hidden from their menu.',
      children: [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(child: Text('', style: head)),
            SizedBox(width: 110, child: Text('Owner', textAlign: TextAlign.center, style: head)),
            SizedBox(width: 110, child: Text('Admin', textAlign: TextAlign.center, style: head)),
            SizedBox(width: 110, child: Text('Pharmacist', textAlign: TextAlign.center, style: head)),
            SizedBox(width: 110, child: Text('Cashier', textAlign: TextAlign.center, style: head)),
          ]),
        ),
        const Divider(),
        for (final p in Permission.values)
          SizedBox(
            height: 44,
            child: Row(children: [
              Expanded(child: Text(p.label, style: const TextStyle(fontSize: 15.5))),
              const SizedBox(width: 110, child: Checkbox(value: true, onChanged: null)),
              for (final r in editable)
                SizedBox(
                  width: 110,
                  child: Checkbox(value: current[r]!.contains(p.code), onChanged: (v) => toggle(r, p.code, v ?? false)),
                ),
            ]),
          ),
      ],
    );
  }
}

/// Lets the person signed in change their own PIN, after typing the one they have.
Future<void> showChangePin(BuildContext context, WidgetRef ref) =>
    showGlass<void>(context: context, builder: (_) => const _ChangePinDialog());

class _ChangePinDialog extends ConsumerStatefulWidget {
  const _ChangePinDialog();
  @override
  ConsumerState<_ChangePinDialog> createState() => _ChangePinDialogState();
}

class _ChangePinDialogState extends ConsumerState<_ChangePinDialog> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  void _save() {
    final db = ref.read(databaseProvider);
    final me = ref.read(sessionProvider);
    final people = People(db);
    final check = people.check(me.userId, _old.text, now: ref.read(clockProvider)());
    if (check is PinWrong || check is PinLocked) {
      setState(() => _error = check is PinLocked ? 'Too many wrong PINs. Try again in 5 minutes.' : 'That is not your current PIN');
      return;
    }
    if (_new.text != _again.text) {
      setState(() => _error = 'The two new PINs are not the same');
      return;
    }
    final problem = weakPin(_new.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    people.setPin(me.userId, _new.text, byUserId: me.userId);
    ref.read(dataVersionProvider.notifier).bump();
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your PIN is changed')));
  }

  Widget _field(TextEditingController c) => TextField(
        controller: c,
        obscureText: true,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Change my PIN'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FormRow(label: 'Current PIN', controlWidth: 180, child: _field(_old)),
            FormRow(label: 'New PIN', controlWidth: 180, child: _field(_new)),
            FormRow(label: 'New PIN again', controlWidth: 180, child: _field(_again)),
            if (_error != null) Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 15)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Change PIN')),
        ],
      );
}
