import 'dart:io';

import '../data/database.dart';
import '../data/vault.dart';
import 'cloud.dart';

class BackupFile {
  const BackupFile(this.file, this.at, this.size);
  final File file;
  final DateTime at;
  final int size;
  String get name => file.uri.pathSegments.last;
}

/// A backup kept in the cloud, from this till or another till of the pharmacy.
class CloudBackup {
  const CloudBackup(this.till, this.name, this.size, this.uploaded);
  final String till;
  final String name; // like 2026-12-14T10-30-00Z.sqlite.gz
  final int size;
  final DateTime uploaded;
}

class RestoreRefused implements Exception {
  RestoreRefused(this.message, {this.needsPassword = false});
  final String message;
  final bool needsPassword; // a backup locked with a backup password this till does not know: ask for it
  @override
  String toString() => message;
}

/// Copies of the till's database: made on this PC every day (the newest 14 kept), and sent to the cloud when connected.
/// A copy is made with VACUUM INTO, so it is complete and consistent even while the till is selling.
/// While the records are encrypted (vault.dart) each copy is locked with the backup password, so it can still be
/// restored on another computer; a restore opens it with the password and encrypts it with this device's key.
class Backups {
  Backups(this.db, this.folder, {this.vault});
  final AppDatabase db;
  final Directory folder;
  final Vault? vault; // the records' encryption on this device; null in tests
  String? get deviceKey => vault?.deviceKey; // null: not encrypted
  String? get password => vault?.backupPassword; // what backups are locked with while they are
  static const keep = 14;

  static String stamp(DateTime t) =>
      '${t.year}-${_two(t.month)}-${_two(t.day)}T${_two(t.hour)}-${_two(t.minute)}-${_two(t.second)}';
  static String _two(int n) => n.toString().padLeft(2, '0');

  List<BackupFile> local() {
    if (!folder.existsSync()) return const [];
    final out = <BackupFile>[];
    for (final f in folder.listSync().whereType<File>()) {
      final m = RegExp(r'^rxpos-pro-(\d{4})-(\d\d)-(\d\d)T(\d\d)-(\d\d)-(\d\d)\.sqlite\.gz$').firstMatch(f.uri.pathSegments.last);
      if (m == null) continue;
      final g = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
      out.add(BackupFile(f, DateTime(g[0], g[1], g[2], g[3], g[4], g[5]), f.lengthSync()));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  /// Makes a compressed copy now and keeps the newest [keep].
  BackupFile make({DateTime? now}) {
    final t = now ?? DateTime.now();
    folder.createSync(recursive: true);
    final name = 'rxpos-pro-${stamp(t)}.sqlite.gz';
    final raw = File('${folder.path}${Platform.pathSeparator}$name.tmp');
    if (raw.existsSync()) raw.deleteSync();
    db.execute('VACUUM INTO ?', [raw.path]);
    // the copy comes out with the device's key: locked with the backup password instead, for another computer
    if (deviceKey != null && password != null) rekeyFile(raw.path, from: deviceKey, to: password);
    final out = File('${folder.path}${Platform.pathSeparator}$name');
    out.writeAsBytesSync(gzip.encode(raw.readAsBytesSync()), flush: true);
    raw.deleteSync();
    for (final old in local().skip(keep)) {
      old.file.deleteSync();
    }
    db.setSetting('backup.last_local', t.millisecondsSinceEpoch);
    return BackupFile(out, t, out.lengthSync());
  }

  /// A copy is due when none was made today.
  bool dueToday(DateTime now) {
    final v = db.setting('backup.last_local');
    if (v is! int) return true;
    final last = DateTime.fromMillisecondsSinceEpoch(v);
    return last.year != now.year || last.month != now.month || last.day != now.day;
  }

  /// Sends [b] to the cloud. Returns the key the cloud keeps it under.
  Future<String> upload(BackupFile b, CloudTransport transport) async {
    final setup = CloudSetup.read(db);
    if (!setup.ready) throw CloudOffline('This till is not connected to the cloud yet');
    final reply = await transport.send('PUT', setup.endpoint('/backups'),
        headers: {'authorization': 'Bearer ${setup.token}', 'content-type': 'application/gzip', 'x-schema-version': '${db.userVersion}'},
        body: b.file.readAsBytesSync());
    if (!reply.ok) throw CloudOffline(reply.error);
    db.setSetting('backup.last_cloud', DateTime.now().millisecondsSinceEpoch);
    return reply.json['key']! as String;
  }

  /// The backups the cloud keeps for this pharmacy, newest first: this till's and the other tills'.
  Future<List<CloudBackup>> inCloud(CloudTransport transport) async {
    final setup = CloudSetup.read(db);
    if (!setup.ready) throw CloudOffline('This till is not connected to the cloud yet');
    final reply = await transport.send('GET', setup.endpoint('/backups'), headers: {'authorization': 'Bearer ${setup.token}'});
    if (!reply.ok) throw CloudOffline(reply.error);
    final out = <CloudBackup>[];
    for (final o in (reply.json['backups'] as List<Object?>? ?? const [])) {
      if (o is! Map<String, Object?>) continue;
      final parts = (o['key'] as String? ?? '').split('/');
      final at = DateTime.tryParse(o['uploaded'] as String? ?? '');
      if (parts.length != 2 || at == null) continue;
      out.add(CloudBackup(parts[0], parts[1], (o['size'] as int?) ?? 0, at.toLocal()));
    }
    return out;
  }

  /// Fetches [b] from the cloud into a "from the cloud" folder beside this PC's own backups, ready to [stageRestore].
  Future<File> download(CloudBackup b, CloudTransport transport) async {
    final setup = CloudSetup.read(db);
    if (!setup.ready) throw CloudOffline('This till is not connected to the cloud yet');
    final reply = await transport.send('GET', setup.endpoint('/backups/${b.till}/${b.name}'),
        headers: {'authorization': 'Bearer ${setup.token}'});
    if (!reply.ok) throw CloudOffline(reply.error);
    final dir = Directory('${folder.path}${Platform.pathSeparator}from the cloud')..createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}${b.till}-${b.name}')..writeAsBytesSync(reply.body, flush: true);
  }

  /// Checks a backup and puts it beside the database, to replace it the next time the app starts.
  /// The database in use is kept as it is, next to it, before the swap. A backup locked with a backup password is
  /// opened with [typed], else with the password and key this till keeps; it is staged with this device's key.
  void stageRestore(File gz, String dbPath, {String? typed}) {
    final List<int> bytes;
    try {
      bytes = gzip.decode(gz.readAsBytesSync());
    } on FormatException {
      throw RestoreRefused('That file is not an RxPos Pro backup');
    }
    final staged = File('$dbPath.restore');
    staged.writeAsBytesSync(bytes, flush: true);
    try {
      String? key;
      if (isEncryptedFile(staged.path)) {
        key = [typed, password, deviceKey].whereType<String>().where((k) => keyOpens(staged.path, k)).firstOrNull;
        if (key == null) {
          throw RestoreRefused(
              typed == null ? 'That backup is locked with a backup password. Type it to use the backup.' : 'That is not the backup\'s password',
              needsPassword: true);
        }
      }
      final check = AppDatabase.checkFile(staged.path, key: key);
      if (check != null) throw RestoreRefused(check);
      // encrypted with this device's key (or plain where the records are not encrypted), ready to be opened
      if (key != deviceKey) rekeyFile(staged.path, from: key, to: deviceKey);
    } on RestoreRefused {
      staged.deleteSync();
      rethrow;
    } catch (_) {
      staged.deleteSync();
      throw RestoreRefused('That file is not an RxPos Pro backup');
    }
  }

  /// Called before the database is opened: swaps in a staged restore, keeping the old database beside it.
  /// Returns the name the old database was kept under, or null when nothing was staged.
  static String? applyStagedRestore(String dbPath, {DateTime? now}) {
    final staged = File('$dbPath.restore');
    if (!staged.existsSync()) return null;
    final current = File(dbPath);
    String? kept;
    if (current.existsSync()) {
      kept = '$dbPath.before-restore-${stamp(now ?? DateTime.now())}';
      current.renameSync(kept);
      for (final extra in ['-wal', '-shm']) {
        final f = File('$dbPath$extra');
        if (f.existsSync()) f.deleteSync();
      }
    }
    staged.renameSync(dbPath);
    return kept;
  }
}
