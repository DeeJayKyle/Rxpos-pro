import 'dart:async';
import 'dart:ui' show Brightness, PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';

import '../data/database.dart';
import '../data/device_prefs.dart';
import '../ui/theme.dart';
import 'app_state.dart';
import '../core/device.dart';

/// Light, dark, whatever Windows is set to, or dark only in the evening and night hours set on this computer.
enum LookMode {
  light('Light'),
  dark('Dark'),
  system('Follow the system'),
  night('Dark at night');

  const LookMode(this._label);
  final String _label;

  /// "Follow Windows" on a PC, "Follow Android" on a tablet.
  String get label => this == LookMode.system ? 'Follow $systemName' : _label;
}

/// The pharmacy's choices: which looks its tills may use, and the one a new computer starts on.
class PharmacyLooks {
  const PharmacyLooks(this.allowed, this.defaultId);
  final List<String> allowed; // empty: every look
  final String defaultId;

  bool allows(String id) => allowed.isEmpty || allowed.contains(id);

  static PharmacyLooks read(AppDatabase db) {
    final a = db.setting('look.allowed');
    final d = db.setting('look.default');
    final allowed = a is List ? [for (final x in a) if (x is String && Looks.families.any((f) => f.id == x)) x] : <String>[];
    final def = d is String && Looks.families.any((f) => f.id == d) ? d : Looks.defaultId;
    return PharmacyLooks(allowed, allowed.isEmpty || allowed.contains(def) ? def : allowed.first);
  }

  /// Saves the pharmacy's choices; every till follows them.
  static String? save(AppDatabase db, List<String> allowed, String defaultId) {
    final ids = [for (final f in Looks.families) if (allowed.contains(f.id)) f.id];
    if (ids.isEmpty) return 'Allow at least one look';
    if (!ids.contains(defaultId)) return 'The look new computers start on must be one that is allowed';
    db.setSetting('look.allowed', ids.length == Looks.families.length ? <String>[] : ids);
    db.setSetting('look.default', defaultId);
    return null;
  }
}

class LookChoice {
  const LookChoice(this.family, this.mode, {this.preview});
  final String family;
  final LookMode mode;
  final String? preview; // a look the mouse is resting on in the menu
}

class LookNotifier extends Notifier<LookChoice> {
  @override
  LookChoice build() {
    final db = ref.watch(databaseProvider);
    ref.watch(dataVersionProvider); // the pharmacy may change what is allowed
    final pharmacy = PharmacyLooks.read(db);
    final saved = devicePref(db, 'look') ?? '';
    final family = saved.isNotEmpty && pharmacy.allows(saved) ? saved : pharmacy.defaultId;
    final m = devicePref(db, 'look.mode');
    final mode = LookMode.values.firstWhere((x) => x.name == m, orElse: () => LookMode.system);
    return LookChoice(family, mode);
  }

  void pick(String family) {
    setDevicePref(ref.read(databaseProvider), 'look', family);
    state = LookChoice(family, state.mode);
  }

  void setMode(LookMode mode) {
    setDevicePref(ref.read(databaseProvider), 'look.mode', mode.name);
    state = LookChoice(state.family, mode);
  }

  void preview(String? family) {
    if (family == state.preview) return;
    state = LookChoice(state.family, state.mode, preview: family);
  }
}

final lookChoiceProvider = NotifierProvider<LookNotifier, LookChoice>(LookNotifier.new);

/// Whether Windows is in dark mode; the app root keeps it up to date.
class PlatformDark extends Notifier<bool> {
  @override
  bool build() => PlatformDispatcher.instance.platformBrightness == Brightness.dark;
  void set(bool dark) => state = dark;
}

final platformDarkProvider = NotifierProvider<PlatformDark, bool>(PlatformDark.new);

/// The hours this computer turns dark in [LookMode.night]: from [from] o'clock until [to] o'clock (7 pm to 7 am at first).
class NightHours {
  const NightHours(this.from, this.to);
  final int from;
  final int to;

  bool isNight(DateTime t) => from == to ? false : (from < to ? t.hour >= from && t.hour < to : t.hour >= from || t.hour < to);

  static NightHours read(AppDatabase db) {
    final parts = (devicePref(db, 'look.night') ?? '').split('-');
    final from = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final to = parts.length == 2 ? int.tryParse(parts[1]) : null;
    return from != null && to != null && from >= 0 && from < 24 && to >= 0 && to < 24 ? NightHours(from, to) : const NightHours(19, 7);
  }
}

class NightHoursNotifier extends Notifier<NightHours> {
  @override
  NightHours build() => NightHours.read(ref.watch(databaseProvider));

  void set(NightHours h) {
    setDevicePref(ref.read(databaseProvider), 'look.night', '${h.from}-${h.to}');
    state = h;
  }
}

final nightHoursProvider = NotifierProvider<NightHoursNotifier, NightHours>(NightHoursNotifier.new);

/// Whether it is night now by those hours; looks again every minute while [LookMode.night] is in use.
class NightNow extends Notifier<bool> {
  Timer? _tick;

  @override
  bool build() {
    final hours = ref.watch(nightHoursProvider);
    final clock = ref.watch(clockProvider);
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      final now = hours.isNight(clock());
      if (now != state) state = now;
    });
    ref.onDispose(() => _tick?.cancel());
    return hours.isNight(clock());
  }
}

final nightNowProvider = NotifierProvider<NightNow, bool>(NightNow.new);

/// The colours to draw with now.
final lookProvider = Provider<Look>((ref) {
  final c = ref.watch(lookChoiceProvider);
  final dark = switch (c.mode) {
    LookMode.light => false,
    LookMode.dark => true,
    LookMode.system => ref.watch(platformDarkProvider),
    LookMode.night => ref.watch(nightNowProvider),
  };
  final f = Looks.family(c.preview ?? c.family);
  return dark ? f.dark : f.light;
});


/// How big each person reads the text: their own choice, kept on this computer.
enum TextSize {
  normal('Normal', 1.0),
  large('Large', 1.1),
  larger('Larger', 1.22);

  const TextSize(this.label, this.scale);
  final String label;
  final double scale;
}

class TextSizeNotifier extends Notifier<TextSize> {
  String get _key => 'text.${ref.read(sessionProvider).userId}';

  @override
  TextSize build() {
    final db = ref.watch(databaseProvider);
    final who = ref.watch(sessionProvider.select((s) => s.userId));
    final saved = devicePref(db, 'text.$who');
    return TextSize.values.firstWhere((t) => t.name == saved, orElse: () => TextSize.normal);
  }

  void set(TextSize size) {
    setDevicePref(ref.read(databaseProvider), _key, size.name);
    state = size;
  }
}

final textSizeProvider = NotifierProvider<TextSizeNotifier, TextSize>(TextSizeNotifier.new);

/// How this computer writes days. Setting it also sets [dayStyle], which every page reads as it draws.
class DayStyleNotifier extends Notifier<DayStyle> {
  @override
  DayStyle build() {
    final saved = devicePref(ref.watch(databaseProvider), 'date_format');
    return dayStyle = DayStyle.values.firstWhere((d) => d.name == saved, orElse: () => DayStyle.words);
  }

  void set(DayStyle style) {
    setDevicePref(ref.read(databaseProvider), 'date_format', style.name);
    state = dayStyle = style;
  }
}

final dayStyleProvider = NotifierProvider<DayStyleNotifier, DayStyle>(DayStyleNotifier.new);
