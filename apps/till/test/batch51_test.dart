// Batch 51 (docs/HANDOFF.md): the rest of what the pharmacy's other tills keep in the cloud comes into RxPos Pro's own
// pages, as the RxPOS apps write it (lib/sync/rxpos_more.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/calendar.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/missed.dart';
import 'package:rxpos_pro/data/notes.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/storage_log.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 15, 9);
  String iso(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
  bool put(String t, String id, Map<String, Object?> rec, {int at = 0, bool deleted = false}) =>
      applyRxposChange(db, {'t': t, 'id': id, 'at': iso(at), 'rec': deleted ? null : {'id': id, ...rec}, if (deleted) 'deleted': true});

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
  });
  tearDown(() => db.close());

  test('storage readings: this branch only, checked against this till\'s safe range, struck out when deleted there', () {
    expect(put('tempLogs', 't1', {'at': iso(0), 'place': 'Fridge', 'temp': 11.5, 'humidity': 40, 'note': 'door left open', 'by': 'Amina', 'branchId': 'main'}),
        isTrue);
    expect(put('tempLogs', 't2', {'at': iso(1), 'place': 'Room', 'temp': 24, 'by': 'Amina', 'branchId': 'kampala-road'}), isFalse,
        reason: 'another branch keeps its own readings');
    expect(put('tempLogs', 't3', {'at': iso(2), 'place': 'Attic', 'temp': 24}), isFalse, reason: 'not a place this till knows');
    final day = '2026-12-15';
    final r = StorageLog(db).list(from: day, to: day).single;
    expect(r.place, 'fridge');
    expect(r.tempTenths, 115);
    expect(r.inRange, isFalse);
    expect(r.note, 'At another till by Amina: door left open');
    expect(put('tempLogs', 't1', {}, at: 5, deleted: true), isTrue);
    expect(StorageLog(db).list(from: day, to: day).single.struckWhy, 'Deleted at another till');
  });

  test('calendar events: added, changed and deleted at another till; an older copy changes nothing', () {
    expect(put('events', 'e1', {'title': ' Stock count ', 'date': '2026-12-20', 'time': '08:00', 'endTime': '10:00', 'repeat': 'monthly',
      'notes': 'Whole shop', 'updatedAt': iso(0)}), isTrue);
    var e = TeamCalendar(db).events().singleWhere((e) => e.id == 'e1');
    expect((e.title, e.day, e.start, e.end, e.repeat), ('Stock count', '2026-12-20', '08:00', '10:00', 'monthly'));
    expect(put('events', 'e1', {'title': 'Stock count (all day)', 'date': '2026-12-21', 'time': '', 'updatedAt': iso(10)}), isTrue);
    e = TeamCalendar(db).events().singleWhere((e) => e.id == 'e1');
    expect((e.title, e.day, e.start, e.end), ('Stock count (all day)', '2026-12-21', null, null));
    expect(put('events', 'e1', {'title': 'Older copy', 'date': '2026-12-22', 'updatedAt': iso(5)}), isFalse);
    expect(put('events', 'e1', {}, at: 20, deleted: true), isTrue);
    expect(TeamCalendar(db).events().where((e) => e.id == 'e1'), isEmpty);
  });

  test('customers turned away: a medicine on the list, or one not stocked here', () {
    final pid = db.select('SELECT id, name FROM product LIMIT 1').first;
    expect(put('missedSales', 'm1', {'productId': pid['id'], 'name': '', 'qty': 2, 'date': iso(0), 'branchId': 'main', 'reason': 'out'}), isTrue);
    expect(put('missedSales', 'm2', {'productId': null, 'name': 'Ivermectin drops', 'qty': 1, 'date': iso(1)}), isTrue);
    expect(put('missedSales', 'm2', {'productId': null, 'name': 'Ivermectin drops', 'qty': 1, 'date': iso(1)}), isFalse, reason: 'kept once');
    final asked = MissedSales(db).asked(from: '2026-12-01', to: '2026-12-31');
    expect(asked.map((a) => a.name), containsAll([pid['name'], 'Ivermectin drops']));
    expect(asked.firstWhere((a) => a.name == 'Ivermectin drops').productId, isNull);
  });

  test('notes and SOP pages, with their blocks; a page under one not here yet stands at the top', () {
    expect(put('notes', 'n1', {'title': 'Opening checklist', 'icon': '🌅', 'parentId': 'missing', 'updatedAt': iso(0), 'blocks': [
      {'id': 'b1', 'type': 'todo', 'text': 'Switch on the till', 'checked': true},
      {'id': 'b2', 'type': 'embed', 'text': 'odd block'},
      'not a block',
    ]}), isTrue);
    final p = NotePages(db).byId('n1')!;
    expect(p.title, 'Opening checklist');
    expect(p.parentId, isNull);
    expect(p.icon, 'page');
    expect([for (final b in p.blocks) (b.type, b.text, b.checked)], [('todo', 'Switch on the till', true), ('text', 'odd block', false)]);
    expect(put('notes', 'n1', {}, at: 5, deleted: true), isTrue);
    expect(NotePages(db).byId('n1'), isNull);
  });

  test('the audit log keeps what was done at another till, once', () {
    expect(put('audit', 'a1', {'date': iso(0), 'user': 'Amina', 'action': 'Price changed', 'details': 'Panadol 500 to 600', 'branchId': 'main'}), isTrue);
    expect(put('audit', 'a1', {'date': iso(0), 'user': 'Amina', 'action': 'Price changed'}), isFalse);
    final row = db.select("SELECT summary, user_id FROM audit_log WHERE id = 'a1'").single;
    expect(row['summary'], 'Price changed: Panadol 500 to 600 (at another till by Amina)');
    expect(row['user_id'], isNull);
  });

  test('insurers and their schemes: a scheme left off the record is archived; deleted there is archived here', () {
    expect(put('insurers', 'ins-x', {'name': 'Cloud Health', 'phone': '0700', 'schemes': [
      {'id': 'sc-1', 'name': 'Gold', 'copayPct': 10, 'copayFixed': 2000, 'limit': 500000},
      {'id': 'sc-2', 'name': 'Silver', 'copayPct': 20},
    ]}), isTrue);
    final sc = db.select('SELECT name, copay_bp, copay_fixed, cover_limit, archived FROM insurer_scheme WHERE insurer_id = ? ORDER BY name', ['ins-x']);
    expect(sc.map((r) => [r['name'], r['copay_bp'], r['copay_fixed'], r['cover_limit'], r['archived']]).toList(), [
      ['Gold', 1000, 2000, 500000, 0],
      ['Silver', 2000, 0, 0, 0],
    ]);
    expect(put('insurers', 'ins-x', {'name': 'Cloud Health', 'schemes': [{'id': 'sc-1', 'name': 'Gold', 'copayPct': 15}]}, at: 3), isTrue);
    expect(db.select("SELECT archived FROM insurer_scheme WHERE id = 'sc-2'").single['archived'], 1);
    expect(put('insurers', 'ins-x', {}, at: 4, deleted: true), isTrue);
    expect(db.select("SELECT archived FROM insurer WHERE id = 'ins-x'").single['archived'], 1);
  });

  test('formulations and branches', () {
    expect(put('formulations', 'form-1', {'name': 'Pessary'}), isTrue);
    expect(put('formulations', 'form-2', {'name': 'pessary'}), isFalse, reason: 'already listed');
    expect((db.setting('stock.formulations')! as Map).containsKey('Pessary'), isTrue);
    expect(put('branches', 'br-2', {'name': 'Kampala Road', 'code': 'KR'}), isTrue);
    expect(put('branches', 'main', {'name': 'This one'}), isFalse, reason: "this till's own branch");
    expect(db.select("SELECT name, till_code, active FROM other_branch WHERE id = 'br-2'").single.values, ['Kampala Road', 'KR', 1]);
    expect(put('branches', 'br-2', {}, at: 2, deleted: true), isTrue);
    expect(db.select("SELECT active FROM other_branch WHERE id = 'br-2'").single['active'], 0);
  });

  test('purchase orders from another till of this branch: forward only, deleted there is deleted here', () {
    const supplier = 'sup-test';
    db.execute("INSERT INTO supplier (id, name, updated_at) VALUES (?, 'Test Supplies', 0)", [supplier]);
    final products = db.select('SELECT id FROM product LIMIT 2').map((r) => r['id']! as String).toList();
    final items = [
      {'productId': products[0], 'name': 'A', 'qty': 10, 'cost': 500},
      {'productId': products[1], 'name': 'B', 'qty': 3},
    ];
    expect(put('purchaseOrders', 'po-x', {'number': 'PO-77', 'status': 'Requested', 'branchId': 'main', 'supplierId': supplier, 'createdBy': 'Amina', 'items': items}),
        isTrue);
    expect(put('purchaseOrders', 'po-y', {'number': 'PO-78', 'status': 'Draft', 'branchId': 'br-2', 'supplierId': supplier, 'items': items}), isFalse,
        reason: 'another branch orders for itself');
    var po = db.select("SELECT status, note FROM purchase_order WHERE id = 'po-x'").single;
    expect(po['status'], 'requested');
    expect(po['note'], 'Made at another till by Amina');
    expect(db.select("SELECT qty, unit_cost FROM purchase_order_line WHERE order_id = 'po-x' ORDER BY line_no").map((r) => [r['qty'], r['unit_cost']]).toList(),
        [[10, 500], [3, null]]);
    expect(put('purchaseOrders', 'po-x', {'number': 'PO-77', 'status': 'Received', 'branchId': 'main', 'supplierId': supplier, 'items': items}, at: 2), isTrue);
    po = db.select("SELECT status, note FROM purchase_order WHERE id = 'po-x'").single;
    expect(po['status'], 'sent');
    expect(po['note'], contains('received there'));
    expect(put('purchaseOrders', 'po-x', {'number': 'PO-77', 'status': 'Draft', 'branchId': 'main', 'supplierId': supplier, 'items': items}, at: 3), isTrue);
    expect(db.select("SELECT status FROM purchase_order WHERE id = 'po-x'").single['status'], 'sent', reason: 'never moves back');
    expect(put('purchaseOrders', 'po-x', {}, at: 4, deleted: true), isTrue);
    expect(db.select("SELECT status FROM purchase_order WHERE id = 'po-x'").single['status'], 'deleted');
  });

  test('staff and attendance', () {
    expect(put('employees', 'emp-1', {'name': 'Grace', 'jobTitle': 'Pharmacist', 'basicSalary': 900000, 'paymentMethod': 'Mobile Money', 'startDate': '2026-01-05'}),
        isTrue);
    final m = db.select("SELECT job, basic, paid_by, started, active FROM staff_member WHERE id = 'emp-1'").single;
    expect(m.values, ['Pharmacist', 900000, 'mobile_money', '2026-01-05', 1]);
    expect(put('attendance', 'emp-1-2026-12-14', {'employeeId': 'emp-1', 'date': '2026-12-14', 'status': 'present', 'overtimeHours': 2}), isTrue);
    expect(put('attendance', 'x', {'employeeId': 'nobody', 'date': '2026-12-14', 'status': 'present'}), isFalse);
    expect(db.select("SELECT status, overtime_hours FROM attendance WHERE staff_id = 'emp-1'").single.values, ['present', 2.0]);
    expect(put('employees', 'emp-1', {}, at: 2, deleted: true), isTrue);
    expect(db.select("SELECT active FROM staff_member WHERE id = 'emp-1'").single['active'], 0);
  });
}
