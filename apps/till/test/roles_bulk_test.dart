import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/audit.dart';
import 'package:rxpos_pro/data/catalog.dart' show packsOf, Pack;
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/people.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/ui/nav.dart';
import 'package:rxpos_pro/ui/widgets/key_sheet.dart';

/// Roles, split rights, changing many medicines at once and the Alt keys, from the gaps plan, batch 30.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 14, 9);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  test('Manager and Dispenser are roles of their own, stored on a base role the database knows', () {
    final people = People(db);
    expect(allRoles(db), containsAll(['manager', 'dispenser']));
    final id = people.save(name: 'Grace', role: 'manager', maxDiscountPct: 10, active: true, byUserId: owner.userId, now: now);
    final row = db.select('SELECT role, custom_role FROM app_user WHERE id = ?', [id]).first;
    expect(row['role'], 'admin');
    expect(row['custom_role'], 'manager');
    expect(people.byId(id)!.role, 'manager');
    final grace = Session.forUser(db, id);
    expect(grace.roleLabel, 'Manager');
    expect(grace.can('day_close'), isTrue);
    expect(grace.can('settings'), isFalse, reason: 'a manager does not change settings or users');
    expect(grace.can('payroll'), isFalse);

    final dId = people.save(name: 'Tom', role: 'dispenser', maxDiscountPct: 0, active: true, byUserId: owner.userId, now: now);
    final tom = Session.forUser(db, dId);
    expect(tom.can('prescriptions'), isTrue);
    expect(tom.can('price_set'), isFalse);
    expect(tom.can('cost_view'), isFalse);
    // Back to a built-in role: the custom one is cleared.
    people.save(id: dId, name: 'Tom', role: 'cashier', maxDiscountPct: 0, active: true, byUserId: owner.userId, now: now);
    expect(db.select('SELECT custom_role FROM app_user WHERE id = ?', [dId]).first['custom_role'], isNull);
    expect(() => people.save(name: 'X', role: 'nobody', maxDiscountPct: 0, active: true, byUserId: owner.userId), throwsArgumentError);
  });

  test('a copied role starts with the same rights, changes on its own, and goes only when nobody holds it', () {
    final people = People(db);
    final code = people.copyRole('cashier', 'Senior cashier', byUserId: owner.userId, now: now);
    expect(code, 'senior-cashier');
    expect(roleLabel(code), 'Senior cashier');
    expect(permissionsOf(db, code), permissionsOf(db, 'cashier'));
    people.setPermissions(code, {...permissionsOf(db, code), 'refund'}, byUserId: owner.userId, now: now);
    expect(permissionsOf(db, code), contains('refund'));
    expect(permissionsOf(db, 'cashier'), isNot(contains('refund')), reason: 'the copy changes alone');
    expect(() => people.copyRole('cashier', 'senior cashier', byUserId: owner.userId), throwsArgumentError, reason: 'same name');
    expect(() => people.copyRole('cashier', 'ab', byUserId: owner.userId), throwsArgumentError);

    final id = people.save(name: 'Ruth', role: code, maxDiscountPct: 5, active: true, byUserId: owner.userId, now: now);
    expect(db.select('SELECT role FROM app_user WHERE id = ?', [id]).first['role'], 'cashier');
    expect(Session.forUser(db, id).can('refund'), isTrue);
    expect(() => people.removeRole(code, byUserId: owner.userId), throwsArgumentError, reason: 'Ruth still holds it');
    expect(() => people.removeRole('cashier', byUserId: owner.userId), throwsArgumentError, reason: 'built-in roles stay');
    people.save(id: id, name: 'Ruth', role: 'cashier', maxDiscountPct: 5, active: true, byUserId: owner.userId, now: now);
    people.removeRole(code, byUserId: owner.userId, now: now);
    expect(allRoles(db), isNot(contains(code)));
    expect(auditEntries(db, query: 'Senior cashier').map((e) => e.action), containsAll(['roles', 'user']));
    expect(auditEntries(db, query: 'the role Senior cashier').length, 2, reason: 'made and removed');
  });

  test('rights split from older ones: a role saved before keeps them, a role saved after does not', () {
    // As a pharmacy that ticked rights before the split would have them.
    db.setSetting('roles.pharmacist', ['sell', 'stock_view', 'stock_edit']);
    expect(permissionsOf(db, 'pharmacist'), containsAll(['price_set', 'cost_view', 'stock_adjust']));
    People(db).setPermissions('pharmacist', {'sell', 'stock_view', 'stock_edit'}, byUserId: owner.userId, now: now);
    expect(permissionsOf(db, 'pharmacist'), {'sell', 'stock_view', 'stock_edit'}, reason: 'saved after the split: only what is ticked');
  });

  test('without the right to set prices, a medicine is changed but its price is not; without stock corrections, no adjusting', () {
    final meds = Medicines(db);
    final p = meds.list().firstWhere((r) => r.retailPrice > 0 && r.stock > 0);
    People(db).setPermissions('cashier', {...permissionsOf(db, 'cashier'), 'stock_edit'}, byUserId: owner.userId, now: now);
    final c = Session.forUser(db, cashier.userId);
    final same = ProductInput.from(p).withAliases(p.aliases);
    expect(() => meds.save(c, same, now: now), returnsNormally, reason: 'nothing about the price changed');
    final dearer = ProductInput(
      id: p.id, name: p.name, generic: p.generic, form: p.form, pack: p.pack, unit: p.unit, barcode: p.barcode,
      retailPrice: p.retailPrice + 100, wholesalePrice: p.wholesalePrice, vatRateBp: p.vatRateBp, reorderLevel: p.reorderLevel,
      shelf: p.shelf, category: p.category, rxOnly: p.rxOnly, controlled: p.controlled, active: p.active,
      loose: p.loose, sellAs: p.sellAs, aliases: p.aliases, refillDays: p.refillDays, cost: p.cost,
      packs: packsOf(db, [p.id])[p.id] ?? const [],
    );
    expect(() => meds.save(c, dearer, now: now), throwsA(isA<StockRefused>()));
    expect(meds.byId(p.id)!.retailPrice, p.retailPrice);
    final b = meds.batches(p.id).first;
    expect(() => StockControl(db).adjust(c, reason: 'Damaged', lines: [AdjustLine(b.id, -1)], now: now), throwsA(isA<StockRefused>()));
    expect(() => meds.bulkChange(c, [p.id], pricePct: 10, now: now), throwsA(isA<StockRefused>()));
  });

  test('many medicines change at once: prices by a percent, rounded, with packs; category, reorder level and VAT', () {
    final meds = Medicines(db);
    final rows = meds.list().where((r) => r.retailPrice > 0).take(5).toList();
    final before = {for (final r in rows) r.id: r};
    final packsBefore = packsOf(db, before.keys);
    final n = meds.bulkChange(owner, before.keys, pricePct: 10, roundTo: 100, category: 'Pain', reorderLevel: 12, vatRateBp: 1800, now: now);
    expect(n, 5);
    for (final r in rows) {
      final a = meds.byId(r.id)!;
      expect(a.retailPrice, ((r.retailPrice * 1.1) / 100).round() * 100);
      expect(a.category, 'Pain');
      expect(a.reorderLevel, 12);
      expect(a.vatRateBp, 1800);
      if (a.wholesalePrice != null) expect(a.wholesalePrice! <= a.retailPrice, isTrue);
      for (final k in packsOf(db, [r.id])[r.id] ?? const <Pack>[]) {
        final old = packsBefore[r.id]!.firstWhere((o) => o.size == k.size);
        if (old.retailPrice != null) expect(k.retailPrice, ((old.retailPrice! * 1.1) / 100).round() * 100);
      }
    }
    expect(auditEntries(db, query: 'all at once').where((e) => e.action == 'price_change').length, 5);
    expect(auditEntries(db).where((e) => e.action == 'bulk_change').single.summary, contains('Changed 5 medicines'));
    // Doing the same again changes nothing but prices.
    expect(meds.bulkChange(owner, before.keys, category: 'Pain', now: now), 0);
    expect(() => meds.bulkChange(owner, before.keys, now: now), throwsA(isA<StockRefused>()), reason: 'nothing chosen');
    expect(() => meds.bulkChange(owner, before.keys, pricePct: 900, now: now), throwsA(isA<StockRefused>()));
    expect(() => meds.bulkChange(owner, const [], category: 'x', now: now), throwsA(isA<StockRefused>()));
  });

  test('Alt keys open only pages the person may see', () {
    expect(altPage(owner, LogicalKeyboardKey.keyD), 'reports.dashboard');
    expect(altPage(owner, LogicalKeyboardKey.keyC), 'sales.customers');
    expect(altPage(owner, LogicalKeyboardKey.keyH), 'sales.history');
    expect(altPage(cashier, LogicalKeyboardKey.keyD), isNull, reason: 'a cashier sees no reports');
    expect(altPage(owner, LogicalKeyboardKey.keyQ), isNull);
    final v = visibleSections(owner);
    expect(altPage(owner, LogicalKeyboardKey.digit1), v.first.pages.first.id);
    expect(altPage(owner, LogicalKeyboardKey.digit2), v[1].pages.first.id);
    expect(altPage(cashier, LogicalKeyboardKey.digit9), visibleSections(cashier).length >= 9 ? isNotNull : isNull);
  });
}
