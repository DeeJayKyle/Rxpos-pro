import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/pin.dart';
import '../../data/audit.dart';
import '../../data/people.dart';
import '../../state/app_state.dart';
import '../../sync/rxpos_accounts.dart' show rxposLinked;
import '../../sync/rxpos_link.dart' show RxposAccount;
import '../screen_size.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// Settings > Users & Roles: the pharmacy's name, staff and their PINs, and what each role may do.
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
      notify(context, 'Give both the pharmacy and the branch a name', problem: true);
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
    notify(context, 'Saved');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final people = People(db).all();
    final now = ref.watch(clockProvider)();
    // A computer that signs in with RxPOS takes its people from RxPOS: accounts are made there, not here.
    final rxpos = rxposLinked(db);
    final account = RxposAccount.read(db);
    return PageFrame(
      title: 'Users & Roles',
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
          note: rxpos
              ? 'Each person signs in with their own account, so every sale, refund and change shows who did it. Accounts are '
                  'made online: staff by the pharmacy\'s administrator (Users & Roles), administrators by the system owner. They come '
                  'here with the next sync. A PIN set here is only a quick way back in on this computer.'
              : 'Each person signs in with their own PIN, so every sale, refund and change shows who did it.',
          children: [
            for (final p in people)
              _PersonRow(
                person: p,
                locked: p.lockedUntil != null && p.lockedUntil!.isAfter(now),
                onTap: () => _editPerson(p),
                // As in RxPOS: never on your own row; an owner (an RxPOS administrator) is managed by the RxPOS provider.
                onDelete: p.id == ref.read(sessionProvider).userId || p.role == 'owner' ? null : () => _delete(p),
                managed: p.role == 'owner' && rxpos,
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: rxpos
                    ? OutlinedButton.icon(
                        onPressed: () => launchUrl(Uri.parse('${account.url.endsWith('/') ? account.url.substring(0, account.url.length - 1) : account.url}/${account.pharmacy}'),
                            mode: LaunchMode.externalApplication),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Add or change accounts online'))
                    : OutlinedButton.icon(onPressed: () => _editPerson(null), icon: const Icon(Icons.add), label: const Text('Add a person')),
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

  Future<void> _delete(Person p) async {
    final ok = await confirmDanger(context,
        title: 'Delete ${p.name}?',
        body: 'They will no longer be able to sign in on any device. Their past sales stay in the records.',
        action: 'Delete user');
    if (!ok || !mounted) return;
    try {
      People(ref.read(databaseProvider)).delete(p.id, byUserId: ref.read(sessionProvider).userId, now: ref.read(clockProvider)());
    } on ArgumentError catch (e) {
      notify(context, '${e.message}', problem: true);
      return;
    }
    ref.read(dataVersionProvider.notifier).bump();
    notify(context, 'User deleted');
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.locked, required this.onTap, this.onDelete, this.managed = false});
  final Person person;
  final bool locked;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  final bool managed;

  @override
  Widget build(BuildContext context) {
    final p = person;
    final pin = !p.hasPin ? 'No PIN yet' : (locked ? 'Locked after wrong PINs' : 'PIN set');
    return GestureDetector(
      excludeFromSemantics: true,
      // Right-click a row for the same choices as RxPOS: Edit, then Delete in red.
      onSecondaryTapUp: (d) async {
        final pick = await showMenu<String>(
          context: context,
          position: RelativeRect.fromLTRB(d.globalPosition.dx, d.globalPosition.dy, d.globalPosition.dx, d.globalPosition.dy),
          items: [
            const PopupMenuItem(value: 'edit', child: Text('Edit')),
            if (onDelete != null) PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Palette.bad))),
          ],
        );
        if (pick == 'edit') onTap();
        if (pick == 'delete') onDelete?.call();
      },
      child: Semantics(
      button: true,
      label: '${p.name}, ${roleLabel(p.role)}',
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: ByWidth(
            least: 680,
            narrow: () => Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: p.active ? Palette.ink : Palette.faint)),
                    const SizedBox(height: 2),
                    Text.rich(TextSpan(style: TextStyle(fontSize: 14.5, color: Palette.quiet), children: [
                      TextSpan(text: '${roleLabel(p.role)} · up to ${p.maxDiscountPct}% off · '),
                      TextSpan(text: p.active ? pin : 'Turned off', style: TextStyle(color: !p.active || !p.hasPin || locked ? Palette.bad : null)),
                    ])),
                  ]),
                ),
                Icon(Icons.chevron_right, color: Palette.quiet),
              ]),
            wide: () => Row(children: [
          SizedBox(
            width: 260,
            child: Text(p.name,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: p.active ? Palette.ink : Palette.faint)),
          ),
          SizedBox(width: 140, child: Text(roleLabel(p.role), style: const TextStyle(fontSize: 15.5))),
          SizedBox(width: 200, child: Text('Discount up to ${p.maxDiscountPct}%', style: TextStyle(fontSize: 15, color: Palette.quiet))),
          Expanded(
            child: Text(managed ? 'Managed by your provider' : (p.active ? pin : 'Turned off'),
                style: TextStyle(fontSize: 15, color: managed ? Palette.quiet : (!p.active || !p.hasPin || locked ? Palette.bad : Palette.quiet))),
          ),
          if (onDelete != null)
            IconButton(tooltip: 'Delete user', icon: Icon(Icons.delete_outline, color: Palette.bad), onPressed: onDelete),
          Icon(Icons.chevron_right, color: Palette.quiet),
        ])),
      ),
    ),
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

  /// An RxPOS account: its name, role and whether it may sign in are set in RxPOS and come down with the sync.
  bool get _fromRxpos {
    final id = widget.person?.id;
    return id != null && ref.read(databaseProvider).select('SELECT 1 FROM app_user WHERE id = ? AND rxpos_role IS NOT NULL', [id]).isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.person != null;
    final fromRxpos = _fromRxpos;
    return AlertDialog(
      title: Text(editing ? widget.person!.name : 'Add a person'),
      content: SizedBox(
        width: 620,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (fromRxpos)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('A pharmacy account: the name, role and sign-in are changed online (Users & Roles).',
                  style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
            ),
          FormRow(label: 'Name', child: IgnorePointer(ignoring: fromRxpos, child: Opacity(opacity: fromRxpos ? 0.6 : 1, child: FormText(controller: _name)))),
          if (!fromRxpos) FormRow(
            label: 'Role',
            controlWidth: 260,
            child: DropdownButtonFormField<String>(
              initialValue: _role,
              isDense: true,
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: [for (final r in allRoles(ref.read(databaseProvider))) DropdownMenuItem(value: r, child: Text(roleLabel(r)))],
              onChanged: (v) => setState(() => _role = v ?? _role),
            ),
          ),
          FormRow(label: 'Largest discount they may give', help: 'Percent of the sale', controlWidth: 120, child: FormText(controller: _discount, digitsOnly: true)),
          FormRow(label: 'Phone', child: FormText(controller: _phone)),
          FormRow(
            label: fromRxpos ? 'Quick PIN on this computer' : (editing ? 'New PIN' : 'PIN'),
            help: fromRxpos
                ? 'Optional: a quick way back in here, instead of the password'
                : (editing ? 'Leave empty to keep the PIN. A new PIN also lifts a lock after wrong tries.' : '4 to 8 digits'),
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
          if (editing && !fromRxpos) FormSwitch(label: 'Can sign in', help: 'Turn off for someone who has left; their history stays', value: _active, onChanged: (v) => setState(() => _active = v)),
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
    final editable = [for (final r in allRoles(db)) if (r != 'owner') r];
    final extra = {for (final r in extraRoles(db)) r.code};
    final current = {for (final r in editable) r: permissionsOf(db, r)};
    final me = ref.read(sessionProvider);
    void toggle(String role, String code, bool on) {
      final next = {...current[role]!};
      on ? next.add(code) : next.remove(code);
      People(db).setPermissions(role, next, byUserId: me.userId, now: ref.read(clockProvider)());
      ref.read(sessionProvider.notifier).refresh();
      ref.read(dataVersionProvider.notifier).bump();
    }

    Future<void> remove(String role) async {
      if (!await confirmDanger(context, title: 'Remove ${roleLabel(role)}?', body: 'Nobody can be given this role after it is removed.', action: 'Remove')) {
        return;
      }
      try {
        People(db).removeRole(role, byUserId: me.userId, now: ref.read(clockProvider)());
        ref.read(dataVersionProvider.notifier).bump();
      } on ArgumentError catch (e) {
        if (context.mounted) notify(context, '${e.message}');
      }
    }

    const w = 96.0;
    final head = TextStyle(fontSize: 14, color: Palette.quiet, fontWeight: FontWeight.w500);
    return FormSection(
      title: 'What each role may do',
      note: 'Changes apply at once. Pages a person may not use are hidden from their menu. Copy a role to make a new one, such as Senior cashier.',
      children: [
        // On a phone the grid of roles is wider than the screen: it scrolls sideways as one.
        Sideways(width: 240 + w * (1 + editable.length), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => showGlass<void>(context: context, builder: (_) => _CopyRoleDialog(roles: ['owner', ...editable])),
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Copy a role'),
                ),
              ),
            ),
            SizedBox(width: w, child: Text('Owner', textAlign: TextAlign.center, style: head)),
            for (final r in editable)
              SizedBox(
                width: w,
                child: extra.contains(r)
                    ? InkWell(
                        onTap: () => remove(r),
                        borderRadius: BorderRadius.circular(6),
                        child: Tooltip(
                          message: 'Remove this role',
                          child: Text(roleLabel(r), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: head),
                        ),
                      )
                    : Text(roleLabel(r), textAlign: TextAlign.center, style: head),
              ),
          ]),
        ),
        const Divider(),
        for (final p in Permission.values)
          SizedBox(
            height: 42,
            child: Row(children: [
              Expanded(child: Text(p.label, style: const TextStyle(fontSize: 15))),
              SizedBox(width: w, child: Checkbox(value: true, onChanged: null, semanticLabel: 'Owner: ${p.label}')),
              for (final r in editable)
                SizedBox(
                  width: w,
                  child: Checkbox(value: current[r]!.contains(p.code), onChanged: (v) => toggle(r, p.code, v ?? false), semanticLabel: '${roleLabel(r)}: ${p.label}'),
                ),
            ]),
          ),
        ])),
      ],
    );
  }
}

class _CopyRoleDialog extends ConsumerStatefulWidget {
  const _CopyRoleDialog({required this.roles});
  final List<String> roles;
  @override
  ConsumerState<_CopyRoleDialog> createState() => _CopyRoleDialogState();
}

class _CopyRoleDialogState extends ConsumerState<_CopyRoleDialog> {
  final _name = TextEditingController();
  late String _from = widget.roles.contains('cashier') ? 'cashier' : widget.roles.first;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    try {
      final code = People(ref.read(databaseProvider)).copyRole(_from, _name.text, byUserId: ref.read(sessionProvider).userId, now: ref.read(clockProvider)());
      ref.read(dataVersionProvider.notifier).bump();
      Navigator.pop(context);
      notify(context, '${roleLabel(code)} made. Tick or untick what it may do.');
    } on ArgumentError catch (e) {
      setState(() => _error = '${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Copy a role'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FormRow(
              label: 'Start from',
              controlWidth: 220,
              child: DropdownButtonFormField<String>(
                initialValue: _from,
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                items: [for (final r in widget.roles) DropdownMenuItem(value: r, child: Text(roleLabel(r)))],
                onChanged: (v) => setState(() => _from = v ?? _from),
              ),
            ),
            FormRow(label: 'Name of the new role', controlWidth: 220, child: FormText(controller: _name)),
            if (_error != null) Text(_error!, style: TextStyle(color: Palette.bad, fontSize: 15)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Make the role')),
        ],
      );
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
    notify(context, 'Your PIN is changed');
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
