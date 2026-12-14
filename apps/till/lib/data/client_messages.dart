// Messages & SMS: one message to many clients, by WhatsApp (one press each) or by SMS through the RxPOS cloud, as
// RxPOS's Messages page does. Templates are a setting shared by every till.
import '../core/money.dart';
import 'audit.dart';
import 'backoffice.dart';
import 'care.dart' show normalisePhone;
import 'database.dart';
import 'sales.dart' show Session, newId;

class MessageTemplate {
  const MessageTemplate(this.id, this.name, this.text);
  final String id;
  final String name;
  final String text;
  Map<String, String> toJson() => {'id': id, 'name': name, 'text': text};
}

/// RxPOS's three starters, offered until the pharmacy saves its own.
const starterTemplates = [
  MessageTemplate('tpl-welcome', 'Welcome',
      'Hello {name}, thank you for choosing {pharmacy}. Save this number for medicine questions and refills. Get well soon!'),
  MessageTemplate('tpl-offer', 'Special offer',
      'Hello {name}! This week at {pharmacy}: ask about our offers on vitamins and family care. Visit us or reply on WhatsApp.'),
  MessageTemplate('tpl-holiday', 'Opening hours',
      'Dear {name}, {pharmacy} is open from 8am to 10pm every day, including public holidays. We are here for you.'),
];

/// A client a message can go to: has a phone number WhatsApp and SMS can reach.
class MessageClient {
  const MessageClient(this.id, this.name, this.phone, this.owed);
  final String id;
  final String name;
  final String phone; // as typed
  final int owed;
}

/// Who gets the message, as RxPOS names the groups.
enum MessageAudience {
  all('All clients with a phone'),
  chronic('Chronic-medicine patients'),
  debtors('Clients who owe money'),
  pick('Choose clients…');

  const MessageAudience(this.label);
  final String label;
}

class ClientMessages {
  ClientMessages(this.db);
  final AppDatabase db;
  static const key = 'messages.templates';

  List<MessageTemplate> templates() {
    final saved = db.setting(key);
    if (saved is! List || saved.isEmpty) return starterTemplates;
    return [
      for (final t in saved)
        if (t is Map) MessageTemplate('${t['id']}', '${t['name']}', '${t['text']}'),
    ];
  }

  /// Adds or changes a template; [id] null adds one.
  void saveTemplate(Session session, {String? id, required String name, required String text, DateTime? now}) {
    final n = name.trim(), t = text.trim();
    if (!session.can('settings')) throw BackOfficeRefused('Only someone who may change settings can change templates');
    if (n.isEmpty || t.isEmpty) throw BackOfficeRefused('Give the template a name and a message');
    if (t.length > 640) throw BackOfficeRefused('Keep the message to 640 characters (4 SMS)');
    final list = [...templates()];
    final at = list.indexWhere((x) => x.id == id);
    final tpl = MessageTemplate(id ?? 'tpl-${newId()}', n, t);
    if (at < 0) {
      list.add(tpl);
    } else {
      list[at] = tpl;
    }
    db.transaction(() {
      db.setSetting(key, [for (final x in list) x.toJson()]);
      audit(db, userId: session.userId, action: 'message_template', summary: '${at < 0 ? 'Template added' : 'Template changed'}: $n', now: now);
    });
  }

  void removeTemplate(Session session, String id, {DateTime? now}) {
    if (!session.can('settings')) throw BackOfficeRefused('Only someone who may change settings can change templates');
    final list = templates();
    final gone = list.where((x) => x.id == id).firstOrNull;
    if (gone == null) return;
    db.transaction(() {
      db.setSetting(key, [for (final x in list) if (x.id != id) x.toJson()]);
      audit(db, userId: session.userId, action: 'message_template', summary: 'Template deleted: ${gone.name}', now: now);
    });
  }

  /// Clients with a phone number that can be reached, by name.
  List<MessageClient> withPhone() {
    final owed = {for (final c in Customers(db).list()) c.id: c.owed};
    return [
      for (final r in db.select("SELECT id, name, phone FROM customer WHERE active = 1 AND TRIM(phone) <> '' ORDER BY name COLLATE NOCASE"))
        if (normalisePhone(r['phone']! as String) != null)
          MessageClient(r['id']! as String, r['name']! as String, r['phone']! as String, owed[r['id']] ?? 0),
    ];
  }

  /// The clients in [audience]; [picked] are the ids chosen by hand for [MessageAudience.pick].
  List<MessageClient> audience(MessageAudience audience, {Set<String> picked = const {}}) {
    final all = withPhone();
    switch (audience) {
      case MessageAudience.all:
        return all;
      case MessageAudience.debtors:
        return [for (final c in all) if (c.owed > 0) c];
      case MessageAudience.pick:
        return [for (final c in all) if (picked.contains(c.id)) c];
      case MessageAudience.chronic:
        // Bought a medicine that is refilled (has refill days), or has a prescription with refills.
        final ids = {
          for (final r in db.select('''
            SELECT DISTINCT s.customer_id AS id FROM sale s JOIN sale_line l ON l.sale_id = s.id JOIN product p ON p.id = l.product_id
            WHERE s.customer_id IS NOT NULL AND p.refill_days IS NOT NULL
            UNION SELECT s.customer_id FROM prescription pr JOIN sale s ON s.id = pr.sale_id
            WHERE s.customer_id IS NOT NULL AND pr.refill_days IS NOT NULL'''))
            r['id'] as String?,
        };
        return [for (final c in all) if (ids.contains(c.id)) c];
    }
  }

  /// The message for one client: {name} is their first name; {amount} what they owe.
  static String fill(String text, {required String name, required String pharmacy, int owed = 0, required String date}) => text
      .replaceAll('{name}', name.trim().split(RegExp(r'\s+')).first)
      .replaceAll('{pharmacy}', pharmacy)
      .replaceAll('{amount}', 'UGX ${shillings(owed)}')
      .replaceAll('{date}', date);

  /// How many SMS one message takes (160 characters each).
  static int smsCount(String text) => text.isEmpty ? 1 : (text.length + 159) ~/ 160;

  /// Notes in the audit log that messages went out, as RxPOS does.
  void recordSent(Session session, {required String channel, required int sent, required int of, DateTime? now}) => audit(db,
      userId: session.userId,
      action: 'client_messages',
      summary: channel == 'sms' ? 'Client messages sent (SMS): $sent of $of' : 'Client messages sent (WhatsApp): $of clients',
      now: now);
}
