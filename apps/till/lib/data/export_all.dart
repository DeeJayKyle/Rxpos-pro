import 'database.dart';
import 'money.dart' show csvCell;

/// Every list the pharmacy keeps, each as a spreadsheet: file name → CSV text. PINs, keys and pictures are left out.
Map<String, String> allLists(AppDatabase db) {
  String csv(String sql) {
    final rows = db.select(sql);
    final out = StringBuffer()..writeln(rows.columnNames.map(csvCell).join(','));
    for (final r in rows) {
      out.writeln([for (final c in rows.columnNames) _cell(c, r[c])].map(csvCell).join(','));
    }
    return out.toString();
  }

  return {
    'Medicines.csv': '''
      SELECT p.name, p.generic, p.form, p.pack, p.unit, p.barcode, p.retail_price, p.wholesale_price, p.cost, p.vat_rate_bp, p.reorder_level,
        p.shelf, p.category, p.rx_only, p.controlled, p.active, (SELECT COALESCE(SUM(qty), 0) FROM batch WHERE product_id = p.id) AS stock
      FROM product p ORDER BY p.name COLLATE NOCASE''',
    'Batches.csv': '''
      SELECT p.name AS medicine, b.batch_no, b.expiry, b.cost, b.qty FROM batch b JOIN product p ON p.id = b.product_id
      ORDER BY p.name COLLATE NOCASE, b.expiry''',
    'Customers.csv': '''
      SELECT c.name, c.kind, c.phone, c.email, c.address, c.birth_date, c.credit_limit, c.insurance_no, i.name AS usual_insurer,
        c.allergies, c.note, c.active FROM customer c LEFT JOIN insurer i ON i.id = c.insurer_id ORDER BY c.name COLLATE NOCASE''',
    'Suppliers.csv': 'SELECT name, contact, phone, email, address, tin, active FROM supplier ORDER BY name COLLATE NOCASE',
    'Insurers.csv': '''
      SELECT i.name AS insurer, s.name AS scheme, s.copay_bp, s.copay_fixed, s.cover_limit, i.phone, i.email, i.archived
      FROM insurer i LEFT JOIN insurer_scheme s ON s.insurer_id = i.id ORDER BY i.name COLLATE NOCASE, s.name COLLATE NOCASE''',
    'Sales.csv': '''
      SELECT s.number, s.day, s.at, u.name AS served_by, c.name AS customer, s.price_list, s.subtotal, s.discount, s.vat, s.total,
        EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id) AS voided
      FROM sale s JOIN app_user u ON u.id = s.user_id LEFT JOIN customer c ON c.id = s.customer_id ORDER BY s.at''',
    'Sale lines.csv': '''
      SELECT s.number AS sale, l.line_no, l.name, l.unit, l.qty, l.unit_price, l.discount, l.vat_rate_bp, l.vat, l.total
      FROM sale_line l JOIN sale s ON s.id = l.sale_id ORDER BY s.at, l.line_no''',
    'Payments.csv': '''
      SELECT s.number AS sale, s.day, p.method, p.amount, p.tendered, p.reference FROM payment p JOIN sale s ON s.id = p.sale_id
      ORDER BY s.at''',
    'Returns.csv': '''
      SELECT r.number, s.number AS sale, r.day, r.at, u.name AS by_whom, r.reason, r.note, r.amount, r.vat
      FROM sale_return r JOIN sale s ON s.id = r.sale_id JOIN app_user u ON u.id = r.user_id ORDER BY r.at''',
    'Deliveries.csv': '''
      SELECT pu.number, sp.name AS supplier, pu.invoice_no, pu.invoice_date, pu.day, pu.total, pu.paid, pu.paid_with
      FROM purchase pu JOIN supplier sp ON sp.id = pu.supplier_id ORDER BY pu.at''',
    'Delivery lines.csv': '''
      SELECT pu.number AS delivery, p.name AS medicine, l.* FROM purchase_line l JOIN purchase pu ON pu.id = l.purchase_id
      JOIN product p ON p.id = l.product_id ORDER BY pu.at''',
    'Stock movements.csv': '''
      SELECT m.day, m.at, p.name AS medicine, b.batch_no, m.kind, m.qty, m.doc_type, u.name AS by_whom, m.note
      FROM stock_movement m JOIN product p ON p.id = m.product_id JOIN batch b ON b.id = m.batch_id JOIN app_user u ON u.id = m.user_id
      ORDER BY m.at, m.rowid''',
    'Expenses.csv': 'SELECT e.* FROM expense e ORDER BY e.at',
    'Customer payments.csv': '''
      SELECT cp.number, c.name AS customer, cp.day, cp.amount, cp.method, cp.reference FROM customer_payment cp
      JOIN customer c ON c.id = cp.customer_id ORDER BY cp.at''',
    'Supplier payments.csv': '''
      SELECT sp.number, s.name AS supplier, sp.day, sp.amount, sp.method, sp.reference FROM supplier_payment sp
      JOIN supplier s ON s.id = sp.supplier_id ORDER BY sp.at''',
    'Prescriptions.csv': '''
      SELECT s.number AS sale, x.patient, x.patient_id, x.prescriber, x.prescriber_reg, x.rx_no, x.facility, x.issued_on, x.diagnosis,
        x.refills_allowed, x.refill_days, f.rx_no AS refill_of, x.note FROM prescription x JOIN sale s ON s.id = x.sale_id
      LEFT JOIN prescription f ON f.id = x.refill_of ORDER BY x.at''',
    'Shifts.csv': '''
      SELECT s.till_code, u.name AS cashier, s.day, s.opened_at, s.closed_at, s.opening_float, s.expected_cash, s.counted_cash,
        (SELECT r.counted FROM shift_recount r WHERE r.shift_id = s.id ORDER BY r.at DESC LIMIT 1) AS recounted, s.note
      FROM shift s JOIN app_user u ON u.id = s.user_id ORDER BY s.opened_at''',
    'Staff.csv': 'SELECT name, role, custom_role, max_discount_pct, active FROM app_user ORDER BY name COLLATE NOCASE',
    'Audit log.csv': '''
      SELECT a.day, a.at, u.name AS who, a.action, a.summary FROM audit_log a LEFT JOIN app_user u ON u.id = a.user_id ORDER BY a.at''',
  }.map((name, sql) => MapEntry(name, csv(sql)));
}

/// Times kept as milliseconds are written as "2026-12-14 09:30:00" so a spreadsheet reads them.
Object? _cell(String column, Object? v) {
  if (v is int && (column == 'at' || column.endsWith('_at')) && v > 1000000000000) {
    return DateTime.fromMillisecondsSinceEpoch(v).toIso8601String().substring(0, 19).replaceFirst('T', ' ');
  }
  return v ?? '';
}
