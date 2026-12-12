// The app's screens (see nav.dart). Each group of the rebuild adds its screens here.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/kits/presentation/kits_screen.dart';
import '../../features/branches/presentation/branches_screen.dart';
import '../../features/chat/presentation/chat_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/settings/presentation/settings_screens.dart';
import '../../features/users/presentation/users_screen.dart';
import '../../features/extras/presentation/extras_screens.dart';
import '../../features/drug_info/presentation/drug_info_screen.dart';
import '../../features/calendar/presentation/calendar_screen.dart';
import '../../features/notes/presentation/notes_screen.dart';
import '../../features/quiz/presentation/quiz_screen.dart';
import '../../features/storage/presentation/storage_screen.dart';
import '../../features/extras/presentation/import_screen.dart';
import '../../features/extras/presentation/labels_screen.dart';
import '../../features/finance/presentation/finance_screen.dart';
import '../../features/payroll/presentation/payroll_screen.dart';
import '../../features/inventory/presentation/inventory_screen.dart';
import '../../features/inventory/presentation/medicine_screens.dart';
import '../../features/inventory/presentation/shelves_screen.dart';
import '../../features/prescriptions/presentation/prescriptions_screen.dart';
import '../../features/prescriptions/presentation/scan_screen.dart';
import '../../features/proformas/presentation/proformas_screen.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/reports/presentation/weekly_screen.dart';
import '../../features/people/presentation/messages_screens.dart';
import '../../features/people/presentation/people_screens.dart';
import '../../features/purchases/presentation/purchases_screens.dart';
import '../../features/returns/presentation/returns_screen.dart';
import '../../features/shifts/presentation/shifts_screen.dart';
import '../../features/stock_count/presentation/stock_count_screen.dart';
import '../../features/sales_history/presentation/sales_screen.dart';
import '../../features/sales_pos/presentation/pos_screen.dart';
import '../../features/stock/presentation/add_stock_screen.dart';
import '../../features/sync_status/presentation/sync_screen.dart';
import 'nav.dart';
import '../../features/insurance/presentation/insurers_screen.dart';

final screens = <Screen>[
  Screen('/', 'Dashboard', Icons.space_dashboard_outlined, 'Sales', (_) => const DashboardScreen()),
  Screen('/pos', 'POS – Retail', Icons.point_of_sale, 'Sales', (_) => const PosScreen(key: ValueKey('retail')), permission: 'pos.sell', key: LogicalKeyboardKey.f2),
  Screen('/pos/wholesale', 'POS – Wholesale', Icons.local_shipping_outlined, 'Sales', (_) => const PosScreen(key: ValueKey('wholesale'), wholesale: true),
      permission: 'pos.wholesale', feature: 'wholesale', key: LogicalKeyboardKey.f3),
  Screen('/sales', 'Sales History', Icons.receipt_long_outlined, 'Sales', (q) => SalesScreen(key: ValueKey('sales-${q['q']}-${q['from']}-${q['to']}'), q: q['q'] ?? '', from: q['from'] ?? '', to: q['to'] ?? ''), permission: 'sales.view|pos.sell|pos.wholesale', key: LogicalKeyboardKey.f6),
  Screen('/shifts', 'Shifts & Cash-up', Icons.schedule_outlined, 'Sales', (_) => const ShiftsScreen(), permission: 'shifts', feature: 'shifts'),
  Screen('/proformas', 'Proformas', Icons.description_outlined, 'Sales', (_) => const ProformasScreen(), permission: 'proformas', feature: 'proformas'),
  Screen('/prescriptions', 'Prescriptions & Refills', Icons.medication_outlined, 'Sales', (_) => const PrescriptionsScreen(), permission: 'prescriptions', feature: 'prescriptions'),
  Screen('/scan', 'Scan Prescription', Icons.document_scanner_outlined, 'More', (_) => const ScanPrescriptionScreen(), permission: 'prescriptions', feature: 'ai'),
  Screen('/controlled', 'Controlled drugs', Icons.gpp_good_outlined, 'Sales', (_) => const ControlledScreen(), permission: 'sales.view'),
  Screen('/reminders', 'Reminders', Icons.notifications_active_outlined, 'People', (_) => const RemindersScreen(), permission: 'reminders', feature: 'reminders'),
  Screen('/messages', 'Messages & SMS', Icons.campaign_outlined, 'People', (_) => const MessagesScreen(), permission: 'reminders', feature: 'reminders'),
  Screen('/chat', 'Chat & Messages', Icons.forum_outlined, 'People', (_) => const ChatScreen(), permission: 'chat', feature: 'chat'),
  Screen('/customers', 'Customers', Icons.people_outline, 'People', (q) => PeopleScreen(key: ValueKey('customers-${q['q']}-${q['new']}'), suppliers: false, q: q['q'] ?? '', create: q['new'] == '1'), permission: 'customers'),
  Screen('/suppliers', 'Suppliers', Icons.factory_outlined, 'People', (q) => PeopleScreen(key: ValueKey('suppliers-${q['new']}'), suppliers: true, create: q['new'] == '1'), permission: 'suppliers'),
  Screen('/insurers', 'Insurers', Icons.health_and_safety_outlined, 'People', (_) => const InsurersScreen(), permission: 'customers|finance'),
  Screen('/medicines', 'Medicine List', Icons.medication_liquid_outlined, 'Medicines', (_) => const MedicineListScreen(), permission: 'inventory.view'),
  Screen('/formulations', 'Formulations', Icons.science_outlined, 'More', (_) => const FormulationsScreen(), permission: 'medicines.manage'),
  Screen('/inventory', 'Inventory', Icons.inventory_2_outlined, 'Stock', (q) => InventoryScreen(key: ValueKey(q['filter']), filter: q['filter'] ?? 'instock'),
      permission: 'inventory.view', key: LogicalKeyboardKey.f7),
  Screen('/add-stock', 'Add Stock', Icons.add_box_outlined, 'Stock', (q) => AddStockScreen(key: ValueKey('stock-${q['po']}-${q['draft']}'), po: q['po'] ?? '', draft: q['draft'] ?? ''), permission: 'stock.receive', key: LogicalKeyboardKey.f4),
  Screen('/purchases', 'Purchase history', Icons.local_shipping_outlined, 'Stock', (q) => PurchasesScreen(key: ValueKey('purchases-${q['tab']}'), tab: q['tab'] ?? 'history'), permission: 'stock.receive'),
  Screen('/kits', 'Kits', Icons.medical_services_outlined, 'More', (_) => const KitsScreen(), permission: 'inventory.view'),
  Screen('/shelves', 'Shelves', Icons.shelves, 'More', (_) => const ShelvesScreen(), permission: 'inventory.view'),
  Screen('/stock-count', 'Stock take', Icons.fact_check_outlined, 'Stock', (_) => const StockCountScreen(), permission: 'stock.count'),
  Screen('/reorder', 'Reorder', Icons.shopping_cart_checkout, 'Stock', (_) => const ReorderScreen(), permission: 'inventory.view', feature: 'reorder'),
  Screen('/quick-edit', 'Quick Edit', Icons.edit_note, 'Medicines', (_) => const QuickEditScreen(), permission: 'medicines.manage'),
  Screen('/stock-card', 'Stock Card', Icons.receipt_outlined, 'Stock', (q) => StockCardScreen(key: ValueKey('card-${q['id']}'), productId: q['id'] ?? ''), permission: 'inventory.view'),
  Screen('/expiry', 'Expiring / Expired', Icons.event_busy_outlined, 'Stock', (_) => const ExpiryScreen(), permission: 'inventory.view'),
  Screen('/returns', 'Returns to suppliers', Icons.assignment_return_outlined, 'Stock', (_) => const ReturnsScreen(), permission: 'stock.receive'),
  Screen('/labels', 'Barcode labels', Icons.qr_code_2, 'Medicines', (q) => LabelsScreen(key: ValueKey('labels-${q['kit']}-${q['ids']}'), kit: q['kit'] ?? '', ids: q['ids'] ?? ''), permission: 'medicines.manage', feature: 'labels'),
  Screen('/import', 'Import medicines', Icons.upload_file_outlined, 'Medicines', (_) => const ImportScreen(), permission: 'medicines.manage', feature: 'import'),
  Screen('/storage', 'Weather & Storage', Icons.thermostat_outlined, 'Stock', (_) => const StorageScreen(), permission: 'inventory.view', feature: 'weather'),
  Screen('/drug-info', 'Drug information', Icons.menu_book_outlined, 'Insights', (_) => const DrugInfoScreen(), feature: 'drugInfo'),
  Screen('/quiz', 'Drug quiz', Icons.quiz_outlined, 'More', (_) => const QuizScreen(), feature: 'drugInfo'),
  Screen('/calendar', 'Calendar', Icons.calendar_month_outlined, 'Insights', (_) => const CalendarScreen(), feature: 'calendar'),
  Screen('/notes', 'Notes & SOPs', Icons.edit_note, 'People', (q) => NotesScreen(key: ValueKey('notes-${q['new']}-${q['template']}'), create: q['new'] == '1', template: q['template'] ?? ''), feature: 'notes'),
  Screen('/finance', 'Finance', Icons.account_balance_outlined, 'Finance', (q) => FinanceScreen(key: ValueKey('finance-${q['tab']}'), tab: q['tab'] ?? 'accounts'), permission: 'finance', feature: 'finance'),
  Screen('/payroll', 'Payroll & HR', Icons.badge_outlined, 'Finance', (q) => PayrollScreen(key: ValueKey('payroll-${q['tab']}'), tab: q['tab'] ?? 'staff'), permission: 'payroll', feature: 'finance'),
  Screen('/weekly', 'Weekly Summary', Icons.date_range_outlined, 'Insights', (_) => const WeeklyScreen(), permission: 'reports', feature: 'reports'),
  Screen('/reports', 'Reports', Icons.insights_outlined, 'Insights', (q) => ReportsScreen(key: ValueKey('reports-${q['tab']}-${q['from']}-${q['to']}'), tab: q['tab'] ?? '', from: q['from'] ?? '', to: q['to'] ?? ''), permission: 'reports|reports.lines', feature: 'reports'),
  Screen('/users', 'Users & Roles', Icons.manage_accounts_outlined, 'People', (_) => const UsersScreen(), permission: 'users.manage'),
  Screen('/branches', 'Branches & Transfers', Icons.store_mall_directory_outlined, 'Stock', (_) => const BranchesScreen(), permission: 'transfers', feature: 'branches'),
  Screen('/settings', 'Settings', Icons.settings_outlined, 'System', (_) => const SettingsScreen(), permission: 'settings.manage'),
  Screen('/device', 'This device', Icons.devices_outlined, 'System', (_) => const DeviceScreen()),
  Screen('/audit', 'Audit log', Icons.policy_outlined, 'System', (_) => const AuditScreen(), permission: 'audit'),
  Screen('/sync', 'Sync & storage', Icons.cloud_sync_outlined, 'System', (_) => const SyncScreen()),
];
