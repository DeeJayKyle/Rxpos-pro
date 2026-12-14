import 'package:flutter/material.dart';

import '../data/sales.dart' show Session;

/// One page of the app. Each page is in exactly one section, so nothing appears twice. A section is one entry in the
/// menu; its pages are the tabs along the top of the entry.
class NavPage {
  const NavPage(this.id, this.title,
      {required this.needs,
      this.key,
      this.built = false,
      this.holds = '',
      this.phase = '',
      this.optional = false,
      this.about = '',
      this.tab = true});
  final String id;
  final String needs; // the permission a person needs to see this page
  final String title;
  final String? key; // keyboard shortcut shown beside it
  final bool built; // working in this build
  final String holds; // what the page will hold, shown until it is built
  final String phase;
  final bool optional; // the administrator may turn it off
  final String about; // one line on what it is for, shown on the modules page
  /// False for a page RxPOS has no tab for: it is opened from inside its entry's pages (a Reports view, a button) or
  /// with Ctrl+K, and shows as a tab only while it is open.
  final bool tab;
}

/// The short name a page has as a tab.
const tabTitleOf = <String, String>{};

String tabTitle(NavPage p) => tabTitleOf[p.id] ?? p.title;

/// The tabs [session] sees on the menu entry [pageId] belongs to: the section's tabbed pages they may open (and
/// [pageId] itself while it is open), or none when only one is left.
List<NavPage> tabsOf(Session session, String pageId) {
  for (final s in visibleSections(session)) {
    if (s.pages.any((p) => p.id == pageId)) {
      final tabs = [for (final p in s.pages) if (p.tab || p.id == pageId) p];
      return tabs.length > 1 ? tabs : const [];
    }
  }
  return const [];
}

class NavSection {
  const NavSection(this.id, this.title, this.icon, this.pages, {this.short, this.group});
  final String id;
  final String? group; // the heading it sits under in the menu: Sell, Stock, People, Money, Reports, Settings
  final String title;
  final String? short; // label under the icon when the menu is folded
  final IconData icon;
  final List<NavPage> pages;
  String get railLabel => short ?? title;
}

// The menu as the RxPOS apps have it (src/App.tsx NAV and HUBS): the same six headings, entries, names and order;
// pages that share an entry are its tabs. Pages RxPos Pro has beyond RxPOS sit as tabs on the entry they belong with.
const sections = <NavSection>[
  NavSection('dashboard', 'Dashboard', Icons.space_dashboard_outlined, [
    NavPage('reports.dashboard', 'Dashboard', needs: 'reports', built: true),
  ]),
  NavSection('pos', 'POS – Retail', Icons.shopping_cart_outlined, group: 'Sell', short: 'Retail', [
    NavPage('sell.till', 'POS – Retail', needs: 'sell', key: 'F1', built: true),
  ]),
  NavSection('wholesale', 'POS – Wholesale', Icons.inventory_2_outlined, group: 'Sell', short: 'Wholesale', [
    NavPage('sell.wholesale', 'POS – Wholesale', needs: 'wholesale', built: true),
  ]),
  NavSection('shifts', 'Shifts & Cash-up', Icons.schedule_outlined, group: 'Sell', short: 'Shifts', [
    NavPage('money.shifts', 'Shifts & Cash-up', needs: 'shifts', built: true),
  ]),
  NavSection('proformas', 'Proformas', Icons.description_outlined, group: 'Sell', [
    NavPage('sell.quotes', 'Proformas', needs: 'quotes', built: true, optional: true, about: 'Price proformas that can be sold later.'),
  ]),
  NavSection('prescriptions', 'Prescriptions', Icons.assignment_outlined, group: 'Sell', short: 'Rx', [
    NavPage('sales.prescriptions', 'Prescriptions & Refills', needs: 'prescriptions', built: true, optional: true,
        about: 'The prescription behind each sale of a prescription-only medicine.'),
  ]),
  NavSection('druginfo', 'Drug Information', Icons.menu_book_outlined, group: 'Sell', short: 'Drug info', [
    NavPage('stock.druginfo', 'Drug Information', needs: 'sell', built: true, optional: true,
        about: 'Read a medicine\'s label (uses, dosage, warnings, interactions) and print a sheet for the client. Needs the internet the first time.'),
    NavPage('team.quiz', 'Drug Quiz', needs: 'sell', built: true, optional: true,
        about: 'Eight quick questions on the medicines you stock, and a team board for the month.'),
  ]),
  NavSection('medicines', 'Medicines', Icons.medication_outlined, group: 'Stock', [
    NavPage('stock.medicines', 'Inventory', needs: 'stock_view', built: true),
    NavPage('stock.list', 'Medicine List', needs: 'stock_view', built: true),
    NavPage('stock.quickedit', 'Quick Edit', needs: 'stock_edit', built: true, optional: true,
        about: 'Change costs, prices, reorder levels, shelves and barcodes of many medicines in one grid, saved at once.'),
    NavPage('stock.card', 'Stock Card', needs: 'stock_view', built: true),
    NavPage('stock.formulations', 'Formulations', needs: 'stock_view', built: true, optional: true,
        about: 'The forms a medicine can take (Tablets, Syrup...), with a description and how many medicines have each.'),
    NavPage('stock.names', 'Tidy Names', needs: 'stock_edit', built: true, optional: true,
        about: 'Put names in the house style and merge medicines that are on the list twice.', tab: false),
  ]),
  NavSection('addstock', 'Add Stock', Icons.add_box_outlined, group: 'Stock', [
    NavPage('stock.receive', 'Add Stock', needs: 'receive', built: true),
  ]),
  NavSection('purchases', 'Purchase History', Icons.history, group: 'Stock', short: 'Purchases', [
    NavPage('stock.purchases', 'Purchase History', needs: 'receive', built: true),
  ]),
  NavSection('supplierreturns', 'Returns to Supplier', Icons.undo, group: 'Stock', short: 'Returns', [
    NavPage('stock.returns', 'Returns to Supplier', needs: 'receive', built: true, optional: true,
        about: 'Expired, damaged or wrong stock sent back, with a credit note or money back.'),
  ]),
  NavSection('count', 'Stock Count', Icons.fact_check_outlined, group: 'Stock', short: 'Count', [
    NavPage('stock.count', 'Stock Count', needs: 'count', built: true, optional: true, about: 'Count shelves while selling goes on.'),
  ]),
  NavSection('expiry', 'Expiring / Expired', Icons.event_busy_outlined, group: 'Stock', short: 'Expiry', [
    NavPage('stock.expiry', 'Expiring / Expired', needs: 'stock_view', built: true),
  ]),
  NavSection('reorder', 'Reorder & Dead Stock', Icons.shopping_bag_outlined, group: 'Stock', short: 'Reorder', [
    NavPage('stock.reorder', 'Reorder suggestions', needs: 'stock_view', built: true, optional: true, about: 'What to order, from the rate of sale.'),
    NavPage('stock.dead', 'Dead stock', needs: 'stock_view', built: true, optional: true,
        about: 'Medicines in stock that have not sold for 60, 90 or 180 days, the most money tied up first.'),
    NavPage('stock.orders', 'Purchase orders', needs: 'receive', built: true, optional: true,
        about: 'Orders to suppliers, made from the reorder list or by hand, then received against.'),
  ]),
  NavSection('controlled', 'Controlled Drugs & Recalls', Icons.health_and_safety_outlined, group: 'Stock', short: 'Controlled', [
    NavPage('sales.controlled', 'Controlled Drugs & Recalls', needs: 'prescriptions', built: true, optional: true,
        about: 'The register of controlled medicines, ready for an inspector.'),
  ]),
  NavSection('kits', 'Kits', Icons.medical_services_outlined, group: 'Stock', [
    NavPage('stock.kits', 'Kits', needs: 'stock_view', built: true, optional: true,
        about: 'Several medicines and services sold as one item, from their own stock.'),
  ]),
  NavSection('shelves', 'Shelves', Icons.archive_outlined, group: 'Stock', [
    NavPage('stock.shelves', 'Shelves', needs: 'stock_view', built: true, optional: true,
        about: 'A map of the shelves drawn from the codes on the medicines, and putting medicines on a shelf in bulk.'),
  ]),
  NavSection('labels', 'Barcode Labels', Icons.sell_outlined, group: 'Stock', short: 'Labels', [
    NavPage('stock.labels', 'Barcode Labels', needs: 'stock_view', built: true, optional: true,
        about: 'Price and barcode labels for shelves and packs, on a label printer or A4 sheets.'),
  ]),
  NavSection('import', 'Import Medicines', Icons.upload_file_outlined, group: 'Stock', short: 'Import', [
    NavPage('stock.import', 'Import Medicines', needs: 'stock_edit', built: true, optional: true,
        about: 'Bring a list of medicines, prices and opening stock in from a spreadsheet saved as CSV.'),
  ]),
  NavSection('storage', 'Weather & Storage', Icons.thermostat_outlined, group: 'Stock', short: 'Storage', [
    NavPage('stock.storage', 'Weather & Storage', needs: 'stock_view', built: true, optional: true,
        about: 'Fridge, room and store temperatures against safe ranges, with the weather outside.'),
  ]),
  NavSection('branches', 'Branches', Icons.business_outlined, group: 'Stock', [
    NavPage('stock.branches', 'All Branches', needs: 'reports', built: true, optional: true,
        about: 'Each branch at a glance: sales today and this month, stock value and what is low. Other branches come through the RxPOS cloud.'),
    NavPage('stock.transfers', 'Stock Transfers', needs: 'receive', built: true, optional: true,
        about: 'Send stock to the pharmacy\'s other branches and receive what they send. Needs the shared cloud.'),
  ]),
  NavSection('customers', 'Customers', Icons.people_alt_outlined, group: 'People', [
    NavPage('sales.customers', 'Customers', needs: 'customers', built: true, optional: true,
        about: 'Named customers, selling on credit, payments and statements.'),
  ]),
  NavSection('suppliers', 'Suppliers', Icons.local_shipping_outlined, group: 'People', [
    NavPage('money.suppliers', 'Suppliers', needs: 'money', built: true, optional: true,
        about: 'What is owed to suppliers and the payments made.'),
  ]),
  NavSection('insurers', 'Insurers', Icons.verified_user_outlined, group: 'People', [
    NavPage('sales.insurers', 'Insurers', needs: 'customers', built: true, optional: true,
        about: 'Bill part of a sale to an insurer scheme at the till (F6), then track what each insurer owes and pays.'),
  ]),
  NavSection('loyalty', 'Loyalty & Vouchers', Icons.card_giftcard_outlined, group: 'People', short: 'Loyalty', [
    NavPage('sales.loyalty', 'Loyalty & Vouchers', needs: 'vouchers', built: true, optional: true,
        about: 'Clients earn points on what they buy and use them at the till; vouchers with a code take money off a sale.'),
  ]),
  NavSection('messages', 'Messages', Icons.forum_outlined, group: 'People', [
    NavPage('team.chat', 'Chat', needs: 'sell', built: true, optional: true,
        about: 'One conversation for the whole team, shared with the RxPOS apps\' General chat when linked to RxPOS.'),
    NavPage('team.messages', 'Messages & SMS', needs: 'customers', built: true, optional: true,
        about: 'One message to many clients: by WhatsApp, one press each, or by SMS through RxPOS once linked. Your own templates.'),
    NavPage('team.reminders', 'Reminders', needs: 'customers', built: true, optional: true,
        about: 'Refills falling due and customers who owe, each a WhatsApp message away.'),
  ]),
  NavSection('notes', 'Notes & Calendar', Icons.edit_note_outlined, group: 'People', short: 'Notes', [
    NavPage('team.notes', 'Notes & SOPs', needs: 'sell', built: true, optional: true,
        about: 'Procedures, checklists and handovers, with pages under pages, shared by every till.'),
    NavPage('team.calendar', 'Calendar', needs: 'sell', built: true, optional: true,
        about: 'Team events with repeats, refills falling due and batches expiring, on one month.'),
  ]),
  NavSection('expenses', 'Expenses', Icons.account_balance_wallet_outlined, group: 'Money', [
    NavPage('money.expenses', 'Expenses', needs: 'money', built: true, optional: true, about: 'Money paid out of the drawer or the bank.'),
    NavPage('money.categories', 'Expense Categories', needs: 'money', built: true),
  ]),
  NavSection('banks', 'Banks', Icons.account_balance_outlined, group: 'Money', [
    NavPage('money.accounts', 'Banks', needs: 'money', built: true, optional: true,
        about: 'Bank and mobile money accounts, deposits, withdrawals, transfers and loans.'),
    NavPage('money.banktx', 'Deposits & Withdrawals', needs: 'money', built: true, optional: true,
        about: 'Money put into and taken out of the bank and mobile money accounts, and moved between them.'),
  ]),
  NavSection('loans', 'Loans', Icons.handshake_outlined, group: 'Money', [
    NavPage('money.loans', 'Loans', needs: 'money', built: true, optional: true, about: 'Loans the pharmacy took, what is paid back and what is left.'),
  ]),
  NavSection('debtors', 'Debtors', Icons.call_received, group: 'Money', [
    NavPage('money.debts', 'Debtors', needs: 'money', built: true, optional: true,
        about: 'Who owes the pharmacy and whom it owes, on one page.'),
  ]),
  NavSection('creditors', 'Creditors', Icons.call_made, group: 'Money', [
    NavPage('money.creditors', 'Creditors', needs: 'money', built: true, optional: true, about: 'Whom the pharmacy owes: suppliers and others.'),
  ]),
  NavSection('cashbook', 'Cash Book', Icons.menu_book, group: 'Money', [
    NavPage('money.cashbook', 'Cash Book', needs: 'money', built: true, optional: true,
        about: 'Every payment in and out of one account, with the balance after each.'),
  ]),
  NavSection('payroll', 'Payroll & HR', Icons.badge_outlined, group: 'Money', short: 'Payroll', [
    NavPage('money.payroll', 'Payroll & HR', needs: 'payroll', built: true, optional: true,
        about: 'Staff, attendance, salary advances and monthly pay with PAYE and NSSF.'),
  ]),
  NavSection('reports', 'Reports', Icons.insert_chart_outlined, group: 'Reports', [
    NavPage('reports.sales', 'Reports', needs: 'reports', built: true),
    NavPage('sales.history', 'Sales History', needs: 'sell', built: true),
    NavPage('sell.held', 'Drafts', needs: 'sell', built: true, optional: true, about: 'Park a sale (F2) and finish it later.', tab: false),
    NavPage('reports.weekly', 'Weekly Summary', needs: 'reports', built: true, optional: true,
        about: 'A week from Monday to Sunday beside the week before: best day, top sellers, what grew and what slowed.'),
    NavPage('reports.lines', 'Sales Lines', needs: 'reports', built: true, optional: true,
        about: 'Every medicine on every receipt, with what it made. Filters by dispenser, payment, customer and medicine.', tab: false),
    NavPage('sell.returns', 'Returns & Refunds', needs: 'refund', built: true, tab: false),
    NavPage('reports.stock', 'Stock Value', needs: 'reports', built: true, tab: false),
    NavPage('reports.health', 'Stock Health', needs: 'reports', built: true, optional: true,
        about: 'Medicines not selling and the money tied up, thin margins since the last delivery, ABC groups and supplier prices.', tab: false),
    NavPage('reports.sheet', 'Daily Stock Sheet', needs: 'reports', built: true, optional: true,
        about: 'One line a day: sales, stock at the start and end, stock added, cost of what sold, profit and expenses. Saves as CSV.', tab: false),
    NavPage('reports.busy', 'Busy Hours', needs: 'reports', built: true, optional: true,
        about: 'Each weekday by the hour, shaded by sales, so rotas and breaks fit the shop.', tab: false),
    NavPage('reports.statements', 'Statements', needs: 'reports', built: true, optional: true,
        about: 'Income statement, balance sheet, cash flow and purchases by supplier.', tab: false),
  ]),
  NavSection('audit', 'Audit Log', Icons.shield_outlined, group: 'Reports', short: 'Audit', [
    NavPage('reports.audit', 'Audit Log', needs: 'audit', built: true),
    NavPage('reports.safety', 'Safety Check', needs: 'audit', built: true, tab: false),
    NavPage('checks.losses', 'Stock Losses', needs: 'audit', built: true, tab: false),
    NavPage('team.board', 'Staff Sales Board', needs: 'owner', built: true, optional: true,
        about: 'Each person\'s sales for the month, best first, with discounts, returns and voids. Only the owner sees it.', tab: false),
  ]),
  NavSection('settings', 'Settings', Icons.settings_outlined, group: 'Settings', [
    NavPage('settings.home', 'Settings', needs: 'settings', built: true),
    NavPage('settings.receipt', 'Receipts & payments', needs: 'settings', built: true, tab: false),
    NavPage('settings.cloud', 'Cloud & Backups', needs: 'settings', built: true, tab: false),
    NavPage('settings.modules', 'Modules', needs: 'settings', built: true, tab: false),
    NavPage('settings.look', 'Look', needs: 'settings', built: true, tab: false),
  ]),
  NavSection('users', 'Users & Roles', Icons.manage_accounts_outlined, group: 'Settings', short: 'Users', [
    NavPage('settings.people', 'Users & Roles', needs: 'settings', built: true),
  ]),
  NavSection('device', 'This Device & Updates', Icons.devices_outlined, group: 'Settings', short: 'Device', [
    NavPage('settings.tills', 'This Device & Updates', needs: 'settings', built: true),
  ]),
  NavSection('help', 'Get help', Icons.support_outlined, group: 'Settings', short: 'Help', [
    NavPage('team.help', 'Get help', needs: '', built: true),
  ]),
];

/// The sections and pages [session] may see. A section with no page left for them is not shown.
List<NavSection> visibleSections(Session session) => [
      for (final s in sections)
        if (s.pages.any((p) => _shows(session, p)))
          NavSection(s.id, s.title, s.icon, [for (final p in s.pages) if (_shows(session, p)) p], short: s.short, group: s.group),
    ];

bool _shows(Session session, NavPage p) => (p.needs.isEmpty || session.can(p.needs)) && !(p.optional && session.modulesOff.contains(p.id));

/// The till, retail or wholesale: the same page, with the wholesale price list for POS – Wholesale.
bool isTill(String pageId) => pageId == 'sell.till' || pageId == 'sell.wholesale';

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
