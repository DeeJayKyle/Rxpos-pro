import '../core/clock.dart';
import '../core/directions.dart';
import '../state/cart.dart';
import 'audit.dart';
import 'catalog.dart';
import 'database.dart';
import 'docs.dart' show recordChange;
import 'sales.dart' show SaleRefused, Session, newId;

/// Where a prescription stands.
enum RxStatus {
  pending('Waiting'),
  dispensed('Dispensed'),
  completed('Completed'),
  cancelled('Cancelled');

  const RxStatus(this.label);
  final String label;
}

/// A line of a waiting prescription.
class RxItem {
  const RxItem({required this.productId, required this.qty, this.directions = '', this.name = ''});
  final String productId;
  final int qty; // single units
  final String directions;
  final String name;
}

/// One prescription as the Prescriptions page lists it: a waiting one, or one dispensed with its refills.
class RxCard {
  const RxCard({
    required this.id,
    required this.pending,
    required this.status,
    required this.patient,
    required this.patientId,
    required this.customerId,
    required this.prescriber,
    required this.prescriberReg,
    required this.rxNo,
    required this.facility,
    required this.issuedOn,
    required this.diagnosis,
    required this.refillsAllowed,
    required this.refillsUsed,
    required this.refillDays,
    required this.note,
    required this.at,
    required this.saleId,
    required this.saleNumber,
    required this.lastGiven,
    required this.items,
    required this.closedWhy,
  });
  final String id;
  final bool pending; // a waiting prescription (rx_pending), not one dispensed on a sale
  final RxStatus status;
  final String patient;
  final String patientId;
  final String? customerId;
  final String prescriber;
  final String prescriberReg;
  final String rxNo;
  final String facility;
  final String issuedOn;
  final String diagnosis;
  final int refillsAllowed;
  final int refillsUsed;
  final int? refillDays;
  final String note;
  final DateTime at;
  final String? saleId; // the sale it was first dispensed on
  final String saleNumber;
  final DateTime? lastGiven; // the last time it was dispensed or refilled
  final String items;
  final String closedWhy;

  int get refillsLeft => refillsAllowed - refillsUsed < 0 ? 0 : refillsAllowed - refillsUsed;

  /// The day the next refill is due: the last time it was given plus the refill interval, while refills are left.
  String? get nextDue {
    final d = refillDays;
    final last = lastGiven;
    if (status != RxStatus.dispensed || refillsLeft == 0 || d == null || last == null) return null;
    return dayOf(last.add(Duration(days: d)));
  }
}

/// Prescriptions as a pharmacist works with them: brought in and waiting, dispensed, refilled, closed.
class RxBook {
  RxBook(this.db);
  final AppDatabase db;

  void _may(Session s) {
    if (!s.can('prescriptions') && !s.can('sell')) throw SaleRefused('Your role may not handle prescriptions');
  }

  static String? check({required String patient, required String prescriber, required String issuedOn, required int refillsAllowed,
      int? refillDays, required String today}) {
    if (patient.trim().length < 2) return "Enter the patient's name";
    if (prescriber.trim().length < 2) return "Enter the prescriber's name";
    if (DateTime.tryParse(issuedOn) == null) return 'Enter the date on the prescription';
    if (issuedOn.compareTo(today) > 0) return 'The prescription date cannot be in the future';
    if (refillsAllowed < 0 || refillsAllowed > 12) return 'Refills allowed: 0 to 12';
    if (refillDays != null && (refillDays < 1 || refillDays > 365)) return 'Refills are every 1 to 365 days';
    return null;
  }

  /// Records a prescription brought in and not dispensed yet. Returns its id.
  String addPending(Session session,
      {required String patient,
      String patientId = '',
      String? customerId,
      required String prescriber,
      String prescriberReg = '',
      String rxNo = '',
      String facility = '',
      required String issuedOn,
      String diagnosis = '',
      int refillsAllowed = 0,
      int? refillDays,
      String note = '',
      required List<RxItem> items,
      DateTime? now}) {
    _may(session);
    final t = now ?? DateTime.now();
    final no = check(patient: patient, prescriber: prescriber, issuedOn: issuedOn, refillsAllowed: refillsAllowed, refillDays: refillDays,
        today: dayOf(t));
    if (no != null) throw SaleRefused(no);
    if (items.isEmpty) throw SaleRefused('Add the medicines on the prescription');
    if (items.any((i) => i.qty <= 0)) throw SaleRefused('Every medicine needs a quantity');
    return db.transaction(() {
      final id = newId();
      final at = t.millisecondsSinceEpoch;
      db.execute('''
        INSERT INTO rx_pending (id, patient, patient_id, customer_id, prescriber, prescriber_reg, rx_no, facility, issued_on, diagnosis,
          refills_allowed, refill_days, note, at, user_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''', [
        id, patient.trim(), patientId.trim(), customerId, prescriber.trim(), prescriberReg.trim(), rxNo.trim(), facility.trim(), issuedOn,
        diagnosis.trim(), refillsAllowed, refillDays, note.trim(), at, session.userId,
      ]);
      final lines = <Map<String, Object?>>[];
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        if (db.select('SELECT 1 FROM product WHERE id = ?', [it.productId]).isEmpty) throw SaleRefused('A medicine is no longer on the list');
        final lid = newId();
        db.execute('INSERT INTO rx_pending_line (id, pending_id, line_no, product_id, qty, directions) VALUES (?, ?, ?, ?, ?, ?)',
            [lid, id, i + 1, it.productId, it.qty, it.directions.trim()]);
        lines.add({'id': lid, 'lineNo': i + 1, 'productId': it.productId, 'qty': it.qty, 'directions': it.directions.trim()});
      }
      recordChange(db, t, session.tillCode, 'rx_pending', id, {
        'id': id, 'patient': patient.trim(), 'patientId': patientId.trim(), 'customerId': customerId, 'prescriber': prescriber.trim(),
        'prescriberReg': prescriberReg.trim(), 'rxNo': rxNo.trim(), 'facility': facility.trim(), 'issuedOn': issuedOn,
        'diagnosis': diagnosis.trim(), 'refillsAllowed': refillsAllowed, 'refillDays': refillDays, 'note': note.trim(), 'at': at,
        'userId': session.userId, 'lines': lines,
      });
      audit(db, userId: session.userId, action: 'rx_pending', entity: 'rx_pending', entityId: id, now: t,
          summary: 'Prescription for ${patient.trim()} from ${prescriber.trim()} waiting to be dispensed');
      return id;
    });
  }

  List<RxItem> items(String pendingId) => [
        for (final r in db.select('''
          SELECT l.product_id, l.qty, l.directions, p.name FROM rx_pending_line l JOIN product p ON p.id = l.product_id
          WHERE l.pending_id = ? ORDER BY l.line_no''', [pendingId]))
          RxItem(productId: r['product_id']! as String, qty: r['qty']! as int, directions: r['directions']! as String, name: r['name']! as String),
      ];

  /// Every prescription, newest first: waiting ones and those dispensed on a sale (refills are counted on the first).
  List<RxCard> list({String query = '', RxStatus? status, int limit = 300}) {
    final q = query.trim();
    final like = '%$q%';
    final out = <RxCard>[];
    for (final r in db.select('''
      SELECT x.*, (SELECT status FROM rx_status WHERE rx_id = x.id ORDER BY at DESC LIMIT 1) AS st,
        (SELECT reason FROM rx_status WHERE rx_id = x.id ORDER BY at DESC LIMIT 1) AS why,
        (SELECT s.number FROM rx_status r JOIN sale s ON s.id = r.sale_id WHERE r.rx_id = x.id AND r.status = 'dispensed') AS number,
        (SELECT r.sale_id FROM rx_status r WHERE r.rx_id = x.id AND r.status = 'dispensed') AS sale_id,
        (SELECT GROUP_CONCAT(p.name || ' x' || l.qty, ', ') FROM rx_pending_line l JOIN product p ON p.id = l.product_id
          WHERE l.pending_id = x.id) AS items
      FROM rx_pending x WHERE (? = '' OR x.patient LIKE ? OR x.prescriber LIKE ? OR x.rx_no LIKE ? OR x.diagnosis LIKE ?)
      ORDER BY x.at DESC LIMIT ?''', [q, like, like, like, like, limit])) {
      final st = switch (r['st']) { 'dispensed' => RxStatus.dispensed, 'cancelled' => RxStatus.cancelled, _ => RxStatus.pending };
      // Once dispensed, the prescription lives on its sale and is listed from there.
      if (st == RxStatus.dispensed) continue;
      out.add(RxCard(
        id: r['id']! as String, pending: true, status: st, patient: r['patient']! as String, patientId: r['patient_id']! as String,
        customerId: r['customer_id'] as String?, prescriber: r['prescriber']! as String, prescriberReg: r['prescriber_reg']! as String,
        rxNo: r['rx_no']! as String, facility: r['facility']! as String, issuedOn: r['issued_on']! as String,
        diagnosis: r['diagnosis']! as String, refillsAllowed: r['refills_allowed']! as int, refillsUsed: 0,
        refillDays: r['refill_days'] as int?, note: r['note']! as String, at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
        saleId: r['sale_id'] as String?, saleNumber: (r['number'] as String?) ?? '', lastGiven: null, items: (r['items'] as String?) ?? '',
        closedWhy: st == RxStatus.cancelled ? (r['why'] as String? ?? '') : '',
      ));
    }
    for (final r in db.select('''
      SELECT x.*, s.number, s.customer_id,
        (SELECT status FROM rx_status WHERE rx_id = x.id ORDER BY at DESC LIMIT 1) AS st,
        (SELECT reason FROM rx_status WHERE rx_id = x.id ORDER BY at DESC LIMIT 1) AS why,
        (SELECT COUNT(*) FROM prescription f WHERE f.refill_of = x.id) AS used,
        MAX(x.at, COALESCE((SELECT MAX(f.at) FROM prescription f WHERE f.refill_of = x.id), 0)) AS last_at,
        (SELECT GROUP_CONCAT(name || ' x' || qty || CASE WHEN pack_size > 1 THEN ' ' || unit ELSE '' END, ', ') FROM sale_line
          WHERE sale_id = s.id) AS items
      FROM prescription x JOIN sale s ON s.id = x.sale_id
      WHERE x.refill_of IS NULL AND (? = '' OR x.patient LIKE ? OR x.prescriber LIKE ? OR x.rx_no LIKE ? OR x.diagnosis LIKE ? OR s.number LIKE ?)
      ORDER BY x.at DESC LIMIT ?''', [q, like, like, like, like, like, limit])) {
      final allowed = r['refills_allowed']! as int;
      final used = r['used']! as int;
      final st = switch (r['st']) {
        'cancelled' => RxStatus.cancelled,
        'completed' => RxStatus.completed,
        _ => used >= allowed ? RxStatus.completed : RxStatus.dispensed,
      };
      out.add(RxCard(
        id: r['id']! as String, pending: false, status: st, patient: r['patient']! as String, patientId: r['patient_id']! as String,
        customerId: r['customer_id'] as String?, prescriber: r['prescriber']! as String, prescriberReg: r['prescriber_reg']! as String,
        rxNo: r['rx_no']! as String, facility: r['facility']! as String, issuedOn: r['issued_on']! as String,
        diagnosis: r['diagnosis']! as String, refillsAllowed: allowed, refillsUsed: used, refillDays: r['refill_days'] as int?,
        note: r['note']! as String, at: DateTime.fromMillisecondsSinceEpoch(r['at']! as int), saleId: r['sale_id']! as String,
        saleNumber: r['number']! as String, lastGiven: DateTime.fromMillisecondsSinceEpoch(r['last_at']! as int),
        items: (r['items'] as String?) ?? '', closedWhy: r['st'] == null ? '' : (r['why'] as String? ?? ''),
      ));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return [for (final c in out) if (status == null || c.status == status) c];
  }

  RxCard? card(String id) => list(limit: 100000).where((c) => c.id == id).firstOrNull;

  /// The sales a dispensed prescription was refilled on, oldest first.
  List<(String saleId, String number, DateTime at)> refills(String rxId) => [
        for (final r in db.select('''
          SELECT s.id, s.number, f.at FROM prescription f JOIN sale s ON s.id = f.sale_id WHERE f.refill_of = ? ORDER BY f.at''', [rxId]))
          (r['id']! as String, r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int)),
      ];

  CartRx _rxOf(RxCard c, {required bool refill}) => CartRx(
        pendingId: c.pending ? c.id : null,
        refillOf: refill ? c.id : null,
        patient: c.patient,
        patientId: c.patientId,
        prescriber: c.prescriber,
        prescriberReg: c.prescriberReg,
        rxNo: c.rxNo,
        facility: c.facility,
        issuedOn: c.issuedOn,
        diagnosis: c.diagnosis,
        refillsAllowed: refill ? 0 : c.refillsAllowed,
        refillDays: c.refillDays,
        note: c.note,
        label: refill ? 'Refill ${c.refillsUsed + 1} of ${c.refillsAllowed} for ${c.patient}' : 'Prescription for ${c.patient}',
      );

  Cart _base(RxCard c, CartRx rx) {
    final cid = c.customerId;
    final name = cid == null ? null : db.select('SELECT name FROM customer WHERE id = ?', [cid]).firstOrNull?['name'] as String?;
    return Cart(
      customer: cid == null || name == null ? null : Customer(cid, name),
      rx: rx,
      // The controlled-drug register is filled from the prescription; the till still shows it before payment.
      register: CartRegister(
          patient: c.patient, patientId: c.patientId, prescriber: c.prescriber, prescriberReg: c.prescriberReg, rxNo: c.rxNo,
          facility: c.facility, issuedOn: c.issuedOn),
    );
  }

  /// A cart with a waiting prescription's medicines, ready for the till.
  Cart dispenseCart(String pendingId, String today) {
    final c = card(pendingId);
    if (c == null || !c.pending) throw SaleRefused('That prescription is not waiting');
    if (c.status != RxStatus.pending) throw SaleRefused('That prescription was ${c.status.label.toLowerCase()} already');
    var cart = _base(c, _rxOf(c, refill: false));
    final catalog = Catalog(db);
    for (final it in items(pendingId)) {
      final p = catalog.byId(it.productId, today);
      if (p == null) continue;
      cart = cart.add(p, it.qty);
      if (it.directions.isNotEmpty) cart = cart.setDirections(cart.lastAdded ?? cart.lines.length - 1, Directions(note: it.directions));
    }
    return cart.copyWith(clearLast: true);
  }

  /// Why a dispensed prescription cannot be refilled now, or null.
  String? whyNoRefill(RxCard? c) {
    if (c == null || c.pending) return 'That prescription has not been dispensed yet';
    if (c.status == RxStatus.cancelled) return 'That prescription was cancelled';
    if (c.status == RxStatus.completed) return c.refillsAllowed == 0 ? 'That prescription allows no refills' : 'Every refill has been given';
    return null;
  }

  /// A cart with the medicines of the sale a prescription was first dispensed on, at today's prices.
  Cart refillCart(String rxId, String today) {
    final c = card(rxId);
    if (whyNoRefill(c) case final no?) throw SaleRefused(no);
    var cart = _base(c!, _rxOf(c, refill: true));
    final catalog = Catalog(db);
    for (final l in db.select('''
        SELECT l.product_id, l.unit, l.qty, d.dose, d.often, d.days, d.patient, d.warnings, d.note FROM sale_line l
        LEFT JOIN sale_line_directions d ON d.sale_line_id = l.id WHERE l.sale_id = ? ORDER BY l.line_no''', [c.saleId])) {
      final p = catalog.byId(l['product_id']! as String, today);
      if (p == null) continue;
      final pack = p.packs.where((k) => k.name == l['unit']).firstOrNull;
      cart = cart.add(p, l['qty']! as int, pack: pack);
      if (l['dose'] != null) {
        final w = (l['warnings']! as String).split(';').where((x) => x.isNotEmpty).toList();
        cart = cart.setDirections(cart.lastAdded ?? cart.lines.length - 1, Directions(
            dose: l['dose']! as String, often: l['often']! as String, days: l['days'] as int?, patient: l['patient']! as String,
            warnings: w, note: l['note']! as String));
      }
    }
    return cart.copyWith(clearLast: true);
  }

  /// Closes a prescription: a waiting one is cancelled, a dispensed one is completed early or cancelled.
  void close(Session session, String id, {required bool cancel, required String reason, DateTime? now}) {
    _may(session);
    final why = reason.trim();
    if (why.length < 3) throw SaleRefused('Say why');
    final t = now ?? DateTime.now();
    db.transaction(() {
      final c = card(id);
      if (c == null) throw SaleRefused('That prescription is not on this till');
      if (c.status == RxStatus.cancelled || c.status == RxStatus.completed) throw SaleRefused('That prescription is closed already');
      if (c.pending && !cancel) throw SaleRefused('A waiting prescription is dispensed or cancelled');
      final sid = newId();
      final status = cancel ? 'cancelled' : 'completed';
      final at = t.millisecondsSinceEpoch;
      db.execute('INSERT INTO rx_status (id, rx_id, status, sale_id, at, user_id, reason) VALUES (?, ?, ?, NULL, ?, ?, ?)',
          [sid, id, status, at, session.userId, why]);
      recordChange(db, t, session.tillCode, 'rx_status', sid,
          {'id': sid, 'rxId': id, 'status': status, 'saleId': null, 'at': at, 'userId': session.userId, 'reason': why});
      audit(db, userId: session.userId, action: 'rx_$status', entity: c.pending ? 'rx_pending' : 'prescription', entityId: id, now: t,
          summary: 'Prescription for ${c.patient} $status. Why: $why');
    });
  }

  /// Checked inside the sale's transaction: the prescription the cart dispenses is still open.
  static void checkSale(AppDatabase db, CartRx rx) {
    final book = RxBook(db);
    if (rx.pendingId case final p?) {
      final c = book.card(p);
      if (c == null || !c.pending) throw SaleRefused('That prescription is not on this till');
      if (c.status != RxStatus.pending) throw SaleRefused('That prescription was ${c.status.label.toLowerCase()} already');
    }
    if (rx.refillOf case final r?) {
      if (book.whyNoRefill(book.card(r)) case final no?) throw SaleRefused(no);
    }
  }

  /// Saves the prescription of a sale, from the cart's prescription and the controlled-drug register.
  static void saveForSale(AppDatabase db, DateTime t, Session session, String saleId, CartRx? rx, CartRegister? register) {
    if (rx == null && register == null) return;
    final at = t.millisecondsSinceEpoch;
    String pick(String a, String? b) => a.trim().isNotEmpty ? a.trim() : (b ?? '').trim();
    final rid = newId();
    final values = <String, Object?>{
      'id': rid,
      'saleId': saleId,
      'patient': pick(register?.patient ?? '', rx?.patient),
      'patientId': pick(register?.patientId ?? '', rx?.patientId),
      'prescriber': pick(register?.prescriber ?? '', rx?.prescriber),
      'prescriberReg': pick(register?.prescriberReg ?? '', rx?.prescriberReg),
      'rxNo': pick(register?.rxNo ?? '', rx?.rxNo),
      'facility': pick(register?.facility ?? '', rx?.facility),
      'issuedOn': register?.issuedOn ?? rx!.issuedOn,
      'note': rx?.note ?? '',
      'diagnosis': rx?.diagnosis ?? '',
      'refillsAllowed': rx?.refillOf != null ? 0 : (rx?.refillsAllowed ?? 0),
      'refillDays': rx?.refillDays,
      'refillOf': rx?.refillOf,
      'pendingId': rx?.pendingId,
      'at': at,
      'userId': session.userId,
    };
    db.execute('''
      INSERT INTO prescription (id, sale_id, patient, patient_id, prescriber, prescriber_reg, rx_no, facility, issued_on, note, diagnosis,
        refills_allowed, refill_days, refill_of, pending_id, at, user_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''', [
      rid, saleId, values['patient'], values['patientId'], values['prescriber'], values['prescriberReg'], values['rxNo'], values['facility'],
      values['issuedOn'], values['note'], values['diagnosis'], values['refillsAllowed'], values['refillDays'], values['refillOf'],
      values['pendingId'], at, session.userId,
    ]);
    recordChange(db, t, session.tillCode, 'prescription', rid, values);
    if (rx?.pendingId case final p?) {
      final sid = newId();
      db.execute("INSERT INTO rx_status (id, rx_id, status, sale_id, at, user_id, reason) VALUES (?, ?, 'dispensed', ?, ?, ?, '')",
          [sid, p, saleId, at, session.userId]);
      recordChange(db, t, session.tillCode, 'rx_status', sid,
          {'id': sid, 'rxId': p, 'status': 'dispensed', 'saleId': saleId, 'at': at, 'userId': session.userId, 'reason': ''});
    }
  }
}
