import 'dart:convert';
import 'dart:math';

import '../core/pin.dart';
import '../data/audit.dart';
import '../data/database.dart';
import '../data/people.dart' show ExtraRole, Permission, extraRoles;
import 'cloud.dart';
import 'rxpos_link.dart';

/// Signing in with RxPOS accounts, as the RxPOS apps do. There are no accounts of RxPos Pro's own: staff are added in
/// RxPOS by the pharmacy's administrator (Users & Roles) and administrators by the RxPOS owner; they come down to this
/// computer through the link. The first sign-in on a computer needs the internet and downloads the pharmacy; after
/// that, someone who has signed in here before can sign in again without it.

/// The RxPOS cloud said no (wrong password, locked, suspended...). [message] is its words.
class RxposRefused implements Exception {
  RxposRefused(this.message, {this.needPharmacy = false});
  final String message;
  final bool needPharmacy; // the email is at more than one pharmacy: the pharmacy's code is needed
  @override
  String toString() => message;
}

sealed class RxposLogin {
  const RxposLogin();
}

class RxposSignedIn extends RxposLogin {
  const RxposSignedIn({required this.token, required this.tenant, required this.slug, required this.pharmacy,
      required this.userId, required this.name, required this.email, required this.role});
  final String token;
  final String tenant; // the pharmacy's id in RxPOS
  final String slug; // its code, such as citycare-ntinda
  final String pharmacy; // its name
  final String userId;
  final String name;
  final String email;
  final String role; // the RxPOS role: admin, manager, pharmacist, dispenser, cashier or one the pharmacy made
}

/// The email and password open accounts at several pharmacies: the person picks one.
class RxposChoose extends RxposLogin {
  const RxposChoose(this.pharmacies);
  final List<({String code, String name, String role})> pharmacies;
}

/// The password was right; the code from the person's authenticator app is asked next.
class RxposTwoStep extends RxposLogin {
  const RxposTwoStep();
}

/// Signs in to the RxPOS cloud. [login] is an email or a username (usernames are per pharmacy, so they need [pharmacy]
/// unless this computer already has one). Throws [RxposRefused] when RxPOS says no, and [CloudOffline] when it cannot be
/// reached. The password is sent once and never kept.
Future<RxposLogin> rxposLogin(CloudTransport transport,
    {required String url, required String login, required String password, String pharmacy = '', String? otp}) async {
  if (!safeAddress(url)) throw RxposRefused('The cloud address must start with https://');
  final base = RxposAccount(url: url.trim());
  final reply = await transport.send('POST', base.endpoint('/api/login'),
      headers: {'content-type': 'application/json'},
      body: utf8.encode(jsonEncode({
        'email': login.trim().toLowerCase(),
        'password': password,
        if (pharmacy.trim().isNotEmpty) 'tenant': pharmacy.trim().toLowerCase(),
        'otp': ?otp,
      })));
  final j = reply.json;
  if (j['twoFactor'] == true && j['error'] == null) return const RxposTwoStep();
  if (!reply.ok) {
    final why = (j['error'] as String?) ?? 'The cloud refused the sign-in (${reply.status})';
    throw RxposRefused(why, needPharmacy: RegExp('more than one pharmacy', caseSensitive: false).hasMatch(why));
  }
  if (j['owner'] is Map) {
    throw RxposRefused('That is the system owner\'s account. Open ${rxposLiveAddress.replaceFirst('https://', '')} in a web '
        'browser to manage pharmacies, and sign in here with a pharmacy account.');
  }
  if (j['choose'] is List) {
    final list = [
      for (final c in (j['choose'] as List).whereType<Map<String, Object?>>())
        if (c['code'] != '__owner__') (code: '${c['code']}', name: '${c['name']}', role: '${c['role'] ?? ''}'),
    ];
    if (list.isEmpty) {
      throw RxposRefused('That is the system owner\'s account. Sign in here with a pharmacy account.');
    }
    return RxposChoose(list);
  }
  final token = j['token'];
  final user = j['user'];
  if (token is! String || token.isEmpty || user is! Map) throw RxposRefused('The cloud did not give a sign-in pass');
  return RxposSignedIn(
    token: token,
    tenant: '${j['tenant'] ?? ''}',
    slug: '${j['slug'] ?? j['tenant'] ?? ''}',
    pharmacy: '${j['pharmacy'] ?? ''}',
    userId: '${user['id']}',
    name: '${user['name'] ?? ''}',
    email: '${user['email'] ?? ''}',
    role: '${user['role'] ?? ''}',
  );
}

/// An RxPOS role as RxPos Pro holds it: the base role the database knows, the named role over it, and the most a new
/// person may take off a sale. An RxPOS administrator can do everything, so here they are an owner. Every other role,
/// RxPOS's own or one the pharmacy made, becomes a role here with the same name and the rights its RxPOS switches give
/// (see [rxposRoleRights]), so what someone may do is the same in both apps.
({String role, String? custom, int maxDiscount}) proRoleFor(AppDatabase db, String rxposRole) {
  if (rxposRole == 'admin' || rxposRole == 'owner') return (role: 'owner', custom: null, maxDiscount: 100);
  final role = rxposRoleOf(db, rxposRole);
  if (role == null) return (role: 'cashier', custom: null, maxDiscount: 0);
  final rights = rxposRoleRights(role.permissions);
  final base = rights.contains('settings') || rights.contains('money') || rights.contains('sales_edit')
      ? 'admin'
      : rights.contains('prescriptions') || rights.contains('stock_edit') || rights.contains('refund')
          ? 'pharmacist'
          : 'cashier';
  // Manager and Dispenser are roles here already, the same as RxPOS's; the others get a role of their own, so the four
  // roles the database knows keep their rights for people made here.
  final code = rxposRole == 'manager' || rxposRole == 'dispenser' ? rxposRole : 'rx-$rxposRole';
  final extras = [for (final r in extraRoles(db)) if (r.code != code) r];
  final mine = ExtraRole(code, role.name, base);
  if (!extraRoles(db).any((r) => r.code == code && r.name == mine.name && r.base == base)) {
    db.setSetting('roles.extra', [for (final r in extras) r.toJson(), mine.toJson()]);
  }
  final codes = [for (final p in Permission.values) if (rights.contains(p.code)) p.code, '+split'];
  final had = db.setting('roles.$code');
  if (had is! List || had.join(',') != codes.join(',')) db.setSetting('roles.$code', codes);
  // RxPOS: no limit unless the role sets one.
  return (role: base, custom: code, maxDiscount: role.maxDiscount ?? 100);
}

/// An RxPOS role: the pharmacy's own record of it as RxPOS keeps it, or RxPOS's built-in one.
({String name, Set<String> permissions, int? maxDiscount})? rxposRoleOf(AppDatabase db, String id) {
  final kept = db.select("SELECT rec FROM rxpos_record WHERE t = 'roles' AND id = ? AND deleted = 0", [id]).firstOrNull;
  final builtIn = rxposBuiltInRoles[id];
  if (kept == null && builtIn == null) return null;
  final rec = kept == null ? const <String, Object?>{} : (jsonDecode(kept['rec']! as String) as Map).cast<String, Object?>();
  final perms = rec['permissions'] is List ? {for (final p in rec['permissions']! as List) '$p'} : builtIn!.$2;
  final max = rec['maxDiscount'];
  return (
    name: '${rec['name'] ?? builtIn?.$1 ?? id}'.trim().isEmpty ? id : '${rec['name'] ?? builtIn?.$1 ?? id}'.trim(),
    permissions: perms,
    maxDiscount: max is num ? max.round().clamp(0, 100) : null,
  );
}

/// RxPOS's built-in roles (RxPOS src/access.ts DEFAULT_ROLES), for a pharmacy that never changed them.
const rxposBuiltInRoles = <String, (String, Set<String>)>{
  'manager': ('Manager', {
    'pos.sell', 'pos.wholesale', 'pos.discount', 'pos.price_edit', 'sales.view', 'sales.refund', 'sales.edit', 'proformas', 'shifts',
    'shifts.expected', 'shifts.all', 'shifts.edit', 'prescriptions', 'customers', 'suppliers', 'reminders', 'vouchers', 'chat',
    'inventory.view', 'medicines.manage', 'prices.edit', 'costs.edit', 'stock.receive', 'purchases.edit', 'inventory.edit', 'stock.count',
    'stock.adjust', 'transfers', 'dashboard', 'dashboard.sales', 'approve', 'finance', 'payroll', 'reports', 'reports.lines', 'branches.view',
    'audit', 'day.close', 'users.manage',
  }),
  'pharmacist': ('Pharmacist', {
    'pos.sell', 'pos.wholesale', 'pos.discount', 'sales.view', 'sales.refund', 'proformas', 'shifts', 'shifts.edit', 'prescriptions',
    'customers', 'suppliers', 'reminders', 'chat', 'inventory.view', 'medicines.manage', 'prices.edit', 'stock.receive', 'stock.count',
    'transfers', 'reports', 'dashboard', 'dashboard.sales',
  }),
  'dispenser': ('Dispenser', {'pos.sell', 'shifts', 'prescriptions', 'customers', 'chat', 'inventory.view', 'stock.count', 'dashboard'}),
  'cashier': ('Cashier', {'pos.sell', 'shifts', 'customers', 'chat', 'reports.lines'}),
};

/// The rights here that RxPOS switches give. RxPOS's own switches with no match here (chat, reminders, the dashboard)
/// change nothing.
Set<String> rxposRoleRights(Set<String> rxpos) => {
      for (final e in _rightsFor.entries)
        if (e.value.any(rxpos.contains)) e.key,
    };

const _rightsFor = <String, List<String>>{
  'sell': ['pos.sell'],
  'wholesale': ['pos.wholesale'],
  'discount': ['pos.discount'],
  'price_edit': ['pos.price_edit'],
  'quotes': ['proformas'],
  'refund': ['sales.refund', 'sales.edit'],
  'approve': ['approve'],
  'sales_view': ['sales.view', 'reports.lines'],
  'sales_edit': ['sales.edit'],
  'customers': ['customers'],
  'prescriptions': ['prescriptions'],
  'stock_view': ['inventory.view'],
  'stock_edit': ['medicines.manage', 'inventory.edit'],
  'price_set': ['prices.edit'],
  'cost_view': ['costs.edit', 'stock.receive', 'reports'],
  'receive': ['stock.receive', 'transfers'],
  'count': ['stock.count', 'stock.adjust'],
  'stock_adjust': ['stock.adjust', 'inventory.edit'],
  'shifts': ['shifts'],
  'day_close': ['day.close'],
  'money': ['finance'],
  'payroll': ['payroll'],
  'reports': ['reports'],
  'audit': ['audit'],
  'vouchers': ['vouchers'],
  'settings': ['settings.manage', 'users.manage'],
};

/// A role changed in RxPOS: everyone who has it gets its rights here too.
void refreshRxposRole(AppDatabase db, String rxposRole) {
  final r = proRoleFor(db, rxposRole);
  db.execute('UPDATE app_user SET role = ?, custom_role = ? WHERE rxpos_role = ? AND (role IS NOT ? OR custom_role IS NOT ?)',
      [r.role, r.custom, rxposRole, r.role, r.custom]);
}

/// How much an RxPOS role may do, to choose whose sign-in pass the link keeps.
int _rank(String rxposRole) => switch (rxposRole) { 'admin' || 'owner' => 4, 'manager' => 3, 'pharmacist' => 2, _ => 1 };

/// Puts an RxPOS account on this computer, or brings it up to date. A person's discount limit set here is kept.
void applyRxposUser(AppDatabase db, String id, Map<String, Object?> rec, {int? at}) {
  final name = '${rec['name'] ?? ''}'.trim();
  if (id.isEmpty || name.isEmpty) return;
  final rxRole = '${rec['role'] ?? 'cashier'}';
  final r = proRoleFor(db, rxRole);
  final active = rec['disabled'] == true || rec['active'] == false ? 0 : 1;
  final email = '${rec['email'] ?? ''}'.trim().toLowerCase();
  final username = '${rec['username'] ?? ''}'.trim().toLowerCase();
  final when = at ?? DateTime.now().millisecondsSinceEpoch;
  if (db.select('SELECT 1 FROM app_user WHERE id = ?', [id]).isEmpty) {
    db.execute(
        'INSERT INTO app_user (id, name, role, custom_role, rxpos_role, max_discount_pct, active, email, username, phone, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, name, r.role, r.custom, rxRole, r.maxDiscount, active, email, username, '${rec['phone'] ?? ''}', when]);
  } else {
    db.execute(
        'UPDATE app_user SET name = ?, role = ?, custom_role = ?, rxpos_role = ?, active = ?, email = ?, '
        "username = CASE WHEN ? = '' THEN username ELSE ? END, updated_at = ? WHERE id = ?",
        [name, r.role, r.custom, rxRole, active, email, username, username, when, id]);
  }
}

/// True when this computer is linked to an RxPOS pharmacy, so people sign in with their RxPOS accounts.
bool rxposLinked(AppDatabase db) => RxposAccount.read(db).ready;

/// The people who signed in on this computer, newest first (the sign-in screen shows them to tap).
List<({String id, String name, String login, bool hasPin})> recentRxposPeople(AppDatabase db, {int limit = 8}) => [
      for (final r in db.select(
          'SELECT id, name, email, username, pin_hash FROM app_user WHERE active = 1 AND signed_in_at IS NOT NULL AND pass_hash IS NOT NULL '
          'ORDER BY signed_in_at DESC LIMIT ?',
          [limit]))
        (
          id: r['id']! as String,
          name: r['name']! as String,
          login: (r['email'] as String?)?.isNotEmpty == true ? r['email']! as String : (r['username'] as String? ?? ''),
          hasPin: r['pin_hash'] != null,
        ),
    ];

/// Keeps this computer's own check of the person's password, so they can sign in here without the internet.
void _rememberPassword(AppDatabase db, String userId, String password, DateTime now) {
  final salt = newSalt();
  db.execute('UPDATE app_user SET pass_hash = ?, pass_salt = ?, signed_in_at = ?, pin_failures = 0, locked_until = NULL WHERE id = ?',
      [hashPin(password, salt), salt, now.millisecondsSinceEpoch, userId]);
}

/// Wrong passwords without the internet: five in a row lock the account here for five minutes.
const offlineTries = 5;

/// Signs in without the internet, with the password this person last used to sign in online here.
/// Returns their id. Throws [RxposRefused] in words.
String rxposSignInOffline(AppDatabase db, String login, String password, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final who = login.trim().toLowerCase();
  final rows = db.select(
      "SELECT id, name, pass_hash, pass_salt, pin_failures, locked_until FROM app_user WHERE active = 1 AND (email = ? OR (username <> '' AND username = ?))",
      [who, who]);
  if (rows.isEmpty) {
    throw RxposRefused('No internet connection. The first sign-in on this computer needs the internet, to check your account online.');
  }
  final r = rows.first;
  if (r['pass_hash'] == null) {
    throw RxposRefused('No internet connection. You have not signed in on this computer before, so it needs the internet once.');
  }
  final until = r['locked_until'] as int?;
  if (until != null && until > t.millisecondsSinceEpoch) {
    final mins = ((until - t.millisecondsSinceEpoch) / 60000).ceil();
    throw RxposRefused('Too many wrong passwords. Try again in $mins minute${mins == 1 ? '' : 's'}.');
  }
  final id = r['id']! as String;
  if (!samePin(hashPin(password, r['pass_salt']! as String), r['pass_hash']! as String)) {
    final n = ((r['pin_failures'] as int?) ?? 0) + 1;
    final lock = n >= offlineTries;
    db.execute('UPDATE app_user SET pin_failures = ?, locked_until = ? WHERE id = ?',
        [lock ? 0 : n, lock ? t.add(const Duration(minutes: 5)).millisecondsSinceEpoch : null, id]);
    throw RxposRefused(lock
        ? 'Too many wrong passwords. Sign-in is locked on this computer for 5 minutes.'
        : 'Wrong email or password (${offlineTries - n} ${offlineTries - n == 1 ? 'try' : 'tries'} left).');
  }
  db.transaction(() {
    db.execute('UPDATE app_user SET pin_failures = 0, locked_until = NULL, signed_in_at = ? WHERE id = ?', [t.millisecondsSinceEpoch, id]);
    audit(db, userId: id, action: 'sign_in', summary: '${r['name']} signed in (without the internet)', now: t);
  });
  return id;
}

/// What this computer holds before an RxPOS sign-in.
enum RxposStart {
  empty, // a new computer: the sign-in downloads the pharmacy
  linked, // already this pharmacy's
  ownData, // a pharmacy set up in RxPos Pro before sign-in came from RxPOS: it goes up to the RxPOS pharmacy
  sample, // the sample pharmacy, which must never go to RxPOS
}

RxposStart rxposStartOf(AppDatabase db) {
  if (rxposLinked(db)) return RxposStart.linked;
  if (db.isEmpty) return RxposStart.empty;
  return db.setting('setup.state') == 'trying' ? RxposStart.sample : RxposStart.ownData;
}

/// Finishes an online sign-in on this computer: a new computer becomes the pharmacy's (and downloads it), a linked one
/// checks it is the same pharmacy, and the person's account is brought up to date with their password check for
/// signing in offline. The link keeps the sign-in pass of the person who may do most. Returns the person's id.
/// Throws [RxposRefused] when this computer belongs to another pharmacy, or holds the sample pharmacy.
String rxposSignedIn(AppDatabase db, RxposSignedIn s, {required String url, required String login, required String password, DateTime? now}) {
  final t = now ?? DateTime.now();
  final start = rxposStartOf(db);
  if (start == RxposStart.sample) {
    throw RxposRefused('This computer holds the sample pharmacy. Clear it first, so none of it goes to ${s.pharmacy}.');
  }
  final home = db.setting('rxpos.home') as String?;
  final had = RxposAccount.read(db);
  if (home != null && home.isNotEmpty && home != s.tenant) {
    throw RxposRefused('This computer is ${had.name.isEmpty ? 'another pharmacy' : had.name}\'s. Sign in with an account there.');
  }
  db.transaction(() {
    if (start == RxposStart.empty) {
      db.execute('INSERT INTO branch (id, name, pharmacy, till_code) VALUES (?, ?, ?, ?)',
          ['main', 'Main', s.pharmacy.isEmpty ? s.slug : s.pharmacy, _tillCode(db)]);
      db.setSetting('setup.state', 'live');
    }
    final keepOld = had.ready && db.setting('rxpos.token_bad') != true && _rank((db.setting('rxpos.role') as String?) ?? '') > _rank(s.role);
    if (!keepOld) {
      RxposAccount(url: url.trim(), pharmacy: s.slug, email: s.email.isEmpty ? login.trim().toLowerCase() : s.email, token: s.token,
              name: s.pharmacy, branch: had.ready ? had.branch : 'main')
          .save(db);
      db.setSetting('rxpos.role', s.role);
      db.setSetting('rxpos.token_bad', null);
    }
    db.setSetting('rxpos.home', s.tenant);
    final login0 = login.trim().toLowerCase();
    applyRxposUser(db, s.userId, {
      'name': s.name,
      'email': s.email,
      'role': s.role,
      if (!login0.contains('@')) 'username': login0,
    });
    _rememberPassword(db, s.userId, password, t);
    audit(db, userId: s.userId, action: 'sign_in', summary: '${s.name} signed in online', now: t);
  });
  return s.userId;
}

/// This computer's own prefix for document numbers: P and two letters from its RxPOS device id, so two computers of
/// one pharmacy never number a sale the same.
String _tillCode(AppDatabase db) {
  var id = (db.setting('rxpos.device') as String?) ?? '';
  if (id.isEmpty) {
    final r = Random.secure();
    id = 'rxpos-pro-${List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join()}';
    db.setSetting('rxpos.device', id); // the same id the link sends RxPOS
  }
  final tail = id.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  return tail.length >= 2 ? 'P${tail.substring(tail.length - 2).toUpperCase()}' : 'P1';
}
