import 'package:flutter/material.dart';

/// One page of the app. Each page is in exactly one section, so nothing appears twice.
class NavPage {
  const NavPage(this.id, this.title, {this.key, this.built = false, this.holds = '', this.phase = ''});
  final String id;
  final String title;
  final String? key; // keyboard shortcut shown beside it
  final bool built; // working in this build
  final String holds; // what the page will hold, shown until it is built
  final String phase;
}

class NavSection {
  const NavSection(this.id, this.title, this.icon, this.pages, {this.adminOnly = false, this.short});
  final String id;
  final String title;
  final String? short; // label under the icon when the menu is folded
  final IconData icon;
  final List<NavPage> pages;
  final bool adminOnly;
  String get railLabel => short ?? title;
}

const sections = <NavSection>[
  NavSection('sell', 'Sell', Icons.point_of_sale_outlined, [
    NavPage('sell.till', 'Till', key: 'F1', built: true),
    NavPage('sell.held', 'Held sales', built: true),
    NavPage('sell.returns', 'Returns and refunds',
        holds: 'Find a sale, take items back into stock and refund cash, mobile money or credit.', phase: 'Phase 2, next part'),
    NavPage('sell.quotes', 'Quotations',
        holds: 'Price a list of medicines for a customer, print it, and turn it into a sale later.', phase: 'Phase 2, next part'),
  ]),
  NavSection('sales', 'Sales and customers', Icons.receipt_long_outlined, short: 'Sales', [
    NavPage('sales.history', 'Sales history', built: true),
    NavPage('sales.customers', 'Customers and credit',
        holds: 'Customers, what they owe, payments against credit and statements.', phase: 'Phase 4'),
    NavPage('sales.prescriptions', 'Prescriptions',
        holds: 'Prescriptions linked to sales, with the prescriber and refills.', phase: 'Phase 4'),
    NavPage('sales.controlled', 'Controlled-drug register',
        holds: 'The register of controlled medicines sold and received, ready for inspection.', phase: 'Phase 4'),
  ]),
  NavSection('stock', 'Stock', Icons.inventory_2_outlined, [
    NavPage('stock.medicines', 'Medicines and prices',
        holds: 'Every medicine with its batches, prices, barcode and reorder level.', phase: 'Phase 4'),
    NavPage('stock.receive', 'Receive a delivery',
        holds: 'Enter a supplier delivery by batch and expiry, so stock goes up the moment it is saved.', phase: 'Phase 4'),
    NavPage('stock.count', 'Stock count',
        holds: 'Count shelves while selling goes on: only the difference is posted.', phase: 'Phase 4'),
    NavPage('stock.reorder', 'Reorder list', holds: 'What is running low, ready to send to a supplier.', phase: 'Phase 4'),
    NavPage('stock.expiry', 'Expiry and labels',
        holds: 'What expires soon, taking expired stock off the shelf, and shelf labels.', phase: 'Phase 4'),
  ]),
  NavSection('money', 'Money', Icons.payments_outlined, [
    NavPage('money.shifts', 'Shifts and day close',
        holds: 'Open and close shifts, count the cash drawer and close the day.', phase: 'Phase 4'),
    NavPage('money.expenses', 'Expenses', holds: 'Money paid out of the drawer or the bank, by category.', phase: 'Phase 4'),
    NavPage('money.suppliers', 'Suppliers and payments',
        holds: 'Suppliers, what is owed to them and the payments made.', phase: 'Phase 4'),
  ]),
  NavSection('reports', 'Reports', Icons.insert_chart_outlined, [
    NavPage('reports.dashboard', 'Dashboard',
        holds: "Today's sales, cash, stock warnings and expiring medicines at a glance.", phase: 'Phase 4'),
    NavPage('reports.sales', 'Sales and profit', holds: 'Sales and profit by day, medicine, cashier and payment.', phase: 'Phase 4'),
    NavPage('reports.stock', 'Stock value and movements',
        holds: 'What the stock is worth and every movement behind each figure.', phase: 'Phase 4'),
    NavPage('reports.audit', 'Audit log', holds: 'Who did what and when, including voids and price changes.', phase: 'Phase 4'),
  ]),
  NavSection('settings', 'Settings', Icons.settings_outlined, adminOnly: true, [
    NavPage('settings.people', 'Branches, users and roles',
        holds: 'Branches, staff, PINs, roles and what each role may see and do.', phase: 'Phase 4'),
    NavPage('settings.tills', 'Tills and printers',
        holds: 'Till codes, receipt printers, cash drawers and barcode scanners.', phase: 'Phase 2, next part'),
    NavPage('settings.receipt', 'Receipt, tax and payments',
        holds: 'What the receipt shows, VAT rates, payment methods and quick cash amounts.', phase: 'Phase 4'),
    NavPage('settings.modules', 'Modules on or off',
        holds: 'Turn whole parts of the app on or off, so staff see only what this pharmacy uses.', phase: 'Phase 4'),
  ]),
];

NavSection sectionOf(String pageId) => sections.firstWhere((s) => pageId.startsWith('${s.id}.'));
NavPage pageOf(String pageId) => sections.expand((s) => s.pages).firstWhere((p) => p.id == pageId);
