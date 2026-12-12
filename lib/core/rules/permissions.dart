// Roles and permissions, ported from src/access.js.
import '../entities/people.dart';

/// The permissions in groups with their labels, as the role editor shows them (src/access.ts PERMISSIONS, RxPOS 1.43).
/// Roles review (30 Nov 2026, the owner's choices): every permission is a switch any role can have, and only an
/// administrator turns switches on or off.
const permissionGroups = [
  ('Selling', [
    ('pos.sell', 'Sell at the POS (retail)'), ('pos.wholesale', 'Sell wholesale'), ('pos.discount', 'Give discounts'), ('pos.price_edit', 'Change prices at the POS'),
    ('sales.view', 'See all sales (without it: only your own receipts from today)'), ('sales.refund', 'Refund sales'),
    ('sales.edit', 'Edit past sales (items, quantities, prices, payment)'), ('proformas', 'Proformas'),
    ('shifts', 'Open/close own shift (cash-up)'), ('shifts.expected', 'See the cash expected in the drawer (without it: the cash-up is always blind)'),
    ('shifts.all', "See and close everyone's shifts"), ('shifts.edit', 'Edit closed shifts (cash count and note; without it a closed shift and its report are locked)'),
  ]),
  ('Patients & people', [
    ('prescriptions', 'Record & dispense prescriptions'), ('customers', 'Customers (view & add)'), ('suppliers', 'Suppliers'),
    ('reminders', 'Send reminders (WhatsApp / SMS)'), ('vouchers', 'Loyalty vouchers (issue & cancel)'), ('chat', 'Team chat & client messages'),
  ]),
  ('Medicines & stock', [
    ('inventory.view', 'See stock, expiry and stock cards'), ('medicines.manage', 'Add and edit medicines (names, details, shelves, labels, kits, import)'),
    ('prices.edit', 'Change selling prices (retail, wholesale, pack prices)'), ('costs.edit', 'Change cost prices outside a delivery'),
    ('stock.receive', 'Receive stock, purchase orders, reorder'), ('purchases.edit', 'Edit past purchases (quantities, costs, batches)'),
    ('inventory.edit', 'Edit inventory (batches, expiry, quantities, prices)'), ('stock.count', 'Count stock (enter counts; cannot post them)'),
    ('stock.adjust', 'Post stock counts, adjust and write off stock'), ('transfers', 'Stock transfers between branches'),
  ]),
  ('Management', [
    ('dashboard', 'See the Dashboard (stock, expiry and reminders on Home)'),
    ('dashboard.sales', 'Sales and money on the Dashboard (sales, receipts, profit, expenses, stock value)'),
    ('approve', 'Approve with my PIN (big refunds, stock losses, order requests)'),
    ('finance', 'Finance (expenses, banks, loans, cash book)'), ('payroll', 'Payroll & staff (salaries, attendance, advances)'),
    ('reports', 'Reports (and profit and purchases on the Dashboard)'), ('reports.lines', 'Sales lines report only (what was sold and by whom, no profit)'),
    ('branches.view', 'See all branches'), ('audit', 'Audit log'), ('day.close', 'Close the day (no more changes to its sales, expenses and stock)'),
    ('users.manage', 'Manage staff accounts (roles are edited by an administrator only)'), ('settings.manage', 'Settings & payment methods'),
    ('data.reset', 'Restore default settings'),
  ]),
];

final allPermissions = [for (final (_, list) in permissionGroups) for (final (k, _) in list) k];

const _t0 = '2000-01-01T00:00:00.000Z';

final defaultRoles = <Role>[
  Role(id: 'admin', name: 'Administrator', builtIn: true, permissions: allPermissions, updatedAt: _t0),
  Role(id: 'manager', name: 'Manager', builtIn: true, updatedAt: _t0,
      permissions: allPermissions.where((p) => p != 'settings.manage' && p != 'data.reset').toList()),
  // 30 Nov 2026: pharmacists count stock (a manager posts it), sell and receive; no cost changes, no editing past
  // sales or purchases, no expected cash
  const Role(id: 'pharmacist', name: 'Pharmacist', builtIn: true, updatedAt: _t0, permissions: [
    'pos.sell', 'pos.wholesale', 'pos.discount', 'sales.view', 'sales.refund', 'proformas', 'shifts', 'shifts.edit', 'prescriptions',
    'customers', 'suppliers', 'reminders', 'chat', 'inventory.view', 'medicines.manage', 'prices.edit', 'stock.receive', 'stock.count',
    'transfers', 'reports', 'dashboard', 'dashboard.sales',
  ]),
  // no expected cash, only their own receipts from today; the Dashboard without sales or money
  const Role(id: 'dispenser', name: 'Dispenser', builtIn: true, updatedAt: _t0,
      permissions: ['pos.sell', 'shifts', 'prescriptions', 'customers', 'chat', 'inventory.view', 'stock.count', 'dashboard']),
  const Role(id: 'cashier', name: 'Cashier', builtIn: true, updatedAt: _t0,
      permissions: ['pos.sell', 'shifts', 'customers', 'chat', 'reports.lines']),
];

/// The switches added on 30 Nov 2026. A role saved before then never had them.
const newPermissions = ['dashboard', 'dashboard.sales', 'shifts.expected', 'prices.edit', 'costs.edit', 'approve'];

/// The permission version a role saved from the role editor carries now (3: "Sales and money on the Dashboard",
/// 4: "Edit closed shifts").
const permsVersion = 4;

/// A role record saved before 30 Nov 2026 lists permissions without the new switches; they are read from what the role
/// already had, exactly as src/access.ts upgradeRole and the cloud do, so no role loses what it could do.
Map<String, Object?> upgradeRole(Map<String, Object?> rec) {
  final perms = rec['permissions'];
  final v = (rec['permsVersion'] is num ? rec['permsVersion'] as num : num.tryParse('${rec['permsVersion'] ?? ''}'))?.toInt() ?? 0;
  if (perms is! List || v >= permsVersion) return rec;
  final had = <String>{for (final p in perms) '$p'};
  final builtIn = defaultRoles.where((d) => d.id == rec['id']).firstOrNull;
  if (v < 2) {
    had.addAll(builtIn != null
        ? newPermissions.where(builtIn.permissions.contains)
        : ['dashboard', 'shifts.expected', if (had.contains('medicines.manage')) ...['prices.edit', 'costs.edit']]);
  }
  if (v < 3 && (builtIn != null ? builtIn.permissions.contains('dashboard.sales') && had.contains('dashboard') : had.contains('dashboard'))) {
    had.add('dashboard.sales');
  }
  if (builtIn != null && v == 2 && rec['id'] == 'dispenser') had.add('dashboard');
  if (v < 4 && (builtIn != null ? builtIn.permissions.contains('shifts.edit') : had.contains('shifts.all'))) had.add('shifts.edit');
  return {...rec, 'permissions': had.toList(), if (v < 2) 'legacyPerms': true};
}

/// Roles in use: the defaults, overridden or extended by the pharmacy's own role records (each upgraded first).
List<Role> rolesOf(Iterable<Role> custom) {
  final up = [for (final r in custom) Role.fromRecord(upgradeRole(r.raw.isEmpty ? r.toRecord() : r.raw))];
  final byId = {for (final r in up) r.id: r};
  final out = [
    for (final r in defaultRoles)
      if (byId[r.id] case final c?) c.copyWith(builtIn: true, name: c.name.isEmpty ? r.name : c.name) else r,
  ];
  out.addAll(up.where((r) => !defaultRoles.any((d) => d.id == r.id)));
  return out;
}

/// What a role may do. The administrator may always do everything.
Set<String> permissionsOf(Iterable<Role> custom, String role) {
  if (role == 'admin') return allPermissions.toSet();
  return (rolesOf(custom).where((r) => r.id == role).firstOrNull?.permissions ?? const <String>[]).toSet();
}

/// Approving with a PIN (refunds, stock losses, order requests) follows the switch, not the role's name.
bool canApprove(Iterable<Role> custom, String role) => role == 'admin' || permissionsOf(custom, role).contains('approve');

/// Step 20: the largest sale discount (% of the sale) this role may give, or null for no limit (src/access.js
/// maxDiscountOf). Set per role in Users & roles; administrators are never limited.
double? maxDiscountOf(Iterable<Role> custom, String role) {
  if (role == 'admin') return null;
  final v = rolesOf(custom).where((r) => r.id == role).firstOrNull?.raw['maxDiscount'];
  final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
  return n == null || n < 0 ? null : n;
}

const features = [
  'catalog', 'branches', 'wholesale', 'proformas', 'prescriptions', 'finance', 'reports', 'reminders', 'chat',
  'labels', 'import', 'reorder', 'momo', 'drugInfo', 'shifts', 'promos', 'hourly', 'calendar', 'weather', 'ai', 'aiPremium',
];

/// Features the RxPOS owner switched on for this pharmacy (anything not switched off is on).
Map<String, bool> featureSet(Map<String, Object?>? licenseFeatures) =>
    {for (final f in features) f: licenseFeatures?[f] != false};


double _numOf(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// Roles review (30 Nov 2026), the cloud's priceChangeNeed (worker/policy.ts): a change to a medicine's cost needs
/// "Change cost prices", and to its selling prices (retail, wholesale, pack prices) "Change selling prices", unless it
/// comes with a delivery or a change of unit ([byDocument]). A kit's cost may follow its medicines with "Add and edit
/// medicines". Returns the missing switch, or null when the change may go ahead. A new medicine is never checked.
String? priceChangeNeed(Map<String, Object?>? before, Map<String, Object?> after, Set<String> can, {bool byDocument = false}) {
  if (before == null || byDocument) return null;
  String packs(Map<String, Object?> r) => [for (final k in (r['packs'] as List?) ?? const []) if (k is Map) '${k['name'] ?? ''}:${_numOf(k['price'])}:${_numOf(k['wholesale'])}'].join('|');
  final costMoved = _numOf(before['cost']) != _numOf(after['cost']);
  final priceMoved = _numOf(before['price']) != _numOf(after['price']) || _numOf(before['wholesale']) != _numOf(after['wholesale']) || packs(before) != packs(after);
  if (costMoved && !can.contains('costs.edit')) {
    final kit = after['form'] == 'Kit' || before['form'] == 'Kit';
    if (!(kit && can.contains('medicines.manage'))) return 'costs.edit';
  }
  if (priceMoved && !can.contains('prices.edit')) return 'prices.edit';
  return null;
}

/// The words for a missing price switch, for a message.
String priceNeedWords(String need) => need == 'costs.edit'
    ? 'Changing a cost price needs "Change cost prices". Ask an administrator.'
    : 'Changing a selling price needs "Change selling prices". Ask an administrator.';
