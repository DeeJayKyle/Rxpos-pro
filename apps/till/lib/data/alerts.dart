import '../core/clock.dart';
import 'calendar.dart';
import 'care.dart';
import 'database.dart';
import 'device_prefs.dart';
import 'losses.dart';
import 'reports.dart';
import 'safety.dart';
import 'sales.dart';
import 'stock.dart';
import 'storage_log.dart';

/// How soon an alert wants someone.
enum AlertLevel {
  urgent('Urgent'),
  attention('Needs attention'),
  info('For information');

  const AlertLevel(this.label);
  final String label;
}

/// One thing worth knowing today: what, why, and the page that deals with it.
class Alert {
  const Alert(this.kind, this.level, this.title, this.why, this.page, this.count);
  final String kind;
  final AlertLevel level;
  final String title;
  final String why;
  final String page;
  final int count;

  /// Changes when the alert grows, so a bigger one counts as new again.
  String get key => '$kind:$count';

  /// The topic it belongs to in the bell: expiry, stock, cold chain and storage, refills, or today's other business.
  AlertGroup get group => switch (kind) {
        'expired' || 'expiring' => AlertGroup.expiry,
        'low' || 'slow' || 'loss' || 'no_delivery' || 'order_day' => AlertGroup.stock,
        'storage' || 'hot' || 'rain' => AlertGroup.coldChain,
        'refills' => AlertGroup.refills,
        _ => AlertGroup.today,
      };
}

enum AlertGroup {
  expiry('Expiry'),
  stock('Stock'),
  coldChain('Cold chain and storage'),
  refills('Refills'),
  today('Today');

  const AlertGroup(this.label);
  final String label;
}

/// Alerts by topic, the topic with the most pressing alert first; within a topic, most pressing first.
List<(AlertGroup, List<Alert>)> groupAlerts(List<Alert> alerts) {
  final by = <AlertGroup, List<Alert>>{};
  for (final a in alerts) {
    by.putIfAbsent(a.group, () => []).add(a);
  }
  int worst(List<Alert> l) => l.map((a) => a.level.index).reduce((x, y) => x < y ? x : y);
  final out = [for (final e in by.entries) (e.key, e.value..sort((a, b) => a.level.index.compareTo(b.level.index)))];
  out.sort((a, b) {
    final w = worst(a.$2).compareTo(worst(b.$2));
    return w != 0 ? w : a.$1.index.compareTo(b.$1.index);
  });
  return out;
}

String countWord(int n) => n >= 10 ? '10+' : '$n';

/// Today's alerts for the person signed in, worked out from the records; nothing is stored but what was read.
class Alerts {
  Alerts(this.db);
  final AppDatabase db;

  List<Alert> today(Session s, {required DateTime now, required Settings settings}) {
    final today = dayOf(now);
    final out = <Alert>[];
    String plus(int days) => dayOf(DateTime.parse(today).add(Duration(days: days)));

    if (s.can('stock_view')) {
      final control = StockControl(db);
      final expired = control.expiring(plus(-1));
      if (expired.isNotEmpty) {
        out.add(Alert('expired', AlertLevel.urgent, '${expired.length} expired batch${expired.length == 1 ? '' : 'es'} still in stock',
            'They cannot be sold. Take them off the shelf and write them off.', 'stock.expiry', expired.length));
      }
      final warn = settings.expiryWarnDays < 30 ? settings.expiryWarnDays : 30;
      final soon = [for (final e in control.expiring(plus(warn))) if (e.expiry.compareTo(today) >= 0) e];
      if (soon.isNotEmpty) {
        out.add(Alert('expiring', AlertLevel.attention, '${soon.length} batch${soon.length == 1 ? '' : 'es'} expire within $warn days',
            'Sell these first, or return them to the supplier while you still can.', 'stock.expiry', soon.length));
      }
      final low = [for (final p in Medicines(db).list(filter: 'low')) if (p.reorderLevel > 0) p];
      final out0 = low.where((p) => p.stock <= 0).length;
      if (low.isNotEmpty) {
        out.add(Alert('low', out0 > 0 ? AlertLevel.attention : AlertLevel.info,
            out0 > 0 ? '${low.length} medicine${low.length == 1 ? '' : 's'} low, $out0 run out' : '${low.length} medicines at or below their reorder level',
            'Order them before clients are turned away.', 'stock.reorder', low.length));
      }
      final reading = StorageLog(db).latest().values.where((r) => !r.inRange).toList();
      if (reading.isNotEmpty) {
        final places = reading.map((r) => placeName(r.place).toLowerCase()).join(' and ');
        out.add(Alert('storage', AlertLevel.urgent, 'The last $places reading is out of range',
            'Check the ${reading.first.place == 'fridge' ? 'fridge door and power' : 'room'}, then record it again.', 'stock.storage', reading.length));
      }
    }
    if (s.can('receive')) {
      final last = db.select('SELECT MAX(day) AS d FROM purchase').first['d'] as String?;
      if (last != null && DateTime.parse(today).difference(DateTime.parse(last)).inDays >= 7) {
        final days = DateTime.parse(today).difference(DateTime.parse(last)).inDays;
        out.add(Alert('no_delivery', AlertLevel.info, 'No delivery received in $days days',
            'If stock came in, record it so the shelves and the books agree.', 'stock.receive', days));
      }
      if (settings.orderDay != 0 && now.weekday == settings.orderDay) {
        final n = StockControl(db)
            .reorder(today: today, days: settings.orderWindowDays, leadDays: settings.orderLeadDays, coverDays: settings.orderCoverDays)
            .where((r) => r.qty > 0)
            .length;
        out.add(Alert('order_day', AlertLevel.attention, 'Order day: $n medicine${n == 1 ? '' : 's'} on the reorder list',
            'Look over the list and send the purchase orders.', 'stock.reorder', n));
      }
    }
    if (s.can('audit')) {
      final w = lossWatch(db, now: now, dailyLimit: settings.dailyLossLimit);
      if (!w.clear) {
        out.add(Alert('loss', AlertLevel.urgent, 'Loss watch: ${w.overLimit ? 'stock lost today is over the limit' : 'many adjustments in an hour'}',
            '${w.words}. Look at the stock losses.', 'checks.losses', w.overLimit ? (w.lossToday ~/ 1000) : w.busiest!.$2));
      }
    }
    if (s.can('reports')) {
      final slow = Reports(db).slowMovers(today: today, limit: 11);
      if (slow.isNotEmpty) {
        out.add(Alert('slow', AlertLevel.info, '${countWord(slow.length)} medicines have not sold in 90 days',
            'Their money is sitting on the shelf. Consider a promotion or returning them.', 'reports.stock', slow.length));
      }
    }
    if (s.can('customers')) {
      final due = Reminders(db).refillsDue(today, aheadDays: 0);
      if (due.isNotEmpty) {
        out.add(Alert('refills', AlertLevel.info, '${due.length} client${due.length == 1 ? '' : 's'} due for a refill',
            'A short WhatsApp message brings them back before they run out.', 'team.reminders', due.length));
      }
    }
    if (s.can('sell')) {
      final events = [for (final i in TeamCalendar(db).items(from: today, to: today, today: today, refills: false, expiries: false))
        if (i.kind == CalendarKind.event) i];
      if (events.isNotEmpty) {
        final first = events.first;
        out.add(Alert('calendar', AlertLevel.info, events.length == 1 ? 'Today: ${first.title}' : '${events.length} things on the calendar today',
            first.start == null ? 'All day.' : 'The first is at ${first.start}.', 'team.calendar', events.length));
      }
      final held = db.select('SELECT at FROM held_sale ORDER BY at');
      if (held.isNotEmpty) {
        final oldest = DateTime.fromMillisecondsSinceEpoch(held.first['at']! as int);
        final late = now.difference(oldest) > const Duration(hours: 2);
        out.add(Alert('held', late ? AlertLevel.attention : AlertLevel.info,
            '${held.length} held sale${held.length == 1 ? '' : 's'} waiting',
            late ? 'One has waited more than two hours. Finish it or let it go.' : 'Finish them before the shift closes.', 'sell.held', held.length));
      }
      final w = db.select('SELECT temp_tenths, rain_pct FROM weather_log WHERE at >= ? ORDER BY at DESC LIMIT 1',
          [DateTime.parse(today).millisecondsSinceEpoch]);
      if (w.isNotEmpty) {
        final limits = StorageLimits.read(db);
        final t = w.first['temp_tenths']! as int;
        final rain = w.first['rain_pct'] as int?;
        if (t >= limits.hot) {
          out.add(Alert('hot', AlertLevel.info, 'Hot today: ${tenths(t)} C outside',
              'Keep the shop cool and heat-sensitive medicines below ${tenths(limits.roomMax)} C.', 'stock.storage', t ~/ 10));
        }
        if (rain != null && rain >= 60) {
          out.add(Alert('rain', AlertLevel.info, 'Rain likely today ($rain%)', 'Keep deliveries and boxes off the floor and dry.',
              'stock.storage', rain ~/ 10));
        }
      }
    }
    if (s.can('audit')) {
      final over = switch (db.setting('reports.safety_discount')) { final int v => v, _ => 10 };
      final check = safetyCheck(db, plus(-1), overPct: over);
      if (!check.clear) {
        out.add(Alert('safety', AlertLevel.attention, 'Safety check: ${check.count} thing${check.count == 1 ? '' : 's'} from yesterday',
            '${check.words[0].toUpperCase()}${check.words.substring(1)}. Look them over.', 'reports.safety', check.count));
      }
    }
    out.sort((a, b) => a.level.index.compareTo(b.level.index));
    return out;
  }

  /// Alerts already opened today on this computer.
  Set<String> read(String today) {
    final v = devicePref(db, 'alerts.read') ?? '';
    final parts = v.split('|');
    if (parts.length != 2 || parts.first != today) return {};
    return {for (final k in parts.last.split(',')) if (k.isNotEmpty) k};
  }

  void markRead(String today, Iterable<Alert> alerts) => setDevicePref(db, 'alerts.read', '$today|${[...read(today), for (final a in alerts) a.key].toSet().join(',')}');

  /// Kinds already announced with a pop-up today, so each pops up at most once a day.
  Set<String> announced(String today) {
    final v = devicePref(db, 'alerts.announced') ?? '';
    final parts = v.split('|');
    return parts.length == 2 && parts.first == today ? parts.last.split(',').where((k) => k.isNotEmpty).toSet() : {};
  }

  void markAnnounced(String today, String kind) => setDevicePref(db, 'alerts.announced', '$today|${{...announced(today), kind}.join(',')}');
}
