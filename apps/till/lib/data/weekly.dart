import '../core/clock.dart';
import 'database.dart';
import 'reports.dart';

/// The Monday of the week a day falls in, as 2026-12-07.
String mondayOf(DateTime d) => dayOf(DateTime(d.year, d.month, d.day - (d.weekday - DateTime.monday)));

/// A day string moved by a number of days.
String shiftDay(String day, int days) {
  final d = DateTime.utc(int.parse(day.substring(0, 4)), int.parse(day.substring(5, 7)), int.parse(day.substring(8, 10)) + days);
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Change from one figure to another in whole percent. From nothing to something counts as 100%.
int changePct(int before, int now) {
  if (before == 0) return now == 0 ? 0 : 100;
  return ((now - before) * 100 / before.abs()).round();
}

class ItemChange {
  const ItemChange(this.name, this.now, this.before);
  final String name;
  final int now;
  final int before;
  int get pct => changePct(before, now);
}

class WeekFigures {
  const WeekFigures(this.totals, this.days);
  final Totals totals;
  final List<DayLine?> days; // Monday to Sunday; null where nothing was sold
  int get sales => totals.net; // after returns, with VAT
  int get count => totals.sales;
  int get basket => totals.sales == 0 ? 0 : (totals.salesValue / totals.sales).round();
  int get profit => totals.profit;
  int dayValue(int i) => days[i]?.net ?? 0;
}

class WeekSummary {
  const WeekSummary({
    required this.monday,
    required this.now,
    required this.before,
    required this.top,
    required this.stoodOut,
    required this.slowed,
    required this.team,
    required this.methods,
  });
  final String monday;
  final WeekFigures now;
  final WeekFigures before;
  final List<ItemLine> top;
  final List<ItemChange> stoodOut;
  final List<ItemChange> slowed;
  final List<PersonLine> team;
  final Map<String, int> methods;
  String get sunday => shiftDay(monday, 6);
  bool get empty => now.count == 0 && before.count == 0;

  /// The weekday (0 = Monday) that took the most, or null in a week with no sales.
  int? get bestDay {
    int? best;
    for (var i = 0; i < 7; i++) {
      if (now.dayValue(i) > 0 && (best == null || now.dayValue(i) > now.dayValue(best))) best = i;
    }
    return best;
  }
}

const weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

class Weekly {
  Weekly(this.db);
  final AppDatabase db;

  WeekFigures _figures(Reports r, String monday) {
    final sunday = shiftDay(monday, 6);
    final byDay = {for (final d in r.byDay(from: monday, to: sunday)) d.day: d};
    return WeekFigures(r.totals(from: monday, to: sunday), [for (var i = 0; i < 7; i++) byDay[shiftDay(monday, i)]]);
  }

  WeekSummary week(String monday) {
    final r = Reports(db);
    final lastMonday = shiftDay(monday, -7);
    final items = r.byItem(from: monday, to: shiftDay(monday, 6));
    final earlier = {for (final i in r.byItem(from: lastMonday, to: shiftDay(monday, -1))) i.productId: i};
    final changes = [for (final i in items) ItemChange(i.name, i.net, earlier[i.productId]?.net ?? 0)];
    final soldNow = {for (final i in items) i.productId};
    final stood = [for (final c in changes) if (c.now >= 1000 && c.pct > 0) c]..sort((a, b) => b.pct.compareTo(a.pct));
    final slowed = [
      for (final c in changes) if (c.before > 0 && c.pct < -30) c,
      for (final e in earlier.values) if (!soldNow.contains(e.productId) && e.net > 0) ItemChange(e.name, 0, e.net),
    ]..sort((a, b) => a.pct.compareTo(b.pct) != 0 ? a.pct.compareTo(b.pct) : b.before.compareTo(a.before));
    return WeekSummary(
      monday: monday,
      now: _figures(r, monday),
      before: _figures(r, lastMonday),
      top: items.take(8).toList(),
      stoodOut: stood.take(4).toList(),
      slowed: slowed.take(4).toList(),
      team: r.byPerson(from: monday, to: shiftDay(monday, 6)),
      methods: r.byMethod(from: monday, to: shiftDay(monday, 6)),
    );
  }
}
