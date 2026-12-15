import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/updates.dart';
import '../ui/shell.dart' show appVersion;
import 'app_state.dart';
import 'sync_state.dart' show cloudTransportProvider;

/// The last look for a newer version of RxPos Pro on this computer (RxPOS's update check, src/update.ts).
class UpdateNotifier extends Notifier<UpdateCheck> {
  @override
  UpdateCheck build() => const UpdateCheck(UpdateStatus.unknown);

  /// Looks now; one look at a time.
  Future<UpdateCheck> check() async {
    if (state.status == UpdateStatus.checking) return state;
    final before = state;
    state = UpdateCheck(UpdateStatus.checking, latest: before.latest, at: before.at);
    final r = await checkForUpdate(ref.read(cloudTransportProvider), current: appVersion, now: ref.read(clockProvider)());
    // No internet keeps what an earlier look found.
    state = r.status == UpdateStatus.offline && before.latest != null
        ? UpdateCheck(before.status, latest: before.latest, problem: r.problem, at: before.at)
        : r;
    return state;
  }
}

final updateProvider = NotifierProvider<UpdateNotifier, UpdateCheck>(UpdateNotifier.new);
