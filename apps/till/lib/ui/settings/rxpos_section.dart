import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/cloud.dart';
import '../../data/database.dart' show AppDatabase;
import '../../data/rxpos_records.dart';
import '../../sync/rxpos_link.dart';
import '../reports/rxpos_pages.dart' show showRxposEverything;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/glass.dart';
import 'cloud_page.dart' show whenText;

/// Settings > Cloud & Backups: the link to the RxPOS cloud, so this till and the RxPOS apps (Windows, Android, web)
/// work on one pharmacy. Signs in with an RxPOS administrator's account; the password is used once and not kept.
class RxposSection extends ConsumerStatefulWidget {
  const RxposSection({super.key});
  @override
  ConsumerState<RxposSection> createState() => _RxposSectionState();
}

class _RxposSectionState extends ConsumerState<RxposSection> {
  // The RxPOS apps' own cloud address (their DEFAULT_CLOUD), so linking a real pharmacy needs only its sign-in.
  final _url = TextEditingController(text: rxposLiveAddress);
  final _code = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _branch = TextEditingController(text: 'main');
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    for (final c in [_url, _code, _email, _password, _branch]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _link() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final account = await rxposSignIn(ref.read(cloudTransportProvider),
          url: _url.text.trim(), pharmacy: _code.text.trim(), email: _email.text.trim(), password: _password.text,
          branch: _branch.text.trim().isEmpty ? 'main' : _branch.text.trim());
      final db = ref.read(databaseProvider);
      account.save(db);
      _password.clear();
      final r = await ref.read(rxposSyncProvider).run(now: ref.read(clockProvider));
      ref.read(dataVersionProvider.notifier).bump();
      if (!mounted) return;
      notify(context, r.ok ? 'Linked to ${account.name}. Sent ${r.sent}, received ${r.received}.' : 'Linked. ${r.error}',
          problem: !r.ok);
    } on CloudOffline catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlink() async {
    final yes = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Stop sharing with the other tills?'),
        content: const Text('What was sent stays in the cloud and what came from it stays here. Nothing more goes either way '
            'until the till is linked again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep the link')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Stop sharing')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    RxposAccount.forget(ref.read(databaseProvider));
    ref.read(dataVersionProvider.notifier).bump();
    setState(() {});
  }

  Widget _box(TextEditingController c, String hint, {bool secret = false}) => TextField(
        controller: c,
        obscureText: secret,
        enableSuggestions: !secret,
        autocorrect: false,
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  /// Everything the cloud sent, kept here: how much, and the button that shows it.
  Widget _fromRxpos(AppDatabase db) {
    final records = RxposRecords(db);
    final kinds = records.kinds().where((k) => k.count > 0).length;
    return FormRow(
      label: 'From the cloud',
      help: 'Every record the other tills and devices made, kept here',
      child: Row(children: [
        Text('${records.total} records of $kinds kinds', style: const TextStyle(fontSize: 16)),
        const SizedBox(width: 14),
        OutlinedButton(key: const Key('rxpos-everything'), onPressed: () => showRxposEverything(context), child: const Text('See everything')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    ref.watch(syncProvider);
    final db = ref.watch(databaseProvider);
    final account = RxposAccount.read(db);
    final link = ref.watch(rxposSyncProvider);
    final refused = (db.setting('rxpos.refused') as List<Object?>? ?? const []).length;
    const note = 'Every till and device of the pharmacy (Windows, Android and the web) on one pharmacy, through the pharmacy\'s cloud. '
        'Medicines, prices, batches, stock, sales, returns, clients, suppliers, client payments, expenses, loyalty points, '
        'vouchers, held sales (their slips) and the team chat go both ways, so stock and money agree on every till. '
        'Staff keep their own sign-ins.';
    if (!account.ready) {
      return FormSection(title: 'Share with the other tills', note: note, children: [
        if (RxposRecords(db).total > 0) _fromRxpos(db),
        FormRow(label: 'Cloud address', help: 'As the other tills use it', child: _box(_url, 'https://…')),
        FormRow(label: 'Pharmacy code', help: 'The pharmacy\'s code online', child: _box(_code, 'citycare-ntinda')),
        FormRow(label: 'Administrator\'s email', child: _box(_email, 'name@pharmacy.ug')),
        FormRow(label: 'Password', help: 'Used once to link; not kept', child: _box(_password, '', secret: true)),
        FormRow(label: 'Branch', help: 'Leave as main for a one-branch pharmacy', child: _box(_branch, 'main')),
        FormRow(
          label: '',
          child: Row(children: [
            FilledButton(onPressed: _busy ? null : _link, child: Text(_busy ? 'Linking…' : 'Link to the cloud')),
            const SizedBox(width: 14),
            if (_problem != null) Expanded(child: Text(_problem!, style: TextStyle(fontSize: 15, color: Palette.bad))),
          ]),
        ),
      ]);
    }
    final error = link.lastError;
    return FormSection(title: 'Shared with the other tills', note: note, children: [
      FormRow(label: 'Pharmacy', child: Text('${account.name} (${account.pharmacy}), branch ${account.branch}', style: const TextStyle(fontSize: 16))),
      FormRow(label: 'Signed in as', child: Text(account.email, style: const TextStyle(fontSize: 16))),
      FormRow(
        label: 'Now',
        child: Text(error != null ? 'Offline: $error. ${link.waiting} waiting.' : '${link.waiting} waiting · last shared ${whenText(link.lastSync)}',
            style: TextStyle(fontSize: 16, color: error != null ? Palette.bad : Palette.ink)),
      ),
      if (refused > 0)
        FormRow(
          label: 'Refused by the cloud',
          child: Text('$refused change${refused == 1 ? '' : 's'} the cloud did not take (kept here; the rest went up)',
              style: TextStyle(fontSize: 15, color: Palette.bad)),
        ),
      _fromRxpos(db),
      FormRow(label: '', child: Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _unlink, child: const Text('Stop sharing')))),
    ]);
  }
}
