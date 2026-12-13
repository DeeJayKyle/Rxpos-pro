import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'schema.dart';

/// The till's own database: one SQLite file on this PC. Every write that belongs together runs in one transaction.
class AppDatabase {
  AppDatabase._(this.db) {
    db.execute('PRAGMA foreign_keys = ON');
    _migrate();
  }

  final Database db;

  /// The database file at [path], created when it is missing.
  factory AppDatabase.file(String path) {
    File(path).parent.createSync(recursive: true);
    final db = sqlite3.open(path);
    // WAL keeps reads fast while a sale is written; FULL means a saved sale survives a power cut.
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = FULL');
    db.execute('PRAGMA busy_timeout = 5000');
    return AppDatabase._(db);
  }

  /// A database that lives only in memory (tests and screenshots).
  factory AppDatabase.memory() => AppDatabase._(sqlite3.openInMemory());

  int get userVersion => db.userVersion;

  void _migrate() {
    final from = userVersion;
    if (from > schemaVersion) {
      throw StateError('This database was made by a newer RxPos Pro (data version $from). Update the app.');
    }
    if (from == 0) {
      transaction(() {
        db.execute(schemaSql);
        db.execute('PRAGMA user_version = $schemaVersion');
      });
    }
    // Later versions add numbered steps here, each in its own transaction.
  }

  /// Runs [body] in one transaction: all of it is saved, or none of it.
  T transaction<T>(T Function() body) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  ResultSet select(String sql, [List<Object?> params = const []]) => db.select(sql, params);
  void execute(String sql, [List<Object?> params = const []]) => db.execute(sql, params);

  bool get isEmpty => select('SELECT 1 FROM branch LIMIT 1').isEmpty;

  Object? setting(String key) {
    final rows = select('SELECT value FROM setting WHERE key = ?', [key]);
    return rows.isEmpty ? null : jsonDecode(rows.first['value'] as String);
  }

  void setSetting(String key, Object? value) {
    execute(
      'INSERT INTO setting (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      [key, jsonEncode(value), DateTime.now().millisecondsSinceEpoch],
    );
  }

  void close() => db.close();
}

/// The administrator's settings, each with its default.
class Settings {
  const Settings({
    this.allowNegativeStock = true,
    this.allowExpiredSales = false,
    this.expiryWarnDays = 90,
    this.quickCash = const [5000, 10000, 20000, 50000],
    this.printReceipt = true,
    this.openDrawer = true,
    this.payMethods = const ['cash', 'mobile_money', 'card', 'credit'],
  });

  final bool allowNegativeStock;
  final bool allowExpiredSales;
  final int expiryWarnDays;
  final List<int> quickCash;
  final bool printReceipt;
  final bool openDrawer;

  /// Payment methods the till offers. Cash is always offered.
  final List<String> payMethods;

  factory Settings.read(AppDatabase db) {
    const d = Settings();
    T pick<T>(String key, T fallback) {
      final v = db.setting(key);
      return v is T ? v : fallback;
    }

    final quick = db.setting('till.quick_cash');
    return Settings(
      allowNegativeStock: pick('stock.allow_negative', d.allowNegativeStock),
      allowExpiredSales: pick('stock.allow_expired', d.allowExpiredSales),
      expiryWarnDays: pick('stock.expiry_warn_days', d.expiryWarnDays),
      quickCash: quick is List ? [for (final q in quick) if (q is int && q > 0) q] : d.quickCash,
      printReceipt: pick('till.print_receipt', d.printReceipt),
      openDrawer: pick('till.open_drawer', d.openDrawer),
      payMethods: switch (db.setting('pay.methods')) {
        final List<Object?> l => ['cash', for (final m in l) if (m is String && m != 'cash') m],
        _ => d.payMethods,
      },
    );
  }
}
