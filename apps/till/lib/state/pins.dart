import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_state.dart';

/// Pages pinned to the top of the menu on this till (RxPOS's "Pin this page"): at most eight, the newest last.
class PinsNotifier extends Notifier<List<String>> {
  static const most = 8;
  static const _key = 'till.pins';

  @override
  List<String> build() {
    final v = ref.watch(databaseProvider).setting(_key);
    return v is List ? [for (final x in v) if (x is String) x] : const [];
  }

  bool has(String page) => state.contains(page);

  /// Pins the page, or unpins it if pinned. Returns whether it is pinned now.
  bool toggle(String page) {
    final pinned = !state.contains(page);
    final next = pinned ? [...state.where((p) => p != page), page] : state.where((p) => p != page).toList();
    state = next.length > most ? next.sublist(next.length - most) : next;
    ref.read(databaseProvider).setSetting(_key, state);
    return pinned;
  }
}

final pinsProvider = NotifierProvider<PinsNotifier, List<String>>(PinsNotifier.new);
