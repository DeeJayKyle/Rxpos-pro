import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../data/catalog.dart';
import '../data/database.dart';
import '../data/sales.dart';
import '../data/seed.dart';
import '../print/print_jobs.dart';
import '../print/printer.dart';
import 'cart.dart';

/// The open database. Set once at start-up (and in tests) with an override.
final databaseProvider = Provider<AppDatabase>((ref) => throw UnimplementedError('databaseProvider is set in main'));

/// The time now. Tests fix it so screenshots never change.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

String todayOf(Ref ref) => dayOf(ref.read(clockProvider)());

/// Bumped after every save, so stock figures, lists and counts read the database again.
class DataVersion extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final dataVersionProvider = NotifierProvider<DataVersion, int>(DataVersion.new);

final settingsProvider = Provider<Settings>((ref) {
  ref.watch(dataVersionProvider);
  return Settings.read(ref.watch(databaseProvider));
});

final catalogProvider = Provider<Catalog>((ref) => Catalog(ref.watch(databaseProvider)));
final salesProvider = Provider<Sales>((ref) => Sales(ref.watch(databaseProvider)));

/// The receipt printer link. Tests swap in a RecordingPrinterService.
final printerServiceProvider = Provider<PrinterService>((ref) => ChannelPrinterService());
final printJobsProvider = Provider<PrintJobs>((ref) => PrintJobs(ref.watch(databaseProvider), ref.watch(printerServiceProvider)));
final printerSetupProvider = Provider<PrinterSetup>((ref) {
  ref.watch(dataVersionProvider);
  return PrinterSetup.read(ref.watch(databaseProvider));
});

class SessionNotifier extends Notifier<Session> {
  @override
  Session build() => SampleData.firstSession(ref.watch(databaseProvider));

  /// Switches to another person on this till. Signing in with a PIN comes with the users and roles phase.
  void switchTo(String userId) {
    final db = ref.read(databaseProvider);
    final u = db.select('SELECT id, name, role, max_discount_pct FROM app_user WHERE id = ?', [userId]);
    if (u.isEmpty) return;
    final s = state;
    state = Session(
      branchId: s.branchId,
      pharmacy: s.pharmacy,
      branch: s.branch,
      tillCode: s.tillCode,
      userId: u.first['id']! as String,
      userName: u.first['name']! as String,
      role: u.first['role']! as String,
      maxDiscountPct: u.first['max_discount_pct']! as int,
    );
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, Session>(SessionNotifier.new);

class CartNotifier extends Notifier<Cart> {
  @override
  Cart build() => const Cart();
  void set(Cart cart) => state = cart;
  void clear() => state = Cart(priceList: state.priceList);
}

final cartProvider = NotifierProvider<CartNotifier, Cart>(CartNotifier.new);

/// The page on show, by its id in nav.dart.
class PageNotifier extends Notifier<String> {
  @override
  String build() => ref.read(sessionProvider).isAdmin ? 'reports.dashboard' : 'sell.till';
  void open(String id) => state = id;
}

final pageProvider = NotifierProvider<PageNotifier, String>(PageNotifier.new);

final heldCountProvider = Provider<int>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(salesProvider).heldCount;
});

final favouritesProvider = Provider<List<ProductHit>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(catalogProvider).favourites(todayOf(ref));
});

/// The menu folds to icons on the till; the cashier can open it there for a while.
class MenuOpen extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(pageProvider);
    return false; // opening another page folds it again on the till
  }

  void toggle() => state = !state;
}

final menuOpenProvider = NotifierProvider<MenuOpen, bool>(MenuOpen.new);
