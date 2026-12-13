import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/device_prefs.dart';
import '../data/weekly.dart';
import '../state/app_state.dart';
import '../state/look.dart';
import '../state/sync_state.dart';
import 'money/accounts_page.dart';
import 'money/cash_book_page.dart';
import 'money/debts_page.dart';
import 'money/expenses_page.dart';
import 'money/payroll_page.dart';
import 'money/shifts_page.dart';
import 'nav.dart';
import 'pages.dart';
import 'reports/audit_page.dart';
import 'reports/report_pages.dart';
import 'reports/sales_lines_page.dart';
import 'reports/statements_page.dart';
import 'reports/stock_sheet_page.dart';
import 'reports/weekly_glance.dart';
import 'reports/weekly_page.dart';
import 'sales/calendar_page.dart';
import 'sales/customers_page.dart';
import 'sales/insurers_page.dart';
import 'sales/loyalty_page.dart';
import 'sales/notes_page.dart';
import 'sales/prescriptions_page.dart';
import 'sales/quotes_page.dart';
import 'sales/reminders_page.dart';
import 'sales/returns_page.dart';
import 'settings/cloud_page.dart';
import 'settings/look_page.dart';
import 'settings/modules_page.dart';
import 'settings/people_page.dart';
import 'settings/printers_page.dart';
import 'settings/receipt_page.dart';
import 'search_palette.dart';
import 'stock/count_page.dart';
import 'stock/drug_info_page.dart';
import 'stock/expiry_page.dart';
import 'stock/import_page.dart';
import 'stock/kits_page.dart';
import 'stock/labels_page.dart';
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
import 'till/till_page.dart';

const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '3.0');

/// The window: top bar, the menu on the left and the page on show.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  bool _paletteOpen = false;
  Timer? _idle;
  Timer? _sync;
  Timer? _glance;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _resetIdle();
    _glance = Timer(const Duration(seconds: 9), _weeklyGlance);
    if (ref.read(autoSyncProvider)) {
      // Send to the cloud and make the day's backup every half minute; the first round soon after opening.
      _sync = Timer.periodic(const Duration(seconds: 30), (_) => ref.read(syncProvider.notifier).tick());
      Timer(const Duration(seconds: 3), () {
        if (mounted) ref.read(syncProvider.notifier).tick();
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _idle?.cancel();
    _sync?.cancel();
    _glance?.cancel();
    super.dispose();
  }

  /// Last week at a glance, once a week on this computer, for people who see reports and not while they sell.
  void _weeklyGlance() {
    if (!mounted) return;
    final session = ref.read(sessionProvider);
    if (!mayOpen(session, 'reports.weekly')) return;
    if (ref.read(pageProvider) == 'sell.till' || ModalRoute.of(context)?.isCurrent == false) {
      _glance = Timer(const Duration(seconds: 30), _weeklyGlance);
      return;
    }
    final db = ref.read(databaseProvider);
    final monday = shiftDay(mondayOf(ref.read(clockProvider)()), -7);
    if (devicePref(db, 'weeklyGlance') == monday) return;
    final week = Weekly(db).week(monday);
    setDevicePref(db, 'weeklyGlance', monday);
    if (week.empty) return;
    showDialog<void>(
      context: context,
      builder: (_) => WeeklyGlance(week: week, onOpen: () => ref.read(pageProvider.notifier).open('reports.weekly')),
    );
  }

  /// Locks the till after the minutes the administrator set with nobody touching it (0 means never).
  void _resetIdle() {
    _idle?.cancel();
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
    final name = ref.read(sessionProvider).userName;
    ref.read(lockedProvider.notifier).lock();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$name was signed out: nobody used the till for a while.')));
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
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(pageProvider);
    final locked = ref.watch(lockedProvider);
    ref.listen(settingsProvider, (_, _) => _resetIdle());
    final folded = page == 'sell.till' && !ref.watch(menuOpenProvider);
    return Listener(
      onPointerDown: (_) => _resetIdle(),
      onPointerSignal: (_) => _resetIdle(),
      child: Scaffold(
        body: AnimatedSwitcher(
          duration: Motion.normal,
          switchInCurve: Motion.curve,
          child: locked
              ? const SignInScreen(key: ValueKey('locked'))
              : Column(key: const ValueKey('open'), children: [
                  const TopBar(),
                  const Divider(),
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SideMenu(folded: folded),
                      VerticalDivider(width: 1, color: Palette.line),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: Motion.fast,
                          switchInCurve: Motion.curve,
                          child: KeyedSubtree(key: ValueKey(page), child: _pageFor(page)),
                        ),
                      ),
                    ]),
                  ),
                ]),
        ),
      ),
    );
  }

  Widget _pageFor(String id) => switch (id) {
        'sell.till' => const TillPage(),
        'sell.held' => const HeldSalesPage(),
        'sales.history' => const SalesHistoryPage(),
        'sell.returns' => const ReturnsPage(),
        'sell.quotes' => const QuotesPage(),
        'money.shifts' => const ShiftsPage(),
        'settings.people' => const PeoplePage(),
        'reports.audit' => const AuditPage(),
        'settings.tills' => const PrintersPage(),
        'settings.cloud' => const CloudPage(),
        'settings.receipt' => const ReceiptSettingsPage(),
        'settings.modules' => const ModulesPage(),
        'sales.customers' => const CustomersPage(),
        'sales.insurers' => const InsurersPage(),
        'sales.loyalty' => const LoyaltyPage(),
        'sales.prescriptions' => const PrescriptionsPage(),
        'sales.controlled' => const ControlledPage(),
        'stock.medicines' => const MedicinesPage(),
        'stock.kits' => const KitsPage(),
        'stock.receive' => const ReceivePage(),
        'stock.returns' => const SupplierReturnsPage(),
        'stock.count' => const CountPage(),
        'stock.reorder' => const ReorderPage(),
        'stock.orders' => const OrdersPage(),
        'stock.labels' => const LabelsPage(),
        'stock.druginfo' => const DrugInfoPage(),
        'stock.storage' => const StoragePage(),
        'team.reminders' => const RemindersPage(),
        'team.calendar' => const CalendarPage(),
        'team.notes' => const NotesPage(),
        'settings.look' => const LookPage(),
        'stock.import' => const ImportPage(),
        'stock.names' => const NamesPage(),
        'stock.shelves' => const ShelvesPage(),
        'stock.transfers' => const TransfersPage(),
        'stock.expiry' => const ExpiryPage(),
        'money.expenses' => const ExpensesPage(),
        'money.suppliers' => const SuppliersPage(),
        'money.debts' => const DebtsPage(),
        'money.accounts' => const AccountsPage(),
        'money.cashbook' => const CashBookPage(),
        'money.payroll' => const PayrollPage(),
        'reports.statements' => const StatementsPage(),
        'reports.lines' => const SalesLinesPage(),
        'reports.weekly' => const WeeklyPage(),
        'reports.dashboard' => const DashboardPage(),
        'reports.sales' => const SalesReportPage(),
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
    return Container(
      height: 76,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(children: [
        SizedBox(
          width: 300,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.pharmacy, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(s.branch, style: TextStyle(fontSize: 15, color: Palette.quiet)),
          ]),
        ),
        const Spacer(),
        if (showSearch) const _SearchPill(),
        const SizedBox(width: 24),
        const _SavedStatus(),
        const SizedBox(width: 12),
        const LookMenu(),
        const SizedBox(width: 12),
        const _UserMenu(),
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
              SizedBox(width: 10),
              Expanded(
                child: Text('Search medicines, pages, sales…',
                    overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: Palette.quiet)),
              ),
              _Kbd('Ctrl+K'),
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
  const _SavedStatus();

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
        ? (Palette.good, 'Saved on this PC', 'Every sale is saved on this PC the moment it is completed. This till is not connected to the cloud.')
        : st.running
            ? (Palette.accent, 'Sending…', 'Sending this till\'s records to the cloud.')
            : st.error != null
                ? (
                    Palette.amber,
                    st.waiting > 0 ? 'Offline · ${st.waiting} waiting' : 'Offline',
                    'Everything is saved on this PC. ${st.error}. It sends by itself when the internet is back.'
                  )
                : st.waiting > 0
                    ? (Palette.amber, '${st.waiting} waiting', 'Saved on this PC; sends to the cloud within half a minute.')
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
            Icon(Icons.circle, size: 11, color: dot),
            const SizedBox(width: 8),
            Text(text, style: TextStyle(fontSize: 15, color: Palette.quiet)),
          ]),
        ),
      ),
    );
  }
}

class _UserMenu extends ConsumerWidget {
  const _UserMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    return PopupMenuButton<String>(
      tooltip: 'Lock or switch person',
      position: PopupMenuPosition.under,
      onSelected: (v) {
        if (v == 'lock') ref.read(lockedProvider.notifier).lock();
        if (v == 'pin') showChangePin(context, ref);
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'lock', child: Text('Lock or switch person  ·  Ctrl+L')),
        PopupMenuItem(value: 'pin', child: Text('Change my PIN')),
      ],
      child: Row(children: [
        Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(s.userName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          Text(s.roleLabel, style: TextStyle(fontSize: 14.5, color: Palette.quiet)),
        ]),
        const SizedBox(width: 14),
        Container(
          width: 44,
          height: 44,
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

/// The menu: six sections. Folded to icons on the till, so the till gets the room; open everywhere else.
class SideMenu extends ConsumerWidget {
  const SideMenu({super.key, required this.folded});
  final bool folded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(pageProvider);
    final session = ref.watch(sessionProvider);
    final held = ref.watch(heldCountProvider);
    final visible = visibleSections(session);
    final current = sectionOf(page);
    return AnimatedContainer(
      duration: Motion.normal,
      curve: Motion.curve,
      width: folded ? 100 : 300,
      color: Palette.rail,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: folded ? 100 : 300,
          maxWidth: folded ? 100 : 300,
          child: folded
              ? SingleChildScrollView(child: Column(children: [
                  const SizedBox(height: 6),
                  IconButton(
                    tooltip: 'Open the menu',
                    icon: Icon(Icons.menu, color: Palette.quiet),
                    onPressed: () => ref.read(menuOpenProvider.notifier).toggle(),
                  ),
                  for (final s in visible)
                    _RailItem(
                      section: s,
                      selected: s.id == current.id,
                      onTap: () => ref.read(pageProvider.notifier).open(s.pages.first.id),
                    ),
                ]))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 18, 16, 8), children: [
                      if (page == 'sell.till')
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => ref.read(menuOpenProvider.notifier).toggle(),
                            icon: const Icon(Icons.chevron_left),
                            label: const Text('Fold the menu'),
                          ),
                        ),
                      for (final s in visible) ...[
                        _SectionRow(
                          section: s,
                          open: s.id == current.id,
                          onTap: () => ref.read(pageProvider.notifier).open(s.pages.first.id),
                        ),
                        if (s.id == current.id)
                          for (final p in s.pages)
                            _PageRow(
                              page: p,
                              selected: p.id == page,
                              badge: p.id == 'sell.held' && held > 0 ? '$held' : null,
                              onTap: () => ref.read(pageProvider.notifier).open(p.id),
                            ),
                      ],
                    ]),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(28, 8, 16, 18),
                    child: Text('RxPos Pro $appVersion · Windows', style: TextStyle(fontSize: 14, color: Palette.quiet)),
                  ),
                ]),
        ),
      ),
    );
  }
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
            height: 84,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: selected ? Palette.accentSoft : Colors.transparent,
                  border: Border.all(color: selected ? Palette.accent : Palette.line, width: selected ? 2 : 1.2),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(section.icon, size: 22, color: selected ? Palette.accent : Palette.quiet),
              ),
              const SizedBox(height: 7),
              Text(section.railLabel,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? Palette.ink : Palette.quiet,
                  )),
            ]),
          ),
        ),
      );
}

class _SectionRow extends StatelessWidget {
  const _SectionRow({required this.section, required this.open, required this.onTap});
  final NavSection section;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Row(children: [
            Icon(section.icon, size: 22, color: open ? Palette.accent : Palette.quiet),
            const SizedBox(width: 14),
            Expanded(
              child: Text(section.title,
                  style: TextStyle(fontSize: 17, fontWeight: open ? FontWeight.w600 : FontWeight.w400)),
            ),
          ]),
        ),
      );
}

class _PageRow extends StatelessWidget {
  const _PageRow({required this.page, required this.selected, required this.onTap, this.badge});
  final NavPage page;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 36, bottom: 4),
        child: Material(
          color: selected ? Palette.accentSoft : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: selected ? BorderSide(color: Palette.accent, width: 1.5) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                Expanded(
                  child: Text(page.title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        color: page.built ? Palette.ink : Palette.quiet,
                      )),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                    decoration: BoxDecoration(color: Palette.accentSoft, borderRadius: BorderRadius.circular(10)),
                    child: Text(badge!, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                  ),
                if (page.key != null) Text(page.key!, style: TextStyle(fontSize: 13.5, color: Palette.quiet)),
              ]),
            ),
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
    final l = family.light, d = family.dark;
    return Container(
      width: 34,
      height: 20,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), border: Border.all(color: Palette.line)),
      child: Row(children: [
        Expanded(child: ColoredBox(color: l.page, child: Center(child: Container(width: 8, height: 8, color: l.accent)))),
        Expanded(child: ColoredBox(color: d.page, child: Center(child: Container(width: 8, height: 8, color: d.accent)))),
      ]),
    );
  }
}
