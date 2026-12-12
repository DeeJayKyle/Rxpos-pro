import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:rxpos/core/web/web_keep_stub.dart' if (dart.library.js_interop) 'package:rxpos/core/web/web_keep_web.dart';

import '../data/app_dirs.dart';
import 'connect_stub.dart' if (dart.library.js_interop) 'connect_web.dart';
import 'defaults.dart';

part 'app_database.g.dart';

// The device database mirrors the cloud's own shape (and the React app's IndexedDB "pharmapos" v2): every synced
// record is a JSON document keyed by table + id, so sync never has to translate between formats. Typed entities
// (Freezed) are decoded from these rows for the screens.

/// One synced record: table name, id, the record as JSON, and when it last changed.
/// Indexes (schema 2): by table, and expression indexes on the JSON for what the till looks up by key: a medicine by
/// barcode, and a medicine's stock movements and batches.
@DataClassName('RecordRow')
@TableIndex(name: 'records_by_table', columns: {#t})
@TableIndex.sql("CREATE INDEX products_by_barcode ON records (json_extract(json, '\$.barcode')) WHERE t = 'products'")
@TableIndex.sql("CREATE INDEX movements_by_product ON records (json_extract(json, '\$.productId')) WHERE t = 'movements'")
@TableIndex.sql("CREATE INDEX batches_by_product ON records (json_extract(json, '\$.productId')) WHERE t = 'batches'")
class Records extends Table {
  TextColumn get t => text()();
  TextColumn get id => text()();
  TextColumn get json => text()();
  TextColumn get updatedAt => text().nullable()();
  @override
  Set<Column> get primaryKey => {t, id};
}

/// A record this device deleted (kept so a later download does not bring it back).
@DataClassName('TombstoneRow')
class Tombstones extends Table {
  TextColumn get t => text()();
  TextColumn get id => text()();
  TextColumn get at => text()();
  @override
  Set<Column> get primaryKey => {t, id};
}

/// A change waiting for the cloud, written in the same transaction as the change itself (sync protocol 2).
@DataClassName('OutboxRow')
class Outbox extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get op => text().unique()();
  TextColumn get txn => text()();
  TextColumn get t => text()();
  TextColumn get id => text()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get at => text()();
}

/// Changes the cloud refused: kept for someone to review, never silently dropped.
@DataClassName('RejectedRow')
class RejectedOps extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get op => text()();
  TextColumn get t => text()();
  TextColumn get id => text()();
  TextColumn get at => text()();
  TextColumn get reason => text().nullable()();
}

/// Small values: pharmacy settings, sync cursor and epoch, the signed-in session, device settings.
@DataClassName('KvRow')
class Kv extends Table {
  TextColumn get k => text()();
  TextColumn get v => text()();
  @override
  Set<Column> get primaryKey => {k};
}

/// Where the web app's files are served from (/app/ on the site; set when it is built), '' while developing.
const webBase = String.fromEnvironment('RXPOS_WEB_BASE');

@DriftDatabase(tables: [Records, Tombstones, Outbox, RejectedOps, Kv])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
      : super(executor ??
            (kIsWeb
                // in a browser: in memory only (nothing of the pharmacy is kept on the computer)
                ? openWebMemory(webBase)
                : driftDatabase(name: 'rxpos', native: const DriftNativeOptions(databaseDirectory: databaseDir))));

  /// 1: records, tombstones, outbox, rejected_ops, kv. 2: lookup indexes.
  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        // One step per version, each tested on a real database of the older version (test/database/migration_test.dart,
        // schemas in drift_schemas/). Steps only add: a device's records are never rewritten by an upgrade.
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            // version 1 devices made this index at creation time, outside the schema
            await customStatement('CREATE INDEX IF NOT EXISTS records_by_table ON records (t)');
            await m.create(productsByBarcode);
            await m.create(movementsByProduct);
            await m.create(batchesByProduct);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
          await createTableVersions(this);
          await ensureDefaults(this);
          // a browser: put back this tab's sign-in and the appearance preferences it kept
          for (final e in webKept().entries) {
            await into(kv).insertOnConflictUpdate(KvCompanion.insert(k: e.key, v: e.value));
          }
        },
      );
}

@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
}

/// A version number per record type, counted by SQLite itself on every write to `records` (whoever writes: the till,
/// sync, sign-out). All record types share one table, and Drift re-runs every watched query on any write to it, so a
/// synced sale used to make every screen re-read and decode its medicines, customers and batches. With these numbers a
/// watched type re-reads only when its own number moves (RecordStore.watch). TEMP: per connection, made at every
/// open, never part of the stored schema (the schema checks and upgrades don't see it).
Future<void> createTableVersions(AppDatabase db) async {
  await db.customStatement('CREATE TEMP TABLE IF NOT EXISTS rec_versions (t TEXT PRIMARY KEY, v INTEGER NOT NULL)');
  await db.customStatement('CREATE TEMP TABLE IF NOT EXISTS rec_changes (t TEXT NOT NULL, id TEXT NOT NULL, seq INTEGER NOT NULL, PRIMARY KEY (t, id))');
  await db.customStatement('CREATE INDEX IF NOT EXISTS temp.rec_changes_seq ON rec_changes (seq)');
  await db.customStatement('CREATE INDEX IF NOT EXISTS temp.rec_changes_t_seq ON rec_changes (t, seq)');
  for (final (event, row) in const [('INSERT', 'NEW'), ('UPDATE', 'NEW'), ('DELETE', 'OLD')]) {
    await db.customStatement('CREATE TEMP TRIGGER IF NOT EXISTS rec_v_${event.toLowerCase()} AFTER $event ON main.records BEGIN '
        'INSERT INTO rec_versions (t, v) VALUES ($row.t, 1) ON CONFLICT (t) DO UPDATE SET v = v + 1; '
        // which record changed, in order: a watched list then reads and decodes only those (RecordStore.watch)
        'INSERT INTO rec_changes (t, id, seq) VALUES ($row.t, $row.id, (SELECT COALESCE(MAX(seq), 0) + 1 FROM rec_changes)) '
        'ON CONFLICT (t, id) DO UPDATE SET seq = excluded.seq; END');
  }
}
