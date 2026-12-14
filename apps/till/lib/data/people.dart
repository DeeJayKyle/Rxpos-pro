import '../core/pin.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart' show shareUser;
import 'sales.dart' show newId;

/// What a person may do. The administrator decides which roles get which, in Settings > Branches, users and roles.
enum Permission {
  sell('sell', 'Sell at the till'),
  wholesale('wholesale', 'Sell at wholesale prices'),
  discount('discount', 'Give discounts (up to their own limit)'),
  priceEdit('price_edit', 'Type a new price on a line at the till'),
  quotes('quotes', 'Make and sell quotations'),
  refund('refund', 'Take back items and refund'),
  approve('approve', 'Approve large refunds with their PIN'),
  salesView('sales_view', 'See sales history'),
  salesEdit('sales_edit', 'Correct a past sale (it is taken back and saved again)'),
  customers('customers', 'Customers and credit'),
  prescriptions('prescriptions', 'Prescriptions and the controlled-drug register'),
  stockView('stock_view', 'See medicines, stock and expiry'),
  stockEdit('stock_edit', 'Add and change medicines and prices'),
  receive('receive', 'Receive deliveries'),
  count('count', 'Count stock and correct it'),
  shifts('shifts', 'Open and close their own shift'),
  dayClose('day_close', 'Close the day'),
  dayReopen('day_reopen', 'Reopen a closed day, with a reason'),
  money('money', 'Expenses, suppliers, banks, loans and payments'),
  payroll('payroll', 'Staff pay, attendance and salary advances'),
  reports('reports', 'Reports and the dashboard'),
  audit('audit', 'See the audit log'),
  vouchers('vouchers', 'Issue and cancel loyalty vouchers'),
  settings('settings', 'Change settings, users and roles');

  const Permission(this.code, this.label);
  final String code;
  final String label;
}

const roles = ['owner', 'admin', 'pharmacist', 'cashier'];

String roleLabel(String role) => role[0].toUpperCase() + role.substring(1);

/// Where each role starts. The owner always has everything, so the pharmacy can never lock itself out.
const defaultPermissions = <String, Set<String>>{
  'admin': {
    'sell', 'wholesale', 'discount', 'price_edit', 'quotes', 'refund', 'approve', 'sales_view', 'sales_edit', 'customers', 'prescriptions',
    'stock_view', 'stock_edit', 'receive', 'count', 'shifts', 'day_close', 'day_reopen', 'money', 'payroll', 'reports', 'audit', 'vouchers', 'settings',
  },
  'pharmacist': {
    'sell', 'wholesale', 'discount', 'price_edit', 'quotes', 'refund', 'approve', 'sales_view', 'customers', 'prescriptions', 'stock_view',
    'receive', 'count', 'shifts', 'day_close', 'reports',
  },
  'cashier': {'sell', 'discount', 'quotes', 'sales_view', 'customers', 'stock_view', 'shifts'},
};

Set<String> permissionsOf(AppDatabase db, String role) {
  if (role == 'owner') return {for (final p in Permission.values) p.code};
  final saved = db.setting('roles.$role');
  if (saved is List) return {for (final c in saved) if (c is String) c};
  return defaultPermissions[role] ?? const {};
}

class Person {
  const Person({
    required this.id,
    required this.name,
    required this.role,
    required this.maxDiscountPct,
    required this.active,
    required this.hasPin,
    required this.phone,
    this.lockedUntil,
  });
  final String id;
  final String name;
  final String role;
  final int maxDiscountPct;
  final bool active;
  final bool hasPin;
  final String phone;
  final DateTime? lockedUntil;
}

sealed class PinCheck {
  const PinCheck();
}

class PinOk extends PinCheck {
  const PinOk();
}

class PinWrong extends PinCheck {
  const PinWrong(this.triesLeft);
  final int triesLeft;
}

class PinLocked extends PinCheck {
  const PinLocked(this.until);
  final DateTime until;
}

class PinNotSet extends PinCheck {
  const PinNotSet();
}

class People {
  People(this.db);
  final AppDatabase db;

  static const maxTries = 5;
  static const lockFor = Duration(minutes: 5);

  List<Person> all({bool activeOnly = false}) => [
        for (final r in db.select(
            'SELECT * FROM app_user ${activeOnly ? 'WHERE active = 1' : ''} '
            "ORDER BY CASE role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 WHEN 'pharmacist' THEN 2 ELSE 3 END, name"))
          Person(
            id: r['id'] as String,
            name: r['name'] as String,
            role: r['role'] as String,
            maxDiscountPct: r['max_discount_pct'] as int,
            active: (r['active'] as int) == 1,
            hasPin: r['pin_hash'] != null,
            phone: r['phone'] as String,
            lockedUntil: r['locked_until'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['locked_until'] as int),
          ),
      ];

  Person? byId(String id) {
    for (final p in all()) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Checks a PIN, counting wrong tries; after [maxTries] wrong ones the person is locked out for [lockFor].
  PinCheck check(String userId, String pin, {DateTime? now}) {
    final t = now ?? DateTime.now();
    return db.transaction(() {
      final r = db.select('SELECT name, pin_hash, pin_salt, pin_failures, locked_until FROM app_user WHERE id = ? AND active = 1', [userId]);
      if (r.isEmpty) return const PinWrong(0);
      final u = r.first;
      final locked = u['locked_until'] as int?;
      if (locked != null && locked > t.millisecondsSinceEpoch) return PinLocked(DateTime.fromMillisecondsSinceEpoch(locked));
      final hash = u['pin_hash'] as String?;
      if (hash == null) return const PinNotSet();
      if (samePin(hashPin(pin, u['pin_salt'] as String), hash)) {
        db.execute('UPDATE app_user SET pin_failures = 0, locked_until = NULL WHERE id = ?', [userId]);
        return const PinOk();
      }
      final failures = (u['pin_failures'] as int) + 1;
      if (failures >= maxTries) {
        final until = t.add(lockFor);
        db.execute('UPDATE app_user SET pin_failures = 0, locked_until = ? WHERE id = ?', [until.millisecondsSinceEpoch, userId]);
        audit(db, userId: userId, action: 'pin_locked', summary: '${u['name']} was locked out after $maxTries wrong PINs', now: t);
        return PinLocked(until);
      }
      db.execute('UPDATE app_user SET pin_failures = ? WHERE id = ?', [failures, userId]);
      audit(db, userId: userId, action: 'pin_wrong', summary: 'Wrong PIN for ${u['name']}', now: t);
      return PinWrong(maxTries - failures);
    });
  }

  /// The owner lets someone back in before their five-minute lock runs out.
  void unlock(String userId, {required String byUserId, DateTime? now}) {
    final t = now ?? DateTime.now();
    db.transaction(() {
      db.execute('UPDATE app_user SET pin_failures = 0, locked_until = NULL WHERE id = ?', [userId]);
      audit(db,
          userId: byUserId,
          action: 'pin_unlocked',
          summary: '${byId(byUserId)?.name ?? ''} unlocked ${byId(userId)?.name ?? ''} early',
          entity: 'user',
          entityId: userId,
          now: t);
    });
  }

  void setPin(String userId, String pin, {required String? byUserId, DateTime? now}) {
    final problem = weakPin(pin);
    if (problem != null) throw ArgumentError(problem);
    final salt = newSalt();
    final t = now ?? DateTime.now();
    db.transaction(() {
      db.execute(
        'UPDATE app_user SET pin_hash = ?, pin_salt = ?, pin_failures = 0, locked_until = NULL, updated_at = ? WHERE id = ?',
        [hashPin(pin, salt), salt, t.millisecondsSinceEpoch, userId],
      );
      shareUser(db, userId, t);
      final name = byId(userId)?.name ?? '';
      audit(db,
          userId: byUserId,
          action: 'pin_set',
          summary: byUserId == userId ? '$name changed their PIN' : 'PIN set for $name',
          entity: 'user',
          entityId: userId,
          now: t);
    });
  }

  /// Adds or changes a person. Returns their id.
  String save({
    String? id,
    required String name,
    required String role,
    required int maxDiscountPct,
    required bool active,
    String phone = '',
    required String byUserId,
    DateTime? now,
  }) {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError('Give the person a name');
    if (!roles.contains(role)) throw ArgumentError('Unknown role');
    final t = now ?? DateTime.now();
    return db.transaction(() {
      if (id != null && !active || id != null && role != 'owner') {
        final owners = db.select("SELECT COUNT(*) AS n FROM app_user WHERE role = 'owner' AND active = 1 AND id <> ?", [id]).first['n'] as int;
        final wasOwner = db.select("SELECT 1 FROM app_user WHERE id = ? AND role = 'owner' AND active = 1", [id]).isNotEmpty;
        if (wasOwner && owners == 0) throw ArgumentError('Keep at least one active owner, so someone can always change settings');
      }
      if (id == null) {
        final nid = newId();
        db.execute(
          'INSERT INTO app_user (id, name, role, max_discount_pct, active, phone, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [nid, n, role, maxDiscountPct.clamp(0, 100), active ? 1 : 0, phone.trim(), t.millisecondsSinceEpoch],
        );
        audit(db, userId: byUserId, action: 'user', summary: 'Added $n as ${roleLabel(role).toLowerCase()}', entity: 'user', entityId: nid, now: t);
        shareUser(db, nid, t);
        return nid;
      }
      final before = byId(id);
      db.execute(
        'UPDATE app_user SET name = ?, role = ?, max_discount_pct = ?, active = ?, phone = ?, updated_at = ? WHERE id = ?',
        [n, role, maxDiscountPct.clamp(0, 100), active ? 1 : 0, phone.trim(), t.millisecondsSinceEpoch, id],
      );
      final changes = <String>[
        if (before != null && before.name != n) 'name from ${before.name}',
        if (before != null && before.role != role) 'role to ${roleLabel(role).toLowerCase()}',
        if (before != null && before.maxDiscountPct != maxDiscountPct) 'discount limit to $maxDiscountPct%',
        if (before != null && before.active != active) active ? 'turned back on' : 'turned off',
      ];
      audit(db,
          userId: byUserId,
          action: 'user',
          summary: changes.isEmpty ? 'Saved $n' : 'Changed $n: ${changes.join(', ')}',
          entity: 'user',
          entityId: id,
          now: t);
      shareUser(db, id, t);
      return id;
    });
  }

  void setPermissions(String role, Set<String> codes, {required String byUserId, DateTime? now}) {
    if (role == 'owner') throw ArgumentError('The owner always has every permission');
    db.transaction(() {
      db.setSetting('roles.$role', [for (final p in Permission.values) if (codes.contains(p.code)) p.code]);
      audit(db, userId: byUserId, action: 'roles', summary: 'Changed what ${roleLabel(role).toLowerCase()}s may do', now: now);
    });
  }
}

/// One person who signed in today: when first and last, and their shift on any till today.
class OnDuty {
  const OnDuty(this.userId, this.name, this.role, this.firstIn, this.lastIn, this.shiftFrom, this.shiftTo, this.till);
  final String userId;
  final String name;
  final String role;
  final DateTime firstIn;
  final DateTime lastIn;
  final DateTime? shiftFrom; // their latest shift today
  final DateTime? shiftTo; // null while it is open
  final String? till;
  bool get onShift => shiftFrom != null && shiftTo == null;
}

/// Who signed in on [day], earliest first, from the audit log, with their shift that day.
List<OnDuty> onDuty(AppDatabase db, String day) => [
      for (final r in db.select(
          "SELECT a.user_id, u.name, u.role, MIN(a.at) AS first_in, MAX(a.at) AS last_in, "
          "(SELECT s.opened_at FROM shift s WHERE s.user_id = a.user_id AND s.day = ? ORDER BY s.opened_at DESC LIMIT 1) AS shift_from, "
          "(SELECT s.closed_at FROM shift s WHERE s.user_id = a.user_id AND s.day = ? ORDER BY s.opened_at DESC LIMIT 1) AS shift_to, "
          "(SELECT s.till_code FROM shift s WHERE s.user_id = a.user_id AND s.day = ? ORDER BY s.opened_at DESC LIMIT 1) AS till "
          "FROM audit_log a JOIN app_user u ON u.id = a.user_id WHERE a.day = ? AND a.action = 'sign_in' "
          'GROUP BY a.user_id ORDER BY first_in',
          [day, day, day, day]))
        OnDuty(
          r['user_id'] as String,
          r['name'] as String,
          r['role'] as String,
          DateTime.fromMillisecondsSinceEpoch(r['first_in'] as int),
          DateTime.fromMillisecondsSinceEpoch(r['last_in'] as int),
          r['shift_from'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['shift_from'] as int),
          r['shift_to'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['shift_to'] as int),
          r['till'] as String?,
        ),
    ];
