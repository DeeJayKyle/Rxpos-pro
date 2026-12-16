// Batch 63 (docs/HANDOFF.md): everything the cloud holds shows here as the other tills show it: the standard medicines
// laid under the pharmacy's own, and the proformas made at other tills on the Proformas page, read-only.

import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/data/database.dart';
import 'package:rxpos_pro/data/quotes.dart';
import 'package:rxpos_pro/data/seed.dart';
import 'package:rxpos_pro/data/shifts.dart';
import 'package:rxpos_pro/data/standard_catalogue.dart';
import 'package:rxpos_pro/data/stock.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  late AppDatabase db;
  late StandardCatalogue list;
  setUpAll(() async => list = await StandardCatalogue.load());
  final now = DateTime(2026, 12, 15, 9);
  String iso(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
  void pull(String id, Map<String, Object?> rec, {int at = 0, bool deleted = false}) {
    final c = {'t': 'proformas', 'id': id, 'at': iso(at), if (deleted) 'deleted': true else 'rec': {'id': id, 'updatedAt': iso(at), ...rec}};
    keepRxposRecord(db, c);
    applyRxposChange(db, c);
  }

  Map<String, Object?> proforma(String number, {String status = 'Open', String? saleNumber, String customer = 'Kato John', int minute = 0}) => {
        'number': number, 'date': iso(minute), 'type': 'retail', 'status': status, 'saleNumber': ?saleNumber,
        'customerId': 'cust-1', 'customerName': customer, 'createdBy': 'Grace', 'subtotal': 23000, 'discount': 0, 'tax': 0,
        'total': 23000,
        'items': [
          {'id': 'p-1', 'name': 'Panadol 500mg', 'price': 500, 'cost': 300, 'qty': 6},
          {'id': 'p-2', 'name': 'Amoxicillin 500mg', 'price': 20000, 'cost': 12000, 'qty': 1},
        ],
      };

  setUp(() {
    db = AppDatabase.memory();
    SampleData.install(db, now: now);
  });
  tearDown(() => db.close());

  test("another till's open proforma is listed, read-only, with its lines", () {
    pull('pf-1', proforma('PF-0007'));
    final q = Quotes(db).list().firstWhere((q) => q.id == 'pf-1');
    expect(q.elsewhere, isTrue);
    expect(q.number, 'PF-0007');
    expect(q.customer, 'Kato John');
    expect(q.total, 23000);
    expect(q.items, 2);
    expect(q.status, 'open');
    expect(q.userName, 'Grace');
    expect(q.expiredOn('2028-01-01'), isFalse, reason: 'rxpos.com keeps no validity date');
    expect(q.lines, [('Panadol 500mg', 6, 500), ('Amoxicillin 500mg', 1, 20000)]);
  });

  test('a converted one shows the sale it became; a deleted one goes; a walk-in has no client', () {
    pull('pf-1', proforma('PF-0007', status: 'Converted', saleNumber: 'S-0102'));
    pull('pf-2', proforma('PF-0008', customer: 'Walk-in Customer', minute: 5));
    var list = Quotes(db).list();
    final sold = list.firstWhere((q) => q.id == 'pf-1');
    expect(sold.status, 'sold');
    expect(sold.saleNumber, 'S-0102');
    expect(list.firstWhere((q) => q.id == 'pf-2').customer, isNull);
    pull('pf-2', const {}, at: 9, deleted: true);
    list = Quotes(db).list();
    expect(list.any((q) => q.id == 'pf-2'), isFalse);
  });

  test('search finds them by number or client, and they sit among the local ones by date', () {
    pull('pf-1', proforma('PF-0007'));
    expect(Quotes(db).list(query: 'pf-0007').map((q) => q.id), contains('pf-1'));
    expect(Quotes(db).list(query: 'kato').map((q) => q.id), contains('pf-1'));
    expect(Quotes(db).list(query: 'nobody-here').any((q) => q.elsewhere), isFalse);
    final all = Quotes(db).list();
    for (var i = 1; i < all.length; i++) {
      expect(!all[i].at.isAfter(all[i - 1].at), isTrue, reason: 'newest first');
    }
  });

  test("another till's closed shifts are listed with this till's, read-only; open ones are not", () {
    void keep(String id, Map<String, Object?> rec) =>
        keepRxposRecord(db, {'t': 'shifts', 'id': id, 'at': iso(30), 'rec': {'id': id, 'updatedAt': iso(30), ...rec}});
    keep('sh-1', {'userId': 'u-9', 'user': 'Grace', 'branchId': 'main', 'openedAt': iso(-300), 'float': 50000,
      'closedAt': iso(-10), 'counted': 248000, 'expected': 250000, 'variance': -2000, 'note': 'short'});
    keep('sh-2', {'userId': 'u-9', 'user': 'Grace', 'branchId': 'main', 'openedAt': iso(0), 'float': 20000});
    final other = Shifts(db).otherTills();
    expect(other.map((s) => s.id), ['sh-1']);
    final s = other.single;
    expect([s.userName, s.float, s.expected, s.counted, s.difference, s.elsewhere, s.open], ['Grace', 50000, 250000, 248000, -2000, true, false]);
    expect(Shifts(db).recent().any((x) => x.id == 'sh-1'), isFalse, reason: 'this till\'s own list is as before');
  });

  group('the standard medicines', () {
    int count(String where) => db.select('SELECT COUNT(*) AS n FROM product WHERE $where').single['n']! as int;
    void keep(String t, String id, Map<String, Object?> rec, {bool deleted = false}) => keepRxposRecord(db,
        {'t': t, 'id': id, 'at': iso(0), if (deleted) 'deleted': true else 'rec': {'id': id, 'updatedAt': iso(0), ...rec}});

    test('every one is laid under the pharmacy\'s own, out of stock, at the list\'s prices, and none goes up', () {
      final own = count('1');
      final sentBefore = (db.select('SELECT COUNT(*) AS n FROM change_record').single['n']! as int);
      final r = layStandardMedicines(db, list);
      expect(r.added, 9710);
      expect(count("id GLOB 'cat-[0-9]*'"), 9710);
      expect(count('1'), own + 9710);
      final e = list.byId('cat-25')!;
      final p = db.select("SELECT * FROM product WHERE id = 'cat-25'").single;
      expect([p['name'], p['retail_price'], p['wholesale_price'], p['cost'], p['updated_at'], p['active']],
          [e.name, e.price, e.wholesalePrice, e.cost, 0, 1]);
      expect(db.select("SELECT COALESCE(SUM(qty), 0) AS q FROM batch WHERE product_id = 'cat-25'").single['q'], 0);
      expect(db.select('SELECT COUNT(*) AS n FROM change_record').single['n'], sentBefore, reason: 'unchanged: never sent');
      expect(layStandardMedicines(db, list).added, 0, reason: 'laid once');
      final found = Medicines(db).list(query: e.name);
      expect(found.map((x) => x.id), contains('cat-25'), reason: 'Inventory and the till find it');
    });

    test('one the owner hid is not laid, and goes again when hidden later if nobody used it', () {
      keep('catalogHidden', 'cat-7', const {});
      layStandardMedicines(db, list);
      expect(count("id = 'cat-7'"), 0);
      expect(count("id = 'cat-8'"), 1);
      keep('catalogHidden', 'cat-8', const {});
      final r = layStandardMedicines(db, list);
      expect(r.removed, 1);
      expect(count("id = 'cat-8'"), 0);
      // Shown again: laid again.
      keep('catalogHidden', 'cat-8', const {}, deleted: true);
      layStandardMedicines(db, list);
      expect(count("id = 'cat-8'"), 1);
    });

    test('one someone changed or received stays, even when hidden; the list switched off takes the untouched ones away', () {
      layStandardMedicines(db, list);
      db.execute("UPDATE product SET retail_price = 999, updated_at = 5 WHERE id = 'cat-3'");
      keep('catalogHidden', 'cat-3', const {});
      keep('license', 'lic', const {'features': {'catalog': false}});
      final r = layStandardMedicines(db, list);
      expect(count("id = 'cat-3'"), 1, reason: 'changed here: it is the pharmacy\'s own now');
      expect(r.removed, 9709);
      expect(count("id GLOB 'cat-[0-9]*'"), 1);
      keep('license', 'lic', const {'features': {'catalog': true}});
      expect(layStandardMedicines(db, list).added, 9709, reason: 'all but cat-3, which stayed');
    });
    test('adding a laid one from the list takes it over: one medicine, sent once, with its id', () {
      layStandardMedicines(db, list);
      final e = list.byId('cat-40')!;
      final owner = SampleData.firstSession(db, role: 'owner');
      final id = Medicines(db).save(owner, ProductInput(name: e.name, form: e.form, retailPrice: e.price + 500, barcode: e.barcode,
          standardId: e.id), now: now);
      expect(id, 'cat-40');
      expect(count("name = '${e.name.replaceAll("'", "''")}'"), 1);
      final p = db.select("SELECT retail_price, updated_at FROM product WHERE id = 'cat-40'").single;
      expect(p['retail_price'], e.price + 500);
      expect(p['updated_at'], greaterThan(0));
      expect(db.select("SELECT 1 FROM change_record WHERE entity = 'product' AND entity_id = 'cat-40'"), isNotEmpty);
    });
  });
}
