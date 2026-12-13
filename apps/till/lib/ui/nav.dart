import 'package:flutter/material.dart';

import '../data/sales.dart' show Session;

/// One page of the app. Each page is in exactly one section, so nothing appears twice.
class NavPage {
  const NavPage(this.id, this.title, {required this.needs, this.key, this.built = false, this.holds = '', this.phase = ''});
  final String id;
  final String needs; // the permission a person needs to see this page
  final String title;
  final String? key; // keyboard shortcut shown beside it
  final bool built; // working in this build
  final String holds; // what the page will hold, shown until it is built
  final String phase;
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
    NavPage('sell.held', 'Held sales', needs: 'sell', built: true),
    NavPage('sell.returns', 'Returns and refunds', needs: 'refund',
        holds: 'Find a sale, take items back into stock and refund cash, mobile money or credit.', phase: 'Phase 2, next part'),
    NavPage('sell.quotes', 'Quotations', needs: 'quotes',
        holds: 'Price a list of medicines for a customer, print it, and turn it into a sale later.', phase: 'Phase 2, next part'),
  ]),
  NavSection('sales', 'Sales and customers', Icons.receipt_long_outlined, short: 'Sales', [
    NavPage('sales.history', 'Sales history', needs: 'sales_view', built: true),
    NavPage('sales.customers', 'Customers and credit', needs: 'customers',
        holds: 'Customers, what they owe, payments against credit and statements.', phase: 'Phase 4'),
    NavPage('sales.prescriptions', 'Prescriptions', needs: 'prescriptions',
        holds: 'Prescriptions linked to sales, with the prescriber and refills.', phase: 'Phase 4'),
    NavPage('sales.controlled', 'Controlled-drug register', needs: 'prescriptions',
        holds: 'The register of controlled medicines sold and received, ready for inspection.', phase: 'Phase 4'),
  ]),
  NavSection('stock', 'Stock', Icons.inventory_2_outlined, [
    NavPage('stock.medicines', 'Medicines and prices', needs: 'stock_view',
        holds: 'Every medicine with its batches, prices, barcode and reorder level.', phase: 'Phase 4'),
    NavPage('stock.receive', 'Receive a delivery', needs: 'receive',
        holds: 'Enter a supplier delivery by batch and expiry, so stock goes up the moment it is saved.', phase: 'Phase 4'),
    NavPage('stock.count', 'Stock count', needs: 'count',
        holds: 'Count shelves while selling goes on: only the difference is posted.', phase: 'Phase 4'),
    NavPage('stock.reorder', 'Reorder list', needs: 'stock_view', holds: 'What is running low, ready to send to a supplier.', phase: 'Phase 4'),
    NavPage('stock.expiry', 'Expiry and labels', needs: 'stock_view',
        holds: 'What expires soon, taking expired stock off the shelf, and shelf labels.', phase: 'Phase 4'),
  ]),
  NavSection('money', 'Money', Icons.payments_outlined, [
    NavPage('money.shifts', 'Shifts and day close', needs: 'shifts',
        holds: 'Open and close shifts, count the cash drawer and close the day.', phase: 'Phase 4'),
    NavPage('money.expenses', 'Expenses', needs: 'money', holds: 'Money paid out of the drawer or the bank, by category.', phase: 'Phase 4'),
    NavPage('money.suppliers', 'Suppliers and payments', needs: 'money',
        holds: 'Suppliers, what is owed to them and the payments made.', phase: 'Phase 4'),
  ]),
  NavSection('reports', 'Reports', Icons.insert_chart_outlined, [
    NavPage('reports.dashboard', 'Dashboard', needs: 'reports',
        holds: "Today's sales, cash, stock warnings and expiring medicines at a glance.", phase: 'Phase 4'),
    NavPage('reports.sales', 'Sales and profit', needs: 'reports', holds: 'Sales and profit by day, medicine, cashier and payment.', phase: 'Phase 4'),
    NavPage('reports.stock', 'Stock value and movements', needs: 'reports',
        holds: 'What the stock is worth and every movement behind each figure.', phase: 'Phase 4'),
    NavPage('reports.audit', 'Audit log', needs: 'audit', built: true),
  ]),
  NavSection('settings', 'Settings', Icons.settings_outlined, [
    NavPage('settings.people', 'Branches, users and roles', needs: 'settings', built: true),
    NavPage('settings.tills', 'Tills and printers', needs: 'settings', built: true),
    NavPage('settings.receipt', 'Receipt, tax and payments', needs: 'settings', built: true),
    NavPage('settings.modules', 'Modules on or off', needs: 'settings',
        holds: 'Turn whole parts of the app on or off, so staff see only what this pharmacy uses.', phase: 'Phase 4'),
  ]),
];

/// The sections and pages [session] may see. A section with no page left for them is not shown.
List<NavSection> visibleSections(Session session) => [
      for (final s in sections)
        if (s.pages.any((p) => session.can(p.needs)))
          NavSection(s.id, s.title, s.icon, [for (final p in s.pages) if (session.can(p.needs)) p], short: s.short),
    ];

bool mayOpen(Session session, String pageId) => session.can(pageOf(pageId).needs);

/// Where a person lands after signing in: the dashboard for those who see reports, the till for everyone else.
String homePageFor(Session session) {
  if (session.can('reports')) return 'reports.dashboard';
  if (session.can('sell')) return 'sell.till';
  final v = visibleSections(session);
  return v.isEmpty ? 'sell.till' : v.first.pages.first.id;
}

NavSection sectionOf(String pageId) => sections.firstWhere((s) => pageId.startsWith('${s.id}.'));
NavPage pageOf(String pageId) => sections.expand((s) => s.pages).firstWhere((p) => p.id == pageId);
