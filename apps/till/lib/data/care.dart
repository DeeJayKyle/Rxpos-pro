import '../core/clock.dart';
import 'audit.dart';
import 'database.dart';
import 'docs.dart';
import 'sales.dart';

/// Refill reminders and money-owed reminders: who is due, the message text, and a record of every reminder sent.

const defaultRefillText = 'Hello {name}, this is {pharmacy}. Your {medicine} is due for a refill on {date}. '
    'We have it ready for you.';
const defaultDebtText = 'Hello {name}, this is {pharmacy}. A friendly reminder that your balance with us is UGX {amount}. '
    'Thank you.';

/// The message templates, from the settings every till shares.
class ReminderTexts {
  const ReminderTexts({this.refill = defaultRefillText, this.debt = defaultDebtText});
  final String refill;
  final String debt;

  factory ReminderTexts.read(AppDatabase db) {
    String pick(String key, String fallback) {
      final v = db.setting(key);
      return v is String && v.trim().isNotEmpty ? v : fallback;
    }

    return ReminderTexts(refill: pick('remind.refill_text', defaultRefillText), debt: pick('remind.debt_text', defaultDebtText));
  }

  static void save(AppDatabase db, {required String refill, required String debt}) {
    db.setSetting('remind.refill_text', refill.trim().isEmpty ? null : refill.trim());
    db.setSetting('remind.debt_text', debt.trim().isEmpty ? null : debt.trim());
  }
}

/// Fills {name} (first name), {pharmacy}, {medicine}, {date}, {amount} and {phone}; an unknown placeholder stays as it is.
String fillTemplate(String text, Map<String, String> values) =>
    text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values[m[1]!.toLowerCase()] ?? m[0]!);

/// First name for a greeting: the first word, in its own capitals.
String firstName(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  return words.isEmpty ? '' : words.first;
}

/// SMS messages a text needs: 160 characters each, or 153 each once it runs past one.
int smsParts(String text) => text.isEmpty ? 0 : (text.length <= 160 ? 1 : (text.length / 153).ceil());

/// A phone number in international form without the plus (2567...), or null when it cannot reach anyone.
/// Ugandan numbers written 07..., 7... or +256 7... are all understood.
String? normalisePhone(String raw) {
  var d = raw.replaceAll(RegExp(r'[^0-9+]'), '');
  if (d.startsWith('+')) {
    d = d.substring(1);
  } else if (d.startsWith('00')) {
    d = d.substring(2);
  } else if (d.startsWith('0') && d.length == 10) {
    d = '256${d.substring(1)}';
  } else if (d.length == 9 && d.startsWith('7')) {
    d = '256$d';
  }
  if (d.contains('+')) return null;
  return d.length >= 12 && d.length <= 15 ? d : null;
}

/// The WhatsApp address that opens a chat with [phone] and the message typed in, ready to send.
Uri whatsAppLink(String phone, String text) => Uri.https('wa.me', '/$phone', {'text': text});

/// A refill that is due, from a prescription with a refill interval or from a repeat medicine a registered customer bought.
class RefillDue {
  const RefillDue({
    required this.customerId,
    required this.customer,
    required this.phone,
    required this.medicine,
    required this.boughtOn,
    required this.due,
    required this.daysLate,
    required this.fromPrescription,
    required this.lastReminded,
  });
  final String customerId;
  final String customer;
  final String phone;
  final String medicine;
  final String boughtOn;
  final String due;

  /// Above zero: overdue by that many days; below zero: due in that many days.
  final int daysLate;
  final bool fromPrescription;
  final DateTime? lastReminded;
}

/// A customer who owes the pharmacy.
class Debtor {
  const Debtor(this.customerId, this.name, this.phone, this.owed, this.lastReminded);
  final String customerId;
  final String name;
  final String phone;
  final int owed;
  final DateTime? lastReminded;
}

class Reminders {
  Reminders(this.db);
  final AppDatabase db;

  /// Refills from 30 days overdue to 7 days ahead, soonest first. Each customer and medicine shows once, from their
  /// latest purchase; voided sales and lines that were all returned do not count.
  List<RefillDue> refillsDue(String today, {int overdueDays = 30, int aheadDays = 7}) {
    final rows = db.select('''
      SELECT c.id AS customer_id, c.name AS customer, c.phone, l.product_id, l.name AS medicine, s.day AS bought,
        COALESCE(rx.refill_days, p.refill_days) AS every, rx.id IS NOT NULL AND rx.refill_days IS NOT NULL AS from_rx
      FROM sale s
      JOIN sale_line l ON l.sale_id = s.id
      JOIN product p ON p.id = l.product_id
      JOIN customer c ON c.id = s.customer_id
      LEFT JOIN prescription rx ON rx.sale_id = s.id
      WHERE c.active = 1
        AND COALESCE(rx.refill_days, p.refill_days) IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM sale_void v WHERE v.sale_id = s.id)
        AND (SELECT COALESCE(SUM(rl.qty), 0) FROM return_line rl WHERE rl.sale_line_id = l.id) < l.qty
      ORDER BY s.at DESC''');
    final seen = <String>{};
    final out = <RefillDue>[];
    final last = _lastReminded('refill');
    final todayDate = DateTime.parse(today);
    for (final r in rows) {
      final key = '${r['customer_id']}|${r['product_id']}';
      if (!seen.add(key)) continue; // only the latest purchase of this medicine
      final bought = r['bought']! as String;
      final dueDate = DateTime.parse(bought).add(Duration(days: r['every']! as int));
      final late = todayDate.difference(dueDate).inDays;
      if (late > overdueDays || late < -aheadDays) continue;
      out.add(RefillDue(
        customerId: r['customer_id']! as String,
        customer: r['customer']! as String,
        phone: r['phone']! as String,
        medicine: r['medicine']! as String,
        boughtOn: bought,
        due: dayOf(dueDate),
        daysLate: late,
        fromPrescription: (r['from_rx']! as int) == 1,
        lastReminded: last[r['customer_id']! as String],
      ));
    }
    out.sort((a, b) {
      final c = a.due.compareTo(b.due);
      return c != 0 ? c : a.customer.compareTo(b.customer);
    });
    return out;
  }

  /// Customers who owe anything, largest first.
  List<Debtor> debtors() {
    final last = _lastReminded('debt');
    return [
      for (final r in db.select('SELECT c.id, c.name, c.phone, $owedSql AS owed FROM customer c WHERE c.active = 1 '
          'AND $owedSql > 0 ORDER BY owed DESC, c.name'))
        Debtor(r['id']! as String, r['name']! as String, r['phone']! as String, r['owed']! as int, last[r['id']! as String]),
    ];
  }

  /// The message for one refill, filled in.
  String refillMessage(RefillDue r, {required String pharmacy, ReminderTexts? texts}) =>
      fillTemplate((texts ?? ReminderTexts.read(db)).refill, {
        'name': firstName(r.customer),
        'pharmacy': pharmacy,
        'medicine': r.medicine,
        'date': _niceDay(r.due),
        'phone': r.phone,
      });

  /// The message for one debtor, filled in.
  String debtMessage(Debtor d, {required String pharmacy, ReminderTexts? texts}) =>
      fillTemplate((texts ?? ReminderTexts.read(db)).debt, {
        'name': firstName(d.name),
        'pharmacy': pharmacy,
        'amount': _grouped(d.owed),
        'phone': d.phone,
      });

  /// Records that a customer was reminded, for the list's "last reminded" and the audit trail.
  String record(Session session, {required String customerId, required String kind, required String channel, required DateTime now}) {
    if (!session.can('customers')) throw StateError('You may not send reminders to customers');
    if (!const ['refill', 'debt'].contains(kind) || !const ['whatsapp', 'sms'].contains(channel)) {
      throw ArgumentError('Unknown reminder');
    }
    final id = newId();
    db.transaction(() {
      final name = db.select('SELECT name FROM customer WHERE id = ?', [customerId]).first['name']! as String;
      db.execute('INSERT INTO customer_reminder (id, customer_id, kind, channel, at, day, user_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [id, customerId, kind, channel, now.millisecondsSinceEpoch, dayOf(now), session.userId]);
      recordChange(db, now, session.tillCode, 'customer_reminder', id, rowOf(db, 'customer_reminder', id));
      audit(db,
          userId: session.userId,
          action: 'reminder.sent',
          summary: '${kind == 'refill' ? 'Refill' : 'Balance'} reminder to $name by ${channel == 'sms' ? 'SMS' : 'WhatsApp'}',
          entity: 'customer',
          entityId: customerId,
          now: now);
    });
    return id;
  }

  Map<String, DateTime> _lastReminded(String kind) => {
        for (final r in db.select('SELECT customer_id, MAX(at) AS at FROM customer_reminder WHERE kind = ? GROUP BY customer_id', [kind]))
          r['customer_id']! as String: DateTime.fromMillisecondsSinceEpoch(r['at']! as int),
      };
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _niceDay(String day) {
  final d = DateTime.parse(day);
  return '${d.day} ${_months[d.month - 1]}';
}

String _grouped(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
