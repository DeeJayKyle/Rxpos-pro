import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/device.dart';
import '../data/catalog.dart';
import '../data/database.dart';
import '../data/device_prefs.dart';
import '../data/kits.dart';
import '../data/sales.dart';
import '../data/seed.dart';
import '../print/print_jobs.dart';
import '../print/printer.dart';
import '../ui/nav.dart' show homePageFor;
import 'cart.dart';
import 'customer_display.dart';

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
final kitsProvider = Provider<Kits>((ref) => Kits(ref.watch(databaseProvider)));

/// The receipt printer link. Tests swap in a RecordingPrinterService.
final printerServiceProvider = Provider<PrinterService>((ref) => ChannelPrinterService());
/// The ways this device can print: Bluetooth on an Android tablet, Windows printers on a PC, network printers on both.
final printerModesProvider = Provider<List<PrinterMode>>((ref) => PrinterMode.here(android: onAndroid));
final printJobsProvider = Provider<PrintJobs>((ref) => PrintJobs(ref.watch(databaseProvider), ref.watch(printerServiceProvider)));
final printerSetupProvider = Provider<PrinterSetup>((ref) {
  ref.watch(dataVersionProvider);
  return PrinterSetup.read(ref.watch(databaseProvider));
});

class SessionNotifier extends Notifier<Session> {
  @override
  Session build() => SampleData.firstSession(ref.watch(databaseProvider));

  /// Signs [userId] in on this till. Only the sign-in screen calls this, after the person's PIN was right.
  void switchTo(String userId) {
    final db = ref.read(databaseProvider);
    if (db.select('SELECT 1 FROM app_user WHERE id = ? AND active = 1', [userId]).isEmpty) return;
    state = Session.forUser(db, userId);
  }

  /// Reads the person's role again, after the administrator changed what it may do.
  void refresh() => switchTo(state.userId);
}

final sessionProvider = NotifierProvider<SessionNotifier, Session>(SessionNotifier.new);

/// Whether the till opens on the sign-in screen. The app starts locked; tests start signed in.
final startLockedProvider = Provider<bool>((ref) => false);

/// True while the sign-in screen covers the till.
class LockNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(startLockedProvider);
  void lock() => state = true;
  void unlock() => state = false;
}

final lockedProvider = NotifierProvider<LockNotifier, bool>(LockNotifier.new);

/// Training mode on this till: practice sales only. It switches off when someone else signs in.
class TrainingNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(sessionProvider.select((s) => s.userId));
    return false;
  }

  void set(bool on) => state = on;
}

final trainingProvider = NotifierProvider<TrainingNotifier, bool>(TrainingNotifier.new);

/// The link to the screen that faces the client. Tests leave it closed.
final customerDisplayProvider = Provider<CustomerDisplayLink>((ref) {
  final link = CustomerDisplayLink();
  ref.onDispose(link.close);
  return link;
});

/// The sale on the till. Every change is kept on this computer at once, so a sale open when the app closes or
/// crashes is back on the till when it opens again ([restored] says so once).
class CartNotifier extends Notifier<Cart> {
  static const _key = 'open_cart';
  bool restored = false;

  @override
  Cart build() {
    final saved = devicePref(ref.read(databaseProvider), _key);
    if (saved == null || saved.isEmpty) return const Cart();
    try {
      final c = Cart.fromJson(jsonDecode(saved) as Map<String, Object?>);
      restored = c.isNotEmpty;
      return c;
    } on Object {
      return const Cart(); // an unreadable cart is dropped rather than stopping the till
    }
  }

  void _keep(Cart c) {
    try {
      setDevicePref(ref.read(databaseProvider), _key, c.isEmpty ? '' : jsonEncode(c.toJson()));
    } on Object {
      // a closed database (the app shutting down) keeps nothing; the sale itself is unaffected
    }
  }

  void set(Cart cart) {
    state = cart;
    _keep(cart);
  }

  void clear() {
    state = Cart(priceList: state.priceList);
    _keep(state);
  }
}

final cartProvider = NotifierProvider<CartNotifier, Cart>(CartNotifier.new);

/// The page on show, by its id in nav.dart.
class PageNotifier extends Notifier<String> {
  @override
  String build() {
    final s = ref.read(sessionProvider);
    return homePageFor(s, chosen: devicePref(ref.read(databaseProvider), 'home.${s.userId}'));
  }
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


/// The side menu on this computer: how wide it is (dragged at its edge) and whether it stays folded to icons
/// (a double-click on the edge).
class MenuShape {
  const MenuShape(this.width, this.folded);
  final double width;
  final bool folded;
  static const least = 220.0, most = 400.0;
}

class MenuShapeNotifier extends Notifier<MenuShape> {
  @override
  MenuShape build() {
    final db = ref.watch(databaseProvider);
    final w = double.tryParse(devicePref(db, 'menu.width') ?? '') ?? 300;
    return MenuShape(w.clamp(MenuShape.least, MenuShape.most), devicePref(db, 'menu.folded') == '1');
  }

  /// While dragging: the width changes at once and is saved when the drag ends.
  void drag(double dx) => state = MenuShape((state.width + dx).clamp(MenuShape.least, MenuShape.most), false);

  void save() {
    final db = ref.read(databaseProvider);
    setDevicePref(db, 'menu.width', state.width.round().toString());
    setDevicePref(db, 'menu.folded', state.folded ? '1' : '0');
  }

  void toggleFolded() {
    state = MenuShape(state.width, !state.folded);
    save();
  }
}

final menuShapeProvider = NotifierProvider<MenuShapeNotifier, MenuShape>(MenuShapeNotifier.new);
