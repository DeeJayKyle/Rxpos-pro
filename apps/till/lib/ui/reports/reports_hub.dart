import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/sales.dart' show Session;
import '../../state/app_state.dart';
import '../nav.dart' show mayOpen;
import '../sales/returns_page.dart';
import '../money/expenses_page.dart';
import '../widgets/forms.dart' show Choice;
import '../widgets/page_frame.dart';
import '../widgets/table.dart' show keep, recall;
import 'analysis_pages.dart';
import 'insights_pages.dart';
import 'losses_page.dart';
import 'report_pages.dart';
import 'rxpos_pages.dart';
import 'sales_lines_page.dart';
import 'staff_board_page.dart';
import 'stock_sheet_page.dart';
import 'statements_page.dart';

/// One view of the Reports page: RxPOS's name for it, the right it needs, and the RxPos Pro report that shows it.
class ReportView {
  const ReportView(this.id, this.name, this.needs, this.build, {this.page});
  final String id;
  final String name;
  final String needs;
  final Widget Function() build;
  /// The RxPos Pro page this view is, when it has its own (it follows that page's right and Modules switch).
  final String? page;

  bool shownTo(Session session) => page == null ? session.can(needs) : mayOpen(session, page!);
}

/// RxPOS's Reports page (src/pages/Reports.tsx, REPORT_GROUPS): Sales, Money and Stock, each with its views.
final reportGroups = <(String, List<ReportView>)>[
  ('Sales', [
    ReportView('sales', 'Sales Report', 'reports', () => const SalesReportPage(key: ValueKey('r-sales'), view: 'day')),
    ReportView('lines', 'Sales lines', 'reports', () => const SalesLinesPage(key: ValueKey('r-lines'))),
    ReportView('products', 'Sales by Product', 'reports', () => const SalesReportPage(key: ValueKey('r-products'))),
    ReportView('consumption', 'Consumption (ABC)', 'reports', () => const ConsumptionPage(key: ValueKey('r-abc'))),
    // RxPos Pro's own, kept beside RxPOS's
    ReportView('returns', 'Returns & refunds', 'refund', () => const ReturnsPage(key: ValueKey('r-returns')), page: 'sell.returns'),
    ReportView('busy', 'Busy hours', 'reports', () => const BusyHoursPage(key: ValueKey('r-busy')), page: 'reports.busy'),
    ReportView('staff', 'Staff sales board', 'owner', () => const StaffBoardPage(key: ValueKey('r-staff')), page: 'team.board'),
    ReportView('tills', 'Other tills', 'reports', () => const RxposSalesPage(key: ValueKey('r-tills'))),
  ]),
  ('Money', [
    ReportView('purchases', 'Purchase Report', 'reports', () => const StatementsPage(key: ValueKey('r-purchases'), only: 3)),
    ReportView('expenses', 'Expenses Report', 'money', () => const ExpensesPage(key: ValueKey('r-expenses'))),
    ReportView('profit', 'Profit & margins', 'reports', () => const ProfitPage(key: ValueKey('r-profit'))),
    ReportView('income', 'Income Statement', 'reports', () => const StatementsPage(key: ValueKey('r-income'), only: 2)),
    ReportView('balance', 'Balance sheet', 'reports', () => const StatementsPage(key: ValueKey('r-balance'), only: 0)),
    ReportView('cashflow', 'Cash flow', 'reports', () => const StatementsPage(key: ValueKey('r-cashflow'), only: 1)),
  ]),
  ('Stock', [
    ReportView('stock', 'Stock Valuation', 'reports', () => const StockReportPage(key: ValueKey('r-stock'))),
    ReportView('losses', 'Stock losses', 'audit', () => const LossesPage(key: ValueKey('r-losses'))),
    // RxPos Pro's own, kept beside RxPOS's
    ReportView('health', 'Stock health', 'reports', () => const StockHealthPage(key: ValueKey('r-health')), page: 'reports.health'),
    ReportView('sheet', 'Daily stock sheet', 'reports', () => const StockSheetPage(key: ValueKey('r-sheet')), page: 'reports.sheet'),
  ]),
];

/// Reports > Reports: the group (Sales, Money, Stock), the view within it, and the report below, as in RxPOS.
class ReportsHubPage extends ConsumerStatefulWidget {
  const ReportsHubPage({super.key});
  @override
  ConsumerState<ReportsHubPage> createState() => _ReportsHubPageState();
}

class _ReportsHubPageState extends ConsumerState<ReportsHubPage> {
  String _view = recall('reports.view', 'sales');

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final groups = [
      for (final (name, views) in reportGroups)
        if (views.where((v) => v.shownTo(session)).toList() case final shown when shown.isNotEmpty) (name, shown),
    ];
    final all = [for (final (_, views) in groups) ...views];
    final view = all.firstWhere((v) => v.id == _view, orElse: () => all.first);
    keep('reports.view', view.id);
    final group = groups.firstWhere((g) => g.$2.contains(view));
    void pick(String id) => setState(() => _view = id);
    return PageFrame(
      title: 'Reports',
      trailing: Choice<String>(
        options: [for (final (name, views) in groups) (views.first.id, name)],
        value: group.$2.first.id,
        onChanged: pick, // a group opens on its first view
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (group.$2.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final v in group.$2)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: Key('report-${v.id}'),
                    label: Text(v.name),
                    selected: v.id == view.id,
                    showCheckmark: false,
                    onSelected: (_) => pick(v.id),
                  ),
                ),
            ]),
          ),
        const SizedBox(height: 14),
        Expanded(child: EmbeddedPage(title: view.name, child: view.build())),
      ]),
    );
  }
}
