import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/docs.dart' show tillCodeOf;
import '../../data/export_all.dart';

import '../../state/app_state.dart';
import '../../state/sync_state.dart';
import '../../sync/backup.dart';
import '../../sync/cloud.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/forms.dart';
import '../widgets/page_frame.dart';
import '../widgets/glass.dart';
import 'rxpos_section.dart';

/// Writes every list into a new dated folder under Documents and opens the folder. Returns where it went.
final dataFolderOutputProvider = Provider<Future<String> Function(String folder, Map<String, String> files)>((ref) => (folder, files) async {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}RxPos Pro exports${Platform.pathSeparator}$folder')..createSync(recursive: true);
      for (final f in files.entries) {
        // A byte-order mark first, so Excel reads names with accents right.
        await File('${dir.path}${Platform.pathSeparator}${f.key}').writeAsString('\uFEFF${f.value}');
      }
      await launchUrl(Uri.directory(dir.path));
      return dir.path;
    });

String whenText(DateTime? t) {
  if (t == null) return 'Never';
  // As dates read everywhere else in the app: "13 Dec 2026, 08:00".
  return DateFormat('d MMM yyyy, HH:mm').format(t);
}

String sizeText(int bytes) =>
    bytes < 1024 * 1024 ? '${(bytes / 1024).ceil()} KB' : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Settings > Cloud and backups: connect this till to the pharmacy's cloud, and keep copies of its data.
class CloudPage extends ConsumerStatefulWidget {
  const CloudPage({super.key});
  @override
  ConsumerState<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends ConsumerState<CloudPage> {
  late CloudSetup setup = CloudSetup.read(ref.read(databaseProvider));
  late final url = TextEditingController(text: setup.url);
  late final pharmacy = TextEditingController(text: setup.pharmacy);
  final token = TextEditingController();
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
            notify(context, 'That code is for till $till, but this PC is till $mine. Ask the owner for till $mine\'s code.', problem: true);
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
          title: Text('Make this PC till ${c.till}?'),
          content: Text('This is till ${c.till}\'s backup. This PC is till $mine now; after the restore it becomes till ${c.till}, '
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
    try {
      backups.stageRestore(b.file, path);
      setState(() {
        message = 'Ready. Close RxPos Pro and open it again to finish going back to ${whenText(b.at)}.';
        messageOk = true;
      });
    } on RestoreRefused catch (e) {
      setState(() {
        message = e.message;
        messageOk = false;
      });
    }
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
    return PageFrame(
      title: 'Cloud and backups',
      trailing: SizedBox(width: 160, child: TillButton(label: dirty ? 'Save changes' : 'Saved', primary: dirty, onPressed: dirty ? _save : null)),
      child: ListView(children: [
        FormSection(
          title: 'The pharmacy\'s cloud',
          note: 'Sales are always saved on this PC first. When connected, this till sends them to the cloud every half minute and '
              'receives medicines, prices, customers and staff changed on the other tills.',
          children: [
            FormRow(
              label: 'Cloud address',
              help: 'Starts with https:// (or http://127.0.0.1 for a copy on this PC)',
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
          note: 'A full copy of this till\'s data is made on this PC every day, and the newest ${Backups.keep} are kept. '
              'When connected, each copy also goes to the cloud.',
          children: [
            FormRow(label: 'Last backup on this PC', child: Text(whenText(at('backup.last_local')), style: const TextStyle(fontSize: 16))),
            FormRow(label: 'Last backup in the cloud', child: Text(whenText(at('backup.last_cloud')), style: const TextStyle(fontSize: 16))),
            if (backupError != null)
              FormRow(label: 'Problem', child: Text(backupError, style: TextStyle(fontSize: 16, color: Palette.bad))),
            FormRow(
              label: 'Folder',
              child: Text(backups?.folder.path ?? 'Not set on this PC', style: TextStyle(fontSize: 15, color: Palette.quiet)),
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
}
