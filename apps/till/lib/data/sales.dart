import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../core/allocate.dart';
import '../core/clock.dart';
import '../core/money.dart';
import '../state/cart.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart' show owedSql, recordChange, rowOf;
import 'loyalty.dart';
import 'people.dart' as people show roleLabel;
import 'people.dart' show permissionsOf;
import 'rx.dart';
import 'rxpos_records.dart' show RxposRecords, RxposSale;
import 'till_checks.dart';
import 'vat.dart';

const _uuid = Uuid();
String newId() => _uuid.v7();

/// Who is signed in on this till, where, and what they may do.
class Session {
  const Session({
    required this.branchId,
    required this.pharmacy,
    required this.branch,
    required this.tillCode,
    required this.userId,
    required this.userName,
    required this.role,
    required this.maxDiscountPct,
    this.permissions = const {},
    this.modulesOff = const {},
  });

  final String branchId;
  final String pharmacy;
  final String branch;
  final String tillCode;
  final String userId;
  final String userName;
  final String role;
  final int maxDiscountPct;
  final Set<String> permissions;
  final Set<String> modulesOff; // pages the administrator turned off for the whole pharmacy

  bool can(String permission) => role == 'owner' || permissions.contains(permission);
  bool get isAdmin => can('settings');
  String get roleLabel => people.roleLabel(role);

  /// The session for [userId] on this till, with their role's permissions as the administrator set them.
  static Session forUser(AppDatabase db, String userId) {
    final b = db.select('SELECT id, name, pharmacy, till_code FROM branch LIMIT 1').first;
    final u = db.select('SELECT id, name, COALESCE(custom_role, role) AS role, max_discount_pct FROM app_user WHERE id = ?', [userId]).first;
    final role = u['role']! as String;
    return Session(
      branchId: b['id']! as String,
      pharmacy: b['pharmacy']! as String,
      branch: b['name']! as String,
      tillCode: b['till_code']! as String,
      userId: u['id']! as String,
      userName: u['name']! as String,
      role: role,
      maxDiscountPct: u['max_discount_pct']! as int,
      permissions: permissionsOf(db, role),
      modulesOff: {for (final m in (db.setting('modules.off') as List<Object?>?) ?? const []) m.toString()},
    );
  }
}

class SaleRefused implements Exception {
  SaleRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Credit would pass the client's limit and the seller may not decide that alone: they must say why.
class CreditLimitPassed extends SaleRefused {
  CreditLimitPassed(super.message);
}

class SavedSale {
  const SavedSale({
    required this.id,
    required this.number,
    required this.total,
    required this.change,
    required this.received,
    required this.methods,
    required this.short,
    this.insurerShare = 0,
    this.insurerName,
    this.pointsEarned = 0,
    this.pointsBalance,
  });
  final int pointsEarned;
  final int? pointsBalance; // null: not a loyalty client
  final int insurerShare;
  final String? insurerName;
  final String id;
  final String number;
  final int total;
  final int change;
  final int received;
  final List<PayMethod> methods;
  final List<String> short; // medicines sold beyond what the system showed
}

class SaleSummary {
  const SaleSummary(this.id, this.number, this.at, this.total, this.methods, this.lines, this.userName, this.voided,
      {this.returned = 0, this.customer, this.corrected = false, this.elsewhere = false});
  final bool corrected; // replaced by a correction: taken back in full and saved again
  final int returned; // value taken back on credit notes so far
  /// Made at another of the pharmacy's tills (kept from the cloud): seen here, returned and corrected there.
  final bool elsewhere;

  String get status => voided
      ? (elsewhere ? 'Refunded' : 'Voided')
      : corrected
          ? 'Corrected'
          : returned >= total && total > 0
              ? 'All returned'
              : returned > 0
                  ? 'Part returned'
                  : 'Sold';

  /// What it still counts for: voided and corrected sales count nothing, returns come off.
  int get counts => voided || corrected ? 0 : total - returned;
  final String? customer;
  bool get fullyReturned => returned >= total && total > 0;
  final String id;
  final String number;
  final DateTime at;
  final int total;
  final String methods;
  final int lines;
  final String userName;
  final bool voided;
}

class HeldSale {
  const HeldSale(this.id, this.at, this.label, this.cart, [this.by = '', this.atRxpos = false]);
  final String id;
  final DateTime at;
  final String label;
  final Cart cart;
  final String by; // who held it
  final bool atRxpos; // held at an RxPOS till

  /// The code printed on its slip, the same in the RxPOS apps.
  String get slip => slipCode(id);
}

const _slipAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; // no 0/O or 1/I to misread

/// A held sale's slip code: "S-" and six letters or digits worked out from its id, exactly as the RxPOS apps do it
/// (src/drafts.ts), so a slip from either app opens in the other.
String slipCode(String id) {
  var h = 2166136261;
  for (final c in id.codeUnits) {
    h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
  }
  final out = StringBuffer('S-');
  for (var i = 0; i < 6; i++) {
    out.write(_slipAlphabet[h % 32]);
    final next = h ~/ 32;
    h = next != 0 ? next : ((h + i + 7) * 2654435761) & 0xFFFFFFFF;
  }
  return out.toString();
}

/// What was typed or scanned, as a slip code ("s-7kq2mx", "S7KQ2MX"), or null when it is not one.
String? asSlipCode(String typed) {
  final m = RegExp(r'^S-?([2-9A-HJ-NP-Z]{6})$').firstMatch(typed.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ''));
  return m == null ? null : 'S-${m.group(1)}';
}

class Sales {
  Sales(this.db);
  final AppDatabase db;

  /// The number the next sale on this till will get (shown on the till before it is saved).
  String peekNumber(String tillCode) {
    final rows = db.select('SELECT next FROM doc_counter WHERE doc_type = ? AND till_code = ?', ['sale', tillCode]);
    return formatNumber(tillCode, rows.isEmpty ? 1 : rows.first['next'] as int);
  }

  static String formatNumber(String tillCode, int n) => '$tillCode-${n.toString().padLeft(6, '0')}';

  String _takeNumber(String tillCode) {
    db.execute(
      'INSERT INTO doc_counter (doc_type, till_code, next) VALUES (?, ?, 1) ON CONFLICT DO NOTHING',
      ['sale', tillCode],
    );
    final n = db.select('SELECT next FROM doc_counter WHERE doc_type = ? AND till_code = ?', ['sale', tillCode]).first['next'] as int;
    db.execute('UPDATE doc_counter SET next = next + 1 WHERE doc_type = ? AND till_code = ?', ['sale', tillCode]);
    return formatNumber(tillCode, n);
  }

  /// Saves the sale, its lines, payments, stock movements and change record in one transaction.
  SavedSale complete({
    required Cart cart,
    required Tender tender,
    required Session session,
    required Settings settings,
    DateTime? now,
    String? saleId,
  }) {
    if (cart.isEmpty) throw SaleRefused('The sale has no items');
    if (settings.clientRequired && cart.customer == null) {
      throw SaleRefused('This pharmacy records the client on every sale: pick or add the client (F3)');
    }
    final figures = cart.figures;
    final ins = cart.insurance;
    final share = cart.insurerShare;
    if (ins != null) {
      if (cart.customer == null) throw SaleRefused('Choose the insured client for this sale');
      if (ins.memberNo.trim().isEmpty) throw SaleRefused("Enter the client's ${ins.insurerName} member number");
    }
    if (tender.total != figures.total - share) throw SaleRefused('The payment does not match the total');
    if (tender.nonCashTooMuch) throw SaleRefused('Mobile money, card and credit cannot be more than the total');
    if (!tender.paid) throw SaleRefused('UGX ${shillings(tender.due)} is still due');
    if (cart.lines.any((l) => l.priceOverride != null) && !session.can('price_edit')) {
      throw SaleRefused('Your role may not change prices at the till. Put the list price back.');
    }
    // Mobile money is recorded by hand from the client's message: its transaction ID is kept so it can be found again.
    if (tender.parts.any((p) => p.method == PayMethod.mobileMoney && p.tendered > 0 && p.reference.trim().length < 4)) {
      throw SaleRefused('Enter the mobile money transaction ID from the message (4 or more characters)');
    }
    if (cart.customer == null && tender.parts.any((p) => p.method == PayMethod.credit)) {
      throw SaleRefused('Pick a customer (F3) before selling on credit');
    }
    // A controlled medicine is charged only with the register details filled in.
    final register = cart.register;
    final controlled = session.modulesOff.contains('sales.controlled') ? const <String>[] : TillChecks(db).controlled(cart);
    if (controlled.isNotEmpty) {
      if (register == null) throw SaleRefused('${controlled.join(', ')}: fill in the controlled-drug register details first');
      if (register.missing case final m?) throw SaleRefused('Controlled-drug register: enter $m');
      if (register.issuedOn.compareTo(dayOf(now ?? DateTime.now())) > 0) throw SaleRefused('The prescription date cannot be in the future');
    }
    final expiredReason = cart.expiredReason?.trim();
    if (expiredReason != null && expiredReason.length < 3) throw SaleRefused('Say why expired stock is being sold');
    final t = now ?? DateTime.now();
    final at = t.millisecondsSinceEpoch;
    final day = dayOf(t);

    final rx = cart.rx;
    if (rx != null) {
      final no = RxBook.check(patient: rx.patient, prescriber: rx.prescriber, issuedOn: rx.issuedOn, refillsAllowed: rx.refillsAllowed,
          refillDays: rx.refillDays, today: dayOf(now ?? DateTime.now()));
      if (no != null) throw SaleRefused('Prescription: $no');
    }
    return db.transaction(() {
      if (rx != null) RxBook.checkSale(db, rx);
      // A sale recording a Mobile Money payment received earlier comes with the id the payment was claimed for.
      final id = saleId ?? newId();
      final open = db.select('SELECT id FROM shift WHERE till_code = ? AND closed_at IS NULL', [session.tillCode]);
      final shiftId = open.isEmpty ? null : open.first['id'] as String;
      String? overLimit;
      final credit = [
        for (var i = 0; i < tender.ordered.length; i++)
          if (tender.ordered[i].method == PayMethod.credit) tender.amounts()[i],
      ].fold(0, (a, b) => a + b);
      if (credit > 0) {
        // A credit limit of 0 means none was set.
        final c = db.select('SELECT c.name, c.credit_limit, $owedSql AS owed FROM customer c WHERE c.id = ?', [cart.customer!.id]);
        if (c.isEmpty) throw SaleRefused('That customer is no longer on the list');
        final limit = c.first['credit_limit']! as int;
        final owed = c.first['owed']! as int;
        if (limit > 0 && owed + credit > limit) {
          final words = '${c.first['name']} owes UGX ${shillings(owed)}; UGX ${shillings(credit)} more on credit '
              'passes their limit of UGX ${shillings(limit)}';
          // Someone who looks after the money may go on; anyone else gives a reason. Either way the owner sees it.
          final why = cart.creditReason?.trim() ?? '';
          if (!session.can('money') && why.length < 3) throw CreditLimitPassed(words);
          overLimit = '$words${why.isEmpty ? '' : '. Why: $why'}';
        }
      }
      final number = _takeNumber(session.tillCode);
      db.execute(
        'INSERT INTO sale (id, number, at, day, branch_id, user_id, customer_id, price_list, subtotal, discount, vat, total, shift_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [id, number, at, day, session.branchId, session.userId, cart.customer?.id, cart.priceList.name,
          figures.subtotal, figures.discount, figures.vat, figures.total, shiftId],
      );
      final lineJson = <Map<String, Object?>>[];
      final vat = Vat(db);
      final movementJson = <Map<String, Object?>>[];
      final short = <String>[];
      final soldExpired = <String>[];
      for (var i = 0; i < cart.lines.length; i++) {
        final l = cart.lines[i];
        final f = figures.lines[i];
        final lineId = newId();
        final price = l.price(cart.priceList);
        // the VAT category it is sold under: the medicine's own, else the pharmacy's default; a line whose rate does
        // not fit that (the medicine changed while the sale was open) goes by its rate
        final taxCat = () {
          final c = vat.effective(db.select('SELECT tax_category FROM product WHERE id = ?', [l.productId]).firstOrNull?['tax_category'] as String?);
          return (c == TaxCategory.standard) == (l.vatRateBp > 0) ? c : Vat.fromRate(l.vatRateBp);
        }();
        db.execute(
          'INSERT INTO sale_line (id, sale_id, line_no, product_id, name, unit, qty, unit_price, discount, vat_rate_bp, vat, total, pack_size, tax_category) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [lineId, id, i + 1, l.productId, l.name, l.unit, l.qty, price, f.discount, l.vatRateBp, f.vat, f.total, l.packSize, taxCat.code],
        );
        lineJson.add({'id': lineId, 'lineNo': i + 1, 'productId': l.productId, 'name': l.name, 'unit': l.unit,
          'qty': l.qty, 'packSize': l.packSize, 'unitPrice': price, 'discount': f.discount, 'vatRateBp': l.vatRateBp, 'vat': f.vat,
          'total': f.total, 'taxCategory': taxCat.code});
        if (l.kit == null && l.directions != null) {
          final (d, problem) = l.directions!.tidy();
          if (problem != null) throw SaleRefused('${l.name}: $problem');
          if (d != null) {
            db.execute('INSERT INTO sale_line_directions (sale_line_id, dose, often, days, patient, warnings, note) VALUES (?, ?, ?, ?, ?, ?, ?)',
                [lineId, d.dose, d.often, d.days, d.patient, d.warnings.join(';'), d.note]);
            lineJson.last['directions'] = d.toJson();
          }
        }

        // A kit takes each of its medicines from that medicine's own batches; anything else takes its own.
        final kit = l.kit;
        final takes = <(String, String, int)>[]; // product, name, units
        if (kit == null) {
          takes.add((l.productId, l.name, l.units));
        } else {
          if (kit.ack && kit.warning.trim().isNotEmpty && !l.told) {
            throw SaleRefused('${l.name}: tick that the client was given the warning before charging');
          }
          final parts = <Map<String, Object?>>[];
          for (final part in kit.parts) {
            db.execute('INSERT INTO sale_kit_part (id, sale_line_id, product_id, name, qty_per_kit, price, swapped_from) VALUES (?, ?, ?, ?, ?, ?, ?)',
                [newId(), lineId, part.productId, part.name, part.isService ? 1 : part.qty, part.price, part.swappedFrom]);
            parts.add(part.toJson());
            if (!part.isService) takes.add((part.productId!, part.name, l.qty * part.qty));
          }
          lineJson.last['kit'] = parts;
          if (kit.swapped) {
            audit(db, userId: session.userId, action: 'kit_swap', entity: 'sale', entityId: id, now: t,
                summary: '${l.name}: ${[for (final p in kit.parts) if (p.swappedFrom.isNotEmpty) '${p.name} instead of ${p.swappedFrom}'].join(', ')}');
          }
          if (kit.warning.trim().isNotEmpty && l.told) {
            audit(db, userId: session.userId, action: 'kit_warning', entity: 'sale', entityId: id, now: t, summary: '${l.name}: warning given');
          }
        }
        for (final (pid, pname, want) in takes) {
          final batches = [
            for (final r in db.select('SELECT id, expiry, qty FROM batch WHERE product_id = ? ORDER BY created_at, id', [pid]))
              BatchStock(id: r['id']! as String, expiry: r['expiry'] as String?, qty: r['qty']! as int),
          ];
          final result = allocate(
            batches: batches,
            want: want,
            today: day,
            allowNegative: settings.allowNegativeStock,
            allowExpired: kit == null && settings.allowExpiredSales && expiredReason != null,
          );
          if (!result.ok) {
            throw SaleRefused(kit != null
                ? '${l.name}: this sale needs $want of $pname (kits included) but only ${result.available} can be sold'
                : result.error == 'no_batch'
                    ? '${l.name} has no stock that can be sold'
                    : 'Only ${units(result.available, l.baseUnit)} of ${l.name} in stock');
          }
          if (result.short > 0) short.add(pname);
          for (final a in result.allocations) {
            if (batches.any((b) => b.id == a.batchId && isExpired(b.expiry, day))) {
              soldExpired.add('${units(a.qty, l.baseUnit)} of $pname');
            }
            final mid = newId();
            db.execute(
              'INSERT INTO stock_movement (id, at, day, batch_id, product_id, qty, kind, doc_type, doc_id, line_id, user_id) '
              "VALUES (?, ?, ?, ?, ?, ?, 'sale', 'sale', ?, ?, ?)",
              [mid, at, day, a.batchId, pid, -a.qty, id, lineId, session.userId],
            );
            movementJson.add({'id': mid, 'batchId': a.batchId, 'productId': pid, 'qty': -a.qty, 'lineId': lineId});
          }
        }
      }

      final paymentJson = <Map<String, Object?>>[];
      final amounts = tender.amounts();
      final ordered = tender.ordered;
      for (var i = 0; i < ordered.length; i++) {
        final p = ordered[i];
        final amount = amounts[i];
        if (amount <= 0) continue;
        final pid = newId();
        final tendered = p.method == PayMethod.cash ? p.tendered : amount;
        db.execute(
          'INSERT INTO payment (id, sale_id, method, amount, tendered, reference, label) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [pid, id, p.method.code, amount, tendered, p.reference, p.name],
        );
        paymentJson.add({'id': pid, 'method': p.method.code, 'amount': amount, 'tendered': tendered, 'reference': p.reference,
          if (p.name.isNotEmpty) 'label': p.name});
      }

      Map<String, Object?>? insuranceJson;
      if (ins != null && share > 0) {
        final sc = db.select('''
          SELECT s.name, s.copay_bp, s.copay_fixed, s.cover_limit, s.archived, i.name AS insurer, i.archived AS i_archived
          FROM insurer_scheme s JOIN insurer i ON i.id = s.insurer_id WHERE s.id = ? AND i.id = ?''', [ins.schemeId, ins.insurerId]);
        if (sc.isEmpty || sc.first['archived'] == 1 || sc.first['i_archived'] == 1) {
          throw SaleRefused('${ins.insurerName} · ${ins.schemeName} is no longer offered. Choose the insurance again.');
        }
        final r = sc.first;
        if (r['copay_bp'] != ins.copayBp || r['copay_fixed'] != ins.copayFixed || r['cover_limit'] != ins.limit) {
          throw SaleRefused("${ins.insurerName} · ${ins.schemeName} changed its terms. Choose the insurance again to see the client's part.");
        }
        insuranceJson = {
          'insurerId': ins.insurerId, 'schemeId': ins.schemeId, 'insurerName': r['insurer'], 'schemeName': r['name'],
          'memberNo': ins.memberNo.trim(), 'copayBp': ins.copayBp, 'copayFixed': ins.copayFixed, 'limit': ins.limit, 'share': share,
        };
        db.execute(
          'INSERT INTO sale_insurance (sale_id, insurer_id, scheme_id, insurer_name, scheme_name, member_no, copay_bp, copay_fixed, cover_limit, share) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [id, ins.insurerId, ins.schemeId, r['insurer'], r['name'], ins.memberNo.trim(), ins.copayBp, ins.copayFixed, ins.limit, share],
        );
        // the first member number used for a client is kept on their record, so the till fills it in next time
        db.execute("UPDATE customer SET insurance_no = ?, updated_at = ? WHERE id = ? AND insurance_no = ''",
            [ins.memberNo.trim(), at, cart.customer!.id]);
        if (db.db.updatedRows > 0) {
          recordChange(db, t, session.tillCode, 'customer', cart.customer!.id, rowOf(db, 'customer', cart.customer!.id));
        }
      }

      if (cart.quoteId != null) {
        final q = db.select('SELECT number, status FROM quote WHERE id = ?', [cart.quoteId]);
        if (q.isEmpty || q.first['status'] != 'open') throw SaleRefused('That proforma was already sold or cancelled');
        db.execute("UPDATE quote SET status = 'sold', sale_id = ? WHERE id = ?", [id, cart.quoteId]);
      }

      // Rewards: the voucher is checked again (another till may have used it), then the points against the balance.
      final rewardJson = <Map<String, Object?>>[];
      final loyaltyJson = <Map<String, Object?>>[];
      final v = cart.voucher;
      if (v != null) {
        try {
          final fresh = Loyalty(db).check(v.code, customer: cart.customer, today: day);
          if (fresh.id != v.id || fresh.worth != v.worth) throw LoyaltyRefused('${v.code} changed');
        } on LoyaltyRefused catch (e) {
          throw SaleRefused('${e.message}. Remove it from the sale and charge again.');
        }
        final off = cart.voucherOff;
        db.execute('INSERT INTO voucher_use (voucher_id, sale_id, at) VALUES (?, ?, ?)', [v.id, id, at]);
        if (off > 0) {
          db.execute("INSERT INTO sale_reward (sale_id, kind, amount, voucher_id, code) VALUES (?, 'voucher', ?, ?, ?)", [id, off, v.id, v.code]);
        }
        rewardJson.add({'kind': 'voucher', 'amount': off, 'voucherId': v.id, 'code': v.code});
        audit(db, userId: session.userId, action: 'voucher_used', summary: '${v.code}: UGX ${shillings(off)} off $number',
            entity: 'sale', entityId: id, now: t);
      }
      final client = cart.customer;
      var balance = client == null ? 0 : Loyalty(db).balance(client.id);
      final spent = cart.pointsSpent;
      if (cart.pointsUsed > 0) {
        if (client == null) throw SaleRefused('Loyalty points are only for registered clients');
        if (!settings.loyaltyOn) throw SaleRefused('Loyalty points are switched off. Take them off the sale.');
        if (cart.pointWorth != settings.loyaltyWorth) {
          throw SaleRefused('What a point is worth has changed. Take the points off the sale and add them again.');
        }
        if (spent > 0 && spent < settings.loyaltyMin) throw SaleRefused('At least ${settings.loyaltyMin} points are spent at a time');
        if (spent > balance) throw SaleRefused('${client.name} has $balance points, not $spent');
        if (spent > 0) {
          final eid = newId();
          db.execute("INSERT INTO loyalty_entry (id, customer_id, sale_id, at, kind, points) VALUES (?, ?, ?, ?, 'spend', ?)",
              [eid, client.id, id, at, -spent]);
          db.execute("INSERT INTO sale_reward (sale_id, kind, amount, points) VALUES (?, 'points', ?, ?)", [id, cart.pointsOff, spent]);
          rewardJson.add({'kind': 'points', 'amount': cart.pointsOff, 'points': spent});
          loyaltyJson.add({'id': eid, 'customerId': client.id, 'kind': 'spend', 'points': -spent});
          balance -= spent;
          audit(db, userId: session.userId, action: 'loyalty_spent',
              summary: '${client.name}: $spent points, UGX ${shillings(cart.pointsOff)} off $number', entity: 'sale', entityId: id, now: t);
        }
      }
      var earned = 0;
      if (client != null && settings.loyaltyOn) {
        earned = Loyalty.earned(figures.total - share, settings);
        if (earned > 0) {
          final eid = newId();
          db.execute("INSERT INTO loyalty_entry (id, customer_id, sale_id, at, kind, points) VALUES (?, ?, ?, ?, 'earn', ?)",
              [eid, client.id, id, at, earned]);
          loyaltyJson.add({'id': eid, 'customerId': client.id, 'kind': 'earn', 'points': earned});
          balance += earned;
        }
      }

      final changed = [
        for (final l in cart.lines)
          if (l.priceOverride case final p?) '${l.name} at ${shillings(p)} (list ${shillings(l.listPrice(cart.priceList))})',
      ];
      if (changed.isNotEmpty) {
        audit(db, userId: session.userId, action: 'till_price', entity: 'sale', entityId: id, now: t,
            summary: 'Price changed at the till on $number: ${changed.join(', ')}');
      }
      if (overLimit != null) {
        audit(db, userId: session.userId, action: 'credit_over_limit', entity: 'sale', entityId: id, now: t,
            summary: 'Sold over the credit limit on $number: $overLimit');
      }
      if (soldExpired.isNotEmpty) {
        audit(db, userId: session.userId, action: 'sell_expired', entity: 'sale', entityId: id, now: t,
            summary: 'Expired stock sold on $number: ${soldExpired.join(', ')}. Why: $expiredReason');
      }
      // The prescription the sale dispenses, joined with the controlled-drug register details.
      RxBook.saveForSale(db, t, session, id, cart.rx, controlled.isNotEmpty ? register : null);

      _record(at, session.tillCode, 'sale', id, {
        'id': id, 'number': number, 'at': at, 'day': day, 'branchId': session.branchId, 'userId': session.userId,
        'customerId': cart.customer?.id, 'shiftId': shiftId, 'priceList': cart.priceList.name, 'subtotal': figures.subtotal,
        'discount': figures.discount, 'vat': figures.vat, 'total': figures.total,
        'lines': lineJson, 'payments': paymentJson, 'movements': movementJson, 'quoteId': cart.quoteId,
        'insurance': ?insuranceJson,
        if (rewardJson.isNotEmpty) 'rewards': rewardJson,
        if (loyaltyJson.isNotEmpty) 'loyalty': loyaltyJson,
      });

      return SavedSale(
        id: id,
        number: number,
        total: figures.total,
        change: tender.change,
        received: tender.received,
        methods: [for (final p in ordered) p.method],
        short: short,
        insurerShare: insuranceJson == null ? 0 : share,
        insurerName: insuranceJson?['insurerName'] as String?,
        pointsEarned: earned,
        pointsBalance: client != null && settings.loyaltyOn ? balance : null,
      );
    });
  }

  void _record(int at, String till, String entity, String entityId, Map<String, Object?> data) {
    final id = newId();
    db.execute(
      'INSERT INTO change_record (id, at, entity, entity_id, payload) VALUES (?, ?, ?, ?, ?)',
      [id, at, entity, entityId, jsonEncode({
        'id': id, 'at': at, 'till': till, 'entity': entity, 'entityId': entityId, 'schemaVersion': 1, 'data': data,
      })],
    );
  }

  /// Sales newest first: one day's, or (with [query]) any whose number or customer matches.
  List<SaleSummary> recent({String? day, String query = '', int limit = 200}) =>
      find(from: day, to: day, query: query, limit: limit);

  /// Sales from [from] to [to] (either may be null for no end), newest first. [query] matches the sale number or the
  /// client; [medicine] a medicine on it. [status]: all, kept (not voided), voided, returned (some or all back),
  /// corrected (replaced by a correction).
  List<SaleSummary> find({
    String? from,
    String? to,
    String query = '',
    String medicine = '',
    String? userId,
    String? method,
    String status = 'all',
    int limit = 1000,
    bool allTills = false,
  }) {
    final q = query.trim();
    final med = medicine.trim();
    if (allTills) {
      final here = find(from: from, to: to, query: query, medicine: medicine, userId: userId, method: method, status: status, limit: limit);
      final all = [...here, ...otherTills(from: from, to: to, query: query, medicine: medicine, userId: userId, method: method, status: status)]
        ..sort((a, b) => b.at.compareTo(a.at));
      return all.length > limit ? all.sublist(0, limit) : all;
    }
    final rows = db.select('''
      SELECT s.id, s.number, s.at, s.total, u.name AS user_name, c.name AS customer,
        (SELECT COUNT(*) FROM sale_line l WHERE l.sale_id = s.id) AS lines,
        (SELECT GROUP_CONCAT(method, ',') FROM payment p WHERE p.sale_id = s.id) AS methods,
        (SELECT i.insurer_name FROM sale_insurance i WHERE i.sale_id = s.id) AS insurer,
        (SELECT COALESCE(SUM(r.amount), 0) FROM sale_return r WHERE r.sale_id = s.id) AS returned,
        EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id) AS voided,
        EXISTS (SELECT 1 FROM sale_edit e WHERE e.old_sale_id = s.id) AS corrected
      FROM sale s JOIN app_user u ON u.id = s.user_id LEFT JOIN customer c ON c.id = s.customer_id
      WHERE (?1 IS NULL OR s.day >= ?1) AND (?2 IS NULL OR s.day <= ?2)
        AND (?4 = '' OR s.number LIKE ?5 OR c.name LIKE ?5)
        AND (?6 = '' OR EXISTS (SELECT 1 FROM sale_line l WHERE l.sale_id = s.id AND l.name LIKE ?7))
        AND (?8 IS NULL OR s.user_id = ?8)
        AND (?9 IS NULL OR EXISTS (SELECT 1 FROM payment p WHERE p.sale_id = s.id AND p.method = ?9))
      ORDER BY s.at DESC LIMIT ?3''', [from, to, limit, q, '%$q%', med, '%$med%', userId, method]);
    String label(String? codes) => (codes ?? '')
        .split(',')
        .where((c) => c.isNotEmpty)
        .toSet()
        .map((c) => PayMethod.values.firstWhere((m) => m.code == c, orElse: () => PayMethod.cash).label)
        .join(' + ');
    final all = [
      for (final r in rows)
        SaleSummary(r['id']! as String, r['number']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
            r['total']! as int,
            [if (r['insurer'] != null) r['insurer']! as String, if (label(r['methods'] as String?).isNotEmpty) label(r['methods'] as String?)].join(' + '),
            r['lines']! as int, r['user_name']! as String,
            (r['voided']! as int) == 1,
            returned: r['returned']! as int,
            customer: r['customer'] as String?,
            corrected: (r['corrected']! as int) == 1),
    ];
    return switch (status) {
      'kept' => [for (final x in all) if (!x.voided && !x.corrected) x],
      'voided' => [for (final x in all) if (x.voided) x],
      'returned' => [for (final x in all) if (!x.voided && !x.corrected && x.returned > 0) x],
      'corrected' => [for (final x in all) if (x.corrected) x],
      _ => all,
    };
  }

  /// The sales made at the pharmacy's other tills and devices (kept from the cloud), as Sales History lists them: what
  /// their credit notes took back is shown as returned, and a sale refunded whole there counts for nothing.
  List<SaleSummary> otherTills({String? from, String? to, String query = '', String medicine = '', String? userId, String? method,
      String status = 'all'}) {
    final records = RxposRecords(db);
    final every = records.sales(from: '0000-00-00', to: '9999-99-99');
    final back = <String, int>{};
    for (final o in every) {
      if (o.returnOf != null && !o.refunded) back[o.returnOf!] = (back[o.returnOf!] ?? 0) - o.total;
    }
    final q = query.trim().toLowerCase();
    final med = medicine.trim().toLowerCase();
    final who = userId == null ? null : db.select('SELECT name FROM app_user WHERE id = ?', [userId]).firstOrNull?['name'] as String?;
    final out = <SaleSummary>[];
    for (final o in every) {
      if (o.returnOf != null) continue;
      if (from != null && o.day.compareTo(from) < 0 || to != null && o.day.compareTo(to) > 0) continue;
      if (q.isNotEmpty && !o.number.toLowerCase().contains(q) && !(o.customerId.isNotEmpty && o.client.toLowerCase().contains(q))) continue;
      if (med.isNotEmpty && !o.lines.any((l) => l.name.toLowerCase().contains(med))) continue;
      if (userId != null && (who == null || o.cashier.toLowerCase() != who.toLowerCase())) continue;
      if (method != null && !o.payments.keys.any((m) => otherTillMethod(m) == method)) continue;
      final returned = back[o.id] ?? 0;
      final summary = SaleSummary(o.id, o.number.isEmpty ? 'Another till' : o.number, o.at, o.total, o.payments.keys.join(' + '),
          o.lines.length, o.cashier, o.refunded, returned: returned, customer: o.customerId.isEmpty ? null : o.client, elsewhere: true);
      final keep = switch (status) {
        'kept' => !o.refunded,
        'voided' => o.refunded,
        'returned' => !o.refunded && returned > 0,
        'corrected' => false,
        _ => true,
      };
      if (keep) out.add(summary);
    }
    return out;
  }

  /// One sale made at another of the pharmacy's tills, as the cloud keeps it, with its credit notes (null: not kept).
  (RxposSale, List<RxposSale>)? otherTillSale(String id) {
    final every = RxposRecords(db).sales(from: '0000-00-00', to: '9999-99-99');
    final sale = every.where((o) => o.id == id).firstOrNull;
    if (sale == null) return null;
    return (sale, [for (final o in every) if (o.returnOf == id) o]);
  }

  /// The listed sales as CSV, one line a sale.
  static String csv(List<SaleSummary> sales) {
    String q(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    final b = StringBuffer('Sale,Date,Time,Items,Paid by,Customer,Served by,Total UGX,Returned UGX,Status\n');
    for (final s in sales) {
      final d = s.at;
      String two(int n) => n.toString().padLeft(2, '0');
      b.writeln([
        s.number, '${d.year}-${two(d.month)}-${two(d.day)}', '${two(d.hour)}:${two(d.minute)}', s.lines, q(s.methods), q(s.customer ?? 'Walk-in'),
        q(s.userName), s.total, s.returned, s.status,
      ].join(','));
    }
    return b.toString();
  }

  // Held sales touch no stock and no money until they are paid.
  /// Holds [cart]. Returns the held sale, whose slip code opens it at any till.
  HeldSale hold(Cart cart, Session session, String label) {
    final at = DateTime.now().millisecondsSinceEpoch;
    final id = newId();
    db.execute('INSERT INTO held_sale (id, at, user_id, label, cart) VALUES (?, ?, ?, ?, ?)',
        [id, at, session.userId, label, jsonEncode(cart.toJson())]);
    // Held sales gone for a month need not be told to the RxPOS cloud any more (it was never linked).
    db.execute('DELETE FROM held_sale_gone WHERE at < ?', [at - 30 * 86400000]);
    return held().firstWhere((h) => h.id == id);
  }

  /// The held sale with this slip code, whichever till or RxPOS app held it.
  HeldSale? bySlip(String code) {
    for (final h in held()) {
      if (h.slip == code) return h;
    }
    return null;
  }

  List<HeldSale> held() => [
        for (final r in db.select('SELECT h.id, h.at, h.label, h.cart, h.held_by, u.name FROM held_sale h '
            'LEFT JOIN app_user u ON u.id = h.user_id ORDER BY h.at'))
          HeldSale(r['id']! as String, DateTime.fromMillisecondsSinceEpoch(r['at']! as int), r['label']! as String,
              Cart.fromJson((jsonDecode(r['cart']! as String) as Map<String, Object?>)),
              (r['held_by'] as String).isNotEmpty ? r['held_by']! as String : (r['name'] as String?) ?? '',
              (r['held_by'] as String).isNotEmpty),
      ];

  /// Throws a held sale away: nothing was sold, so no stock or money moves; the audit log keeps what it held.
  void discardHeld(String id, Session session, {DateTime? now}) {
    final rows = db.select('SELECT label, cart FROM held_sale WHERE id = ?', [id]);
    if (rows.isEmpty) throw SaleRefused('That held sale was already taken back');
    final cart = Cart.fromJson(jsonDecode(rows.first['cart']! as String) as Map<String, Object?>);
    db.transaction(() {
      db.execute('DELETE FROM held_sale WHERE id = ?', [id]);
      audit(db, userId: session.userId, action: 'held_discard', now: now,
          summary: 'Held sale "${rows.first['label']}" thrown away: ${cart.lines.length} item${cart.lines.length == 1 ? '' : 's'}, '
              'UGX ${shillings(cart.figures.total)}');
    });
  }

  int get heldCount => db.select('SELECT COUNT(*) AS n FROM held_sale').first['n'] as int;

  /// Takes a held sale back to the till (it leaves the held list).
  Cart resume(String id) {
    final rows = db.select('SELECT cart FROM held_sale WHERE id = ?', [id]);
    if (rows.isEmpty) throw SaleRefused('That held sale was already taken back');
    db.execute('DELETE FROM held_sale WHERE id = ?', [id]);
    return Cart.fromJson(jsonDecode(rows.first['cart']! as String) as Map<String, Object?>);
  }

  /// The difference between each batch's running quantity and the sum of its movements. Always empty when all is well.
  List<String> recheckStock() => [
        for (final r in db.select('''
          SELECT b.id FROM batch b
          WHERE b.qty <> COALESCE((SELECT SUM(m.qty) FROM stock_movement m WHERE m.batch_id = b.id), 0)'''))
          r['id']! as String,
      ];
}

/// The payment method code (cash, mobile_money, card, credit) of a method another till names in its own words.
String otherTillMethod(String name) {
  final n = name.toLowerCase();
  if (n.contains('credit')) return 'credit';
  if (n.contains('cash')) return 'cash';
  if (n.contains('momo') || n.contains('mobile') || n.contains('mtn') || n.contains('airtel')) return 'mobile_money';
  return 'card';
}
