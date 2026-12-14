import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sync/backup.dart';
import '../sync/cloud.dart';
import '../sync/rxpos_link.dart';
import 'app_state.dart';
import '../core/device.dart';

/// How the till reaches the cloud. Tests put a fake one in.
final cloudTransportProvider = Provider<CloudTransport>((ref) => HttpCloudTransport());

/// A slower link for backups, which can be large.
final backupTransportProvider = Provider<CloudTransport>((ref) => HttpCloudTransport(timeout: const Duration(minutes: 10)));

/// Where this PC keeps its own backups. Set in main; null in tests that don't need it.
final backupFolderProvider = Provider<Directory?>((ref) => null);

/// Where the database file is, so a restore can be put beside it. Set in main.
final databasePathProvider = Provider<String?>((ref) => null);

/// Whether the till sends to the cloud and backs up by itself every half minute. On in the app, off in tests.
final autoSyncProvider = Provider<bool>((ref) => false);

final cloudSyncProvider = Provider<CloudSync>((ref) => CloudSync(ref.watch(databaseProvider), ref.watch(cloudTransportProvider)));

/// The link to the RxPOS cloud (RxPos Pro and the RxPOS apps on one pharmacy).
final rxposSyncProvider = Provider<RxposSync>((ref) => RxposSync(ref.watch(databaseProvider), ref.watch(cloudTransportProvider)));

final backupsProvider = Provider<Backups?>((ref) {
  final folder = ref.watch(backupFolderProvider);
  return folder == null ? null : Backups(ref.watch(databaseProvider), folder);
});

class SyncStatus {
  const SyncStatus({this.connected = false, this.running = false, this.waiting = 0, this.lastSync, this.error});
  final bool connected;
  final bool running;
  final int waiting;
  final DateTime? lastSync;
  final String? error;
}

/// What the top bar shows about sending to the cloud. Read again after every save and every round.
final syncStatusProvider = Provider<SyncStatus>((ref) {
  ref.watch(dataVersionProvider);
  final running = ref.watch(syncProvider);
  final db = ref.watch(databaseProvider);
  final sync = ref.watch(cloudSyncProvider);
  final ours = CloudSetup.read(db).ready;
  // With the RxPOS link as well (or only), the top bar counts what waits for either cloud.
  final rx = ref.watch(rxposSyncProvider);
  final linked = RxposAccount.read(db).ready;
  final times = [if (ours) sync.lastSync, if (linked) rx.lastSync].whereType<DateTime>().toList()..sort();
  return SyncStatus(
    connected: ours || linked,
    running: running,
    waiting: (ours ? sync.waiting : 0) + (linked ? rx.waiting : 0),
    lastSync: times.isEmpty ? null : times.first,
    error: (ours ? sync.lastError : null) ?? (linked ? rx.lastError : null),
  );
});

/// Runs the rounds of sending and backing up, never two at once. Its state is whether a round is going now.
/// The shell starts a 30-second timer that calls [tick] when [autoSyncProvider] is on.
class SyncNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// One round: send and receive, then the day's backup when it is due. Does nothing while a round is already going.
  Future<SyncResult?> tick() async {
    if (state) return null;
    state = true;
    SyncResult? result;
    var rxposChanged = false;
    try {
      final db = ref.read(databaseProvider);
      if (CloudSetup.read(db).ready) {
        result = await ref.read(cloudSyncProvider).run(now: ref.read(clockProvider));
        if (result.applied > 0) ref.read(sessionProvider.notifier).refresh();
      }
      if (RxposAccount.read(db).ready) {
        final r = await ref.read(rxposSyncProvider).run(now: ref.read(clockProvider));
        if (r.received > 0) rxposChanged = true;
      }
      await dailyBackup();
    } finally {
      state = false;
      // Only records from other tills change what pages show; the top bar follows the round by itself.
      if (result != null && result.applied > 0 || rxposChanged) ref.read(dataVersionProvider.notifier).bump();
    }
    return result;
  }

  /// Makes today's backup on this PC if none was made yet, and sends it to the cloud when connected.
  Future<void> dailyBackup() async {
    final backups = ref.read(backupsProvider);
    if (backups == null) return;
    final now = ref.read(clockProvider)();
    if (!backups.dueToday(now)) return;
    await backupNow();
  }

  /// Makes a backup now. Returns what happened, in words for the person.
  Future<String> backupNow() async {
    final backups = ref.read(backupsProvider);
    if (backups == null) return 'Backups are not set up on this $deviceWord';
    final BackupFile b;
    try {
      b = backups.make(now: ref.read(clockProvider)());
    } on Object catch (e) {
      ref.read(databaseProvider).setSetting('backup.last_error', 'The backup could not be made: $e');
      return 'The backup could not be made on this $deviceWord';
    }
    final db = ref.read(databaseProvider);
    db.setSetting('backup.last_error', null);
    if (!CloudSetup.read(db).ready) return 'Backed up on this $deviceWord';
    try {
      await backups.upload(b, ref.read(backupTransportProvider));
      return 'Backed up on this $deviceWord and in the cloud';
    } on CloudOffline catch (e) {
      db.setSetting('backup.last_error', 'Kept on this $deviceWord; the cloud copy failed: ${e.message}');
      return 'Backed up on this $deviceWord. The cloud copy failed: ${e.message}';
    }
  }
}

final syncProvider = NotifierProvider<SyncNotifier, bool>(SyncNotifier.new);
