import 'dart:io';

import '../core/pin.dart';
import '../print/printer.dart';
import 'audit.dart';
import 'database.dart';
import 'device_prefs.dart';
import 'people.dart';
import 'sales.dart' show newId;
import 'seed.dart';
import '../sync/cloud.dart';

/// Where this computer is with setting up: nothing yet, trying the sample data, or running the real pharmacy.
enum SetupStage { fresh, trying, live }

SetupStage setupStage(AppDatabase db) {
  if (db.isEmpty) return SetupStage.fresh;
  return db.setting('setup.state') == 'trying' ? SetupStage.trying : SetupStage.live;
}

/// What the setup wizard asks for.
class SetupDetails {
  const SetupDetails({
    required this.pharmacy,
    required this.branch,
    this.address = '',
    this.phone = '',
    this.tin = '',
    required this.ownerName,
    required this.ownerPin,
    this.look,
    this.lookMode,
    this.paperWidth = 48,
    this.printer,
    this.printerMode = PrinterMode.windows,
    this.printerLabel = '',
  });
  final String pharmacy;
  final String branch;
  final String address;
  final String phone;
  final String tin;
  final String ownerName;
  final String ownerPin;
  final String? look; // a look family id
  final String? lookMode; // a LookMode name
  final int paperWidth; // 32 for 58 mm, 48 for 80 mm
  final String? printer; // a Windows printer's name (on Android a Bluetooth or USB printer's id), or null for later
  final PrinterMode printerMode;
  final String printerLabel; // the printer's own name when [printer] is an id

  /// What is missing or wrong, in words, or null when it can be saved.
  String? problem() {
    if (pharmacy.trim().length < 2) return 'Type the pharmacy\'s name';
    if (branch.trim().length < 2) return 'Type the branch, such as the street or town';
    if (ownerName.trim().length < 2) return 'Type the owner\'s name';
    return weakPin(ownerPin);
  }

  /// The two letters and a number that start every document number made on this till, from the branch: "Kampala
  /// Road" gives K1.
  String get tillCode {
    final letter = branch.trim().replaceAll(RegExp(r'[^A-Za-z]'), '');
    return '${letter.isEmpty ? 'W' : letter[0].toUpperCase()}1';
  }
}

/// Starts the real pharmacy on an empty database: the branch, the owner with their PIN, the receipt details, the
/// printer and the look. Nothing from the sample data.
void startPharmacy(AppDatabase db, SetupDetails d, {DateTime? now}) {
  final problem = d.problem();
  if (problem != null) throw ArgumentError(problem);
  if (!db.isEmpty) throw StateError('This database already has a pharmacy');
  final t = now ?? DateTime.now();
  final owner = newId();
  db.transaction(() {
    db.execute('INSERT INTO branch (id, name, pharmacy, till_code) VALUES (?, ?, ?, ?)', [newId(), d.branch.trim(), d.pharmacy.trim(), d.tillCode]);
    db.execute('INSERT INTO app_user (id, name, role, max_discount_pct) VALUES (?, ?, ?, ?)', [owner, d.ownerName.trim(), 'owner', 100]);
    People(db).setPin(owner, d.ownerPin, byUserId: owner, now: t);
    db.setSetting('receipt.address', d.address.trim());
    db.setSetting('receipt.phone', d.phone.trim());
    db.setSetting('receipt.tin', d.tin.trim());
    db.setSetting('setup.state', 'live');
    final printer = PrinterSetup.read(db);
    (d.printer == null ? printer.copyWith(width: d.paperWidth) : printer.copyWith(width: d.paperWidth, mode: d.printerMode, name: d.printer, label: d.printerLabel))
        .save(db);
    if (d.look != null) setDevicePref(db, 'look', d.look!);
    if (d.lookMode != null) setDevicePref(db, 'look.mode', d.lookMode!);
    audit(db, userId: owner, action: 'setup', summary: 'RxPos Pro set up for ${d.pharmacy.trim()}, ${d.branch.trim()}', now: t);
  });
}

class JoinRefused implements Exception {
  JoinRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Another PC joining a pharmacy that already uses RxPos Pro, through the cloud. The owner connects the till in the
/// cloud first (which gives its code, such as K2, and a token); this PC asks the cloud which till the token is for,
/// takes everything the other tills share (medicines, clients, suppliers, insurers, people with their PINs, settings)
/// and only then becomes that till. Stock is not shared: each till receives and counts its own.
/// Returns the till code. Throws [JoinRefused] when it cannot, leaving this PC still to be set up.
Future<String> joinPharmacy(AppDatabase db, CloudSetup cloud, CloudTransport transport,
    {required String pharmacy, required String branch, DateTime Function() now = DateTime.now}) async {
  if (!db.isEmpty) throw StateError('This database already has a pharmacy');
  if (pharmacy.trim().length < 2) throw JoinRefused('Type the pharmacy\'s name');
  if (branch.trim().length < 2) throw JoinRefused('Type the branch, such as the street or town');
  if (!cloud.ready) throw JoinRefused('Fill in the cloud address, pharmacy id and the till token the owner was given');
  final String till;
  try {
    till = await tillOfToken(cloud, transport);
  } on CloudOffline catch (e) {
    throw JoinRefused(e.message);
  }
  cloud.save(db);
  final r = await CloudSync(db, transport).run(now: now);
  if (!r.ok) throw JoinRefused(r.error!);
  final owners = db.select("SELECT 1 FROM app_user WHERE role = 'owner' AND active = 1 AND pin_hash IS NOT NULL");
  if (owners.isEmpty) {
    throw JoinRefused('Nothing has come from the pharmacy yet. Let the first till send to the cloud, then try again.');
  }
  db.transaction(() {
    db.execute('INSERT INTO branch (id, name, pharmacy, till_code) VALUES (?, ?, ?, ?)', [newId(), branch.trim(), pharmacy.trim(), till]);
    db.setSetting('setup.state', 'live');
  });
  return till;
}

/// The sample pharmacy, to try RxPos Pro before going live.
void startTrying(AppDatabase db, {DateTime? now}) {
  SampleData.install(db, now: now);
  db.setSetting('setup.state', 'trying');
}

/// Going live after trying: a fresh database is made beside this one with the real pharmacy in it, and swapped in when
/// RxPos Pro next opens (as a restore is). The sample database is kept beside it, untouched. This computer's own
/// choices (look, text size, printer) come across.
void stageGoLive(AppDatabase db, String dbPath, SetupDetails d, {DateTime? now}) {
  final staged = '$dbPath.restore';
  final old = File(staged);
  if (old.existsSync()) old.deleteSync();
  final fresh = AppDatabase.file(staged);
  try {
    for (final r in db.select("SELECT key, value FROM meta WHERE key LIKE 'device.%'")) {
      fresh.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [r['key'], r['value']]);
    }
    startPharmacy(fresh, d, now: now);
    final printer = PrinterSetup.read(db);
    if (printer.mode != PrinterMode.none && d.printer == null) printer.copyWith(width: d.paperWidth).save(fresh);
  } finally {
    fresh.close();
  }
}

/// One thing left to set up, and the page that does it.
class SetupItem {
  const SetupItem(this.label, this.done, this.page, {this.why = ''});
  final String label;
  final bool done;
  final String page;
  final String why;
}

/// What is left to set up before the pharmacy runs on its own, for the owner's dashboard.
List<SetupItem> setupChecklist(AppDatabase db) {
  final trying = setupStage(db) == SetupStage.trying;
  String text(String key) => switch (db.setting(key)) { final String v => v.trim(), _ => '' };
  final products = db.select('SELECT COUNT(*) n FROM product WHERE active = 1').first['n']! as int;
  final staff = db.select("SELECT COUNT(*) n FROM app_user WHERE active = 1 AND role <> 'owner'").first['n']! as int;
  final ownerPin = db.select("SELECT 1 FROM app_user WHERE role = 'owner' AND active = 1 AND pin_hash IS NOT NULL").isNotEmpty;
  return [
    SetupItem('Pharmacy address and phone', text('receipt.address').isNotEmpty && text('receipt.phone').isNotEmpty, 'settings.receipt',
        why: 'Printed on every receipt and invoice'),
    SetupItem('The owner\'s own PIN', ownerPin && !trying, 'settings.people', why: 'So only you can open the owner\'s pages'),
    SetupItem('Receipt printer', PrinterSetup.read(db).mode != PrinterMode.none, 'settings.tills', why: 'Choose it and print a test'),
    SetupItem('Medicines and opening stock', products > 0 && !trying, 'stock.import', why: 'Import a spreadsheet, or add them one by one'),
    SetupItem('Staff and their PINs', staff > 0 && !trying, 'settings.people', why: 'Each person signs in with their own PIN'),
    SetupItem('Bank and mobile money details', text('a4.bank').isNotEmpty || text('a4.momo').isNotEmpty, 'settings.receipt',
        why: 'Shown on invoices and statements'),
  ];
}

bool setupChecklistHidden(AppDatabase db) => db.setting('setup.checklist') == 'hidden';
void hideSetupChecklist(AppDatabase db) => db.setSetting('setup.checklist', 'hidden');
