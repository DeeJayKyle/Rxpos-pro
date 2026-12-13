/// The local day of [t] as YYYY-MM-DD (the till's own time zone).
String dayOf(DateTime t) {
  final l = t.toLocal();
  return '${l.year.toString().padLeft(4, '0')}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A YYYY-MM-DD day as people read it: 2026-12-13 -> "13 Dec 2026". Anything else comes back as it was.
String dayShown(String day) {
  final d = DateTime.tryParse(day);
  return d == null ? day : '${d.day} ${_months[d.month - 1]} ${d.year}';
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
