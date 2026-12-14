import 'package:intl/intl.dart';

/// The local day of [t] as YYYY-MM-DD (the till's own time zone).
String dayOf(DateTime t) {
  final l = t.toLocal();
  return '${l.year.toString().padLeft(4, '0')}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// How this computer writes a day. Set from the device's choice when the app starts and when it is changed.
enum DayStyle {
  words('13 Dec 2026', 'd MMM yyyy'),
  slashes('13/12/2026', 'dd/MM/yyyy'),
  iso('2026-12-13', 'yyyy-MM-dd');

  const DayStyle(this.example, this.pattern);
  final String example;
  final String pattern; // for intl's DateFormat
}

DayStyle dayStyle = DayStyle.words;

/// A whole day in this computer's style, as chosen in Settings > Look: "13 Dec 2026", "13/12/2026" or "2026-12-13".
DateFormat dayFormat() => DateFormat(dayStyle.pattern);

String _two(int n) => n.toString().padLeft(2, '0');

/// A YYYY-MM-DD day as people read it, in this computer's style: 2026-12-13 -> "13 Dec 2026". Anything else comes
/// back as it was.
String dayShown(String day) {
  final d = DateTime.tryParse(day);
  if (d == null) return day;
  return switch (dayStyle) {
    DayStyle.words => '${d.day} ${_months[d.month - 1]} ${d.year}',
    DayStyle.slashes => '${_two(d.day)}/${_two(d.month)}/${d.year}',
    DayStyle.iso => dayOf(d),
  };
}

/// 2027-03-01 -> 03/2027
String expiryLabel(String? expiry) {
  if (expiry == null || expiry.length < 7) return '—';
  return '${expiry.substring(5, 7)}/${expiry.substring(0, 4)}';
}

/// True when [expiry] falls within [warnDays] of [today] (and has not passed).
bool expiresSoon(String? expiry, DateTime today, int warnDays) {
  if (expiry == null) return false;
  final e = DateTime.tryParse(expiry);
  if (e == null) return false;
  final d = DateTime(today.year, today.month, today.day);
  return !e.isBefore(d) && e.difference(d).inDays <= warnDays;
}
