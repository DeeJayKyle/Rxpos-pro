import 'dart:ui' show Brightness, PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/device_prefs.dart';
import '../ui/theme.dart';
import 'app_state.dart';

/// Light, dark, or whatever Windows is set to.
enum LookMode {
  light('Light'),
  dark('Dark'),
  system('Follow Windows');

  const LookMode(this.label);
  final String label;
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

/// The colours to draw with now.
final lookProvider = Provider<Look>((ref) {
  final c = ref.watch(lookChoiceProvider);
  final dark = switch (c.mode) {
    LookMode.light => false,
    LookMode.dark => true,
    LookMode.system => ref.watch(platformDarkProvider),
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
