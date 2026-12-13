import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/clock.dart';
import '../../data/storage_log.dart';
import '../../data/weather.dart';
import '../../state/app_state.dart';
import '../money/money_widgets.dart' show pickField;
import '../theme.dart';
import '../widgets/page_frame.dart';
import '../widgets/table.dart';
import 'supplier_returns_page.dart' show returnsOutputProvider;
import '../widgets/dispose_later.dart';
import '../widgets/glass.dart';
import '../widgets/common.dart';

/// How the weather is read; tests give a fixed answer.
final weatherFetchProvider = Provider<TextFetch>((ref) => fetchText);

/// Stock > Cold chain and weather: fridge, room and store temperatures recorded by hand against safe ranges, with the
/// weather outside and what it means for the medicines.
class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});
  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> {
  Period _period = recall('storage.period1', Period.week);
  String _chart = 'fridge';
  WeatherNow? _weather;
  String? _weatherProblem;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    final db = ref.read(databaseProvider);
    final w = Weather(db, fetch: ref.read(weatherFetchProvider));
    try {
      final now = await w.now(WeatherPlace.read(db));
      if (!mounted) return;
      w.log(ref.read(sessionProvider).branchId, now, ref.read(clockProvider)());
      setState(() {
        _weather = now;
        _weatherProblem = null;
      });
    } catch (_) {
      if (mounted) setState(() => _weatherProblem = 'The weather could not be read. Is this computer online?');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _record() async {
    final temp = TextEditingController();
    final humidity = TextEditingController();
    final note = TextEditingController();
    var place = 'fridge';
    StorageSaved? saved;
    await showGlass<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Record a temperature',
          saveLabel: 'Record it',
          onSave: () {
            final t = parseTenths(temp.text);
            if (t == null) return 'Enter the temperature, such as 5.5';
            final h = humidity.text.trim().isEmpty ? null : int.tryParse(humidity.text.trim());
            if (humidity.text.trim().isNotEmpty && h == null) return 'Humidity is a whole number, such as 60';
            try {
              saved = StorageLog(ref.read(databaseProvider)).add(ref.read(sessionProvider),
                  place: place, tempTenths: t, humidity: h, note: note.text, now: ref.read(clockProvider)());
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StateError catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            pickField<String>('Where', place, [for (final p in storagePlaces) (p, placeName(p))], (v) => set(() => place = v)),
            Row(children: [
              Expanded(child: Field('Temperature, °C', temp, required: true, autofocus: true, hint: '5.5')),
              const SizedBox(width: 12),
              Expanded(child: Field('Humidity, %', humidity, digits: true, hint: 'If you have a meter')),
            ]),
            Field('Note', note, hint: 'Optional'),
          ]),
        ),
      ),
    );
    for (final t in [temp, humidity, note]) {
      disposeLater(t.dispose);
    }
    final s = saved;
    if (s == null || !mounted) return;
    notify(context, s.inRange ? 'Recorded. It is within the safe range.' : 'Out of the safe range (${s.safeRange}). Move the stock if it stays this way.',
        problem: !s.inRange);
  }

  Future<void> _strike(StorageReading r) async {
    final why = TextEditingController();
    await showGlass<void>(
      context: context,
      builder: (c) => SaveDialog(
        title: 'Strike out this reading',
        saveLabel: 'Strike it out',
        danger: true,
        onSave: () {
          try {
            StorageLog(ref.read(databaseProvider)).strike(ref.read(sessionProvider), r.id, why: why.text, now: ref.read(clockProvider)());
            ref.read(dataVersionProvider.notifier).bump();
            return null;
          } on StateError catch (e) {
            return e.message;
          }
        },
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${placeName(r.place)} ${tenths(r.tempTenths)} °C. It stays on the record, marked struck out.', style: quietCell),
          const SizedBox(height: 12),
          Field('Why is it wrong?', why, autofocus: true),
        ]),
      ),
    );
    disposeLater(why.dispose);
  }

  Future<void> _limits() async {
    final db = ref.read(databaseProvider);
    final l = StorageLimits.read(db);
    final fMin = TextEditingController(text: tenths(l.fridgeMin));
    final fMax = TextEditingController(text: tenths(l.fridgeMax));
    final room = TextEditingController(text: tenths(l.roomMax));
    final hum = TextEditingController(text: '${l.humidityMax}');
    final hot = TextEditingController(text: tenths(l.hot));
    final place = TextEditingController(text: WeatherPlace.read(db).name);
    var picked = WeatherPlace.read(db);
    var found = <WeatherPlace>[];
    await showGlass<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SaveDialog(
          title: 'Safe ranges and weather place',
          width: 560,
          onSave: () {
            final v = [fMin, fMax, room, hot].map((t) => parseTenths(t.text)).toList();
            final h = int.tryParse(hum.text.trim());
            if (v.contains(null) || h == null) return 'Every limit needs a number';
            try {
              StorageLimits(fridgeMin: v[0]!, fridgeMax: v[1]!, roomMax: v[2]!, humidityMax: h, hot: v[3]!).save(db);
              picked.save(db);
              ref.read(dataVersionProvider.notifier).bump();
              return null;
            } on StateError catch (e) {
              return e.message;
            }
          },
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Field('Fridge lowest, °C', fMin)),
              const SizedBox(width: 12),
              Expanded(child: Field('Fridge highest, °C', fMax)),
            ]),
            Row(children: [
              Expanded(child: Field('Room and store highest, °C', room)),
              const SizedBox(width: 12),
              Expanded(child: Field('Humidity highest, %', hum, digits: true)),
            ]),
            Field('Warn that it is hot outside from, °C', hot),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Field('Weather for', place, hint: 'A town')),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: OutlinedButton(
                  onPressed: () async {
                    try {
                      final r = await Weather(db, fetch: ref.read(weatherFetchProvider)).search(place.text);
                      set(() => found = r);
                    } catch (_) {
                      set(() => found = const []);
                    }
                  },
                  child: const Text('Find'),
                ),
              ),
            ]),
            for (final p in found)
              ListTile(
                dense: true,
                title: Text(p.name),
                trailing: p == picked ? Icon(Icons.check, color: Palette.good) : null,
                onTap: () => set(() {
                  picked = p;
                  place.text = p.name;
                }),
              ),
            Text('Now: ${picked.name}', style: quietCell),
          ]),
        ),
      ),
    );
    for (final t in [fMin, fMax, room, hum, hot, place]) {
      disposeLater(t.dispose);
    }
    if (mounted) _refresh();
  }

  Future<void> _csv(StorageLog log, List<StorageReading> rows, String from) async {
    final path = await ref.read(returnsOutputProvider)('Cold chain from $from.csv', log.csv(rows));
    if (mounted) notify(context, 'Saved $path');
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final db = ref.watch(databaseProvider);
    final session = ref.watch(sessionProvider);
    final log = StorageLog(db);
    final limits = StorageLimits.read(db);
    final (from, to) = _period.range(ref.watch(clockProvider)());
    final rows = log.list(from: from, to: to);
    final latest = log.latest();
    final today = dayOf(ref.watch(clockProvider)());
    final todayCount = rows.where((r) => dayOf(r.at) == today && r.struckWhy == null).length;
    final outCount = rows.where((r) => !r.inRange && r.struckWhy == null).length;
    final counted = rows.where((r) => r.struckWhy == null).length;
    final time = DateFormat('d MMM, HH:mm');

    Figure place(String p) {
      final r = latest[p];
      return Figure(placeName(p), r == null ? 'None yet' : '${tenths(r.tempTenths)} °C',
          note: r == null ? 'Safe: ${limits.safeRange(p)}' : '${time.format(r.at)}${r.humidity == null ? '' : ', ${r.humidity}%'}',
          tone: r == null ? null : (r.inRange ? Palette.good : Palette.bad));
    }

    return PageFrame(
      title: 'Cold chain and weather',
      trailing: Row(children: [
        PeriodPicker(value: _period, onChanged: (p) => setState(() => _period = keep('storage.period1', p)),
            options: const [Period.today, Period.week, Period.month, Period.lastMonth]),
        const SizedBox(width: 8),
        IconButton(tooltip: 'Save as CSV', onPressed: rows.isEmpty ? null : () => _csv(log, rows, from), icon: const Icon(Icons.download_outlined)),
        if (session.can('settings'))
          IconButton(tooltip: 'Safe ranges and weather place', onPressed: _limits, icon: const Icon(Icons.tune)),
        const SizedBox(width: 4),
        FilledButton.icon(onPressed: _record, icon: const Icon(Icons.thermostat), label: const Text('Record')),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 3,
            child: Column(children: [ // two by two, so each card has room for its note beside the weather
              FigureRow([place('fridge'), place('room')]),
              const SizedBox(height: 14),
              FigureRow([
                place('store'),
                Figure('Readings this period', '$counted',
                    note: '$todayCount today · ${outCount == 0 ? 'none' : '$outCount'} out of range',
                    tone: outCount == 0 ? null : Palette.bad),
              ]),
            ]),
          ),
          const SizedBox(width: 16),
          SizedBox(width: 330, child: _WeatherCard(weather: _weather, problem: _weatherProblem, loading: _loading, limits: limits, onRefresh: _refresh)),
        ]),
        const SizedBox(height: 14),
        SizedBox(
          height: 170,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Text('Last 30 readings', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const Spacer(),
              SegmentedButton<String>(
                segments: [for (final p in ['fridge', 'room', 'store']) ButtonSegment(value: p, label: Text(placeName(p)))],
                selected: {_chart},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _chart = s.first),
              ),
            ]),
            const SizedBox(height: 6),
            Expanded(child: _Trend(readings: log.trend(_chart), band: limits.band(_chart))),
          ]),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: RowList<StorageReading>(
            cols: const [Col('When', width: 130), Col('Where', width: 90), Col('°C', width: 70, right: true), Col('Humidity', width: 90, right: true),
              Col('Recorded by', flex: 2), Col('Note', flex: 3), Col('', width: 120)],
            rows: rows,
            emptyIcon: Icons.thermostat,
            emptyAction: OutlinedButton.icon(onPressed: _record, icon: const Icon(Icons.thermostat), label: const Text('Record')),
            empty: 'No readings in this time. Record the fridge and the room at least twice a day.',
            cells: (r) {
              final struck = r.struckWhy != null;
              final style = struck
                  ? TextStyle(fontSize: 15.5, color: Palette.faint, decoration: TextDecoration.lineThrough)
                  : TextStyle(fontSize: 15.5, color: r.inRange ? Palette.ink : Palette.bad, fontWeight: r.inRange ? null : FontWeight.w600);
              return [
                cellText(time.format(r.at), style: quietCell),
                cellText(placeName(r.place)),
                cellText(tenths(r.tempTenths), right: true, style: style),
                cellText(r.humidity == null ? '' : '${r.humidity}%', right: true, style: style),
                cellText(r.by, style: quietCell),
                cellText(struck ? 'Struck out: ${r.struckWhy}' : r.note, style: quietCell),
                if (!struck && session.can('stock_edit'))
                  Align(alignment: Alignment.centerRight, child: TextButton(style: dangerText(), onPressed: () => _strike(r), child: const Text('Strike out')))
                else if (!r.inRange && !struck)
                  Align(alignment: Alignment.centerRight, child: Tag('Out of range', colour: Palette.bad))
                else
                  const SizedBox.shrink(),
              ];
            },
          ),
        ),
      ]),
    );
  }
}

class _WeatherCard extends StatelessWidget {
  const _WeatherCard({required this.weather, required this.problem, required this.loading, required this.limits, required this.onRefresh});
  final WeatherNow? weather;
  final String? problem;
  final bool loading;
  final StorageLimits limits;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final advice = w?.advice(limits) ?? const <String>[];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: Palette.softBox(radius: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(w == null ? 'Weather' : 'Weather in ${w.place.split(',').first}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          SizedBox(
            width: 36,
            height: 32,
            child: loading
                ? const Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton(tooltip: 'Read the weather again', padding: EdgeInsets.zero, onPressed: onRefresh, icon: const Icon(Icons.refresh, size: 20)),
          ),
        ]),
        if (w == null)
          Text(problem ?? 'Reading the weather...', style: quietCell)
        else ...[
          Text('${w.temp.round()} °C, ${w.condition.toLowerCase()}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          Text('Feels ${w.feelsLike.round()} °C, humidity ${w.humidity}%, wind ${w.wind.round()} km/h', style: quietCell),
          Text('Today ${w.todayMin.round()} to ${w.todayMax.round()} °C, rain ${w.rainToday}%', style: quietCell),
          for (final a in advice)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(a, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Palette.amber)),
            ),
        ],
      ]),
    );
  }
}

/// The readings at one place as a line, with the safe band shaded and readings outside it marked.
class _Trend extends StatelessWidget {
  const _Trend({required this.readings, required this.band});
  final List<StorageReading> readings;
  final (int, int)? band;

  @override
  Widget build(BuildContext context) {
    if (readings.length < 2) {
      return Center(child: Text('The line appears after two readings', style: quietCell));
    }
    return CustomPaint(painter: _TrendPainter(readings, band), size: Size.infinite);
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.readings, this.band);
  final List<StorageReading> readings;
  final (int, int)? band;

  @override
  void paint(Canvas canvas, Size size) {
    final values = readings.map((r) => r.tempTenths).toList();
    var lo = values.reduce((a, b) => a < b ? a : b);
    var hi = values.reduce((a, b) => a > b ? a : b);
    final b = band;
    if (b != null) {
      lo = lo < b.$1 ? lo : b.$1;
      hi = hi > b.$2 ? hi : b.$2;
    }
    lo -= 10;
    hi += 10;
    const left = 34.0;
    final w = size.width - left - 8;
    final h = size.height - 8;
    double y(int v) => 4 + h - (v - lo) / (hi - lo) * h;
    double x(int i) => left + (readings.length == 1 ? w / 2 : i * w / (readings.length - 1));
    final label = TextPainter(textDirection: TextDirection.ltr);
    void axis(int v) {
      label
        ..text = TextSpan(text: tenths(v), style: TextStyle(fontSize: 11, fontFamily: 'Inter', color: Palette.quiet))
        ..layout();
      label.paint(canvas, Offset(left - 6 - label.width, y(v) - label.height / 2));
    }

    if (b != null) {
      canvas.drawRect(Rect.fromLTRB(left, y(b.$2), left + w, y(b.$1)), Paint()..color = Palette.good.withValues(alpha: 0.08));
      axis(b.$1);
      axis(b.$2);
    }
    final path = Path()..moveTo(x(0), y(values[0]));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(x(i), y(values[i]));
    }
    canvas.drawPath(path, Paint()
      ..color = Palette.accent
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke);
    for (var i = 0; i < values.length; i++) {
      final out = !readings[i].inRange;
      canvas.drawCircle(Offset(x(i), y(values[i])), out ? 4.5 : 2.5, Paint()..color = out ? Palette.bad : Palette.accent);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.readings != readings || old.band != band;
}
