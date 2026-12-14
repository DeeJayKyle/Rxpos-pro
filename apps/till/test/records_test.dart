import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/core/clock.dart';
import 'package:rxpos_pro/data/audit.dart';
import 'package:rxpos_pro/data/backoffice.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/export_all.dart';
import 'package:rxpos_pro/data/insurers.dart';
import 'package:rxpos_pro/data/sales.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/stock.dart';

/// Records, settings and keys, from the gaps plan, batch 30.
void main() {
  late AppDatabase db;
  late Session owner;
  late Session cashier;
  final now = DateTime(2026, 12, 14, 9);
  final today = dayOf(now);

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
    owner = SampleData.firstSession(db, role: 'owner');
    cashier = SampleData.firstSession(db);
  });
  tearDown(() => db.close());

  test('every list saves as its own spreadsheet, without PINs', () {
    final files = allLists(db);
    expect(files.keys, containsAll(['Medicines.csv', 'Customers.csv', 'Sales.csv', 'Stock movements.csv', 'Staff.csv', 'Audit log.csv']));
    expect(files['Medicines.csv']!.split('\n').length, greaterThan(20));
    expect(files['Staff.csv']!.split('\n').first, 'name,role,custom_role,max_discount_pct,active');
    expect(files.values.map((f) => f.split('\n').first).any((h) => h.contains('pin')), isFalse, reason: 'no PIN column anywhere');
  });

  test('clients keep email, address, birth date, kind and usual insurer; suppliers a contact and TIN', () {
    final customers = Customers(db);
    final insurerId = Insurers(db).save(owner, name: 'Jubilee', schemes: const [SchemeInput(name: 'Staff', copayBp: 1000)], now: now);
    final insurer = {'id': insurerId, 'name': 'Jubilee'};
    final id = customers.save(owner, name: 'Kampala Day Clinic', phone: '0772123456', email: 'desk@clinic.ug', address: 'Plot 4 Kira Road',
        kind: 'facility', insurerId: insurer['id']! as String, birthDate: '2015-03-01', now: now);
    final c = customers.list(query: 'Kampala Day').single;
    expect((c.id, c.email, c.address, c.kind, c.kindLabel, c.birthDate, c.insurer), (id, 'desk@clinic.ug', 'Plot 4 Kira Road', 'facility',
        'Clinic or hospital', '2015-03-01', insurer['name']));
    expect(c.bought, 0);
    expect(() => customers.save(owner, name: 'X Y', email: 'not an email', now: now), throwsA(isA<BackOfficeRefused>()));
    expect(() => customers.save(owner, name: 'X Y', birthDate: '2030-01-01', now: now), throwsA(isA<BackOfficeRefused>()));

    final buying = Purchasing(db);
    final sid = buying.saveSupplier(owner, name: 'Quality Chemicals', contact: 'Sarah', tin: '1000 123 456', now: now);
    final s = buying.suppliers(query: 'Quality Chemicals').single;
    expect((s.id, s.contact, s.tin), (sid, 'Sarah', '1000123456'));
    expect(() => buying.saveSupplier(owner, name: 'Bad Tin Ltd', tin: '12', now: now), throwsA(isA<StockRefused>()));
    expect(s.bought, 0, reason: 'nothing delivered by them yet');
  });

  test('a closed shift count is put right with a reason; the shift itself never changes', () {
    final shifts = Shifts(db);
    final open = shifts.start(cashier, float: 50000, now: now);
    final closed = shifts.close(cashier, shiftId: open.id, counted: 40000, now: now.add(const Duration(hours: 2)));
    expect(closed.difference, -10000);
    expect(() => shifts.recount(cashier, shiftId: open.id, counted: 50000, reason: 'Found it', now: now), throwsA(isA<ShiftRefused>()),
        reason: 'a cashier may not');
    expect(() => shifts.recount(owner, shiftId: open.id, counted: 50000, reason: 'x', now: now), throwsA(isA<ShiftRefused>()));
    shifts.recount(owner, shiftId: open.id, counted: 50000, reason: 'A 10,000 note was in the safe', now: now.add(const Duration(hours: 3)));
    expect(shifts.byId(open.id)!.counted, 50000);
    expect(shifts.byId(open.id)!.difference, 0);
    expect(db.select('SELECT counted_cash FROM shift WHERE id = ?', [open.id]).first['counted_cash'], 40000, reason: 'kept as it was');
    expect(shifts.recounts(open.id).single.$2, 'A 10,000 note was in the safe');
    expect(auditEntries(db).first.action, 'shift_recount');
    expect(auditEntries(db).first.risky, isTrue);
    expect(() => db.execute('DELETE FROM shift_recount'), throwsA(anything));
  });

  test('the audit log covers a stretch of days and saves as a spreadsheet', () {
    final all = auditEntries(db, from: '2020-01-01', to: today);
    expect(all, isNotEmpty);
    expect(auditEntries(db, from: '2030-01-01', to: '2030-01-02'), isEmpty);
    final csv = auditCsv(all);
    expect(csv.split('\n').first, 'When,Who,Kind,Action,Risky,What happened');
    expect(csv.split('\n').length, all.length + 2);
  });
}
