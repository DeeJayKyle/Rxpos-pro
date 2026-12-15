import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database.dart';

// The records encrypted on this device (RxPOS src/vault.ts, "on-device data security"): patients' names, phone
// numbers, prescriptions and sales no longer sit in a plain file anyone with a copy of the data folder can read.
//
// The database file is encrypted as a whole (SQLite3 Multiple Ciphers, ChaCha20-Poly1305; pubspec.yaml hooks).
// The key: 32 random bytes made on this device when the owner switches it on, kept by the system: on Windows protected
// by DPAPI for this Windows account on this computer, on Android by the Android Keystore (flutter_secure_storage), so
// a copied data folder stays unreadable. Android no longer puts the app's data in phone backups (AndroidManifest).
// As in RxPOS, a missing or unusable key never starts over with an empty pharmacy: the app says so and changes nothing.
//
// Backups made while it is on are locked with a backup password the owner chooses (and that is kept here too), so a
// backup can still be restored on another computer, where this device's key does not exist.
//
// The order of every step leaves nothing that cannot be opened: the key is saved and read back before the file is
// encrypted with it, and the key is forgotten only after the file was turned back to plain. A start that finds the
// key but a plain file (a stop half-way, a restore, a fresh start) encrypts the file then.

/// Where the keys are kept: the system's protected store in the app, a map in tests.
abstract class KeyStore {
  Future<String?> read(String name);
  Future<void> write(String name, String? value);
}

/// Windows DPAPI (this Windows account on this computer) or the Android Keystore.
class SystemKeyStore implements KeyStore {
  const SystemKeyStore();
  static const _store = FlutterSecureStorage();
  @override
  Future<String?> read(String name) => _store.read(key: 'rxpos-pro.$name');
  @override
  Future<void> write(String name, String? value) =>
      value == null ? _store.delete(key: 'rxpos-pro.$name') : _store.write(key: 'rxpos-pro.$name', value: value);
}

class MemoryKeyStore implements KeyStore {
  final keys = <String, String>{};
  @override
  Future<String?> read(String name) async => keys[name];
  @override
  Future<void> write(String name, String? value) async => value == null ? keys.remove(name) : keys[name] = value;
}

/// The records cannot be opened: the reason in words. Nothing was changed.
class VaultLocked implements Exception {
  VaultLocked(this.message);
  final String message;
  @override
  String toString() => message;
}

const _deviceKeyName = 'device-key';
const _backupPassName = 'backup-password';

/// Whether the file at [path] is encrypted: an SQLite file that does not start as a plain one does.
bool isEncryptedFile(String path) {
  final f = File(path);
  if (!f.existsSync() || f.lengthSync() < 16) return false;
  final head = f.openSync()..setPositionSync(0);
  try {
    return String.fromCharCodes(head.readSync(16)) != 'SQLite format 3\u0000';
  } finally {
    head.closeSync();
  }
}

/// The key as SQLite reads it, quotes doubled.
String keySql(String key) => "'${key.replaceAll("'", "''")}'";

/// A new device key: 32 random bytes, as 64 hex characters.
String newDeviceKey([Random? random]) {
  final r = random ?? Random.secure();
  return [for (var i = 0; i < 32; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// Whether [key] opens the encrypted file at [path] (read only, nothing changed).
bool keyOpens(String path, String key) {
  final raw = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    raw.execute('PRAGMA key = ${keySql(key)}');
    raw.select('SELECT count(*) FROM sqlite_master');
    return true;
  } on SqliteException {
    return false;
  } finally {
    raw.close();
  }
}

/// Turns a database file (not open anywhere else) from [from] to [to]: null is plain. Used for backups and restores.
void rekeyFile(String path, {String? from, String? to}) {
  final raw = sqlite3.open(path);
  try {
    if (from != null) raw.execute('PRAGMA key = ${keySql(from)}');
    raw.execute('PRAGMA journal_mode = DELETE');
    raw.execute('PRAGMA rekey = ${keySql(to ?? '')}');
  } finally {
    raw.close();
  }
  if (isEncryptedFile(path) != (to != null)) throw StateError('The file could not be ${to == null ? 'decrypted' : 'encrypted'}');
}

/// The records' encryption on this device: whether it is on, and the keys while it is.
class Vault {
  Vault(this.store, {this.deviceKey, this.backupPassword});
  final KeyStore store;
  String? deviceKey; // null: the records are not encrypted
  String? backupPassword; // what backups are locked with while the records are encrypted
  bool get on => deviceKey != null;

  /// Opens the database at [path] with this device's key, encrypting a plain file when the device has a key.
  /// Throws [VaultLocked] when the file is encrypted and cannot be opened; nothing is changed then.
  static Future<(AppDatabase, Vault)> open(String path, KeyStore store) async {
    final String? key, pass;
    try {
      key = await store.read(_deviceKeyName);
      pass = await store.read(_backupPassName);
    } on Object catch (e) {
      if (isEncryptedFile(path)) {
        throw VaultLocked('The records on this computer are encrypted, and the key kept by the system could not be read ($e). '
            'Nothing was changed. Start the computer again and sign in to the same account; if that does not help, restore a '
            'backup with its backup password.');
      }
      return (AppDatabase.file(path), Vault(store));
    }
    final vault = Vault(store, deviceKey: key, backupPassword: pass);
    if (isEncryptedFile(path)) {
      if (key == null) {
        throw VaultLocked('The records on this computer are encrypted, and this computer\'s key is not here (Windows was '
            'reinstalled, or this is another account or computer). Nothing was changed. Restore a backup with its backup password.');
      }
      if (!keyOpens(path, key)) {
        throw VaultLocked('The records on this computer are encrypted with another key than the one this computer keeps. '
            'Nothing was changed. Restore a backup with its backup password.');
      }
      return (AppDatabase.file(path, key: key), vault);
    }
    final db = AppDatabase.file(path);
    // the device has a key but the file is plain: switched on and stopped half-way, a restore, or a fresh start
    if (key != null) db.rekey(key);
    return (db, vault);
  }

  /// Encrypts the records with a new key kept by the system; backups from now on are locked with [password].
  /// The key is saved and read back before the file is encrypted with it.
  Future<void> switchOn(AppDatabase db, String password) async {
    if (on) return;
    final key = newDeviceKey();
    await store.write(_backupPassName, password);
    await store.write(_deviceKeyName, key);
    if (await store.read(_deviceKeyName) != key) throw StateError('The system did not keep the key, so nothing was encrypted');
    db.rekey(key);
    deviceKey = key;
    backupPassword = password;
  }

  /// Turns the records back to a plain file, then forgets the key.
  Future<void> switchOff(AppDatabase db) async {
    if (!on) return;
    db.rekey(null);
    await store.write(_deviceKeyName, null);
    await store.write(_backupPassName, null);
    deviceKey = null;
    backupPassword = null;
  }

  Future<void> changeBackupPassword(String password) async {
    await store.write(_backupPassName, password);
    backupPassword = password;
  }
}
