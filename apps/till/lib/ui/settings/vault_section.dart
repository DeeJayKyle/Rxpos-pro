import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device.dart';
import '../../data/audit.dart' show audit;
import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/glass.dart';

/// Settings > Cloud & Backups, for the owner: the records encrypted on this device (data/vault.dart), with what it
/// means said plainly before it is switched on.
class VaultSection extends ConsumerStatefulWidget {
  const VaultSection({super.key});
  @override
  ConsumerState<VaultSection> createState() => _VaultSectionState();
}

class _VaultSectionState extends ConsumerState<VaultSection> {
  bool _busy = false;
  String? _message;
  bool _ok = true;

  /// The backup password, typed twice. Null when closed.
  Future<String?> _askPassword({required String title, required String note, required String action}) {
    final a = TextEditingController(), b = TextEditingController();
    String? problem;
    return showGlass<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(note, style: const TextStyle(fontSize: 15.5)),
              const SizedBox(height: 14),
              TextField(key: const Key('backup-password'), controller: a, obscureText: true, autocorrect: false, enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Backup password (8 letters or more)', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(key: const Key('backup-password-again'), controller: b, obscureText: true, autocorrect: false, enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'The same again', border: OutlineInputBorder())),
              if (problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(problem!, style: TextStyle(color: Palette.bad, fontSize: 15))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              key: const Key('vault-confirm'),
              onPressed: () {
                if (a.text.length < 8) return set(() => problem = 'Use 8 letters or more');
                if (a.text != b.text) return set(() => problem = 'The two are not the same');
                Navigator.pop(c, a.text);
              },
              child: Text(action),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _run(Future<void> Function() step, String done, String what) async {
    setState(() => _busy = true);
    try {
      await step();
      final db = ref.read(databaseProvider);
      audit(db, userId: ref.read(sessionProvider).userId, action: 'settings', summary: what);
      ref.invalidate(backupsProvider);
      setState(() {
        _message = done;
        _ok = true;
      });
    } on Object catch (e) {
      // nothing is lost: a step that fails leaves the records as they were, or encrypted at the next start
      setState(() {
        _message = 'It could not be done: $e. The records are as they were.';
        _ok = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switchOn() async {
    final pass = await _askPassword(
      title: 'Encrypt the records on this $deviceWord',
      note: 'The records are locked with a key kept by ${!onAndroid ? 'Windows for this Windows account' : 'this device'}: '
          'a copy of the data folder cannot be read anywhere else.\n\n'
          'Backups made from now on are locked with this backup password, so they can still be restored on another $deviceWord. '
          'Write it down and keep it safe: without it a backup cannot be opened.\n\n'
          'If ${!onAndroid ? 'Windows is reinstalled or this account is removed' : 'the app\'s data is cleared'}, the records '
          'on this $deviceWord cannot be opened: restore a backup with its password (the cloud keeps the pharmacy too).',
      action: 'Encrypt the records',
    );
    if (pass == null || !mounted) return;
    final vault = ref.read(vaultProvider)!;
    await _run(() => vault.switchOn(ref.read(databaseProvider), pass), 'The records on this $deviceWord are encrypted.',
        'Encrypted the records on this $deviceWord');
  }

  Future<void> _switchOff() async {
    final yes = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop encrypting the records?'),
        content: Text('The records on this $deviceWord go back to a plain file that anyone with a copy of the data folder can read, '
            'and new backups are no longer locked. Backups made while it was on still need their password.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep them encrypted')),
          FilledButton(key: const Key('vault-off-confirm'), onPressed: () => Navigator.pop(c, true), child: const Text('Stop encrypting')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final vault = ref.read(vaultProvider)!;
    await _run(() => vault.switchOff(ref.read(databaseProvider)), 'The records on this $deviceWord are a plain file again.',
        'Stopped encrypting the records on this $deviceWord');
  }

  Future<void> _newPassword() async {
    final pass = await _askPassword(
        title: 'A new backup password',
        note: 'Backups made from now on are locked with the new password. Backups made before keep the old one.',
        action: 'Use it');
    if (pass == null || !mounted) return;
    await _run(() => ref.read(vaultProvider)!.changeBackupPassword(pass), 'Backups made from now on use the new password.',
        'Changed the backup password');
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(vaultProvider);
    if (vault == null || ref.watch(sessionProvider).role != 'owner') return const SizedBox.shrink();
    final on = vault.on;
    return FormSection(
      title: 'Records on this $deviceWord',
      note: 'Patients\' names, phone numbers, prescriptions and sales are kept on this $deviceWord. Encrypted, they can be read only '
          'by RxPos Pro here; backups are then locked with a backup password.',
      children: [
        FormRow(
          label: 'Now',
          child: Row(children: [
            Icon(on ? Icons.lock_outline : Icons.lock_open_outlined, size: 20, color: on ? Palette.good : Palette.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text(on ? 'Encrypted' : 'Not encrypted: a copy of the data folder can be read',
                  key: const Key('vault-state'), style: TextStyle(fontSize: 16, color: on ? Palette.good : Palette.ink)),
            ),
          ]),
        ),
        FormRow(
          label: '',
          child: Wrap(spacing: 10, runSpacing: 8, children: [
            if (!on)
              SizedBox(width: 240, child: TillButton(key: const Key('vault-on'), label: 'Encrypt the records', primary: true, onPressed: _busy ? null : _switchOn)),
            if (on) ...[
              TextButton(key: const Key('vault-password'), onPressed: _busy ? null : _newPassword, child: const Text('New backup password')),
              TextButton(key: const Key('vault-off'), onPressed: _busy ? null : _switchOff, child: const Text('Stop encrypting')),
            ],
          ]),
        ),
        if (_message != null)
          FormRow(label: '', child: Text(_message!, style: TextStyle(fontSize: 15.5, color: _ok ? Palette.good : Palette.bad))),
      ],
    );
  }
}
