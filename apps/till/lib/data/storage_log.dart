import '../core/clock.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';

/// The cold chain: room, fridge and store temperatures recorded by hand, per branch, with the safe ranges the
/// pharmacy sets. A reading is never changed or removed; someone who may edit stock can strike one out with a reason.

const storagePlaces = ['room', 'fridge', 'store', 'outside'];

String placeName(String place) => switch (place) {
      'room' => 'Room',
      'fridge' => 'Fridge',
      'store' => 'Store',
      _ => 'Outside',
    };

/// Safe ranges, in tenths of a degree, and the humidity limit.
class StorageLimits {
  const StorageLimits({this.fridgeMin = 20, this.fridgeMax = 80, this.roomMax = 250, this.humidityMax = 65, this.hot = 300});
  final int fridgeMin;
  final int fridgeMax;
  final int roomMax;
  final int humidityMax;

  /// Outside temperature at which the weather card warns that it is hot.
  final int hot;

  /// The room and the store may be as cool as 10 degrees below their limit (15 to 25 by default).
  int get roomMin => roomMax - 100;

  factory StorageLimits.read(AppDatabase db) {
    const d = StorageLimits();
    int pick(String key, int fallback) {
      final v = db.setting(key);
      return v is int ? v : fallback;
    }

    final l = StorageLimits(
      fridgeMin: pick('storage.fridge_min', d.fridgeMin),
      fridgeMax: pick('storage.fridge_max', d.fridgeMax),
      roomMax: pick('storage.room_max', d.roomMax),
      humidityMax: pick('storage.humidity_max', d.humidityMax),
      hot: pick('storage.hot', d.hot),
    );
    return l.problem == null ? l : d;
  }

  /// Why these limits make no sense, or null.
  String? get problem {
    if (fridgeMin >= fridgeMax) return 'The fridge lowest must be below its highest';
    if (fridgeMin < -200 || fridgeMax > 200) return 'Fridge limits must be between -20 and 20 degrees';
    if (roomMax < 150 || roomMax > 400) return 'The room limit must be between 15 and 40 degrees';
    if (humidityMax < 20 || humidityMax > 100) return 'The humidity limit must be between 20 and 100%';
    if (hot < 200 || hot > 500) return 'The hot warning must be between 20 and 50 degrees';
    return null;
  }

  void save(AppDatabase db) {
    final p = problem;
    if (p != null) throw StateError(p);
    db.setSetting('storage.fridge_min', fridgeMin);
    db.setSetting('storage.fridge_max', fridgeMax);
    db.setSetting('storage.room_max', roomMax);
    db.setSetting('storage.humidity_max', humidityMax);
    db.setSetting('storage.hot', hot);
  }

  /// The safe band for a place, in tenths; null outside, where any reading is fine.
  (int, int)? band(String place) => switch (place) {
        'fridge' => (fridgeMin, fridgeMax),
        'room' || 'store' => (roomMin, roomMax),
        _ => null,
      };

  bool inRange(String place, int tempTenths, int? humidity) {
    final b = band(place);
    if (b == null) return true;
    if (tempTenths < b.$1 || tempTenths > b.$2) return false;
    return humidity == null || humidity <= humidityMax;
  }

  /// "2 to 8 C", and the humidity limit where it applies.
  String safeRange(String place) {
    final b = band(place);
    if (b == null) return 'any temperature';
    final t = '${tenths(b.$1)} to ${tenths(b.$2)} °C';
    return place == 'fridge' ? t : '$t, humidity up to $humidityMax%';
  }
}

/// 45 → "4.5", 250 → "25", -15 → "-1.5".
String tenths(int t) {
  final neg = t < 0;
  final a = t.abs();
  final s = a % 10 == 0 ? '${a ~/ 10}' : '${a ~/ 10}.${a % 10}';
  return neg ? '-$s' : s;
}

/// "4.5" or "4,5" → 45; null when it is not a temperature.
int? parseTenths(String text) {
  final t = text.trim().replaceAll(',', '.');
  final v = double.tryParse(t);
  if (v == null || v.isNaN || v.isInfinite) return null;
  return (v * 10).round();
}

class StorageReading {
  const StorageReading(this.id, this.place, this.tempTenths, this.humidity, this.inRange, this.note, this.at, this.by, this.struckWhy);
  final String id;
  final String place;
  final int tempTenths;
  final int? humidity;
  final bool inRange;
  final String note;
  final DateTime at;
  final String by;

  /// Why it was struck out; null for a reading that stands.
  final String? struckWhy;
}

class StorageSaved {
  const StorageSaved(this.id, this.inRange, this.safeRange);
  final String id;
  final bool inRange;
  final String safeRange;
}

class StorageLog {
  StorageLog(this.db);
  final AppDatabase db;

  StorageSaved add(Session session,
      {required String place, required int tempTenths, int? humidity, String note = '', required DateTime now}) {
    if (!storagePlaces.contains(place)) throw ArgumentError('Pick where the reading was taken');
    if (tempTenths < -400 || tempTenths > 700) throw StateError('That temperature cannot be right');
    if (humidity != null && (humidity < 0 || humidity > 100)) throw StateError('Humidity is between 0 and 100%');
    if (note.trim().length > 200) throw StateError('Keep the note under 200 letters');
    final limits = StorageLimits.read(db);
    final ok = limits.inRange(place, tempTenths, humidity);
    final id = newId();
    db.transaction(() {
      db.execute(
          'INSERT INTO storage_reading (id, branch_id, place, temp_tenths, humidity, in_range, note, at, day, user_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, session.branchId, place, tempTenths, humidity, ok ? 1 : 0, note.trim(), now.millisecondsSinceEpoch, dayOf(now), session.userId]);
      recordChange(db, now, session.tillCode, 'storage_reading', id, rowOf(db, 'storage_reading', id));
      if (!ok) {
        audit(db,
            userId: session.userId,
            action: 'storage.out_of_range',
            summary: 'Storage temperature out of range: ${placeName(place)} ${tenths(tempTenths)} °C'
                '${humidity == null ? '' : ', $humidity% humidity'} (safe: ${limits.safeRange(place)})',
            entity: 'storage_reading',
            entityId: id,
            now: now);
      }
    });
    return StorageSaved(id, ok, limits.safeRange(place));
  }

  void strike(Session session, String id, {required String why, required DateTime now}) {
    if (!session.can('stock_edit')) throw StateError('Only someone who may edit stock can strike out a reading');
    if (why.trim().isEmpty) throw StateError('Say why the reading is wrong');
    db.transaction(() {
      final r = db.select('SELECT place, temp_tenths, struck_at FROM storage_reading WHERE id = ?', [id]);
      if (r.isEmpty) throw StateError('That reading is not here');
      if (r.first['struck_at'] != null) throw StateError('That reading is already struck out');
      db.execute('UPDATE storage_reading SET struck_at = ?, struck_by = ?, struck_why = ? WHERE id = ?',
          [now.millisecondsSinceEpoch, session.userId, why.trim(), id]);
      recordChange(db, now, session.tillCode, 'storage_reading', id, rowOf(db, 'storage_reading', id));
      audit(db,
          userId: session.userId,
          action: 'storage.struck',
          summary: 'Struck out a ${placeName(r.first['place']! as String).toLowerCase()} reading of '
              '${tenths(r.first['temp_tenths']! as int)} C: ${why.trim()}',
          entity: 'storage_reading',
          entityId: id,
          now: now);
    });
  }

  /// Readings between two days, newest first.
  List<StorageReading> list({required String from, required String to, String? place}) => [
        for (final r in db.select(
            'SELECT s.*, u.name AS who FROM storage_reading s JOIN app_user u ON u.id = s.user_id '
            'WHERE s.day BETWEEN ? AND ? ${place == null ? '' : 'AND s.place = ?'} ORDER BY s.at DESC',
            [from, to, ?place]))
          _reading(r),
      ];

  /// The last standing reading at each place.
  Map<String, StorageReading> latest() => {
        for (final r in db.select('SELECT s.*, u.name AS who FROM storage_reading s JOIN app_user u ON u.id = s.user_id '
            'WHERE s.struck_at IS NULL AND s.at = (SELECT MAX(at) FROM storage_reading x WHERE x.place = s.place AND x.struck_at IS NULL)'))
          r['place']! as String: _reading(r),
      };

  /// The last [n] standing readings at a place, oldest first, for the trend line.
  List<StorageReading> trend(String place, {int n = 30}) => [
        for (final r in db
            .select('SELECT s.*, u.name AS who FROM storage_reading s JOIN app_user u ON u.id = s.user_id '
                'WHERE s.place = ? AND s.struck_at IS NULL ORDER BY s.at DESC LIMIT ?', [place, n])
            .reversed)
          _reading(r),
      ];

  /// Whether the last standing room or fridge reading was out of range, for the alerts bell.
  bool lastOutOfRange() => latest().values.any((r) => !r.inRange);

  String csv(List<StorageReading> rows) {
    String q(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    final b = StringBuffer('Time,Place,Temperature C,Humidity %,In range,Recorded by,Note,Struck out\n');
    for (final r in rows) {
      final at = r.at;
      final t = '${dayOf(at)} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
      b.writeln([t, placeName(r.place), tenths(r.tempTenths), r.humidity?.toString() ?? '', r.inRange ? 'yes' : 'no', q(r.by),
        q(r.note), q(r.struckWhy ?? '')].join(','));
    }
    return b.toString();
  }

  StorageReading _reading(Map<String, Object?> r) => StorageReading(
        r['id']! as String,
        r['place']! as String,
        r['temp_tenths']! as int,
        r['humidity'] as int?,
        (r['in_range']! as int) == 1,
        r['note']! as String,
        DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
        r['who']! as String,
        r['struck_at'] == null ? null : r['struck_why']! as String,
      );
}
