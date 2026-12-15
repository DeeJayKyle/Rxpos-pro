import 'database.dart';

/// Get help: the questions counter staff ask most, answered in RxPos Pro's own words, a search over them, and the
/// support details the pharmacy's provider gives. Pure apart from reading and saving the support details.

class Faq {
  const Faq(this.id, this.question, this.answer);
  final String id;
  final String question;
  final String answer;
}

const faqs = <Faq>[
  Faq('sell', 'How do I make a sale?',
      'Press F1 for the till. Scan a barcode or type part of a name and press Enter. Press F9 to charge, choose how the customer pays, type what was handed over and press Enter.'),
  Faq('hold', 'How do I serve someone else in the middle of a sale?',
      'Press Alt+H to hold the sale. It waits under Held sales, even if the app is closed, and you can carry on with it at any time.'),
  Faq('refund', 'How do I refund a sale or take back part of it?',
      'On the till press F8, or open Returns and refunds. Find the receipt and tick what comes back. The medicines go back into the same batches and the money goes back the way it was paid.'),
  Faq('receipt', 'The receipt does not print.',
      'Check the printer is on, has paper and is connected. In Settings, Tills and printers, press Print a test page. If the test prints, turn on Print a receipt for every sale.'),
  Faq('drawer', 'The cash drawer does not open.',
      'The drawer opens through the receipt printer, so its cable must go into the printer\'s drawer port. In Tills and printers, turn on Open the cash drawer when cash is taken, then press Open the drawer to test it.'),
  Faq('offline', 'The internet is off. Can I keep selling?',
      'Yes. RxPos Pro keeps every sale, delivery and count on this computer and works without the internet.'),
  Faq('pin', 'I forgot my PIN.',
      'Ask the owner or an administrator to set a new PIN for you in Branches, users and roles. After five wrong PINs, that person waits five minutes before trying again.'),
  Faq('lock', 'How do I lock the till when I step away?',
      'Press Ctrl+L. The till locks at once and opens again with your PIN. Nothing in the sale is lost.'),
  Faq('stock', 'Stock on the shelf does not match RxPos Pro.',
      'Count it in Stock count: one shelf or one medicine is enough, and selling can go on. A manager looks over the shortages and extras and posts the count, and then the figures match the shelf.'),
  Faq('delivery', 'How do I receive a delivery?',
      'Open Receive a delivery. Pick the supplier, scan or search each medicine, then type the batch number, expiry, quantity and the cost. Check the totals against the invoice, then save.'),
  Faq('expiry', 'How do I see what is expiring?',
      'Open Expiry and adjustments in the Stock menu. The bell at the top also warns you about expired batches and batches that expire within 30 days. Sell them first, return them to the supplier, or write them off with a reason.'),
  Faq('shift', 'How do I close my shift?',
      'Open Shifts and day close, press Close shift and count the cash in the drawer. RxPos Pro shows what was expected against what you counted, for each way of paying.'),
  Faq('search', 'How do I find a page or a medicine quickly?',
      'Press Ctrl+K anywhere and type. You can open a page, a medicine, a customer or a sale from the same box.'),
  Faq('look', 'How do I change the colours or use dark mode?',
      'Press the palette button at the top and pick a look, or choose Dark or Follow Windows. The owner decides which looks the pharmacy may use in Settings, Look and colours.'),
  Faq('modules', 'A page I need is missing from the menu.',
      'Either your role may not use it, or it is switched off. The owner can switch it on in Settings, Modules on or off, and give your role the right in Branches, users and roles.'),
  Faq('backup', 'How do I keep a backup?',
      'Open Settings, Cloud and backups. RxPos Pro keeps a copy every day in the backups folder. Choose a folder on a flash disk or another drive to keep a second copy away from this computer.'),
  Faq('statements', 'Where are the balance sheet and cash flow statement?',
      'Reports, then Balance sheet and cash flow. Every report can be saved as a PDF.'),
  Faq('problem', 'Something went wrong. How do I tell support?',
      'Open Get help from your name at the top, press Send a report under Problems, say in a few words what happened and send it. The report holds the error and the page, never customers, patients or sales.'),
  Faq('remote', 'How can support look at my screen?',
      'Install AnyDesk, open it and send support the 9-digit address it shows. Only accept a connection you asked for. Support never asks for your PIN or password.'),
];

/// The questions that match [query]: every typed word of 2 letters or more must be in the question or the answer.
/// Questions that hold more of the words come first. An empty search gives them all.
List<Faq> searchFaq(String query, [List<Faq> list = faqs]) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 1).toList();
  if (words.isEmpty) return list;
  final hits = <(Faq, int)>[];
  for (final f in list) {
    final q = f.question.toLowerCase(), a = f.answer.toLowerCase();
    if (!words.every((w) => q.contains(w) || a.contains(w))) continue;
    hits.add((f, words.where(q.contains).length));
  }
  // A stable sort, so equal scores keep the list's own order.
  final indexed = [for (var i = 0; i < hits.length; i++) (hits[i], i)];
  indexed.sort((x, y) => y.$1.$2 != x.$1.$2 ? y.$1.$2 - x.$1.$2 : x.$2 - y.$2);
  return [for (final h in indexed) h.$1.$1];
}

/// How the pharmacy reaches its provider. Set in Get help by the owner until the cloud supplies it.
class SupportDetails {
  const SupportDetails({this.phone = '', this.email = '', this.hours = '', this.remoteHelp = true});
  final String phone;
  final String email;
  final String hours;
  final bool remoteHelp;

  bool get isEmpty => phone.isEmpty && email.isEmpty;

  static SupportDetails read(AppDatabase db) {
    final v = db.setting('support');
    if (v is! Map) return const SupportDetails();
    return SupportDetails(
      phone: '${v['phone'] ?? ''}',
      email: '${v['email'] ?? ''}',
      hours: '${v['hours'] ?? ''}',
      remoteHelp: v['remote_help'] != false,
    );
  }

  /// Saves the details; gives a message when one is not right, null when saved.
  static String? save(AppDatabase db, SupportDetails d) {
    final phone = d.phone.trim(), email = d.email.trim();
    if (phone.isNotEmpty && intlPhone(phone).length < 9) return 'That phone number looks too short.';
    if (email.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) return 'That email address does not look right.';
    if (d.hours.trim().length > 80) return 'Keep the opening hours under 80 letters.';
    db.setSetting('support', {'phone': phone, 'email': email, 'hours': d.hours.trim(), 'remote_help': d.remoteHelp});
    return null;
  }
}

/// A phone number as wa.me and tel: links want it: 2567XXXXXXXX.
String intlPhone(String p) {
  final d = p.replaceAll(RegExp(r'[^\d+]'), '').replaceFirst(RegExp(r'^\+'), '');
  return d.startsWith('0') ? '256${d.substring(1)}' : d;
}

/// The WhatsApp message to support: who is writing and from which version, never any patient or sales data.
String supportMessage({required String pharmacy, required String user, required String version}) =>
    'Hello support, this is ${user.isEmpty ? 'a member of staff' : user} at ${pharmacy.isEmpty ? 'our pharmacy' : pharmacy} (RxPos Pro $version).';
