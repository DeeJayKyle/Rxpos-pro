import 'package:rxpos/core/theme/themes.dart' show TonesOfContext;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/rules/kits.dart';
import '../../../core/data/pharmacy_providers.dart';
import '../../../core/entities/sale.dart';
import '../../../core/presentation/widgets.dart';
import '../../../core/rules/dates.dart';
import '../../../core/rules/stock.dart';
import '../../auth/application/session_controller.dart';
import '../../sales_history/presentation/sales_screen.dart' show ageText, isOldDraft;
import '../../../core/presentation/charts.dart';
import '../domain/figures.dart';
import '../domain/insights.dart';
import 'bento_row.dart';
import 'dash_extras.dart';
import 'dashboard_panels.dart';
import 'sale_checks.dart';
import 'clean_parts.dart';
import '../domain/clean_dashboard.dart';
import '../../../core/data/device_settings.dart';
import '../../storage/presentation/storage_screen.dart';
import '../../../core/presentation/page_menu.dart' show registerPageMenu;

/// Home, the clean dashboard (src/pages/Dashboard.jsx; the owner's choice, 2026-11-15): period chips, the four figures
/// against the period before, one sales chart (Daily / Monthly), stock health, the top medicines and the latest sales.
/// The other cards are widgets that can be switched back on (Edit widgets, kept on this device).
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});
  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _topBy = 'amount', _chart = 'daily';

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(pharmacyProvider).value;
    final sales = ref.watch(tableProvider('sales')).value;
    final expenses = ref.watch(tableProvider('expenses')).value;
    final purchases = ref.watch(tableProvider('purchases')).value ?? const [];
    final session = ref.watch(sessionControllerProvider).value;
    final can = ref.watch(permissionsProvider).value ?? const <String>{};
    final layout = DashLayout.parse(ref.watch(deviceValueProvider('dash')).value);
    void save(String v) => ref.read(deviceValueProvider('dash').notifier).set(v);
    // 1.32/1.33: the Dashboard needs "See the Dashboard"; its sales and money need "Sales and money on the Dashboard"
    // as well, so a dispenser sees stock, expiry and reminders only (src/pages/Dashboard.tsx)
    if (ref.watch(permissionsProvider).hasValue && !can.contains('dashboard')) return _PlainHome(name: session?.userName ?? '', can: can);
    final money = can.contains('dashboard.sales');
    if (data == null || sales == null || expenses == null) return const PageSkeleton();
    final s = data.settings;
    // the figure cards: the whole amount, or short (UGX 152K) when This device → Amounts says so (1.14.1)
    final shortAmounts = ref.watch(deviceValueProvider(amountStyleKey)).value == 'short';
    String cardAmount(num v) => shortAmounts ? s.moneyShort(v) : s.money(v);
    final saleList = sales.map(Sale.fromRecord).toList();
    final f = Figures.of(saleList, expenses, branch: data.branch, purchases: purchases);
    final period = money ? layout.period : 'today';
    final pf = periodFigures(f.byDay, period);
    final c = pf.cur, pv = pf.prev, vs = vsWords[period]!;
    final isToday = period == 'today';
    final branchRows = ref.watch(tableProvider('branches')).value ?? const [];
    final multiBranch = branchRows.length > 1; // expenses are pharmacy-wide
    final branchName = multiBranch ? '${branchRows.where((b) => b['id'] == data.branch).firstOrNull?['name'] ?? 'Main branch'} · ' : '';
    final day = today();
    final range = pf.range;
    final topFrom = isToday ? '${day.substring(0, 8)}01' : range.from, topWords = isToday ? 'this month' : periodWords[period]!;
    final top = topMedicines(saleList, topFrom, day, branch: data.branch, by: _topBy);
    final drafts = data.drafts.where((x) => session?.role != 'cashier' || x.userId == session?.userId).toList();
    final oldDrafts = drafts.where(isOldDraft).toList();
    final oldest = drafts.isEmpty ? null : drafts.reduce((a, b) => a.startedAt.compareTo(b.startedAt) <= 0 ? a : b);
    final stocked = data.products.where((p) => data.stockOf(p.id) > 0).toList();
    final low = stocked.where((p) => isLowStock(p, data.stockOf(p.id))).length;
    final warn = s.expiryWarnDays.round();
    final exp = expiryBatches(stocked, data.stock.batchesOf, data.stockOf, warn);
    final value = stockValue(stocked, data.stock.batchesOf);
    final soonN = exp.soon.map((x) => x.$1.id).toSet().length, expiredN = exp.expired.map((x) => x.$1.id).toSet().length;
    final health = stockHealth(data.products, data.stock.batchesOf, data.stockOf, warn: warn);
    final m = f.month(monthOf(day));
    final draftsTo = drafts.any((x) => x.kind == 'delivery') && (oldDrafts.any((x) => x.kind == 'delivery') || !drafts.any((x) => x.kind == 'sale')) ? '/purchases?tab=drafts' : '/sales';
    final promote = data.features['promos'] == false ? const <Insight>[] : promoteToday(insights(data.products, data.stockOf, data.stock.batchesOf, saleList, s));
    final checks = can.contains('audit');

    // the figure cards' places (the Pharmacy themes colour each by its place: src/styles/glossy.css)
    final gpShown = can.contains('reports'), expShown = can.contains('finance') || can.contains('reports');
    final expSlot = gpShown ? 2 : 1, txSlot = 1 + (gpShown ? 1 : 0) + (expShown ? 1 : 0);
    // each figure's ring (src/pages/Dashboard.jsx): sales and receipts against the period before, profit and expenses
    // as a share of sales
    int? share(double a, double b) => b > 0 ? (a / b * 100).round() : null;
    final vsRing = vs.replaceFirst(RegExp(r'^\s*·?\s*vs '), '');
    const moneyCards = {'figures', 'chart', 'top', 'recent', 'busy', 'bento', 'totals'};
    Widget? card(String id) => !money && moneyCards.contains(id) ? null : switch (id) {
          'figures' => StatGrid(children: [
              StatCard(slot: 0, ring: share(c.total, pv.total), ringTitle: 'of the sales $vsRing', label: isToday ? 'Today\'s sales' : 'Sales', value: cardAmount(c.total), full: s.money(c.total), icon: Icons.payments_outlined, foot: false,
                  onTap: can.contains('sales.view') ? () => context.go('/sales?from=${range.from}&to=${range.to}') : null),
              if (can.contains('reports'))
                StatCard(slot: 1, ring: share(c.grossProfit, c.total), ringTitle: 'gross margin (profit ÷ sales)', label: isToday ? 'Gross profit today' : 'Gross profit', value: cardAmount(c.grossProfit), full: s.money(c.grossProfit), icon: Icons.trending_up, color: context.tones.violet, foot: false,
                    onTap: () => context.go('/reports?tab=profit&from=${range.from}&to=${range.to}')),
              if (can.contains('finance') || can.contains('reports'))
                StatCard(slot: expSlot, ring: share(c.expenses, c.total), ringTitle: 'of sales spent on expenses', label: isToday ? 'Today\'s expenses' : 'Expenses', value: cardAmount(c.expenses), full: s.money(c.expenses), icon: Icons.account_balance_wallet_outlined, color: context.tones.warn, foot: false,
                    onTap: () => context.go(can.contains('finance') ? '/finance?tab=expenses' : '/reports?tab=expenses&from=${range.from}&to=${range.to}')),
              StatCard(slot: txSlot, ring: share(c.count.toDouble(), pv.count.toDouble()), ringTitle: 'of the receipts $vsRing', label: 'Transactions', value: '${c.count}', icon: Icons.receipt_long_outlined, color: context.tones.info, foot: false,
                  onTap: can.contains('sales.view') ? () => context.go('/sales?from=${range.from}&to=${range.to}') : null),
            ]),
          'chart' => Card(child: Padding(padding: const EdgeInsets.all(12), child: () {
              final pick = SegmentedButton<String>(
                key: const Key('chart-kind'),
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [ButtonSegment(value: 'daily', label: Text('Daily')), ButtonSegment(value: 'monthly', label: Text('Monthly'))],
                selected: {_chart},
                onSelectionChanged: (v) => setState(() => _chart = v.first),
              );
              return _chart == 'daily'
                  ? DailyTrend(days: chartDays(period), byDay: {for (final e in f.byDay.entries) e.key: e.value.total}, counts: {for (final e in f.byDay.entries) e.key: e.value.count.toDouble()}, keysFor: (n) => lastDays(n), money: s.money, extra: pick, onDay: (k) => context.go('/sales?from=$k&to=$k'))
                  : MonthLines(money: s.money, monthKeys: (n) => lastMonths(n), extra: pick, series: [
                      ('Sales', moneyInOf(context), {for (final e in f.byMonth.entries) e.key: e.value.total}),
                      if (can.contains('reports')) ('Purchases', purchasesColorOf(context), f.purchasesByMonth),
                      if (can.contains('finance') || can.contains('reports')) ('Expenses', expensesColorOf(context), {for (final e in f.byMonth.entries) e.key: e.value.expenses}),
                      if (can.contains('reports')) ('Gross profit', profitColorOf(context), {for (final e in f.byMonth.entries) e.key: e.value.grossProfit}),
                    ]);
            }())),
          'health' => HealthCard(health: health, rows: [
              if (money && can.contains('reports')) ('Stock value', s.money(value.value), 'at cost, expired not included', '/reports?tab=stock'),
              ('Low stock', '$low', 'at or below the reorder level', '/inventory?filter=low'),
              ('Soon expiring', '$soonN', 'within $warn days', '/inventory?filter=expiring'),
              ('Expired', '$expiredN', expiredN == 0 ? 'nothing expired in stock' : 'in stock: return or write off', '/inventory?filter=expired'),
              if (drafts.isNotEmpty) ('Open drafts', '${drafts.length}', oldDrafts.isNotEmpty ? '${oldDrafts.length} waiting too long · oldest ${ageText(oldest!.startedAt)}' : 'held sales and deliveries', draftsTo),
            ]),
          'top' => TopMedicinesCard(top: top, words: topWords, by: _topBy, onBy: (v) => setState(() => _topBy = v), money: s.money, canProfit: can.contains('reports'),
              onAll: can.contains('reports') ? () => context.go('/reports?tab=products&from=$topFrom&to=$day') : null),
          'recent' => can.contains('sales.view')
              ? RecentSalesCard(sales: (saleList.where((x) => x.branchId == data.branch && x.status != 'refunded').toList()..sort((a, b) => b.date.compareTo(a.date))).take(5).toList(), settings: s)
              : null,
          'checks' => checks ? SaleChecksCard(branch: data.branch, money: s.money) : null,
          'busy' => () {
              final w7 = localDate(DateTime.now().subtract(const Duration(days: 6)));
              final from = range.from.compareTo(w7) < 0 ? range.from : w7;
              final pw = periodWords[period]!;
              return BusyHoursCard(sales: saleList, branch: data.branch, from: from, words: from == range.from && !isToday ? (pw.startsWith('last') ? 'in the $pw' : pw) : 'in the last 7 days');
            }(),
          'bento' => BentoRow(byDay: f.byDay, sales: saleList, branch: data.branch, money: s.money, moneyShort: cardAmount, expiring: soonN + expiredN, low: low, can: can),
          'alerts' => StatGrid(children: [
              StatCard(label: 'Low stock', value: '$low', sub: 'in stock, at or below reorder level', icon: Icons.inventory_2_outlined, color: low > 0 ? context.tones.warn : null, onTap: () => context.go('/inventory?filter=low')),
              StatCard(label: 'Soon expiring', value: '$soonN', sub: 'within $warn days', icon: Icons.event_outlined, color: soonN > 0 ? context.tones.warn : null, onTap: () => context.go('/inventory?filter=expiring')),
              StatCard(label: 'Expired', value: '$expiredN', sub: expiredN == 0 ? 'nothing expired in stock' : 'in stock: return or write off', icon: Icons.gpp_maybe_outlined,
                  color: expiredN > 0 ? Theme.of(context).colorScheme.error : context.tones.ok, onTap: () => context.go('/inventory?filter=expired')),
            ]),
          'promote' => promote.isEmpty
              ? null
              : Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Promote today', style: Theme.of(context).textTheme.titleMedium),
                  for (final x in promote)
                    ListTile(
                      dense: true,
                      title: Text(x.p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${x.staff} · ${x.note}'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(s.money(x.p.price)),
                        IconButton(tooltip: 'Share ${x.p.name} on WhatsApp', icon: const Icon(Icons.share_outlined),
                            onPressed: () => launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(shareText(x.p, s))}'), mode: LaunchMode.externalApplication)),
                      ]),
                    ),
                ]))),
          'weather' => data.features['weather'] != false ? const WeatherCard(compact: true) : null,
          'totals' => StatGrid(children: [
              StatCard(label: 'Products', value: '${data.products.length}', icon: Icons.medication_outlined, onTap: () => context.go('/medicines')),
              StatCard(label: 'Customers', value: '${data.customers.where((x) => x.id != 'walk-in').length}', icon: Icons.people_outline, onTap: () => context.go('/customers')),
              StatCard(label: 'This month', value: cardAmount(m.total), full: s.money(m.total), sub: '${m.count} sales', icon: Icons.calendar_month_outlined),
            ]),
          _ => null,
        };
    final spans = {for (final w in dashWidgets) w.$1: w.$3};
    registerPageMenu('/', () => [
          (label: 'Edit widgets…', icon: Icons.tune, onTap: () => showEditWidgets(context, layout, save)),
          if (layout.sizes.isNotEmpty) (label: 'Cards back to their usual sizes', icon: Icons.restart_alt, onTap: () => save(layout.encode(sizes: const {}))),
          (label: 'New sale', icon: Icons.point_of_sale, onTap: () => context.go('/pos')),
        ]);

    return PageFrame(
      title: '',
      scroll: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        RiseIn(index: 0, child: SizedBox(width: double.infinity, child: GreetingCard(pharmacy: s.name, name: session?.userName ?? '', canSell: can.contains('pos.sell')))),
        const SizedBox(height: 12),
        // the period chips across the width (Edit widgets moved to This device, the owner's choice 2026-11-20)
        if (money) SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            key: const Key('period-chips'),
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            showSelectedIcon: false,
            segments: [for (final (k, l) in periods) ButtonSegment(value: k, label: Text(l, maxLines: 1, softWrap: false))],
            selected: {period},
            onSelectionChanged: (v) => save(layout.encode(period: v.first)),
          ),
        ),
        // what the figures cover, in words
        if (money) Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('$branchName${isToday ? 'today' : periodWords[period]} · sales incl. tax, refunds left out · gross profit = sales less tax and cost of goods',
              key: const Key('dash-scope'), style: Theme.of(context).textTheme.bodySmall),
        ),
        // UI batch 3: What's new after an update (B8), the setup checklist of a new pharmacy (B7)
        WhatsNewCard(usedBefore: saleList.any((x) => x.date.length >= 10 && localDate(DateTime.tryParse(x.date)?.toLocal() ?? DateTime.now()).compareTo(day) < 0)),
        if (can.contains('settings.manage') && saleList.length < 100)
          SetupChecklistCard(steps: setupSteps(products: data.products.length, stocked: stocked.isNotEmpty, users: (ref.watch(tableProvider('users')).value ?? const []).length,
              settings: s, tills: (ref.watch(tableProvider('counters')).value ?? const []).length)),
        // recommendation 6 (1.10, as src/pages/Dashboard.jsx): kits that can be made 3 times or fewer, with what holds them back
        if ([for (final k in data.tillKits) if (k.canMake != null && k.canMake! <= 3) k] case final low when low.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Material(
              key: const Key('kit-low-alert'),
              color: Colors.orange.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => context.go('/kits'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.inventory_outlined, size: 18, color: context.tones.warn),
                    const SizedBox(width: 8),
                    Expanded(child: Text.rich(TextSpan(children: [
                      const TextSpan(text: 'Kits running low: ', style: TextStyle(fontWeight: FontWeight.w800)),
                      TextSpan(text: [
                        for (final k in low.take(4))
                          '${k.name}: ${k.canMake == 0 ? 'none can be made' : 'only ${k.canMake} can be made'}${kitShortText(k).isEmpty ? '' : ', ${kitShortText(k)}'}',
                      ].join('; ') + (low.length > 4 ? ' and ${low.length - 4} more' : '')),
                      const TextSpan(text: '  Open kits', style: TextStyle(decoration: TextDecoration.underline)),
                    ]))),
                  ]),
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth >= 1100 ? 12 : box.maxWidth >= 760 ? 6 : 1;
          const gap = 14.0;
          double width(int span) {
            if (cols == 1) return box.maxWidth;
            final sp = cols == 6 ? (span >= 8 || span == 12 ? 6 : span == 4 ? 6 : 3) : span;
            final w = (box.maxWidth - gap * (cols / sp - 1)) * sp / cols;
            return w.floorToDouble();
          }
          var i = 0;
          final shownIds = [for (final id in layout.order) if (layout.shown.contains(id)) id];
          // cards moved by their grip, resized by their right edge (wide screens) and with a menu (the owner's request,
          // 2026-11-20); kept on this device
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (final id in shownIds)
              if (card(id) case final Widget w)
                DashCard(
                  key: ValueKey('widget-$id'),
                  id: id,
                  name: dashWidgets.firstWhere((x) => x.$1 == id).$2,
                  span: layout.sizes[id] ?? spans[id]!,
                  width: width,
                  colWidth: cols == 12 ? (box.maxWidth + gap) / 12 : 0,
                  first: shownIds.first == id,
                  last: shownIds.last == id,
                  onMove: (from, before) => save(layout.encode(order: layout.moved(from, before))),
                  onStep: (d) {
                    final k = shownIds.indexOf(id) + d;
                    if (k < 0 || k >= shownIds.length) return;
                    save(layout.encode(order: layout.moved(id, d < 0 ? shownIds[k] : (k + 1 < shownIds.length ? shownIds[k + 1] : null))));
                  },
                  onSize: (sp) => save(layout.encode(sizes: {...layout.sizes, id: sp})),
                  onHide: () => save(layout.encode(shown: {...layout.shown}..remove(id))),
                  onEdit: () => showEditWidgets(context, layout, save),
                  child: RiseIn(index: ++i, child: w),
                ),
          ]);
        }),
      ]),
    );
  }
}

/// The daily chart's days for the dashboard's period (1.16.0, src/pages/Dashboard.jsx chartDays)
int chartDays(String period, [DateTime? now]) {
  final n = now ?? DateTime.now();
  return switch (period) {
    '1m' => 30,
    '6m' => 182,
    '12m' => 365,
    'ytd' => n.difference(DateTime(n.year)).inDays + 1 < 7 ? 7 : n.difference(DateTime(n.year)).inDays + 1,
    _ => 7,
  };
}

/// Home without the Dashboard (no "See the Dashboard"): a greeting and the pages this person opens (src/pages/Dashboard.tsx
/// PlainHome).
class _PlainHome extends StatelessWidget {
  const _PlainHome({required this.name, required this.can});
  final String name;
  final Set<String> can;

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greet = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening';
    final links = [
      ('/pos', 'Sell', Icons.point_of_sale, ['pos.sell']),
      ('/sales', can.contains('sales.view') ? 'Sales' : 'My receipts today', Icons.receipt_long_outlined, ['pos.sell', 'sales.view']),
      ('/inventory', 'Stock', Icons.medication_outlined, ['inventory.view']),
      ('/customers', 'Customers', Icons.people_outline, ['customers']),
      ('/prescriptions', 'Prescriptions', Icons.assignment_outlined, ['prescriptions']),
      ('/shifts', 'My shift', Icons.schedule_outlined, ['shifts']),
    ].where((l) => l.$4.any(can.contains));
    return PageFrame(
      title: '$greet${name.isEmpty ? '' : ', ${name.split(' ').first}'}',
      scroll: true,
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (to, label, icon, _) in links) OutlinedButton.icon(onPressed: () => context.go(to), icon: Icon(icon, size: 18), label: Text(label)),
      ]),
    );
  }
}
