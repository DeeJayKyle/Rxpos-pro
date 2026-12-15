import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import 'schema.dart';
import '../core/money.dart' show PayMethod, PayOption;

/// The till's own database: one SQLite file on this PC. Every write that belongs together runs in one transaction.
class AppDatabase {
  AppDatabase._(this.db) {
    db.execute('PRAGMA foreign_keys = ON');
    _migrate();
  }

  AppDatabase._wrap(this.db);

  final Database db;

  /// The database file at [path], created when it is missing. [key]: the file is encrypted with it (vault.dart).
  factory AppDatabase.file(String path, {String? key}) {
    File(path).parent.createSync(recursive: true);
    final db = sqlite3.open(path);
    // the key goes first, before anything is read
    if (key != null) db.execute("PRAGMA key = '${key.replaceAll("'", "''")}'");
    // WAL keeps reads fast while a sale is written; FULL means a saved sale survives a power cut.
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = FULL');
    db.execute('PRAGMA busy_timeout = 5000');
    return AppDatabase._(db);
  }

  /// A database that lives only in memory (tests and screenshots).
  factory AppDatabase.memory() => AppDatabase._(sqlite3.openInMemory());

  int get userVersion => db.userVersion;

  /// Encrypts the open database file with [key], or turns it back to plain with null (vault.dart). The journal leaves
  /// WAL for it (SQLite3 Multiple Ciphers changes the key only then) and goes back after; the file is checked after.
  void rekey(String? key) {
    final file = db.select('PRAGMA database_list').firstWhere((r) => r['name'] == 'main')['file'] as String? ?? '';
    final wal = (db.select('PRAGMA journal_mode').first.values.first as String?)?.toLowerCase() == 'wal';
    if (wal) db.execute('PRAGMA journal_mode = DELETE');
    try {
      db.execute("PRAGMA rekey = '${(key ?? '').replaceAll("'", "''")}'");
    } finally {
      if (wal) db.execute('PRAGMA journal_mode = WAL');
    }
    if (file.isNotEmpty) {
      final f = File(file).openSync();
      final plain = String.fromCharCodes(f.readSync(16)) == 'SQLite format 3\u0000';
      f.closeSync();
      if (plain == (key != null)) throw StateError('The records could not be ${key == null ? 'decrypted' : 'encrypted'}');
    }
  }

  /// Checks that the file at [path] is a whole RxPos Pro database this app can open, with [key] when it is encrypted.
  /// Returns why it can't be used, or null when it is fine.
  static String? checkFile(String path, {String? key}) {
    final Database raw;
    try {
      raw = sqlite3.open(path, mode: OpenMode.readOnly);
      if (key != null) raw.execute("PRAGMA key = '${key.replaceAll("'", "''")}'");
    } on SqliteException {
      return 'That file is not an RxPos Pro backup';
    }
    try {
      final ok = raw.select('PRAGMA integrity_check').first.values.first;
      if (ok != 'ok') return 'That backup is damaged, so it was not used';
      final v = raw.userVersion;
      if (v < 1) return 'That file is not an RxPos Pro backup';
      if (v > schemaVersion) return 'That backup was made by a newer RxPos Pro. Update the app first.';
      final tables = {for (final r in raw.select("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name']! as String};
      for (final t in const ['branch', 'product', 'batch', 'stock_movement', 'sale', 'change_record', 'setting']) {
        if (!tables.contains(t)) return 'That file is not an RxPos Pro backup';
      }
      return null;
    } on SqliteException {
      return 'That file is not an RxPos Pro backup';
    } finally {
      raw.close();
    }
  }


  void _migrate() {
    final from = userVersion;
    if (from > schemaVersion) {
      throw StateError('This database was made by a newer RxPos Pro (data version $from). Update the app.');
    }
    // Each step and its version number are saved together, so a power cut mid-way leaves the last whole step.
    for (var v = from + 1; v <= schemaVersion; v++) {
      transaction(() {
        db.execute(migrations[v - 1]);
        db.execute('PRAGMA user_version = $v');
      });
    }
  }

  /// For tests: a database built only up to [version], to check that later steps carry the data over.
  factory AppDatabase.memoryAt(int version) {
    final raw = sqlite3.openInMemory();
    raw.execute('PRAGMA foreign_keys = ON');
    for (var v = 1; v <= version; v++) {
      raw.execute(migrations[v - 1]);
    }
    raw.execute('PRAGMA user_version = $version');
    return AppDatabase._wrap(raw);
  }

  /// Runs the remaining steps on a database opened with [memoryAt].
  void upgrade() => _migrate();

  /// Runs [body] in one transaction: all of it is saved, or none of it.
  int _depth = 0;

  /// Runs [body] as one unit: all of it is saved, or none of it. Called inside another transaction it joins that one
  /// (as a savepoint), so a helper that opens its own transaction can still be part of a larger change.
  T transaction<T>(T Function() body) {
    final outer = _depth == 0;
    final sp = 'sp$_depth';
    db.execute(outer ? 'BEGIN IMMEDIATE' : 'SAVEPOINT $sp');
    _depth++;
    try {
      final result = body();
      _depth--;
      db.execute(outer ? 'COMMIT' : 'RELEASE $sp');
      return result;
    } catch (_) {
      _depth--;
      db.execute(outer ? 'ROLLBACK' : 'ROLLBACK TO $sp; RELEASE $sp');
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

  /// Saves a setting. One that the whole pharmacy shares (not this till's own printer, cloud, till or backup
  /// settings) also goes to the other tills.
  void setSetting(String key, Object? value) {
    final at = DateTime.now().millisecondsSinceEpoch;
    execute(
      'INSERT INTO setting (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      [key, jsonEncode(value), at],
    );
    if (isTillOnlySetting(key)) return;
    final till = select('SELECT till_code FROM branch LIMIT 1');
    if (till.isEmpty) return; // still setting up
    final id = const Uuid().v7();
    final code = till.first['till_code']! as String;
    execute('INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)', [
      id, at, 'setting', key,
      jsonEncode({'id': id, 'at': at, 'till': code, 'entity': 'setting', 'entityId': key, 'schemaVersion': 1,
        'data': {'key': key, 'value': value, 'updatedAt': at}}),
    ]);
  }

  void close() => db.close();
}

/// Settings that belong to one till and never go to, or come from, another till.
bool isTillOnlySetting(String key) =>
    key.startsWith('cloud.') || key.startsWith('printer.') || key.startsWith('till.') || key.startsWith('backup.') ||
    key.startsWith('rxpos.');

/// The administrator's settings, each with its default.
class Settings {
  const Settings({
    this.allowNegativeStock = false,
    this.allowExpiredSales = false,
    this.expiryWarnDays = 90,
    this.quickCash = const [5000, 10000, 20000, 50000],
    this.printReceipt = true,
    this.openDrawer = true,
    this.payMethods = const ['cash', 'mobile_money', 'card', 'credit'],
    this.lockAfterMinutes = 0,
    this.refundApproveAbove = 100000,
    this.shiftRequired = true,
    this.blindCashUp = false,
    this.loyaltyOn = true,
    this.loyaltySpend = 1000,
    this.loyaltyWorth = 10,
    this.loyaltyMin = 100,
    this.stockLossLimit = 50000,
    this.clientRequired = false,
    this.clientOff = false,
    this.retailInPacks = false,
    this.wholesaleInPacks = true,
    this.retailMarkupPct = 40,
    this.wholesaleMarkupPct = 20,
    this.priceRoundTo = 100,
    this.targetMarginPct = 25,
    this.orderLeadDays = 3,
    this.orderWindowDays = 30,
    this.orderCoverDays = 14,
    this.orderWholePacks = true,
    this.dailyLossLimit = 100000,
    this.orderDay = 0,
    this.commissionPct = 0,
    this.payNames,
  });

  /// Staff commission on what each person sells, as a percent of their takings (Reports > Sales, By person). 0: none.
  final double commissionPct;

  /// The loss watch speaks up when a day's stock lost (net, at cost) passes this. 0 turns it off.
  final int dailyLossLimit;

  /// The weekday orders are made (1 Monday to 7 Sunday); 0 for none. That day the bell reminds whoever receives stock.
  final int orderDay;

  /// A price filled from the cost: cost plus this markup, rounded up to [priceRoundTo] shillings.
  final int retailMarkupPct;
  final int wholesaleMarkupPct;
  final int priceRoundTo;

  /// A delivery whose price would earn less than this (as a share of the price) is pointed out with a suggested price.
  final int targetMarginPct;

  /// The reorder list: deliveries take [orderLeadDays], the rate of sale is from the last [orderWindowDays], an order
  /// should last [orderCoverDays], and is rounded up to whole packs when [orderWholePacks].
  final int orderLeadDays;
  final int orderWindowDays;
  final int orderCoverDays;
  final bool orderWholePacks;

  /// Every sale on the till names its client: walk-in sales are refused.
  final bool clientRequired;

  /// What a medicine with packs starts as on each till: the largest pack, or single units (Settings > Prices and
  /// ordering; RxPOS's "Retail till sells in" and "Wholesale till sells in"). A medicine's own "sell as" comes first.
  final bool retailInPacks;
  final bool wholesaleInPacks;

  /// Client details are off at the till: walk-in sales only (RxPOS's "Client details at the POS: Off").
  final bool clientOff;

  /// off, optional or required, as RxPOS's setting reads.
  String get clientCapture => clientOff ? 'off' : clientRequired ? 'required' : 'optional';

  /// One adjustment line or count line losing more than this many shillings at cost needs the PIN of someone allowed
  /// to approve. 0 turns the check off. Expired stock written off by its date is not counted.
  final int stockLossLimit;

  /// Registered clients earn a point for every [loyaltySpend] shillings they pay,
  /// and each point takes [loyaltyWorth] off a later sale once they have [loyaltyMin].
  final bool loyaltyOn;
  final int loyaltySpend;
  final int loyaltyWorth;
  final int loyaltyMin;

  /// The till asks for a shift (with its opening float) before the first sale.
  final bool shiftRequired;

  /// Staff without the money permission close their shift without seeing the cash expected.
  final bool blindCashUp;

  /// Lock the till after this many minutes untouched; 0 means only when someone locks it.
  final int lockAfterMinutes;

  /// Refunds above this many shillings need the PIN of someone allowed to approve them.
  final int refundApproveAbove;

  final bool allowNegativeStock;
  final bool allowExpiredSales;
  final int expiryWarnDays;
  final List<int> quickCash;
  final bool printReceipt;
  final bool openDrawer;

  /// Payment methods the till offers. Cash is always offered.
  final List<String> payMethods;

  /// The payment methods by name and type, in the order the till shows them (setting `pay.list`). Without names set,
  /// one for each method of [payMethods] under its own name.
  final List<PayOption>? payNames;
  List<PayOption> get payOptions => payNames ?? [for (final m in PayMethod.values) if (payMethods.contains(m.code)) PayOption(m)];

  factory Settings.read(AppDatabase db) {
    const d = Settings();
    T pick<T>(String key, T fallback) {
      final v = db.setting(key);
      return v is T ? v : fallback;
    }

    final quick = db.setting('till.quick_cash');
    final names = readPayNames(db.setting('pay.list'));
    return Settings(
      // Off unless the owner switches it on, as RxPOS refuses a sale the shelf cannot cover. A new key: the old one
      // (stock.allow_negative) was saved as on by every save of the settings page while on was the default, so it
      // says nothing about what the owner wanted and is no longer read.
      allowNegativeStock: pick('stock.sell_below_zero', d.allowNegativeStock),
      allowExpiredSales: pick('stock.allow_expired', d.allowExpiredSales),
      expiryWarnDays: pick('stock.expiry_warn_days', d.expiryWarnDays),
      quickCash: quick is List ? [for (final q in quick) if (q is int && q > 0) q] : d.quickCash,
      printReceipt: pick('till.print_receipt', d.printReceipt),
      openDrawer: pick('till.open_drawer', d.openDrawer),
      payMethods: names != null
          ? [for (final m in PayMethod.values) if (names.any((o) => o.method == m)) m.code]
          : switch (db.setting('pay.methods')) {
              final List<Object?> l => ['cash', for (final m in l) if (m is String && m != 'cash') m],
              _ => d.payMethods,
            },
      payNames: names,
      lockAfterMinutes: pick('lock.after_minutes', d.lockAfterMinutes),
      refundApproveAbove: pick('refund.approve_above', d.refundApproveAbove),
      shiftRequired: pick('shift.required', d.shiftRequired),
      blindCashUp: pick('shift.blind', d.blindCashUp),
      loyaltyOn: pick('loyalty.on', d.loyaltyOn),
      loyaltySpend: _positive(db.setting('loyalty.spend'), d.loyaltySpend),
      loyaltyWorth: _positive(db.setting('loyalty.worth'), d.loyaltyWorth),
      loyaltyMin: _positive(db.setting('loyalty.min'), d.loyaltyMin),
      stockLossLimit: switch (db.setting('stock.loss_limit')) { final int v when v >= 0 => v, _ => d.stockLossLimit },
      clientRequired: switch (db.setting('till.client_capture')) {
        'required' => true,
        'off' || 'optional' => false,
        _ => pick('till.client_required', d.clientRequired),
      },
      clientOff: db.setting('till.client_capture') == 'off',
      retailInPacks: switch (db.setting('sell.retail')) { 'pack' => true, 'unit' => false, _ => d.retailInPacks },
      wholesaleInPacks: switch (db.setting('sell.wholesale')) { 'pack' => true, 'unit' => false, _ => d.wholesaleInPacks },
      retailMarkupPct: _zeroUp(db.setting('price.retail_markup'), d.retailMarkupPct),
      wholesaleMarkupPct: _zeroUp(db.setting('price.wholesale_markup'), d.wholesaleMarkupPct),
      priceRoundTo: _positive(db.setting('price.round_to'), d.priceRoundTo),
      targetMarginPct: _zeroUp(db.setting('price.target_margin'), d.targetMarginPct),
      orderLeadDays: _positive(db.setting('order.lead_days'), d.orderLeadDays),
      orderWindowDays: switch (db.setting('order.window_days')) { final int v when const [30, 60, 90].contains(v) => v, _ => d.orderWindowDays },
      orderCoverDays: _positive(db.setting('order.cover_days'), d.orderCoverDays),
      orderWholePacks: pick('order.whole_packs', d.orderWholePacks),
      dailyLossLimit: _zeroUp(db.setting('stock.daily_loss_limit'), d.dailyLossLimit),
      orderDay: switch (db.setting('order.day')) { final int v when v >= 0 && v <= 7 => v, _ => d.orderDay },
      commissionPct: switch (db.setting('staff.commission_pct')) { final num v when v >= 0 && v <= 100 => v.toDouble(), _ => d.commissionPct },
    );
  }
}

/// The named payment methods kept in `pay.list`; null when none are set. Cash is always among them (first when
/// missing), and a name is kept once.
List<PayOption>? readPayNames(Object? v) {
  if (v is! List || v.isEmpty) return null;
  final out = <PayOption>[];
  for (final j in v) {
    final o = PayOption.fromJson(j);
    if (o != null && !out.any((x) => x.label.toLowerCase() == o.label.toLowerCase())) out.add(o);
  }
  if (out.isEmpty) return null;
  if (!out.any((o) => o.method == PayMethod.cash)) out.insert(0, const PayOption(PayMethod.cash));
  return out;
}

/// A missing, zero or negative setting falls back to its default.
int _positive(Object? v, int fallback) => v is int && v > 0 ? v : fallback;

/// A missing or negative setting falls back to its default; zero is kept.
int _zeroUp(Object? v, int fallback) => v is int && v >= 0 ? v : fallback;
