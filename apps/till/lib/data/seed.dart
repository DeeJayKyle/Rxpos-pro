import '../core/clock.dart';
import 'database.dart';
import 'people.dart';
import 'sales.dart';

/// Sample data for a new install, so the till can be tried before the pharmacy enters its own.
/// Fictional pharmacy, people and stock.
class SampleData {
  static const pharmacy = 'Sample Pharmacy';
  static const branch = 'Kampala Road branch';
  static const tillCode = 'W1';

  // name, generic, form, pack, unit, retail, wholesale, vat bp, favourite, batches: [months to expiry, qty]
  static const _products = <(String, String, String, String, String, int, int?, int, int?, List<(int, int)>)>[
    ('Paracetamol 500 mg', 'paracetamol', 'Tablets', 'strip of 10', 'strip', 1000, 800, 0, 1, [(14, 60), (26, 200)]),
    ('ORS sachet', 'oral rehydration salts', 'Powder', 'one sachet', 'sachet', 500, 400, 0, 2, [(18, 150)]),
    ('Cetirizine 10 mg', 'cetirizine', 'Tablets', 'strip of 10', 'strip', 2000, 1600, 0, 3, [(20, 48)]),
    ('Amoxicillin 500 mg', 'amoxicillin', 'Capsules', 'strip of 10', 'strip', 3000, 2500, 0, 4, [(3, 24), (15, 100)]),
    ('Amoxicillin 250 mg/5 ml', 'amoxicillin', 'Suspension', '100 ml bottle', 'bottle', 6500, 5500, 0, null, [(1, 36)]),
    ('Amoxiclav 625 mg', 'amoxicillin clavulanate', 'Tablets', 'pack of 14', 'pack', 18000, 15500, 0, null, [(8, 84)]),
    ('Amoxil 500 mg', 'amoxicillin', 'Capsules', 'strip of 10', 'strip', 5000, 4300, 0, null, []),
    ('Ibuprofen 400 mg', 'ibuprofen', 'Tablets', 'strip of 10', 'strip', 1500, 1200, 0, 5, [(22, 90)]),
    ('Artemether/Lumefantrine 20/120 mg', 'artemether lumefantrine', 'Tablets', 'pack of 24', 'pack', 8000, 6500, 0, 6, [(10, 40)]),
    ('Metronidazole 400 mg', 'metronidazole', 'Tablets', 'strip of 10', 'strip', 1200, 1000, 0, null, [(16, 70)]),
    ('Ciprofloxacin 500 mg', 'ciprofloxacin', 'Tablets', 'strip of 10', 'strip', 3500, 2900, 0, null, [(19, 55)]),
    ('Omeprazole 20 mg', 'omeprazole', 'Capsules', 'strip of 10', 'strip', 2500, 2000, 0, null, [(12, 64)]),
    ('Metformin 500 mg', 'metformin', 'Tablets', 'strip of 10', 'strip', 1500, 1200, 0, null, [(24, 120)]),
    ('Amlodipine 5 mg', 'amlodipine', 'Tablets', 'strip of 10', 'strip', 2000, 1600, 0, null, [(21, 80)]),
    ('Losartan 50 mg', 'losartan', 'Tablets', 'strip of 10', 'strip', 3000, 2500, 0, null, [(17, 45)]),
    ('Salbutamol inhaler 100 mcg', 'salbutamol', 'Inhaler', '200 doses', 'inhaler', 12000, 10000, 0, null, [(13, 18)]),
    ('Cotrimoxazole 960 mg', 'sulfamethoxazole trimethoprim', 'Tablets', 'strip of 10', 'strip', 1500, 1200, 0, null, [(15, 75)]),
    ('Doxycycline 100 mg', 'doxycycline', 'Capsules', 'strip of 10', 'strip', 2000, 1600, 0, null, [(11, 50)]),
    ('Zinc 20 mg', 'zinc sulphate', 'Dispersible tablets', 'strip of 10', 'strip', 1000, 800, 0, null, [(23, 60)]),
    ('Folic acid 5 mg', 'folic acid', 'Tablets', 'strip of 10', 'strip', 500, 400, 0, null, [(30, 100)]),
    ('Ferrous sulphate 200 mg', 'ferrous sulphate', 'Tablets', 'strip of 10', 'strip', 800, 650, 0, null, [(25, 80)]),
    ('Albendazole 400 mg', 'albendazole', 'Tablets', 'one tablet', 'tablet', 1000, 800, 0, null, [(27, 90)]),
    ('Fluconazole 150 mg', 'fluconazole', 'Capsules', 'one capsule', 'capsule', 2000, 1600, 0, null, [(20, 40)]),
    ('Diclofenac gel 30 g', 'diclofenac', 'Gel', '30 g tube', 'tube', 7000, 6000, 1800, null, [(18, 22)]),
    ('Clotrimazole cream 20 g', 'clotrimazole', 'Cream', '20 g tube', 'tube', 4000, 3300, 1800, null, [(28, 30)]),
    ('Vitamin C 500 mg', 'ascorbic acid', 'Chewable tablets', 'strip of 10', 'strip', 1500, 1200, 1800, null, [(14, 70)]),
    ('Hand sanitiser 500 ml', 'ethanol', 'Gel', '500 ml bottle', 'bottle', 9000, 7500, 1800, null, [(36, 25)]),
    ('Surgical gloves', '', 'Box', 'box of 100', 'box', 25000, 21000, 1800, null, [(48, 12)]),
    ('Syringe 5 ml', '', 'Syringe', 'one syringe', 'piece', 500, 350, 0, null, [(60, 400)]),
    ('Cough syrup 100 ml', 'dextromethorphan', 'Syrup', '100 ml bottle', 'bottle', 6000, 5000, 0, null, [(9, 30)]),
    ('Prednisolone 5 mg', 'prednisolone', 'Tablets', 'strip of 10', 'strip', 1000, 800, 0, null, [(-1, 15), (16, 40)]),
    ('Hydrochlorothiazide 25 mg', 'hydrochlorothiazide', 'Tablets', 'strip of 10', 'strip', 1200, 1000, 0, null, [(22, 60)]),
  ];

  // category, shelf, prescription only, medicines
  static const _groups = <(String, String, bool, List<String>)>[
    ('Pain and fever', 'A1', false, ['Paracetamol 500 mg', 'Ibuprofen 400 mg', 'Diclofenac gel 30 g']),
    ('Antibiotics', 'B1', true, ['Amoxicillin 500 mg', 'Amoxicillin 250 mg/5 ml', 'Amoxiclav 625 mg', 'Amoxil 500 mg', 'Metronidazole 400 mg',
      'Ciprofloxacin 500 mg', 'Cotrimoxazole 960 mg', 'Doxycycline 100 mg']),
    ('Antimalarials', 'B2', false, ['Artemether/Lumefantrine 20/120 mg']),
    ('Chronic care', 'C1', true, ['Metformin 500 mg', 'Amlodipine 5 mg', 'Losartan 50 mg', 'Hydrochlorothiazide 25 mg', 'Prednisolone 5 mg',
      'Salbutamol inhaler 100 mcg']),
    ('Stomach and gut', 'A2', false, ['Omeprazole 20 mg', 'ORS sachet', 'Zinc 20 mg', 'Albendazole 400 mg']),
    ('Allergy, cough and cold', 'A3', false, ['Cetirizine 10 mg', 'Cough syrup 100 ml']),
    ('Vitamins and supplements', 'D1', false, ['Folic acid 5 mg', 'Ferrous sulphate 200 mg', 'Vitamin C 500 mg']),
    ('Skin and antifungals', 'D2', false, ['Fluconazole 150 mg', 'Clotrimazole cream 20 g']),
    ('Sundries', 'E1', false, ['Hand sanitiser 500 ml', 'Surgical gloves', 'Syringe 5 ml']),
  ];

  /// Other names clients ask for, so the till finds the medicine either way.
  static const _aliases = {
    'Paracetamol 500 mg': 'Panadol; Acetaminophen',
    'ORS sachet': 'Oral rehydration salts',
    'Artemether/Lumefantrine 20/120 mg': 'Coartem; ALu',
    'Cotrimoxazole 960 mg': 'Septrin; Bactrim',
    'Salbutamol inhaler 100 mcg': 'Ventolin',
    'Metronidazole 400 mg': 'Flagyl',
  };

  static const _barcodes = <String, String>{
    'Paracetamol 500 mg': '6001234500011',
    'ORS sachet': '6001234500028',
    'Amoxicillin 500 mg': '6001234500035',
  };

  static void install(AppDatabase db, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);
    final cashier = newId();
    final owner = newId();
    db.transaction(() {
      final branchId = newId();
      db.execute('INSERT INTO branch (id, name, pharmacy, till_code) VALUES (?, ?, ?, ?)', [branchId, branch, pharmacy, tillCode]);
      db.execute('INSERT INTO app_user (id, name, role, max_discount_pct) VALUES (?, ?, ?, ?)', [cashier, 'Amina', 'cashier', 10]);
      db.execute('INSERT INTO app_user (id, name, role, max_discount_pct) VALUES (?, ?, ?, ?)', [owner, 'Owner', 'owner', 100]);
      for (final c in ['Nakato Grace', 'Okello James', 'City Clinic']) {
        db.execute('INSERT INTO customer (id, name, updated_at) VALUES (?, ?, ?)', [newId(), c, at]);
      }
      final docId = newId();
      var created = 0;
      for (final p in _products) {
        final pid = newId();
        db.execute(
          'INSERT INTO product (id, name, generic, form, pack, unit, barcode, retail_price, wholesale_price, vat_rate_bp, '
          'reorder_level, favourite_rank, cost, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [pid, p.$1, p.$2, p.$3, p.$4, p.$5, _barcodes[p.$1], p.$6, p.$7, p.$8, 10, p.$9, (p.$6 * 0.7).round(), at],
        );
        if (_aliases[p.$1] case final a?) db.execute('UPDATE product SET aliases = ? WHERE id = ?', [a, pid]);
        db.execute('UPDATE product SET tax_category = ? WHERE id = ?', [p.$8 > 0 ? 'standard' : 'exempt', pid]);
        for (final (months, qty) in p.$10) {
          final bid = newId();
          final e = DateTime(t.year, t.month + months, 1);
          db.execute(
            'INSERT INTO batch (id, product_id, batch_no, expiry, cost, created_at) VALUES (?, ?, ?, ?, ?, ?)',
            [bid, pid, 'S${(++created).toString().padLeft(4, '0')}', dayOf(e), (p.$6 * 0.7).round(), at + created],
          );
          db.execute(
            'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, user_id, note) '
            "VALUES (?, ?, ?, ?, ?, ?, 'receive', 'opening_stock', ?, ?, 'Sample opening stock')",
            [newId(), at, day, bid, pid, qty, docId, owner],
          );
        }
      }
      // Categories, shelves and prescription-only flags, as a real pharmacy would have them.
      for (final (category, shelf, rx, names) in _groups) {
        for (final n in names) {
          db.execute('UPDATE product SET category = ?, shelf = ?, rx_only = ? WHERE name = ?', [category, shelf, rx ? 1 : 0, n]);
        }
      }
      db.setSetting('sample_data', true);
    });
    final people = People(db);
    people.setPin(cashier, samplePins['Amina']!, byUserId: owner, now: t);
    people.setPin(owner, samplePins['Owner']!, byUserId: owner, now: t);
    // Sample data stays on this PC: nothing of it is sent to the cloud.
    db.execute('DELETE FROM change_record');
  }

  /// [count] made-up medicines for speed tests (the plan's 13,000-medicine target).
  static void bulk(AppDatabase db, int count) {
    const stems = ['amoxi', 'cefu', 'parace', 'ibu', 'metro', 'cipro', 'losa', 'amlo', 'predni', 'fluco', 'doxy', 'azithro'];
    final at = DateTime.now().millisecondsSinceEpoch;
    db.transaction(() {
      final stmt = db.db.prepare(
          'INSERT INTO product (id, name, generic, form, pack, unit, retail_price, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
      for (var i = 0; i < count; i++) {
        final s = stems[i % stems.length];
        stmt.execute([newId(), '${s}test $i mg', '${s}generic', 'Tablets', 'strip of 10', 'strip', 1000 + i % 50 * 100, at]);
      }
      stmt.close();
    });
  }

  static Session firstSession(AppDatabase db, {String role = 'cashier'}) {
    final u = db.select('SELECT id FROM app_user WHERE role = ? AND active = 1 LIMIT 1', [role]);
    final id = u.isNotEmpty ? u.first['id']! as String : db.select('SELECT id FROM app_user LIMIT 1').first['id']! as String;
    return Session.forUser(db, id);
  }

  /// The sample PINs, shown on the sign-in screen while the sample data is in use.
  static const samplePins = {'Amina': '1357', 'Owner': '2468'};
}
