// A small pharmacy as today's RxPOS backup file holds it, shared by the import test and the screen pictures.

/// A small pharmacy as RxPOS's backup file holds it. Every figure the import should give is worked out by hand in import_test.dart.
Map<String, Object?> backup({double taxRate = 0}) => {
      'settings': {'name': 'Mukono Family Pharmacy', 'phone': '0772 000111', 'address': 'Plot 4, Mukono', 'taxRate': taxRate,
        'receiptFooter': 'Get well soon'},
      'branches': [
        {'id': 'main', 'name': 'Main branch'},
        {'id': 'br2', 'name': 'Seeta'},
      ],
      'products': [
        // Sold by the tablet, the strip of 10 (own price) or the box of 100 (no price of its own: 100 x 50).
        {'id': 'p1', 'name': 'Paracetamol 500mg', 'generic': 'Paracetamol', 'form': 'Tablets', 'unit': 'Tablet', 'cost': 30,
          'price': 50, 'wholesale': 40, 'reorder': 200, 'barcode': '6200001', 'category': 'Pain', 'shelf': 'A1',
          'taxCategory': 'exempt',
          'packs': [{'name': 'Strip', 'size': 10, 'price': 450, 'wholesale': 400}, {'name': 'Box', 'size': 100}], 'sellAs': 'Strip'},
        // Only by the strip of 21.
        {'id': 'p2', 'name': 'Amoxicillin 500mg', 'form': 'Capsules', 'unit': 'Capsule', 'cost': 120, 'price': 200, 'rx': true,
          'loose': false, 'packs': [{'name': 'Strip', 'size': 21, 'price': 4000}], 'taxCategory': 'standard'},
        {'id': 'p3', 'name': 'ORS Sachet', 'form': 'Sachets', 'unit': 'Sachet', 'cost': 300, 'price': 500, 'barcode': '6200001'},
        {'id': 'p4', 'name': 'Morphine 10mg', 'form': 'Injection', 'unit': 'Ampoule', 'cost': 2000, 'price': 5000,
          'controlled': true},
        {'id': 'p5', 'name': '', 'price': 10},
      ],
      'batches': [
        {'id': 'b1', 'productId': 'p1', 'batch': 'PA-1', 'expiry': '2027-06-30', 'cost': 28},
        {'id': 'b2', 'productId': 'p1', 'batch': 'PA-2', 'expiry': '2028-01-31T00:00:00.000Z', 'cost': 32},
        {'id': 'b3', 'productId': 'p2', 'batch': 'AM-9', 'expiry': '2027-03-31', 'cost': 115},
        {'id': 'b4', 'productId': 'p4', 'batch': 'MO-1', 'expiry': '2027-01-31', 'cost': 2000},
        {'id': 'b5', 'productId': 'p1', 'batch': 'PA-S', 'expiry': '2027-09-30', 'cost': 30},
      ],
      'movements': [
        {'productId': 'p1', 'batchId': 'b1', 'qty': 500, 'date': '2026-10-01T08:00:00.000Z'},
        {'productId': 'p1', 'batchId': 'b1', 'qty': -120, 'date': '2026-10-05T08:00:00.000Z'},
        {'productId': 'p1', 'batchId': 'b2', 'qty': 300, 'date': '2026-11-01T08:00:00.000Z'},
        {'productId': 'p2', 'batchId': 'b3', 'qty': 84, 'date': '2026-11-01T08:00:00.000Z'},
        {'productId': 'p2', 'batchId': 'b3', 'qty': -21, 'date': '2026-11-03T08:00:00.000Z'},
        {'productId': 'p3', 'qty': 40, 'date': '2026-09-01T08:00:00.000Z'}, // no batch: loose stock
        {'productId': 'p4', 'batchId': 'b4', 'qty': 5, 'date': '2026-09-01T08:00:00.000Z'},
        {'productId': 'p4', 'batchId': 'b4', 'qty': -7, 'date': '2026-09-02T08:00:00.000Z'}, // below zero
        {'productId': 'p1', 'batchId': 'b5', 'qty': 60, 'branchId': 'br2', 'date': '2026-11-01T08:00:00.000Z'}, // other branch
        {'productId': 'p1', 'batchId': 'b1', 'qty': -80, 'date': '2026-11-05T08:00:00.000Z', 'deleted': true},
      ],
      'customers': [
        {'id': 'walk-in', 'name': 'Walk-in Customer'},
        {'id': 'c1', 'name': 'Nansubuga Ruth', 'phone': '0701 222333', 'creditLimit': 100000, 'allergies': 'Penicillin',
          'insurance': 'Jubilee', 'insuranceNo': 'J-77'},
        {'id': 'c2', 'name': 'Kampala Clinic', 'creditLimit': 0},
        {'id': 'c3', 'name': 'Opio Peter'},
      ],
      'suppliers': [
        {'id': 's1', 'name': 'Quality Chemicals', 'phone': '0414 000', 'tin': '1000123', 'contact': 'Grace'},
        {'id': 's2', 'name': 'quality chemicals', 'phone': '0414 111'},
        {'id': 's3', 'name': 'Abacus Pharma'},
      ],
      'users': [
        {'id': 'u1', 'name': 'Sarah', 'role': 'pharmacist'},
        {'id': 'u2', 'name': 'Moses', 'role': 'manager'},
        {'id': 'u3', 'name': 'Owner', 'role': 'admin'}, // already on this till: kept as it is
        {'id': 'u4', 'name': 'Left', 'role': 'cashier', 'disabled': true},
      ],
      'sales': [
        // c1: 30,000 on credit, 5,000 paid, so owes 25,000; then pays 10,000 below. Owes 15,000.
        {'id': 'x1', 'number': 'R-0001', 'date': '2026-11-02T09:15:00.000Z', 'customerId': 'c1', 'customerName': 'Nansubuga Ruth',
          'cashier': 'Sarah', 'total': 30000, 'paid': 5000, 'payment': 'credit', 'status': 'completed',
          'items': [
            {'id': 'p1', 'name': 'Paracetamol 500mg', 'price': 45, 'qty': 20, 'pack': {'name': 'Strip', 'size': 10, 'count': 2, 'price': 450}},
            {'id': 'p2', 'name': 'Amoxicillin 500mg', 'price': 200, 'qty': 145.5},
          ]},
        // c2: insurer pays 6,000 of 10,000, client paid 1,000: owes 3,000.
        {'id': 'x2', 'number': 'R-0002', 'date': '2026-11-03T10:00:00.000Z', 'customerId': 'c2', 'customerName': 'Kampala Clinic',
          'total': 10000, 'paid': 1000, 'status': 'completed', 'insurance': {'insurerId': 'i1', 'share': 6000}, 'items': []},
        // Refunded: owes nothing.
        {'id': 'x3', 'number': 'R-0003', 'date': '2026-11-04T10:00:00.000Z', 'customerId': 'c3', 'total': 8000, 'paid': 0,
          'status': 'refunded', 'items': []},
        // Walk-in with something unpaid: left out with a warning.
        {'id': 'x4', 'number': 'R-0004', 'date': '2026-11-04T11:00:00.000Z', 'customerId': 'walk-in', 'total': 2000, 'paid': 1500,
          'status': 'completed', 'payments': [{'method': 'cash', 'amount': 1500}], 'items': []},
        // Another branch: not in this till's archive.
        {'id': 'x5', 'number': 'S-0001', 'date': '2026-11-04T11:00:00.000Z', 'branchId': 'br2', 'total': 500, 'items': []},
      ],
      'payments': [
        {'kind': 'customer', 'partyId': 'c1', 'amount': 10000, 'date': '2026-11-10T09:00:00.000Z'},
        {'kind': 'supplier', 'partyId': 's1', 'amount': 200000, 'date': '2026-11-10T09:00:00.000Z'},
        {'kind': 'customer', 'partyId': 'gone', 'amount': 700, 'date': '2026-11-10T09:00:00.000Z'},
      ],
      // s1: owed 500,000 - 100,000 = 400,000; 50,000 back on credit; 200,000 paid: owes 150,000. s2: paid in full.
      'purchases': [
        {'id': 'g1', 'supplierId': 's1', 'total': 500000, 'paid': 100000, 'date': '2026-10-01T08:00:00.000Z'},
        {'id': 'g2', 'supplierId': 's2', 'total': 80000, 'date': '2026-10-02T08:00:00.000Z'},
        {'id': 'g3', 'supplierId': 's3', 'total': 60000, 'paid': 0, 'date': '2026-10-03T08:00:00.000Z'},
      ],
      'supplierReturns': [
        {'supplierId': 's1', 'settle': 'credit', 'total': 50000, 'date': '2026-10-15T08:00:00.000Z'},
        {'supplierId': 's3', 'settle': 'cash', 'total': 9000, 'date': '2026-10-15T08:00:00.000Z'},
      ],
    };
