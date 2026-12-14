import 'package:flutter/material.dart';

import '../data/sales.dart' show Session;

/// One page of the app. Each page is in exactly one section, so nothing appears twice.
class NavPage {
  const NavPage(this.id, this.title,
      {required this.needs, this.key, this.built = false, this.holds = '', this.phase = '', this.optional = false, this.about = ''});
  final String id;
  final String needs; // the permission a person needs to see this page
  final String title;
  final String? key; // keyboard shortcut shown beside it
  final bool built; // working in this build
  final String holds; // what the page will hold, shown until it is built
  final String phase;
  final bool optional; // the administrator may turn it off
  final String about; // one line on what it is for, shown on the modules page

  /// The menu entry this page is a tab of, when it shares one with other pages.
  String? get hub => hubOf[id];
}

/// Pages that share one menu entry, shown as tabs along its top: the title of the entry for each page.
/// Every page keeps its own id, so anything that opens a page opens its entry on that tab.
const hubOf = <String, String>{
  'sell.held': 'Held, quotes and returns',
  'sell.quotes': 'Held, quotes and returns',
  'sell.returns': 'Held, quotes and returns',
  'sales.customers': 'Customers',
  'sales.insurers': 'Customers',
  'sales.loyalty': 'Customers',
  'team.reminders': 'Customers',
  'sales.prescriptions': 'Prescriptions',
  'sales.controlled': 'Prescriptions',
  'stock.medicines': 'Medicines',
  'stock.kits': 'Medicines',
  'stock.labels': 'Medicines',
  'stock.shelves': 'Medicines',
  'stock.names': 'Medicines',
  'stock.import': 'Medicines',
  'stock.druginfo': 'Medicines',
  'stock.reorder': 'Buying',
  'stock.orders': 'Buying',
  'stock.receive': 'Buying',
  'stock.returns': 'Buying',
  'stock.transfers': 'Buying',
  'stock.count': 'Stock checks',
  'stock.expiry': 'Stock checks',
  'stock.storage': 'Stock checks',
  'money.expenses': 'Spending and debts',
  'money.suppliers': 'Spending and debts',
  'money.debts': 'Spending and debts',
  'money.accounts': 'Banks and pay',
  'money.cashbook': 'Banks and pay',
  'money.payroll': 'Banks and pay',
  'team.calendar': 'Team',
  'team.notes': 'Team',
  'team.quiz': 'Team',
  'team.board': 'Team',
  'reports.sales': 'Sales reports',
  'reports.lines': 'Sales reports',
  'reports.weekly': 'Sales reports',
  'reports.busy': 'Sales reports',
  'reports.stock': 'Stock reports',
  'reports.health': 'Stock reports',
  'reports.sheet': 'Stock reports',
  'reports.statements': 'Accounts and checks',
  'reports.safety': 'Accounts and checks',
  'reports.audit': 'Accounts and checks',
  'settings.people': 'Settings',
  'settings.tills': 'Settings',
  'settings.receipt': 'Settings',
  'settings.cloud': 'Settings',
  'settings.modules': 'Settings',
  'settings.look': 'Settings',
};

/// The short name a page has as a tab.
const tabTitleOf = <String, String>{
  'sales.customers': 'Customers and credit',
  'team.reminders': 'Reminders',
  'stock.medicines': 'Medicines and prices',
  'stock.import': 'Import',
  'stock.transfers': 'Transfers',
  'stock.storage': 'Cold chain',
  'money.suppliers': 'Suppliers',
  'reports.statements': 'Balance sheet and cash flow',
  'settings.people': 'Users and roles',
  'settings.receipt': 'Receipt, tax and payments',
  'settings.modules': 'Modules',
  'settings.look': 'Look',
};

String tabTitle(NavPage p) => tabTitleOf[p.id] ?? p.title;

/// The menu entries of a section: pages sharing a hub make one entry, in menu order.
List<List<NavPage>> entriesOf(NavSection s) {
  final out = <List<NavPage>>[];
  for (final p in s.pages) {
    if (out.isNotEmpty && p.hub != null && out.last.first.hub == p.hub) {
      out.last.add(p);
    } else {
      out.add([p]);
    }
  }
  return out;
}

/// What an entry is called in the menu: its hub, or the page itself when only one of its pages is left.
String entryTitle(List<NavPage> entry) => entry.length > 1 ? entry.first.hub! : entry.first.title;

/// The tabs [session] sees on the entry [pageId] belongs to: empty when the page stands alone.
List<NavPage> tabsOf(Session session, String pageId) {
  for (final s in visibleSections(session)) {
    for (final e in entriesOf(s)) {
      if (e.any((p) => p.id == pageId)) return e.length > 1 ? e : const [];
    }
  }
  return const [];
}

class NavSection {
  const NavSection(this.id, this.title, this.icon, this.pages, {this.short});
  final String id;
  final String title;
  final String? short; // label under the icon when the menu is folded
  final IconData icon;
  final List<NavPage> pages;
  String get railLabel => short ?? title;
}

const sections = <NavSection>[
  NavSection('sell', 'Sell', Icons.point_of_sale_outlined, [
    NavPage('sell.till', 'Till', needs: 'sell', key: 'F1', built: true),
    NavPage('sell.held', 'Held sales', needs: 'sell', built: true, optional: true, about: 'Park a sale (F2) and finish it later.'),
    NavPage('sell.quotes', 'Quotations', needs: 'quotes', built: true, optional: true, about: 'Price quotations that can be sold later.'),
    NavPage('sell.returns', 'Returns and refunds', needs: 'refund', built: true),
  ]),
  NavSection('sales', 'Sales and customers', Icons.receipt_long_outlined, short: 'Sales', [
    NavPage('sales.history', 'Sales history', needs: 'sales_view', built: true),
    NavPage('sales.customers', 'Customers and credit', needs: 'customers', built: true, optional: true,
        about: 'Named customers, selling on credit, payments and statements.'),
    NavPage('sales.insurers', 'Insurers', needs: 'customers', built: true, optional: true,
        about: 'Bill part of a sale to an insurer scheme at the till (F6), then track what each insurer owes and pays.'),
    NavPage('sales.loyalty', 'Loyalty and vouchers', needs: 'vouchers', built: true, optional: true,
        about: 'Clients earn points on what they pay and spend them at the till; vouchers with a code take money off a sale.'),
    NavPage('team.reminders', 'Reminders', needs: 'customers', built: true, optional: true,
        about: 'Refills falling due and customers who owe, each a WhatsApp message away.'),
    NavPage('sales.prescriptions', 'Prescriptions', needs: 'prescriptions', built: true, optional: true,
        about: 'The prescription behind each sale of a prescription-only medicine.'),
    NavPage('sales.controlled', 'Controlled-drug register', needs: 'prescriptions', built: true, optional: true,
        about: 'The register of controlled medicines, ready for an inspector.'),
  ]),
  NavSection('stock', 'Stock', Icons.inventory_2_outlined, [
    NavPage('stock.medicines', 'Medicines and prices', needs: 'stock_view', built: true),
    NavPage('stock.kits', 'Kits', needs: 'stock_view', built: true, optional: true,
        about: 'Several medicines and services sold as one item, from their own stock.'),
    NavPage('stock.labels', 'Shelf labels', needs: 'stock_view', built: true, optional: true,
        about: 'Price and barcode labels for shelves and packs, on a label printer or A4 sheets.'),
    NavPage('stock.shelves', 'Shelves', needs: 'stock_view', built: true, optional: true,
        about: 'A map of the shelves drawn from the codes on the medicines, and putting medicines on a shelf in bulk.'),
    NavPage('stock.names', 'Tidy names', needs: 'stock_edit', built: true, optional: true,
        about: 'Put names in the house style and merge medicines that are on the list twice.'),
    NavPage('stock.import', 'Import medicines', needs: 'stock_edit', built: true, optional: true,
        about: 'Bring a list of medicines, prices and opening stock in from a spreadsheet saved as CSV.'),
    NavPage('stock.druginfo', 'Drug information', needs: 'sell', built: true, optional: true,
        about: 'Read a medicine\'s label (uses, dosage, warnings, interactions) and print a sheet for the client. Needs the internet the first time.'),
    NavPage('stock.reorder', 'Reorder list', needs: 'stock_view', built: true, optional: true, about: 'What to order, from the rate of sale.'),
    NavPage('stock.orders', 'Purchase orders', needs: 'receive', built: true, optional: true,
        about: 'Orders to suppliers, made from the reorder list or by hand, then received against.'),
    NavPage('stock.receive', 'Receive a delivery', needs: 'receive', built: true),
    NavPage('stock.returns', 'Returns to supplier', needs: 'receive', built: true, optional: true,
        about: 'Expired, damaged or wrong stock sent back, with a credit note or money back.'),
    NavPage('stock.transfers', 'Transfers between branches', needs: 'receive', built: true, optional: true,
        about: 'Send stock to the pharmacy\'s other branches and receive what they send. Needs the shared cloud.'),
    NavPage('stock.count', 'Stock count', needs: 'count', built: true, optional: true, about: 'Count shelves while selling goes on.'),
    NavPage('stock.expiry', 'Expiry and adjustments', needs: 'stock_view', built: true),
    NavPage('stock.storage', 'Cold chain and weather', needs: 'stock_view', built: true, optional: true,
        about: 'Fridge, room and store temperatures against safe ranges, with the weather outside.'),
  ]),
  NavSection('money', 'Money', Icons.payments_outlined, [
    NavPage('money.shifts', 'Shifts and day close', needs: 'shifts', built: true),
    NavPage('money.expenses', 'Expenses', needs: 'money', built: true, optional: true, about: 'Money paid out of the drawer or the bank.'),
    NavPage('money.suppliers', 'Suppliers and payments', needs: 'money', built: true, optional: true,
        about: 'What is owed to suppliers and the payments made.'),
    NavPage('money.debts', 'Debtors and creditors', needs: 'money', built: true, optional: true,
        about: 'Who owes the pharmacy and whom it owes, on one page.'),
    NavPage('money.accounts', 'Banks and accounts', needs: 'money', built: true, optional: true,
        about: 'Bank and mobile money accounts, deposits, withdrawals, transfers and loans.'),
    NavPage('money.cashbook', 'Cash book', needs: 'money', built: true, optional: true,
        about: 'Every payment in and out of one account, with the balance after each.'),
    NavPage('money.payroll', 'Staff pay', needs: 'payroll', built: true, optional: true,
        about: 'Staff, attendance, salary advances and monthly pay with PAYE and NSSF.'),
  ]),
  NavSection('team', 'Team and care', Icons.groups_outlined, short: 'Team', [
    NavPage('team.calendar', 'Calendar', needs: 'sell', built: true, optional: true,
        about: 'Team events with repeats, refills falling due and batches expiring, on one month.'),
    NavPage('team.notes', 'Notes and SOPs', needs: 'sell', built: true, optional: true,
        about: 'Procedures, checklists and handovers, with pages under pages, shared by every till.'),
    NavPage('team.quiz', 'Drug quiz', needs: 'sell', built: true, optional: true,
        about: 'Eight quick questions on the medicines you stock, and a team board for the month.'),
    NavPage('team.board', 'Staff sales board', needs: 'owner', built: true, optional: true,
        about: 'Each person\'s sales for the month, best first, with discounts, returns and voids. Only the owner sees it.'),
    NavPage('team.help', 'Get help', needs: '', built: true),
  ]),
  NavSection('reports', 'Reports', Icons.insert_chart_outlined, [
    NavPage('reports.dashboard', 'Dashboard', needs: 'reports', built: true),
    NavPage('reports.sales', 'Sales and profit', needs: 'reports', built: true),
    NavPage('reports.lines', 'Sales lines', needs: 'reports', built: true, optional: true,
        about: 'Every medicine on every receipt, with what it made. Filters by dispenser, payment, customer and medicine.'),
    NavPage('reports.weekly', 'Weekly summary', needs: 'reports', built: true, optional: true,
        about: 'A week from Monday to Sunday beside the week before: best day, top sellers, what grew and what slowed.'),
    NavPage('reports.busy', 'Busy hours', needs: 'reports', built: true, optional: true,
        about: 'Each weekday by the hour, shaded by sales, so rotas and breaks fit the shop.'),
    NavPage('reports.stock', 'Stock value and movements', needs: 'reports', built: true),
    NavPage('reports.health', 'Stock health', needs: 'reports', built: true, optional: true,
        about: 'Medicines not selling and the money tied up, thin margins since the last delivery, ABC groups and supplier prices.'),
    NavPage('reports.sheet', 'Daily stock sheet', needs: 'reports', built: true, optional: true,
        about: 'One line a day: sales, stock at the start and end, stock added, cost of what sold, profit and expenses. Saves as CSV.'),
    NavPage('reports.statements', 'Balance sheet and cash flow', needs: 'reports', built: true, optional: true,
        about: 'What the pharmacy owns and owes on a day, and where the cash came from and went.'),
    NavPage('reports.safety', 'Safety check', needs: 'audit', built: true),
    NavPage('reports.audit', 'Audit log', needs: 'audit', built: true),
  ]),
  NavSection('settings', 'Settings', Icons.settings_outlined, [
    NavPage('settings.people', 'Branches, users and roles', needs: 'settings', built: true),
    NavPage('settings.tills', 'Tills and printers', needs: 'settings', built: true),
    NavPage('settings.receipt', 'Receipt, tax and payments', needs: 'settings', built: true),
    NavPage('settings.cloud', 'Cloud and backups', needs: 'settings', built: true),
    NavPage('settings.modules', 'Modules on or off', needs: 'settings', built: true),
    NavPage('settings.look', 'Look and colours', needs: 'settings', built: true),
  ]),
];

/// The sections and pages [session] may see. A section with no page left for them is not shown.
List<NavSection> visibleSections(Session session) => [
      for (final s in sections)
        if (s.pages.any((p) => _shows(session, p)))
          NavSection(s.id, s.title, s.icon, [for (final p in s.pages) if (_shows(session, p)) p], short: s.short),
    ];

bool _shows(Session session, NavPage p) => (p.needs.isEmpty || session.can(p.needs)) && !(p.optional && session.modulesOff.contains(p.id));

bool mayOpen(Session session, String pageId) => _shows(session, pageOf(pageId));

/// The pages an administrator may turn off for the whole pharmacy.
List<NavPage> get optionalPages => [for (final s in sections) ...s.pages.where((p) => p.optional)];

/// Where a person lands after signing in: the page they chose ([chosen], if they may still open it), else the
/// dashboard for those who see reports and the till for everyone else.
String homePageFor(Session session, {String? chosen}) {
  if (chosen != null && sections.any((s) => s.pages.any((p) => p.id == chosen)) && mayOpen(session, chosen)) return chosen;
  if (mayOpen(session, 'reports.dashboard')) return 'reports.dashboard';
  if (session.can('sell')) return 'sell.till';
  final v = visibleSections(session);
  return v.isEmpty ? 'sell.till' : v.first.pages.first.id;
}

NavSection sectionOf(String pageId) =>
    sections.firstWhere((s) => s.pages.any((p) => p.id == pageId), orElse: () => sections.firstWhere((s) => pageId.startsWith('${s.id}.')));
NavPage pageOf(String pageId) => sections.expand((s) => s.pages).firstWhere((p) => p.id == pageId);
