import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme.dart';
import 'glass.dart';

/// English as Uganda writes it for the parts Flutter draws itself: weeks start on Monday, days come before months.
class UgandaMaterialLocalizations extends DefaultMaterialLocalizations {
  const UgandaMaterialLocalizations();

  static const LocalizationsDelegate<MaterialLocalizations> delegate = _Delegate();

  @override
  int get firstDayOfWeekIndex => 1; // Monday

  @override
  String formatMediumDate(DateTime date) => DateFormat('EEE d MMM').format(date);

  @override
  String formatFullDate(DateTime date) => DateFormat('EEEE d MMMM yyyy').format(date);

  @override
  String formatCompactDate(DateTime date) => DateFormat('dd/MM/yyyy').format(date);
}

class _Delegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _Delegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';
  @override
  Future<MaterialLocalizations> load(Locale locale) => SynchronousFuture(const UgandaMaterialLocalizations());
  @override
  bool shouldReload(_Delegate old) => false;
}

/// The app's own day picker: a compact month in the look's colours, Monday first. Picking a day closes it at once;
/// Today jumps to today when today may be picked. Returns null when cancelled.
Future<DateTime?> pickDay(BuildContext context, {required DateTime initial, required DateTime first, required DateTime last,
    String title = 'Pick a day'}) {
  DateTime clampDay(DateTime d) => d.isBefore(first) ? first : (d.isAfter(last) ? last : d);
  return showGlass<DateTime>(
    context: context,
    builder: (ctx) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final todayOk = !today.isBefore(DateTime(first.year, first.month, first.day)) && !today.isAfter(last);
      return Dialog(
        child: SizedBox(
          width: 360,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(DateFormat('EEEE d MMMM yyyy').format(clampDay(initial)), style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
              const SizedBox(height: 6),
              SizedBox(
                height: 300,
                child: CalendarDatePicker(
                  initialDate: clampDay(initial),
                  firstDate: first,
                  lastDate: last,
                  onDateChanged: (d) => Navigator.of(ctx).pop(d),
                ),
              ),
              Row(children: [
                if (todayOk) TextButton(onPressed: () => Navigator.of(ctx).pop(today), child: const Text('Today')),
                const Spacer(),
                TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
              ]),
            ]),
          ),
        ),
      );
    },
  );
}
