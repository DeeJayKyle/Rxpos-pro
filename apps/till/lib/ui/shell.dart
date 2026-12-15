import 'dart:ui' as ui;
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/clock.dart';
import '../core/device.dart';
import '../data/alerts.dart';
import '../data/crash_log.dart';
import '../data/device_prefs.dart';
import '../data/day_checks.dart';
import '../data/reorder_levels.dart';
import '../data/shifts.dart';
import '../data/weekly.dart';
import '../state/app_state.dart';
import '../data/catalog.dart' show PriceList;
import '../state/look.dart';
import '../state/sync_state.dart';
import '../state/update_state.dart';
import '../state/pins.dart';
import '../print/page_pdf.dart';
import '../print/pdf_output.dart' show pdfOutputProvider;
import 'widgets/updates.dart' show UpdateChip;
import 'money/accounts_page.dart';
import 'money/cash_book_page.dart';
import 'money/debts_page.dart';
import 'money/expenses_page.dart';
import 'money/payroll_page.dart';
import 'money/shift_dialogs.dart';
import 'money/shifts_page.dart';
import 'list_keys.dart';
import 'nav.dart';
import 'pages.dart';
import 'screen_size.dart';
import 'reports/insights_pages.dart';
import 'reports/reports_hub.dart';
import 'reports/safety_page.dart';
import 'reports/audit_page.dart';
import 'reports/report_pages.dart';
import 'reports/sales_lines_page.dart';
import 'reports/staff_board_page.dart';
import 'reports/statements_page.dart';
import 'reports/losses_page.dart';
import 'reports/stock_sheet_page.dart';
import 'reports/weekly_glance.dart';
import 'reports/weekly_page.dart';
import 'sales/calendar_page.dart';
import 'sales/customers_page.dart';
import 'sales/help_page.dart';
import 'sales/insurers_page.dart';
import 'sales/loyalty_page.dart';
import 'sales/chat_page.dart';
import '../calls/calls.dart';
import '../data/team_chat.dart';
import 'call_screen.dart';
import 'sales/notes_page.dart';
import 'sales/prescriptions_page.dart';
import 'sales/quiz_page.dart';
import 'sales/quotes_page.dart';
import 'sales/reminders_page.dart';
import 'sales/returns_page.dart';
import 'settings/cloud_page.dart';
import 'settings/look_page.dart';
import 'settings/modules_page.dart';
import 'settings/people_page.dart';
import 'settings/printers_page.dart';
import 'settings/receipt_page.dart';
import 'settings/settings_home.dart';
import 'sales/messages_page.dart';
import 'stock/branches_page.dart';
import 'search_palette.dart';
import 'stock/count_page.dart';
import 'stock/drug_info_page.dart';
import 'stock/expiry_page.dart';
import 'stock/import_page.dart';
import 'stock/kits_page.dart';
import 'stock/labels_page.dart';
import 'stock/medicine_tabs.dart';
import 'stock/medicines_page.dart';
import 'stock/names_page.dart';
import 'stock/orders_page.dart';
import 'stock/receive_page.dart';
import 'stock/reorder_page.dart';
import 'stock/shelves_page.dart';
import 'stock/storage_page.dart';
import 'stock/supplier_returns_page.dart';
import 'stock/suppliers.dart';
import 'stock/transfers_page.dart';
import 'sign_in.dart';
import 'theme.dart';
import 'widgets/rxpos_logo.dart';
import 'widgets/problem_note.dart';
import 'till/till_page.dart';
import 'rxpos_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';
import '../sync/rxpos_link.dart' show RxposAccount, rxposLiveAddress;
import '../data/database.dart' show AppDatabase;
import '../sync/rxpos_accounts.dart' show rxposLinked;
import 'widgets/alert_toast.dart';
import 'widgets/key_sheet.dart';
import 'widgets/glass.dart';
import 'widgets/common.dart';
import 'widgets/dimmable.dart';
import 'widgets/tour.dart';

const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.3.0');

/// The window: top bar, the menu on the left and the page on show.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  bool _paletteOpen = false;
  DateTime? _gAt; // when G was pressed, for RxPOS's "G then a letter" keys
  final _history = <String>[];
  int _at = -1;
  bool _stepping = false;

  /// Alt+← and Alt+→: back and forward through the pages opened, as in RxPOS.
  bool _step(int by) {
    final to = _at + by;
    if (to < 0 || to >= _history.length) return true;
    _at = to;
    _stepping = true;
    ref.read(pageProvider.notifier).open(_history[to]);
    return true;
  }
  /// RxPOS's right-click menu for a page: Back, Forward, Search, Sync now and the keyboard keys.
  Future<void> _pageMenu(Offset at) async {
    if (_paletteOpen || ref.read(lockedProvider)) return;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final page = ref.read(pageProvider);
    PopupMenuItem<String> item(String v, IconData icon, String label, String keys, {bool on = true}) => PopupMenuItem(
          value: v,
          enabled: on,
          height: 40,
          child: Row(children: [
            Icon(icon, size: 18, color: Palette.quiet),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
            const SizedBox(width: 18),
            Text(keys, style: TextStyle(fontSize: 13, color: Palette.quiet)),
          ]),
        );
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        item('back', Icons.arrow_back, 'Back', 'Alt+←', on: _at > 0),
        item('forward', Icons.arrow_forward, 'Forward', 'Alt+→', on: _at < _history.length - 1),
        const PopupMenuDivider(),
        item('search', Icons.search, 'Search', 'Ctrl+K'),
        item('sync', Icons.sync, 'Sync now', 'F5'),
        item('keys', Icons.keyboard_outlined, 'Keyboard keys', '?'),
        const PopupMenuDivider(),
        if (!isTill(page))
          item('pin', ref.read(pinsProvider).contains(page) ? Icons.push_pin : Icons.push_pin_outlined,
              ref.read(pinsProvider).contains(page) ? 'Unpin this page' : 'Pin this page', ''),
        item('print', Icons.print_outlined, 'Print this page', ''),
      ],
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'back':
        _step(-1);
      case 'forward':
        _step(1);
      case 'search':
        _paletteOpen = true;
        showSearchPalette(context, ref).whenComplete(() => _paletteOpen = false);
      case 'sync':
        ref.read(syncProvider.notifier).tick();
        notify(context, 'Syncing…');
      case 'keys':
        _paletteOpen = true;
        showKeySheet(context, ref.read(sessionProvider)).whenComplete(() => _paletteOpen = false);
      case 'pin':
        final pinned = ref.read(pinsProvider.notifier).toggle(page);
        notify(context, pinned ? 'Pinned to the top of the menu' : 'Unpinned from the menu');
      case 'print':
        await _printPage(page);
    }
  }


  final _shots = <String, GlobalKey>{}; // each page's picture, for Print this page

  /// Print this page: a picture of the page as shown, saved as a PDF and opened to print.
  Future<void> _printPage(String page) async {
    final box = _shots[page]?.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) return;
    try {
      final image = await box.toImage(pixelRatio: 2);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final title = pageOf(page).title;
      final now = ref.read(clockProvider)();
      final pdf = await pagePdf(png, title: title, pharmacy: ref.read(sessionProvider).pharmacy, printed: now, width: image.width, height: image.height);
      image.dispose();
      final name = '${title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')} ${now.millisecondsSinceEpoch}.pdf';
      final path = await ref.read(pdfOutputProvider)('pages', name, pdf);
      if (mounted) notify(context, 'Saved $path');
    } on Object catch (e) {
      if (mounted) notify(context, 'The page could not be printed: $e', problem: true);
    }
  }

  Timer? _idle;
  Timer? _updates;
  Timer? _count; // the ten-second warning before an idle lock
  int? _secondsLeft;
  Timer? _sync;
  Timer? _quick;
  Timer? _glance;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _resetIdle();
    _glance = Timer(const Duration(seconds: 9), _weeklyGlance);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(lockedProvider)) return;
      if (isTill(ref.read(pageProvider))) _firstTour();
    });
    if (ref.read(autoSyncProvider)) {
      // Send to the cloud and make the day's backup every half minute; the first round soon after opening.
      _sync = Timer.periodic(const Duration(seconds: 30), (_) => ref.read(syncProvider.notifier).tick());
      // With the RxPOS link, a quick round every few seconds, so sales and stock from the other tills show soon after.
      _quick = Timer.periodic(SyncNotifier.quickEvery, (_) => ref.read(syncProvider.notifier).quick());
      Timer(const Duration(seconds: 3), () {
        if (mounted) ref.read(syncProvider.notifier).tick();
      });
      // Reorder levels from sales, once a week (Settings > Prices and ordering), in a quiet moment after opening.
      Timer(const Duration(seconds: 20), _weeklyLevels);
      // A newer version of RxPos Pro: looked for a minute after opening, then every six hours (RxPOS's update check).
      Timer(const Duration(minutes: 1), _lookForUpdate);
      _updates = Timer.periodic(const Duration(hours: 6), (_) => _lookForUpdate());
      // Calls from colleagues ring here while the till is open (for people who signed in with their RxPOS password).
      ref.read(callProvider.notifier).listen();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _idle?.cancel();
    _count?.cancel();
    _sync?.cancel();
    _quick?.cancel();
    _glance?.cancel();
    _updates?.cancel();
    super.dispose();
  }

  void _lookForUpdate() {
    if (mounted) ref.read(updateProvider.notifier).check();
  }

  void _weeklyLevels() {
    if (!mounted || ref.read(lockedProvider)) return;
    final db = ref.read(databaseProvider);
    try {
      final n = autoLevels(db, ref.read(sessionProvider), ref.read(clockProvider)());
      if (n > 0) {
        ref.read(dataVersionProvider.notifier).bump();
        notify(context, 'Reorder levels set from the last weeks\' sales for $n medicine${n == 1 ? '' : 's'} (Reorder & Dead Stock)');
      }
    } on Object catch (e, st) {
      CrashLog(db).record(e, st);
    }
  }

  /// Last week at a glance, once a week on this computer, for people who see reports and not while they sell.
  void _weeklyGlance() {
    if (!mounted) return;
    final session = ref.read(sessionProvider);
    if (!mayOpen(session, 'reports.weekly')) return;
    if (isTill(ref.read(pageProvider)) || ModalRoute.of(context)?.isCurrent == false) {
      _glance = Timer(const Duration(seconds: 30), _weeklyGlance);
      return;
    }
    final db = ref.read(databaseProvider);
    final monday = shiftDay(mondayOf(ref.read(clockProvider)()), -7);
    if (devicePref(db, 'weeklyGlance') == monday) return;
    final week = Weekly(db).week(monday);
    setDevicePref(db, 'weeklyGlance', monday);
    if (week.empty) return;
    showGlass<void>(
      context: context,
      builder: (_) => WeeklyGlance(week: week, onOpen: () => ref.read(pageProvider.notifier).open('reports.weekly')),
    );
  }

  /// Locks the till after the minutes the administrator set with nobody touching it (0 means never).
  void _resetIdle() {
    _idle?.cancel();
    if (_count != null) {
      _count!.cancel();
      _count = null;
      if (mounted) setState(() => _secondsLeft = null);
    }
    final minutes = ref.read(settingsProvider).lockAfterMinutes;
    if (minutes <= 0) return;
    _idle = Timer(Duration(minutes: minutes), _idleLock);
  }

  /// Never in the middle of a sale or with a box open: then it looks again a minute later.
  void _idleLock() {
    if (!mounted || ref.read(lockedProvider)) return;
    final busy = ref.read(cartProvider).lines.isNotEmpty || Navigator.of(context, rootNavigator: true).canPop();
    if (busy) {
      _idle = Timer(const Duration(minutes: 1), _idleLock);
      return;
    }
    // A quiet ten-second countdown first; any key or click (which resets the idle timer) cancels it.
    setState(() => _secondsLeft = 10);
    _count = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      final left = (_secondsLeft ?? 1) - 1;
      if (left > 0) return setState(() => _secondsLeft = left);
      t.cancel();
      _count = null;
      setState(() => _secondsLeft = null);
      if (ref.read(lockedProvider) || ref.read(cartProvider).lines.isNotEmpty) return _resetIdle();
      final name = ref.read(sessionProvider).userName;
      ref.read(lockedProvider.notifier).lock();
      notify(context, '$name was signed out: nobody used the till for a while.');
    });
  }

  /// Opens the till and walks through its parts.
  void _tour() {
    if (!mounted || ref.read(lockedProvider) || !mayOpen(ref.read(sessionProvider), 'sell.till')) return;
    ref.read(pageProvider.notifier).open('sell.till');
    // after the page has faded in, so every part is where it will stay
    Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (mounted) showTour(context, tillTour);
    });
  }

  void _firstTour() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final db = ref.read(databaseProvider);
    if (devicePref(db, 'tour.till') != null) return;
    setDevicePref(db, 'tour.till', 'shown');
    _tour();
  }

  /// After signing in: a one-line greeting with the state of the shift on this till.
  void _greet() {
    if (!mounted) return;
    final s = ref.read(sessionProvider);
    final now = ref.read(clockProvider)();
    final first = s.userName.split(' ').first;
    final hello = now.hour < 12 ? 'Good morning' : (now.hour < 17 ? 'Good afternoon' : 'Good evening');
    final shift = Shifts(ref.read(databaseProvider)).openOn(s.tillCode);
    if (shift != null) {
      final whose = shift.userId == s.userId ? 'Your shift' : "${shift.userName.split(' ').first}'s shift";
      notify(context, '$hello, $first. $whose has been open since ${DateFormat('HH:mm').format(shift.openedAt)}.');
    } else if (s.can('shifts')) {
      notify(context, '$hello, $first. No shift is open on this till.', warn: true,
          action: SnackBarAction(label: 'Open one', onPressed: () => showStartShift(context, ref)));
    } else {
      notify(context, '$hello, $first. No shift is open on this till yet.');
    }
    _showHandover();
  }

  /// A note the last person left at the close of their shift, shown once to each person who signs in after.
  Future<void> _showHandover() async {
    final db = ref.read(databaseProvider);
    final s = ref.read(sessionProvider);
    final now = ref.read(clockProvider)();
    final note = handoverFor(db, s.userId, now);
    if (note == null || !mounted) return;
    await showGlass<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Row(children: [
          Icon(Icons.sticky_note_2_outlined, color: Palette.accent),
          const SizedBox(width: 10),
          Expanded(child: Text('A note from ${note.from}')),
        ]),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Left at the close of their shift, ${DateFormat('EEE HH:mm').format(note.at)}',
                style: TextStyle(fontSize: 14, color: Palette.quiet)),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Palette.amberSoft, borderRadius: BorderRadius.circular(10)),
              child: Text(note.text, style: const TextStyle(fontSize: 17, height: 1.4)),
            ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Got it'))],
      ),
    );
    markHandoverRead(db, handoverId: note.id, userId: s.userId, now: ref.read(clockProvider)());
  }

  /// Ctrl+K, Ctrl+L and F1 work wherever the focus is.
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    _resetIdle();
    if (ref.read(lockedProvider)) return false;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    if (e.logicalKey == LogicalKeyboardKey.keyL && ctrl && !_paletteOpen) {
      ref.read(lockedProvider.notifier).lock();
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.keyK && ctrl) {
      if (!_paletteOpen) {
        _paletteOpen = true;
        showSearchPalette(context, ref).whenComplete(() => _paletteOpen = false);
      }
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.f1 && !_paletteOpen && ref.read(sessionProvider).can('sell')) {
      ref.read(pageProvider.notifier).open('sell.till');
      return true;
    }
    if (_paletteOpen || ModalRoute.of(context)?.isCurrent == false) return false;
    final session = ref.read(sessionProvider);
    final here = ref.read(pageProvider);
    bool go(String id) {
      if (!mayOpen(session, id)) return false;
      ref.read(pageProvider.notifier).open(id);
      return true;
    }

    // RxPOS's own keys (its keymap.ts): F2 retail till, F3 wholesale till, F4 Add Stock, F6 Sales History, F7 Inventory,
    // F5 or Ctrl+R sync now, Alt+← / Alt+→ back and forward, and "G then a letter" for the other pages.
    final k = e.logicalKey;
    if (!ctrl && !HardwareKeyboard.instance.isAltPressed) {
      if (k == LogicalKeyboardKey.f2) return here == 'sell.till' || go('sell.till');
      if (k == LogicalKeyboardKey.f3) return here == 'sell.wholesale' || go('sell.wholesale');
      if (k == LogicalKeyboardKey.f4) return go('stock.receive');
      if (k == LogicalKeyboardKey.f6) return go('sales.history');
      if (k == LogicalKeyboardKey.f7) return go('stock.medicines');
    }
    if (k == LogicalKeyboardKey.f5 || (ctrl && k == LogicalKeyboardKey.keyR)) {
      ref.read(syncProvider.notifier).tick();
      notify(context, 'Syncing…');
      return true;
    }
    if (HardwareKeyboard.instance.isAltPressed && !ctrl) {
      if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
        if (here == 'sell.till') return false; // at the till they move between held sales
        return _step(k == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      }
      if (here != 'sell.till') {
        final page = altPage(session, e.logicalKey);
        if (page != null) return go(page);
      }
    }
    if (!ctrl && !HardwareKeyboard.instance.isAltPressed && !_typing()) {
      final letter = e.character?.toUpperCase();
      final now = DateTime.now();
      if (_gAt != null && now.difference(_gAt!) < const Duration(milliseconds: 1500) && letter != null) {
        _gAt = null;
        final page = goLetters[letter];
        if (page != null) return go(page);
        if (letter == 'G') return false;
      }
      if (letter == 'G') {
        _gAt = now;
        return true;
      }
    }
    // The cloud's list keys: N adds a new one, / goes to the page's search (not at the till, where keys sell).
    if (!ctrl && !HardwareKeyboard.instance.isAltPressed && !_typing() && !isTill(here)) {
      if (k == LogicalKeyboardKey.keyN && pressNewButton(context)) return true;
      if ((e.character == '/' || k == LogicalKeyboardKey.numpadDivide) && focusPageSearch(context)) return true;
    }
    if (e.character == '?' && !ctrl && !_typing()) {
      _paletteOpen = true;
      showKeySheet(context, session).whenComplete(() => _paletteOpen = false);
      return true;
    }
    return false;
  }

  /// True while the cursor is in a text box, so "?" types a question mark there.
  bool _typing() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    return focused.widget is EditableText || focused.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(pageProvider);
    CrashLog.currentPage = page;
    final locked = ref.watch(lockedProvider);
    ref.listen(settingsProvider, (_, _) => _resetIdle());
    ref.listen(tourRequestProvider, (_, _) => _tour());
    // The first time the till opens on this computer, its tour starts by itself (never in tests).
    ref.listen(pageProvider, (_, p) {
      if (isTill(p)) _firstTour();
      // POS – Wholesale is the till on wholesale prices; POS – Retail on retail ones.
      if (isTill(p)) {
        final cart = ref.read(cartProvider);
        final list = p == 'sell.wholesale' ? PriceList.wholesale : PriceList.retail;
        if (cart.priceList != list) ref.read(cartProvider.notifier).set(cart.withPriceList(list));
      }
      if (_stepping) {
        _stepping = false;
      } else if (_at < 0 || _history[_at] != p) {
        _history
          ..removeRange(_at + 1, _history.length)
          ..add(p);
        _at = _history.length - 1;
      }
    });
    ref.listen(lockedProvider, (was, now) {
      if (was == true && !now) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _greet();
          if (isTill(ref.read(pageProvider))) _firstTour();
        });
      }
    });
    // a notice belongs to the page it came from: changing page clears it
    ref.listen(pageProvider, (_, _) => appMessenger.currentState?.clearSnackBars());
    final shape = ref.watch(menuShapeProvider);
    // The till folds the menu to give the sale room; so does a menu folded on purpose. The ☰ button opens either.
    final size = screenSizeOf(context);
    final compact = size == ScreenSize.compact;
    final folded = (isTill(page) || shape.folded || size == ScreenSize.medium) && !ref.watch(menuOpenProvider);
    final tabs = tabsOf(ref.watch(sessionProvider), page);
    return Listener(
      onPointerDown: (_) => _resetIdle(),
      onPointerSignal: (_) => _resetIdle(),
      child: Scaffold(
        // On a phone the menu slides in from the left (the ☰ button or a swipe); elsewhere it stays beside the page.
        drawer: compact && !locked ? const Drawer(width: 300, child: SideMenu(folded: false, inDrawer: true)) : null,
        drawerEnableOpenDragGesture: compact && page != 'sell.till',
        body: SafeArea(child: Stack(children: [
          Positioned.fill(child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.normal),
          switchInCurve: Motion.curve,
          child: locked
              // RxPOS accounts sign in where the computer is linked (always, in the app); the sample people's PINs in tests
              ? (ref.watch(rxposSignInProvider) || rxposLinked(ref.watch(databaseProvider))
                  ? const RxposSignInScreen(key: ValueKey('locked'))
                  : const SignInScreen(key: ValueKey('locked')))
              : Column(key: const ValueKey('open'), children: [
                  Dimmable(
                      dim: isTill(page) && ref.watch(nightTillProvider),
                      child: compact ? const CompactTopBar() : const TopBar()),
                  const Divider(),
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (!compact) ...[
                      TourTarget(id: 'menu', child: SideMenu(folded: folded, width: shape.width)),
                      // Drag the edge to make the menu wider or narrower; double-click it to fold it to icons or back.
                      Tooltip(
                        message: 'Drag to resize the menu · double-click to fold it',
                        waitDuration: const Duration(seconds: 1),
                        child: MouseRegion(
                          cursor: folded ? SystemMouseCursors.basic : SystemMouseCursors.resizeColumn,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragUpdate: folded ? null : (d) => ref.read(menuShapeProvider.notifier).drag(d.delta.dx),
                            onHorizontalDragEnd: folded ? null : (_) => ref.read(menuShapeProvider.notifier).save(),
                            onDoubleTap: () => ref.read(menuShapeProvider.notifier).toggleFolded(),
                            child: SizedBox(width: 5, child: Center(child: VerticalDivider(width: 1, color: Palette.line))),
                          ),
                        ),
                      ),
                      ],
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (tabs.isNotEmpty) HubTabs(tabs: tabs, page: page),
                          Expanded(
                        child: AnimatedSwitcher(
                          // the new page fades in and rises 8 px; the old one simply fades
                          // the old page is gone in 90 ms; the new one starts once it is mostly gone, so they never blur together
                          duration: Motion.of(context, const Duration(milliseconds: 220)),
                          reverseDuration: Motion.of(context, const Duration(milliseconds: 90)),
                          switchInCurve: const Interval(0.35, 1, curve: Motion.curve),
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) => FadeTransition(
                            opacity: animation,
                            child: AnimatedBuilder(
                              animation: animation,
                              builder: (_, c) => Transform.translate(offset: Offset(0, 8 * (1 - animation.value)), child: c),
                              child: child,
                            ),
                          ),
                          child: KeyedSubtree(
                            key: ValueKey(page),
                            // RxPOS's page menu on a right click anywhere a row, box or button doesn't offer its own.
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onSecondaryTapUp: (d) => _pageMenu(d.globalPosition),
                              child: RepaintBoundary(key: _shots.putIfAbsent(page, () => GlobalKey(debugLabel: page)), child: RoomyPage(child: _pageFor(page))),
                            ),
                          ),
                        ),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ]),
          )),
          if (_secondsLeft != null && !locked)
            Positioned(left: 0, right: 0, top: compact ? 64 : 92, child: Center(child: _LockingSoon(seconds: _secondsLeft!))),
          // Staff voice calls, over everything, as in RxPOS.
          const Positioned.fill(child: CallOverlay()),
        ])),
      ),
    );
  }

  Widget _pageFor(String id) => switch (id) {
        'sell.till' || 'sell.wholesale' => const TillPage(),
        'stock.purchases' => const ReceivePage(key: ValueKey('purchases'), history: true),
        'money.banktx' => const AccountsPage(key: ValueKey('banktx'), view: 1),
        'money.loans' => const AccountsPage(key: ValueKey('loans'), view: 2),
        'money.creditors' => const DebtsPage(key: ValueKey('creditors'), owedToUs: false),
        'sell.held' => const HeldSalesPage(),
        'sales.history' => const SalesHistoryPage(),
        'sell.returns' => const ReturnsPage(),
        'sell.quotes' => const QuotesPage(),
        'money.shifts' => const ShiftsPage(),
        'settings.people' => const PeoplePage(),
        'reports.audit' => const AuditPage(),
        'checks.losses' => const LossesPage(),
        'settings.tills' => const PrintersPage(),
        'settings.cloud' => const CloudPage(),
        'settings.home' => const SettingsHomePage(),
        'settings.receipt' => const ReceiptSettingsPage(),
        'settings.modules' => const ModulesPage(),
        'sales.customers' => const CustomersPage(),
        'sales.insurers' => const InsurersPage(),
        'sales.loyalty' => const LoyaltyPage(),
        'sales.prescriptions' => const PrescriptionsPage(),
        'sales.controlled' => const ControlledPage(),
        'stock.medicines' => const MedicinesPage(),
        'stock.list' => const MedicineListPage(),
        'stock.quickedit' => const QuickEditPage(),
        'stock.card' => const StockCardPage(),
        'stock.formulations' => const FormulationsPage(),
        'stock.dead' => const StockHealthPage(key: ValueKey('dead'), deadOnly: true),
        'stock.kits' => const KitsPage(),
        'stock.receive' => const ReceivePage(key: ValueKey('addstock')),
        'stock.returns' => const SupplierReturnsPage(),
        'stock.count' => const CountPage(),
        'stock.reorder' => const ReorderPage(),
        'stock.orders' => const OrdersPage(),
        'stock.labels' => const LabelsPage(),
        'stock.druginfo' => const DrugInfoPage(),
        'stock.storage' => const StoragePage(),
        'team.messages' => const MessagesPage(),
        'team.reminders' => const RemindersPage(),
        'team.calendar' => const CalendarPage(),
        'team.notes' => const NotesPage(),
        'team.chat' => const ChatPage(),
        'team.quiz' => const QuizPage(),
        'team.board' => const StaffBoardPage(),
        'reports.health' => const StockHealthPage(),
        'reports.busy' => const BusyHoursPage(),
        'reports.safety' => const SafetyPage(),
        'team.help' => const HelpPage(),
        'settings.look' => const LookPage(),
        'stock.import' => const ImportPage(),
        'stock.names' => const NamesPage(),
        'stock.shelves' => const ShelvesPage(),
        'stock.branches' => const AllBranchesPage(),
        'stock.transfers' => const TransfersPage(),
        'stock.expiry' => const ExpiryPage(),
        'money.expenses' => const ExpensesPage(),
        'money.categories' => const ExpenseCategoriesPage(),
        'money.suppliers' => const SuppliersPage(),
        'money.debts' => const DebtsPage(key: ValueKey('debtors')),
        'money.accounts' => const AccountsPage(key: ValueKey('banks')),
        'money.cashbook' => const CashBookPage(),
        'money.payroll' => const PayrollPage(),
        'reports.statements' => const StatementsPage(),
        'reports.lines' => const SalesLinesPage(),
        'reports.weekly' => const WeeklyPage(),
        'reports.dashboard' => const DashboardPage(),
        'reports.sales' => const ReportsHubPage(),
        'reports.stock' => const StockReportPage(),
        'reports.sheet' => const StockSheetPage(),
        _ => PlannedPage(page: pageOf(id)),
      };
}

class TopBar extends ConsumerWidget {
  const TopBar({super.key, this.showSearch = true});
  final bool showSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    // Narrower than a laptop (a tablet, upright or sideways): search, the saved mark and the person shrink to icons,
    // and the pharmacy's name gives way, as on a phone.
    return LayoutBuilder(builder: (context, box) {
      final tight = box.hasBoundedWidth && box.maxWidth < 1250;
      return Container(
        height: 76,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(children: [
          const Tooltip(message: 'RxPos Pro', child: RxposLogo(size: 36)),
          const SizedBox(width: 14),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.pharmacy, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(s.branch, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: Palette.quiet)),
                ]),
              ),
            ),
          ),
          if (showSearch)
            tight
                ? IconButton(
                    tooltip: 'Search medicines, pages, sales',
                    icon: Icon(Icons.search, color: Palette.quiet),
                    onPressed: () => showSearchPalette(context, ref),
                  )
                : const _SearchPill(),
          SizedBox(width: tight ? 4 : 24),
          _SavedStatus(compact: tight),
          const SizedBox(width: 8),
          UpdateChip(compact: tight),
          const AlertBell(),
          if (!tight) const LookMenu(),
          SizedBox(width: tight ? 4 : 12),
          _UserMenu(compact: tight),
        ]),
      );
    });
  }
}

/// The top bar on a phone: the menu button, where you are, and search, alerts and the person as icons.
class CompactTopBar extends ConsumerWidget {
  const CompactTopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final page = pageOf(ref.watch(pageProvider));
    return Container(
      height: 60,
      padding: const EdgeInsets.only(left: 4, right: 8),
      child: Row(children: [
        IconButton(
          tooltip: 'Open the menu',
          icon: const Icon(Icons.menu),
          onPressed: () => Scaffold.of(context).openDrawer(),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(sectionOf(page.id).title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            Text('${s.pharmacy} · ${s.branch}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Palette.quiet)),
          ]),
        ),
        IconButton(
          tooltip: 'Search medicines, pages, sales',
          icon: Icon(Icons.search, color: Palette.quiet),
          onPressed: () => showSearchPalette(context, ref),
        ),
        const _SavedStatus(compact: true),
        const UpdateChip(compact: true),
        const AlertBell(),
        const _UserMenu(compact: true),
      ]),
    );
  }
}

class _SearchPill extends ConsumerWidget {
  const _SearchPill();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Material(
        color: Palette.rail,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => showSearchPalette(context, ref),
          child: Container(
            width: 440,
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(Icons.search, size: 24, color: Palette.quiet),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Search medicines, pages, sales…',
                    overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
              ),
              if (!onAndroid) const _Kbd('Ctrl+K'),
            ]),
          ),
        ),
      );
}

class _Kbd extends StatelessWidget {
  const _Kbd(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(5)),
        child: Text(text, style: TextStyle(fontSize: 13, color: Palette.quiet)),
      );
}

/// Where the till's records stand: saved here, sending, sent, or waiting for the internet.
class _SavedStatus extends ConsumerWidget {
  const _SavedStatus({this.compact = false});
  final bool compact; // only the coloured dot, on a phone

  static String _ago(DateTime t, DateTime now) {
    final m = now.difference(t).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    final h = m ~/ 60;
    return h < 24 ? '$h h ago' : 'on ${t.day}/${t.month}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(syncStatusProvider);
    final now = ref.read(clockProvider)();
    final (Color dot, String text, String tip) = !st.connected
        ? (Palette.good, 'Saved on this $deviceWord', 'Every sale is saved on this $deviceWord the moment it is completed. This till is not connected to the cloud.')
        : st.running
            ? (Palette.accent, 'Sending…', 'Sending this till\'s records to the cloud.')
            : st.error != null
                ? (
                    Palette.amber,
                    st.waiting > 0 ? 'Offline · ${st.waiting} waiting' : 'Offline',
                    'Everything is saved on this $deviceWord. ${st.error}. It sends by itself when the internet is back.'
                  )
                : st.waiting > 0
                    ? (Palette.amber, '${st.waiting} waiting', 'Saved on this $deviceWord; sends to the cloud within half a minute.')
                    : (
                        Palette.good,
                        st.lastSync == null ? 'Connected' : 'Synced ${_ago(st.lastSync!, now)}',
                        'Everything from this till is in the cloud.'
                      );
    return Tooltip(
      message: tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: st.connected && !st.running ? () => ref.read(syncProvider.notifier).tick() : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(children: [
            Icon(Icons.circle, size: 11, color: dot, semanticLabel: compact ? text : null),
            if (!compact) ...[
              const SizedBox(width: 8),
              Text(text, style: TextStyle(fontSize: 15, color: Palette.quiet)),
            ],
          ]),
        ),
      ),
    );
  }
}

class _UserMenu extends ConsumerWidget {
  const _UserMenu({this.compact = false});
  final bool compact; // only the round initial, on a phone

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    return PopupMenuButton<String>(
      tooltip: 'Lock or switch person',
      position: PopupMenuPosition.under,
      onSelected: (v) {
        if (v == 'lock') ref.read(lockedProvider.notifier).lock();
        if (v == 'pin') showChangePin(context, ref);
        if (v == 'help') ref.read(pageProvider.notifier).open('team.help');
        if (v == 'cloud') openRxposCloudSite(context, ref.read(databaseProvider));
        if (v == 'look') ref.read(pageProvider.notifier).open('settings.look');
        if (v == 'home') {
          final page = ref.read(pageProvider);
          setDevicePref(ref.read(databaseProvider), 'home.${s.userId}', page);
          notify(context, '${pageOf(page).title} is now where you start after signing in');
        }
      },
      itemBuilder: (_) => [
        if (compact) PopupMenuItem(enabled: false, child: Text('${s.userName} · ${s.roleLabel}')),
        PopupMenuItem(value: 'lock', child: Text(onAndroid ? 'Lock or switch person' : 'Lock or switch person  ·  Ctrl+L')),
        if (compact) const PopupMenuItem(value: 'look', child: Text('Look: light, dark and colours')),
        const PopupMenuItem(value: 'pin', child: Text('Change my PIN')),
        // Each person picks the page they start on; the usual one is the dashboard or the till.
        PopupMenuItem(
          value: 'home',
          enabled: devicePref(ref.read(databaseProvider), 'home.${s.userId}') != ref.read(pageProvider),
          child: const Text('Start on this page after signing in'),
        ),
        const PopupMenuItem(value: 'help', child: Text('Get help')),
        // The RxPOS cloud site of this pharmacy, in the web browser: the same pharmacy the RxPOS apps open.
        PopupMenuItem(value: 'cloud', child: Text('Open the pharmacy\'s cloud site (${rxposSiteOf(ref.read(databaseProvider)).host})')),
      ],
      child: Row(children: [
        if (!compact) ...[
          Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(s.userName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            Text(s.roleLabel, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
          ]),
          const SizedBox(width: 14),
        ],
        Container(
          width: compact ? 38 : 44,
          height: compact ? 38 : 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Palette.accentWash,
            shape: BoxShape.circle,
            border: Border.all(color: Palette.accent, width: 1.5),
          ),
          child: Text(s.userName.isEmpty ? '?' : s.userName[0],
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// The menu: twelve entries, one row each. Folded to icons on the till, so the till gets the room; open everywhere else.
/// The counts beside menu pages: medicines to reorder, batches expired or expiring, and so on, from today's alerts.
final menuCountsProvider = Provider<Map<String, int>>((ref) {
  ref.watch(dataVersionProvider);
  final alerts = Alerts(ref.watch(databaseProvider))
      .today(ref.watch(sessionProvider), now: ref.read(clockProvider)(), settings: ref.watch(settingsProvider));
  final counts = <String, int>{};
  for (final a in alerts) {
    if (a.count > 0) counts[a.page] = (counts[a.page] ?? 0) + a.count;
  }
  // Unread team chat messages, as the RxPOS apps count them on their Chat entry.
  final me = ref.watch(sessionProvider);
  if (me.userId.isNotEmpty) {
    final unread = TeamChat(ref.watch(databaseProvider)).unreadAll(me.userId);
    if (unread > 0) counts['team.chat'] = unread;
  }
  return counts;
});

class SideMenu extends ConsumerWidget {
  const SideMenu({super.key, required this.folded, this.width = 300, this.inDrawer = false});
  final bool folded;
  final double width;
  final bool inDrawer; // on a phone: picking an entry closes the drawer

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(pageProvider);
    final session = ref.watch(sessionProvider);
    final held = ref.watch(heldCountProvider);
    final counts = {...ref.watch(menuCountsProvider), if (held > 0) 'sell.held': held};
    final visible = visibleSections(session);
    final current = sectionOf(page);
    final pins = [for (final id in ref.watch(pinsProvider)) if (sections.any((s) => s.pages.any((p) => p.id == id)) && mayOpen(session, id)) id];
    void openSection(NavSection s) {
      if (inDrawer) Navigator.of(context).pop();
      _openSection(ref, s);
    }

    return AnimatedContainer(
      duration: Motion.normal,
      curve: Motion.curve,
      width: folded ? 100 : width,
      color: Palette.menu,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: folded ? 100 : width,
          maxWidth: folded ? 100 : width,
          child: folded
              ? SingleChildScrollView(child: Column(children: [
                  const SizedBox(height: 2),
                  IconButton(
                    tooltip: 'Open the menu',
                    icon: Icon(Icons.menu, color: Palette.menuQuiet),
                    onPressed: () => ref.read(menuOpenProvider.notifier).toggle(),
                  ),
                  for (final s in visible)
                    _RailItem(
                      section: s,
                      selected: s.id == current.id,
                      onTap: () => openSection(s),
                    ),
                ]))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    // The list fades out above the version line rather than cutting a row in half, so a longer
                    // section reads as "scroll for more".
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.white, Colors.white, Colors.transparent],
                        stops: [0, 0.94, 1],
                      ).createShader(r),
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 18, 16, 28), children: [
                      if (isTill(page) && !inDrawer)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(foregroundColor: Palette.menuQuiet),
                            onPressed: () => ref.read(menuOpenProvider.notifier).toggle(),
                            icon: const Icon(Icons.chevron_left),
                            label: const Text('Fold the menu'),
                          ),
                        ),
                      // Pages pinned from the page menu, above the headings (RxPOS's "Pinned").
                      if (pins.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                          child: Text('PINNED', style: TextStyle(fontSize: 12.5, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: Palette.menuQuiet)),
                        ),
                        for (final id in pins)
                          _PinRow(
                            page: pageOf(id),
                            icon: sectionOf(id).icon,
                            selected: id == page,
                            onTap: () {
                              if (inDrawer) Navigator.of(context).pop();
                              ref.read(pageProvider.notifier).open(id);
                            },
                          ),
                      ],
                      // One row per entry under the RxPOS apps' headings; an entry's pages are the tabs along the top.
                      for (var i = 0; i < visible.length; i++) ...[
                        if (visible[i].group != null && (i == 0 || visible[i - 1].group != visible[i].group))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                            child: Text(visible[i].group!.toUpperCase(),
                                style: TextStyle(fontSize: 12.5, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: Palette.menuQuiet)),
                          ),
                        _MenuRow(
                          section: visible[i],
                          selected: visible[i].id == current.id,
                          badge: _sum(visible[i].pages, counts),
                          onTap: () => openSection(visible[i]),
                        ),
                      ],
                    ]),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 8, 16, 18),
                    child: Text('RxPos Pro $appVersion', style: TextStyle(fontSize: 14, color: Palette.menuQuiet)),
                  ),
                ]),
        ),
      ),
    );
  }
}

/// A pinned page in the menu.
class _PinRow extends StatelessWidget {
  const _PinRow({required this.page, required this.icon, required this.selected, required this.onTap});
  final NavPage page;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: selected ? Palette.menuSel : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                Icon(Icons.push_pin, size: 18, color: selected ? Palette.menuSelInk : Palette.menuQuiet),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(page.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: selected ? Palette.menuSelInk : Palette.menuInk, fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _RailItem extends StatelessWidget {
  const _RailItem({required this.section, required this.selected, required this.onTap});
  final NavSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: section.title,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 53,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: selected ? Palette.menuSel : Colors.transparent,
                  border: Border.all(
                      color: selected ? Palette.menuMark : Color.alphaBlend(Palette.menuQuiet.withValues(alpha: 0.35), Palette.menu),
                      width: selected ? 2 : 1.2),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(section.icon, size: 18, color: selected ? Palette.menuSelInk : Palette.menuQuiet),
              ),
              const SizedBox(height: 2),
              Text(section.railLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? Palette.menuInk : Palette.menuQuiet,
                  )),
            ]),
          ),
        ),
      );
}

/// One entry of the menu: its icon, its name, the count of what needs a look across its pages, and its key.
class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.section, required this.selected, required this.onTap, this.badge});
  final NavSection section;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final key = section.pages.length == 1 ? section.pages.single.key : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? Palette.menuSel : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: selected ? BorderSide(color: Palette.menuMark, width: 1.5) : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Icon(section.icon, size: 22, color: selected ? Palette.menuSelInk : Palette.menuQuiet),
              const SizedBox(width: 14),
              Expanded(
                child: Text(section.title,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? Palette.menuSelInk : Palette.menuInk,
                    )),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                  decoration: BoxDecoration(color: selected ? Palette.menu : Palette.menuSel, borderRadius: BorderRadius.circular(10)),
                  child: Text(badge!,
                      style: TextStyle(fontSize: 13.5, color: selected ? Palette.menuInk : Palette.menuSelInk, fontWeight: FontWeight.w500)),
                ),
              if (key != null) ...[
                const SizedBox(width: 8),
                Text(key, style: TextStyle(fontSize: 13.5, color: selected ? Palette.menuSelInk : Palette.menuQuiet)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// The tab last open on each entry with tabs, so going back to an entry lands where you were.
final _lastTab = <String, String>{};

void _openSection(WidgetRef ref, NavSection s) {
  final last = _lastTab[s.id];
  ref.read(pageProvider.notifier).open(last != null && s.pages.any((p) => p.id == last) ? last : s.pages.first.id);
}

String? _sum(List<NavPage> entry, Map<String, int> counts) {
  final n = entry.fold<int>(0, (n, p) => n + (counts[p.id] ?? 0));
  return n == 0 ? null : countWord(n);
}

/// The tabs along the top of an entry that holds several pages. Each tab is one page; its badge is the page's
/// count in the menu. Opening a tab is opening that page.
class HubTabs extends ConsumerWidget {
  const HubTabs({super.key, required this.tabs, required this.page});
  final List<NavPage> tabs;
  final String page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final held = ref.watch(heldCountProvider);
    final counts = {...ref.watch(menuCountsProvider), if (held > 0) 'sell.held': held};
    if (pageOf(page).tab) _lastTab[sectionOf(page).id] = page; // the menu entry reopens the last tab, not a page opened from it
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Palette.line))),
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final t in tabs)
          _HubTab(
            title: tabTitle(t),
            selected: t.id == page,
            badge: counts[t.id] == null ? null : countWord(counts[t.id]!),
            onTap: () => ref.read(pageProvider.notifier).open(t.id),
          ),
      ]),
    );
  }
}

class _HubTab extends StatelessWidget {
  const _HubTab({required this.title, required this.selected, required this.onTap, this.badge});
  final String title;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: Motion.fast,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: selected ? Palette.accent : Colors.transparent, width: 3)),
            ),
            child: Row(children: [
              Text(title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? Palette.ink : Palette.quiet,
                  )),
              if (badge != null) ...[
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: Palette.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(9)),
                  child: Text(badge!, style: TextStyle(fontSize: 12.5, color: Palette.ink, fontWeight: FontWeight.w500)),
                ),
              ],
            ]),
          ),
        ),
      );
}

/// Light, dark or following Windows, and the look itself. Resting the mouse on a look shows it; leaving puts the chosen one back.
class LookMenu extends ConsumerWidget {
  const LookMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(lookChoiceProvider);
    final look = ref.watch(lookProvider);
    final pharmacy = PharmacyLooks.read(ref.watch(databaseProvider));
    final families = [for (final f in Looks.families) if (pharmacy.allows(f.id)) f];
    final notifier = ref.read(lookChoiceProvider.notifier);
    return PopupMenuButton<String>(
      tooltip: 'Look: light, dark and colours',
      position: PopupMenuPosition.under,
      icon: Icon(look.dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined, color: Palette.quiet),
      onCanceled: () => notifier.preview(null),
      onSelected: (v) {
        notifier.preview(null);
        if (v.startsWith('mode:')) {
          notifier.setMode(LookMode.values.byName(v.substring(5)));
        } else if (v.startsWith('look:')) {
          notifier.pick(v.substring(5));
        } else if (v.startsWith('text:')) {
          ref.read(textSizeProvider.notifier).set(TextSize.values.byName(v.substring(5)));
        } else if (v == 'settings') {
          ref.read(pageProvider.notifier).open('settings.look');
        }
      },
      itemBuilder: (_) => [
        for (final m in LookMode.values)
          PopupMenuItem(
            value: 'mode:${m.name}',
            height: 40,
            child: Row(children: [
              Icon(m == choice.mode ? Icons.radio_button_checked : Icons.radio_button_off, size: 18,
                  color: m == choice.mode ? Palette.accent : Palette.quiet),
              const SizedBox(width: 10),
              Text(m.label),
            ]),
          ),
        const PopupMenuDivider(),
        // Text size is each person's own.
        PopupMenuItem(
          enabled: false,
          height: 30,
          child: Text('My text size', style: TextStyle(fontSize: 13, color: Palette.quiet)),
        ),
        for (final t in TextSize.values)
          PopupMenuItem(
            value: 'text:${t.name}',
            height: 38,
            child: Row(children: [
              Icon(t == ref.read(textSizeProvider) ? Icons.radio_button_checked : Icons.radio_button_off, size: 18,
                  color: t == ref.read(textSizeProvider) ? Palette.accent : Palette.quiet),
              const SizedBox(width: 10),
              Text(t.label, style: TextStyle(fontSize: 14 * t.scale)),
            ]),
          ),
        const PopupMenuDivider(),
        for (final f in families)
          PopupMenuItem(
            value: 'look:${f.id}',
            height: 38,
            child: MouseRegion(
              onEnter: (_) => notifier.preview(f.id),
              child: Row(children: [
                _Swatch(f),
                const SizedBox(width: 10),
                Expanded(child: Text(f.name)),
                if (f.id == choice.family) Icon(Icons.check, size: 18, color: Palette.accent),
              ]),
            ),
          ),
        if (ref.read(sessionProvider).can('settings')) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: 'settings', height: 40, child: Text('Looks this pharmacy may use…')),
        ],
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.family);
  final LookFamily family;
  @override
  Widget build(BuildContext context) {
    // The look's three colours side by side: main, secondary, accent.
    return Container(
      width: 36,
      height: 20,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), border: Border.all(color: Palette.line)),
      child: Row(children: [for (final c in family.core) Expanded(child: ColoredBox(color: c))]),
    );
  }
}

/// Pop-ups for new alerts run in the app, not in tests, where they would change the pictures.
final alertWatchProvider = Provider<bool>((ref) => !Platform.environment.containsKey('FLUTTER_TEST'));

/// Today's alerts by topic, each saying why and opening its page; opening one or "Mark all read" marks them read. A new or
/// bigger urgent or needs-attention alert slides in at the top right once a day, outside 9 pm to 7 am; on the till only urgent ones do.
class AlertBell extends ConsumerStatefulWidget {
  const AlertBell({super.key});
  @override
  ConsumerState<AlertBell> createState() => _AlertBellState();
}

class _AlertBellState extends ConsumerState<AlertBell> {
  Timer? _first;
  Timer? _every;

  @override
  void initState() {
    super.initState();
    if (ref.read(alertWatchProvider)) {
      _first = Timer(const Duration(seconds: 4), _watch);
      _every = Timer.periodic(const Duration(minutes: 5), (_) => _watch());
    }
  }

  @override
  void dispose() {
    _first?.cancel();
    _every?.cancel();
    super.dispose();
  }

  List<Alert> _alerts() => Alerts(ref.read(databaseProvider))
      .today(ref.read(sessionProvider), now: ref.read(clockProvider)(), settings: ref.read(settingsProvider));

  void _watch() {
    if (!mounted || ref.read(lockedProvider)) return;
    final now = ref.read(clockProvider)();
    if (now.hour >= 21 || now.hour < 7) return;
    final alerts = Alerts(ref.read(databaseProvider));
    final today = dayOf(now);
    final onTill = isTill(ref.read(pageProvider));
    final seen = alerts.announced(today);
    for (final a in _alerts()) {
      if (a.level == AlertLevel.info || (onTill && a.level != AlertLevel.urgent)) continue;
      if (seen.contains(a.key)) continue;
      alerts.markAnnounced(today, a.key);
      showAlertToast(context, a, onOpen: () {
        Alerts(ref.read(databaseProvider)).markRead(today, [a]);
        ref.read(pageProvider.notifier).open(a.page);
      });
      setState(() {});
      return; // one at a time
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    ref.watch(sessionProvider);
    final alerts = _alerts();
    final today = dayOf(ref.read(clockProvider)());
    final read = Alerts(ref.read(databaseProvider)).read(today);
    final unread = [for (final a in alerts) if (!read.contains(a.key)) a];
    final urgent = unread.any((a) => a.level == AlertLevel.urgent);
    final groups = groupAlerts(alerts);
    Color toneOf(AlertLevel l) => l == AlertLevel.urgent ? Palette.bad : l == AlertLevel.attention ? Palette.amber : Palette.accent;
    return PopupMenuButton<String>(
      tooltip: alerts.isEmpty ? 'Alerts: all quiet' : 'Alerts: ${alerts.length} today, ${unread.length} new',
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 560),
      onSelected: (key) {
        final db = Alerts(ref.read(databaseProvider));
        if (key == '*') {
          db.markRead(today, alerts);
          setState(() {});
          return;
        }
        final a = alerts.firstWhere((a) => a.key == key);
        db.markRead(today, [a]);
        ref.read(pageProvider.notifier).open(a.page);
      },
      icon: Badge(
        isLabelVisible: unread.isNotEmpty,
        backgroundColor: urgent ? Palette.bad : Palette.accent,
        textColor: urgent ? Colors.white : Palette.onAccent,
        label: Text(countWord(unread.length)),
        child: Icon(unread.isEmpty ? Icons.notifications_none : Icons.notifications_active_outlined, color: Palette.quiet),
      ),
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          enabled: false,
          height: 40,
          child: SizedBox(
            width: 400,
            child: Row(children: [
              Text('Alerts', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Palette.ink)),
              const SizedBox(width: 8),
              if (unread.isNotEmpty) Text('${unread.length} new', style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
            ]),
          ),
        ),
        if (unread.isNotEmpty)
          PopupMenuItem<String>(
            value: '*',
            height: 36,
            child: Row(children: [
              Icon(Icons.done_all, size: 18, color: Palette.accent),
              const SizedBox(width: 8),
              Text('Mark all read', style: TextStyle(fontSize: 14.5, color: Palette.accent, fontWeight: FontWeight.w600)),
            ]),
          ),
        if (alerts.isEmpty)
          PopupMenuItem<String>(
            enabled: false,
            child: SizedBox(
              width: 400,
              child: Row(children: [
                Icon(Icons.check_circle_outline, color: Palette.good),
                const SizedBox(width: 10),
                Text('All quiet. Nothing needs you today.', style: TextStyle(color: Palette.ink)),
              ]),
            ),
          ),
        for (final (group, items) in groups) ...[
          PopupMenuItem<String>(
            enabled: false,
            height: 38,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Row(children: [
              Icon(alertGroupIcon(group), size: 16, color: Palette.quiet),
              const SizedBox(width: 8),
              Text(group.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.quiet, letterSpacing: 0.2)),
            ]),
          ),
          for (final a in items)
            PopupMenuItem<String>(
              value: a.key,
              height: 62,
              child: SizedBox(
                width: 400,
                child: Row(children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: read.contains(a.key) ? Colors.transparent : toneOf(a.level),
                      border: Border.all(color: toneOf(a.level), width: 1.4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(a.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.5, fontWeight: read.contains(a.key) ? FontWeight.w500 : FontWeight.w700)),
                      Text(a.why, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Palette.quiet)),
                    ]),
                  ),
                  if (a.level != AlertLevel.info)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(a.level == AlertLevel.urgent ? 'Urgent' : 'Soon', style: TextStyle(fontSize: 12, color: toneOf(a.level), fontWeight: FontWeight.w600)),
                    ),
                  Icon(Icons.chevron_right, size: 18, color: Palette.faint),
                ]),
              ),
            ),
        ],
      ],
    );
  }
}

/// The quiet warning before an idle lock: any key or click keeps the till open.
class _LockingSoon extends StatelessWidget {
  const _LockingSoon({required this.seconds});
  final int seconds;

  @override
  Widget build(BuildContext context) => Material(
        color: Palette.ink.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(value: seconds / 10, strokeWidth: 2.5, color: Palette.page, backgroundColor: Palette.page.withValues(alpha: 0.2)),
            ),
            const SizedBox(width: 12),
            Text('Locking in $seconds s · press any key or click to stay signed in',
                style: TextStyle(fontSize: 15, color: Palette.page)),
          ]),
        ),
      );
}

/// This pharmacy's page on the RxPOS cloud site (`rxposug.com/<pharmacy>`), or the site itself before the link.
Uri rxposSiteOf(AppDatabase db) {
  final a = RxposAccount.read(db);
  final base = (a.url.isNotEmpty ? a.url : rxposLiveAddress).replaceFirst(RegExp(r'/+$'), '');
  return Uri.parse(a.pharmacy.isEmpty ? base : '$base/${a.pharmacy}');
}

/// Opens the RxPOS cloud site in the web browser, where the RxPOS owner console and the web app are.
Future<void> openRxposCloudSite(BuildContext context, AppDatabase db) async {
  final url = rxposSiteOf(db);
  if (!await launchUrl(url, mode: LaunchMode.externalApplication) && context.mounted) {
    notify(context, 'Open $url in a web browser', problem: true);
  }
}

/// A page keeps at least [minHeight] to lay itself out in. On a laptop with display scaling at 125–150 % the window can be
/// shorter than that, and a page that fits its own height would be cut off with no way to reach its bottom. Then the whole
/// page scrolls with the mouse wheel instead, as a web page does in RxPOS. A list inside the page scrolls first; once it is
/// at its end, the wheel moves the page.
class RoomyPage extends StatefulWidget {
  const RoomyPage({super.key, required this.child, this.minHeight = 640});
  final Widget child;
  final double minHeight;

  @override
  State<RoomyPage> createState() => _RoomyPageState();
}

class _RoomyPageState extends State<RoomyPage> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (!box.hasBoundedHeight || box.maxHeight >= widget.minHeight) return widget.child;
        return Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            child: SizedBox(height: widget.minHeight, child: widget.child),
          ),
        );
      });
}
