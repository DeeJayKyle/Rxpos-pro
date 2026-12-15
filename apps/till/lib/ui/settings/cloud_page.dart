import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/docs.dart' show tillCodeOf;
import '../../data/export_all.dart';

import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/backup.dart';
import '../../sync/cloud.dart';
import '../../sync/rxpos_accounts.dart' show rxposLinked;
import '../../sync/rxpos_link.dart' show RxposAccount;
import '../shell.dart' show appVersion;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/glass.dart';
import 'rxpos_section.dart';
import 'vault_section.dart';
import '../../core/device.dart';

/// Writes every list into a new dated folder under Documents and opens the folder. Returns where it went.
final dataFolderOutputProvider = Provider<Future<String> Function(String folder, Map<String, String> files)>((ref) => (folder, files) async {
      final dir = Directory('${(await savedFolder('exports')).path}${Platform.pathSeparator}$folder')..createSync(recursive: true);
      for (final f in files.entries) {
        // A byte-order mark first, so Excel reads names with accents right.
        await File('${dir.path}${Platform.pathSeparator}${f.key}').writeAsString('\uFEFF${f.value}');
      }
      await openSavedFolder(dir);
      return dir.path;
    });

String whenText(DateTime? t) {
  if (t == null) return 'Never';
  // As dates read everywhere else in the app: "13 Dec 2026, 08:00".
  return DateFormat('d MMM yyyy, HH:mm').format(t);
}

String sizeText(int bytes) =>
    bytes < 1024 * 1024 ? '${(bytes / 1024).ceil()} KB' : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Settings > Cloud & Backups: connect this till to the pharmacy's cloud, and keep copies of its data.
class CloudPage extends ConsumerStatefulWidget {
  const CloudPage({super.key});
  @override
  ConsumerState<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends ConsumerState<CloudPage> {
  late CloudSetup setup;
  late final TextEditingController url;
  late final TextEditingController pharmacy;
  final token = TextEditingController();

  @override
  void initState() {
    super.initState();
    setup = CloudSetup.read(ref.read(databaseProvider));
    url = TextEditingController(text: setup.url);
    pharmacy = TextEditingController(text: setup.pharmacy);
  }
  bool dirty = false;
  bool busy = false;
  String? message;
  bool messageOk = true;

  @override
  void dispose() {
    url.dispose();
    pharmacy.dispose();
    token.dispose();
    super.dispose();
  }

  CloudSetup get _typed => CloudSetup(
        url: url.text.trim(),
        pharmacy: pharmacy.text.trim().toLowerCase(),
        token: token.text.trim().isEmpty ? setup.token : token.text.trim(),
      );

  Future<void> _save() async {
    final s = _typed;
    final empty = s.url.isEmpty && s.pharmacy.isEmpty;
    if (!empty && !safeAddress(s.url)) {
      notify(context, 'The cloud address must start with https://');
      return;
    }
    if (!empty && !RegExp(r'^[a-z0-9][a-z0-9-]{2,39}$').hasMatch(s.pharmacy)) {
      notify(context, 'The pharmacy id is 3 to 40 small letters, numbers and dashes, as the owner gave it');
      return;
    }
    if (!empty && s.token.length < 20) {
      notify(context, 'Paste the till\'s whole connection code');
      return;
    }
    final db = ref.read(databaseProvider);
    var note = 'Saved. Press Send now to check the connection.';
    if (!empty) {
      // A code made for another till would have the cloud refuse everything this till sends.
      setState(() => busy = true);
      try {
        final till = await tillOfToken(s, ref.read(cloudTransportProvider));
        final mine = tillCodeOf(db);
        if (till != mine) {
          if (mounted) {
            setState(() => busy = false);
            notify(context, 'That code is for till $till, but this $deviceWord is till $mine. Ask the owner for till $mine\'s code.', problem: true);
          }
          return;
        }
        note = 'Connected as till $till.';
      } on CloudOffline catch (e) {
        note = 'Saved, but the cloud could not be reached to check it: ${e.message}';
      }
      if (!mounted) return;
      setState(() => busy = false);
    }
    db.transaction(() {
      (empty ? const CloudSetup() : s).save(db);
      db.setSetting('cloud.last_error', null);
    });
    ref.read(dataVersionProvider.notifier).bump();
    setState(() {
      setup = empty ? const CloudSetup() : s;
      token.clear();
      dirty = false;
    });
    notify(context, empty ? 'This till is no longer connected' : note);
  }

  Future<void> _sendNow() async {
    setState(() => busy = true);
    final r = await ref.read(syncProvider.notifier).tick();
    if (!mounted) return;
    setState(() {
      busy = false;
      if (r == null) {
        message = 'Already sending. Try again in a moment.';
        messageOk = true;
      } else if (r.ok) {
        message = 'Connected. Sent ${r.sent}, received ${r.received}.';
        messageOk = true;
      } else {
        message = r.error;
        messageOk = false;
      }
    });
  }

  Future<void> _backupNow() async {
    setState(() => busy = true);
    final text = await ref.read(syncProvider.notifier).backupNow();
    if (!mounted) return;
    setState(() {
      busy = false;
      message = text;
      messageOk = !text.contains('failed') && !text.contains('could not');
    });
  }

  List<CloudBackup>? inCloud;

  Future<void> _listCloud() async {
    final backups = ref.read(backupsProvider);
    if (backups == null) return;
    setState(() => busy = true);
    try {
      final list = await backups.inCloud(ref.read(backupTransportProvider));
      if (mounted) setState(() => inCloud = list);
    } on CloudOffline catch (e) {
      if (mounted) {
        setState(() {
          message = e.message;
          messageOk = false;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _fromCloud(CloudBackup c) async {
    final backups = ref.read(backupsProvider);
    if (backups == null) return;
    final mine = tillCodeOf(ref.read(databaseProvider));
    if (c.till != mine) {
      final yes = await showGlass<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Make this $deviceWord till ${c.till}?'),
          content: Text('This is till ${c.till}\'s backup. This $deviceWord is till $mine now; after the restore it becomes till ${c.till}, '
              'as when a till\'s PC is replaced. Use it only when till ${c.till}\'s own PC is no longer used.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text('Use till ${c.till}\'s backup')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => busy = true);
    try {
      final f = await backups.download(c, ref.read(backupTransportProvider));
      if (!mounted) return;
      setState(() => busy = false);
      await _restore(BackupFile(f, c.uploaded, c.size));
    } on CloudOffline catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          message = e.message;
          messageOk = false;
        });
      }
    }
  }

  Future<void> _restore(BackupFile b) async {
    final path = ref.read(databasePathProvider);
    final backups = ref.read(backupsProvider);
    if (path == null || backups == null) return;
    final yes = await showGlass<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Go back to this backup?'),
        content: Text(
            'Everything saved on this till after ${whenText(b.at)} will be replaced by the backup when RxPos Pro next opens. '
            'Today\'s database is kept beside it, so this can be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep today\'s data')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Use this backup')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    String? typed;
    while (true) {
      try {
        backups.stageRestore(b.file, path, typed: typed);
        setState(() {
          message = 'Ready. Close RxPos Pro and open it again to finish going back to ${whenText(b.at)}.';
          messageOk = true;
        });
      } on RestoreRefused catch (e) {
        // a backup locked with a backup password this till does not keep (made on another computer, or before a change)
        if (e.needsPassword && mounted) {
          typed = await _backupPassword(e.message);
          if (typed != null) continue;
        }
        setState(() {
          message = e.message;
          messageOk = false;
        });
      }
      return;
    }
  }

  Future<String?> _backupPassword(String why) {
    final c = TextEditingController();
    return showGlass<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('The backup\'s password'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(why, style: const TextStyle(fontSize: 15.5)),
            const SizedBox(height: 12),
            TextField(
              key: const Key('restore-password'),
              controller: c,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Backup password', border: OutlineInputBorder()),
              onSubmitted: (t) => Navigator.pop(d, t),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(key: const Key('restore-password-ok'), onPressed: () => Navigator.pop(d, c.text), child: const Text('Open the backup')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(syncStatusProvider);
    final db = ref.watch(databaseProvider);
    final backups = ref.watch(backupsProvider);
    final local = backups?.local() ?? const <BackupFile>[];
    DateTime? at(String key) {
      final v = db.setting(key);
      return v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    }

    final backupError = db.setting('backup.last_error') as String?;
    final canRestore = ref.watch(databasePathProvider) != null;
    if (rxposLinked(db)) return _online(db, st, backups, local, at, backupError, canRestore);
    return PageFrame(
      title: 'Cloud & Backups',
      trailing: SizedBox(width: 160, child: TillButton(label: dirty ? 'Save changes' : 'Saved', primary: dirty, onPressed: dirty ? _save : null)),
      child: ListView(children: [
        FormSection(
          title: 'The pharmacy\'s cloud',
          note: 'Sales are always saved on this $deviceWord first. When connected, this till sends them to the cloud every half minute and '
              'receives medicines, prices, customers and staff changed on the other tills.',
          children: [
            FormRow(
              label: 'Cloud address',
              help: 'Starts with https:// (or http://127.0.0.1 for a copy on this $deviceWord)',
              child: FormText(controller: url, hint: 'https://rxpos-pro.example.workers.dev', onChanged: (_) => setState(() => dirty = true)),
            ),
            FormRow(
              label: 'Pharmacy id',
              help: 'As the owner set it up, like kampala-road',
              child: FormText(controller: pharmacy, hint: 'kampala-road', onChanged: (_) => setState(() => dirty = true)),
            ),
            FormRow(
              label: 'Connection code',
              help: setup.token.isEmpty
                  ? 'Shown once when the owner adds this till in the cloud'
                  : 'A code is saved. Paste a new one only to replace it.',
              child: TextField(
                controller: token,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (_) => setState(() => dirty = true),
                decoration: InputDecoration(
                  hintText: setup.token.isEmpty ? 'Paste the code' : '••••••••••••',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
            FormRow(
              label: 'Now',
              child: Text(
                !st.connected
                    ? 'Not connected'
                    : st.error != null
                        ? 'Offline: ${st.error}. ${st.waiting} waiting.'
                        : '${st.waiting} waiting · last sent ${whenText(st.lastSync)}',
                style: TextStyle(fontSize: 16, color: st.connected && st.error != null ? Palette.bad : Palette.ink),
              ),
            ),
          ],
        ),
        const RxposSection(),
        FormSection(
          title: 'Backups',
          note: 'A full copy of this till\'s data is made on this $deviceWord every day, and the newest ${Backups.keep} are kept. '
              'When connected, each copy also goes to the cloud.',
          children: [
            FormRow(label: 'Last backup on this $deviceWord', child: Text(whenText(at('backup.last_local')), style: const TextStyle(fontSize: 16))),
            FormRow(label: 'Last backup in the cloud', child: Text(whenText(at('backup.last_cloud')), style: const TextStyle(fontSize: 16))),
            if (backupError != null)
              FormRow(label: 'Problem', child: Text(backupError, style: TextStyle(fontSize: 16, color: Palette.bad))),
            FormRow(
              label: 'Folder',
              child: Text(backups?.folder.path ?? 'Not set on this $deviceWord', style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ),
            for (final b in local.take(5))
              FormRow(
                label: whenText(b.at),
                child: Row(children: [
                  Text(sizeText(b.size), style: TextStyle(fontSize: 15, color: Palette.quiet)),
                  const Spacer(),
                  if (canRestore) TextButton(onPressed: busy ? null : () => _restore(b), child: const Text('Go back to this')),
                ]),
              ),
            if (st.connected && canRestore)
              FormRow(
                label: 'In the cloud',
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: inCloud == null
                      ? TextButton(onPressed: busy ? null : _listCloud, child: const Text('Show the backups in the cloud'))
                      : Text(inCloud!.isEmpty ? 'None yet' : 'The newest ${inCloud!.length < 5 ? inCloud!.length : 5}, from every till',
                          style: TextStyle(fontSize: 15, color: Palette.quiet)),
                ),
              ),
            for (final c in (inCloud ?? const <CloudBackup>[]).take(5))
              FormRow(
                label: 'Till ${c.till} · ${whenText(c.uploaded)}',
                child: Row(children: [
                  Text(sizeText(c.size), style: TextStyle(fontSize: 15, color: Palette.quiet)),
                  const Spacer(),
                  TextButton(onPressed: busy ? null : () => _fromCloud(c), child: const Text('Bring it here')),
                ]),
              ),
          ],
        ),
        const VaultSection(),
        FormSection(
          title: 'Your data as spreadsheets',
          note: 'Every list (medicines, batches, clients, suppliers, sales and their lines, payments, returns, deliveries, stock '
              'movements, expenses, prescriptions, shifts, staff and the audit log) saved as its own CSV file in one folder, '
              'to open in Excel or give to an accountant. PINs are never included.',
          children: [
            FormRow(
              label: 'Save every list',
              child: Align(
                alignment: Alignment.centerLeft,
                child: BusyButton(
                  icon: Icons.folder_zip_outlined,
                  label: 'Save as spreadsheets',
                  busyLabel: 'Saving…',
                  onPressed: () async {
                    final files = allLists(ref.read(databaseProvider));
                    final stamp = DateFormat('yyyy-MM-dd HHmm').format(ref.read(clockProvider)());
                    final path = await ref.read(dataFolderOutputProvider)('All lists $stamp', files);
                    if (context.mounted) notify(context, '${files.length} spreadsheets saved in $path');
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(children: [
          SizedBox(
            width: 200,
            child: TillButton(label: 'Send now', onPressed: busy || dirty || !st.connected ? null : _sendNow),
          ),
          const SizedBox(width: 12),
          SizedBox(width: 200, child: TillButton(label: 'Back up now', onPressed: busy || backups == null ? null : _backupNow)),
          const SizedBox(width: 16),
          if (busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          if (!busy && message != null)
            Expanded(child: Text(message!, style: TextStyle(fontSize: 15.5, color: messageOk ? Palette.good : Palette.bad))),
        ]),
      ]),
    );
  }
  // ------------------------------------------------------------ RxPOS: Settings > Online & data

  Map<String, Object?>? _config;
  String? _configError;
  bool _askedConfig = false;

  /// What the RxPOS cloud says about Mobile Money and SMS for this pharmacy, as RxPOS's own card reads it (`/api/config`).
  Future<void> _readConfig() async {
    if (!mounted) return;
    _askedConfig = true;
    final a = RxposAccount.read(ref.read(databaseProvider));
    final transport = ref.read(cloudTransportProvider);
    try {
      final r = await transport.send('GET', a.endpoint('/api/config'), headers: {'authorization': 'Bearer ${a.token}'});
      if (!mounted) return;
      setState(() => r.ok ? _config = r.json : _configError = r.json['error'] as String? ?? 'The cloud did not answer (${r.status})');
    } on CloudOffline catch (e) {
      if (mounted) setState(() => _configError = e.message);
    }
  }

  Widget _online(AppDatabase db, SyncStatus st, Backups? backups, List<BackupFile> local, DateTime? Function(String) at, String? backupError,
      bool canRestore) {
    if (!_askedConfig) {
      _askedConfig = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _readConfig();
      });
    }
    final a = RxposAccount.read(db);
    final me = ref.watch(sessionProvider);
    final state = st.running ? 'syncing' : st.error != null ? 'error' : st.lastSync == null ? 'waiting' : 'ok';
    Widget line(String label, String value, {Color? color, bool bold = false}) => FormRow(
        label: label,
        child: Text(value, style: TextStyle(fontSize: 16, color: color ?? Palette.ink, fontWeight: bold ? FontWeight.w600 : FontWeight.w400)));
    Widget status(bool? on, String name, String? env) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(on == true ? Icons.check_circle : Icons.remove_circle_outline, size: 20, color: on == true ? Palette.good : Palette.quiet),
            const SizedBox(width: 10),
            Text(on == true ? '$name connected${env == null || env.isEmpty ? '' : ' ($env)'}' : '$name – not set up', style: const TextStyle(fontSize: 16)),
          ]),
        );
    final cfg = _config;
    return PageFrame(
      title: 'Online & data',
      child: ListView(children: [
        FormSection(
          title: 'Online sync',
          note: 'RxPos Pro works offline on this computer and syncs automatically: your changes go up within seconds, and other '
              'devices\' changes come down every few seconds while the app is open.',
          children: [
            line('Pharmacy', a.name.isEmpty ? me.pharmacy : a.name, bold: true),
            line('Signed in as', '${db.select('SELECT email FROM app_user WHERE id = ?', [me.userId]).firstOrNull?['email'] ?? a.email} · Windows'),
            line('Status', state, bold: true, color: state == 'error' ? Palette.bad : state == 'ok' ? Palette.good : null),
            if (st.lastSync != null) line('Last sync', whenText(st.lastSync)),
            if (st.error != null) line('Problem', st.error!, color: Palette.bad),
            FormRow(
              label: '',
              child: Row(children: [
                SizedBox(width: 200, child: TillButton(label: 'Sync now', primary: true, onPressed: busy ? null : _sendNow)),
                const SizedBox(width: 16),
                if (busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                if (!busy && message != null)
                  Expanded(child: Text(message!, style: TextStyle(fontSize: 15.5, color: messageOk ? Palette.good : Palette.bad))),
              ]),
            ),
          ],
        ),
        FormSection(
          title: 'Mobile Money & SMS',
          note: 'Merchant keys are added by your provider. Until then, the till can still record Mobile Money payments with '
              'the transaction ID, and reminders go out by WhatsApp.',
          children: [
            if (_configError != null)
              Text(_configError!, style: TextStyle(fontSize: 16, color: Palette.bad))
            else if (cfg == null)
              Text('Checking…', style: TextStyle(fontSize: 16, color: Palette.quiet))
            else ...[
              status(cfg['mtn'] as bool?, 'MTN MoMo', cfg['mtnEnv'] as String?),
              status(cfg['airtel'] as bool?, 'Airtel Money', cfg['airtelEnv'] as String?),
              status(cfg['sms'] as bool?, 'SMS (Africa\u2019s Talking)', null),
            ],
          ],
        ),
        FormSection(
          title: 'App version',
          children: [line('This computer runs', 'RxPos Pro $appVersion', bold: true)],
        ),
        FormSection(
          title: 'Backup',
          note: 'All data is kept on this computer and in the cloud. RxPos Pro also keeps a copy on this computer every day, '
              'and you can make one now to keep on a USB stick or Google Drive.',
          children: [
            line('Last backup', whenText(at('backup.last_local'))),
            if (backupError != null) line('Problem', backupError, color: Palette.bad),
            line('Folder', backups?.folder.path ?? 'Not set on this computer', color: Palette.quiet),
            for (final b in local.take(5))
              FormRow(
                label: whenText(b.at),
                child: Row(children: [
                  Text(sizeText(b.size), style: TextStyle(fontSize: 15, color: Palette.quiet)),
                  const Spacer(),
                  if (canRestore) TextButton(onPressed: busy ? null : () => _restore(b), child: const Text('Go back to this')),
                ]),
              ),
            FormRow(
              label: '',
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: 240, child: TillButton(label: 'Download a backup', primary: true, onPressed: busy || backups == null ? null : _backupNow)),
              ),
            ),
          ],
        ),
        const VaultSection(),
        FormSection(
          title: 'Your data, as spreadsheets',
          note: 'Every list (medicines, batches, clients, suppliers, sales and their lines, payments, returns, deliveries, stock '
              'movements, expenses, prescriptions, shifts, staff and the audit log) as its own CSV file, to open in Excel or give '
              'to an accountant. Passwords and PINs are never included.',
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: BusyButton(
                icon: Icons.folder_zip_outlined,
                label: 'Save as spreadsheets',
                busyLabel: 'Saving…',
                onPressed: () async {
                  final files = allLists(ref.read(databaseProvider));
                  final stamp = DateFormat('yyyy-MM-dd HHmm').format(ref.read(clockProvider)());
                  final path = await ref.read(dataFolderOutputProvider)('All lists $stamp', files);
                  if (mounted) notify(context, '${files.length} spreadsheets saved in $path');
                },
              ),
            ),
          ],
        ),
      ]),
    );
  }
}
