import 'dart:convert';
import 'dart:io';

import 'database.dart';
import 'storage_log.dart';

/// Outside weather from Open-Meteo (free, no key): the card on the cold-chain page, advice for keeping medicines
/// safe, and a record every six hours per branch.

typedef TextFetch = Future<String?> Function(Uri uri);

/// Reads an address as text; null when the service says there is nothing there.
Future<String?> fetchText(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) throw HttpException('The weather service answered ${res.statusCode}');
    return body;
  } finally {
    client.close(force: true);
  }
}

class WeatherPlace {
  const WeatherPlace(this.name, this.lat, this.lon);
  final String name;
  final double lat;
  final double lon;

  static const kampala = WeatherPlace('Kampala', 0.3476, 32.5825);

  factory WeatherPlace.read(AppDatabase db) {
    final v = db.setting('weather.place');
    if (v is Map && v['name'] is String && v['lat'] is num && v['lon'] is num) {
      return WeatherPlace(v['name']! as String, (v['lat']! as num).toDouble(), (v['lon']! as num).toDouble());
    }
    return kampala;
  }

  void save(AppDatabase db) => db.setSetting('weather.place', {'name': name, 'lat': lat, 'lon': lon});

  @override
  bool operator ==(Object other) => other is WeatherPlace && other.name == name && other.lat == lat && other.lon == lon;
  @override
  int get hashCode => Object.hash(name, lat, lon);
}

class WeatherNow {
  const WeatherNow({
    required this.place,
    required this.temp,
    required this.feelsLike,
    required this.humidity,
    required this.wind,
    required this.code,
    required this.todayMin,
    required this.todayMax,
    required this.rainToday,
    required this.rainTomorrow,
  });
  final String place;
  final double temp;
  final double feelsLike;
  final int humidity;
  final double wind; // km/h
  final int code;
  final double todayMin;
  final double todayMax;
  final int rainToday; // chance, %
  final int rainTomorrow;

  String get condition => weatherWords(code);

  static Uri forecastUri(WeatherPlace p) => Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': '${p.lat}',
        'longitude': '${p.lon}',
        'current': 'temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m',
        'daily': 'temperature_2m_max,temperature_2m_min,precipitation_probability_max',
        'timezone': 'auto',
        'forecast_days': '2',
      });

  /// Reads Open-Meteo's answer; throws FormatException when it is not one.
  factory WeatherNow.parse(String place, String body) {
    final j = jsonDecode(body);
    if (j is! Map || j['current'] is! Map || j['daily'] is! Map) throw const FormatException('Not a weather forecast');
    final c = j['current'] as Map;
    final d = j['daily'] as Map;
    double n(Object? v) => v is num ? v.toDouble() : throw const FormatException('A figure is missing');
    double at(String key, int i) {
      final l = d[key];
      return l is List && l.length > i ? n(l[i]) : throw const FormatException('A daily figure is missing');
    }

    int rain(int i) {
      final l = d['precipitation_probability_max'];
      return l is List && l.length > i && l[i] is num ? (l[i] as num).round() : 0;
    }

    return WeatherNow(
      place: place,
      temp: n(c['temperature_2m']),
      feelsLike: n(c['apparent_temperature']),
      humidity: n(c['relative_humidity_2m']).round(),
      wind: n(c['wind_speed_10m']),
      code: n(c['weather_code']).round(),
      todayMin: at('temperature_2m_min', 0),
      todayMax: at('temperature_2m_max', 0),
      rainToday: rain(0),
      rainTomorrow: rain(1),
    );
  }

  /// What to do about the weather to keep the medicines safe; empty when nothing needs doing.
  List<String> advice(StorageLimits l) {
    final hottest = temp > todayMax ? temp : todayMax;
    return [
      if (hottest * 10 >= l.hot)
        'Hot: keep the shop cool, the blinds down and the fridge door shut. Check the room temperature this afternoon.'
      else if (hottest * 10 >= l.roomMax)
        'Warm outside: keep heat-sensitive medicines below ${tenths(l.roomMax)} °C, away from windows.',
      if (humidity >= l.humidityMax) 'Humid: keep containers closed and tablets in their packs.',
      if (rainToday >= 60) 'Rain likely today ($rainToday%): keep stock off the floor near the door.'
      else if (rainTomorrow >= 60) 'Rain likely tomorrow ($rainTomorrow%).',
    ];
  }
}

/// WMO weather codes in plain words.
String weatherWords(int code) => switch (code) {
      0 => 'Clear sky',
      1 => 'Mostly clear',
      2 => 'Partly cloudy',
      3 => 'Cloudy',
      45 || 48 => 'Fog',
      51 || 53 || 55 || 56 || 57 => 'Drizzle',
      61 || 63 || 66 => 'Rain',
      65 || 67 => 'Heavy rain',
      71 || 73 || 75 || 77 => 'Snow',
      80 || 81 => 'Showers',
      82 => 'Heavy showers',
      85 || 86 => 'Snow showers',
      95 => 'Thunderstorm',
      96 || 99 => 'Thunderstorm with hail',
      _ => 'Weather code $code',
    };

/// The six-hour slot a time falls in: 2026-12-13T06.
String weatherSlot(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}T${(t.hour ~/ 6 * 6).toString().padLeft(2, '0')}';

class Weather {
  Weather(this.db, {TextFetch? fetch}) : fetch = fetch ?? fetchText;
  final AppDatabase db;
  final TextFetch fetch;

  Future<WeatherNow> now(WeatherPlace place) async {
    final body = await fetch(WeatherNow.forecastUri(place));
    if (body == null) throw const FormatException('No forecast for that place');
    return WeatherNow.parse(place.name, body);
  }

  /// Keeps one record per branch per six hours; a second in the same slot is ignored. True when it was kept.
  bool log(String branchId, WeatherNow w, DateTime at) {
    final before = db.select('SELECT 1 FROM weather_log WHERE branch_id = ? AND slot = ?', [branchId, weatherSlot(at)]).isNotEmpty;
    if (before) return false;
    db.execute('INSERT INTO weather_log (branch_id, slot, temp_tenths, humidity, rain_pct, summary, at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [branchId, weatherSlot(at), (w.temp * 10).round(), w.humidity, w.rainToday, w.condition, at.millisecondsSinceEpoch]);
    return true;
  }

  /// Towns that match a name, for picking the weather place.
  Future<List<WeatherPlace>> search(String name) async {
    final q = name.trim();
    if (q.length < 2) return const [];
    final body = await fetch(Uri.https('geocoding-api.open-meteo.com', '/v1/search', {'name': q, 'count': '6', 'language': 'en'}));
    if (body == null) return const [];
    final j = jsonDecode(body);
    final results = j is Map ? j['results'] : null;
    if (results is! List) return const [];
    return [
      for (final r in results)
        if (r is Map && r['name'] is String && r['latitude'] is num && r['longitude'] is num)
          WeatherPlace(
            [r['name'], if (r['admin1'] is String) r['admin1'], if (r['country'] is String) r['country']].join(', '),
            (r['latitude'] as num).toDouble(),
            (r['longitude'] as num).toDouble(),
          ),
    ];
  }
}
