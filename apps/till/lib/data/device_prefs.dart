import 'database.dart';

/// Choices that belong to this computer, not the pharmacy (a list or calendar view, say). Kept in the meta table,
/// which never syncs.
String? devicePref(AppDatabase db, String key) {
  final r = db.select('SELECT value FROM meta WHERE key = ?', ['device.$key']);
  return r.isEmpty ? null : r.first['value']! as String;
}

void setDevicePref(AppDatabase db, String key, String value) =>
    db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', ['device.$key', value]);
