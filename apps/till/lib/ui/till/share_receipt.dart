import 'package:url_launcher/url_launcher.dart';

import '../../core/phone.dart';
import '../../data/database.dart';
import '../../print/receipt.dart';
import '../../core/device.dart';

enum ShareWay { whatsapp, email }

/// The receipt as plain text, for WhatsApp and email. Narrow, so it reads well on a phone.
String receiptMessage(AppDatabase db, String saleId) {
  final r = ReceiptData.load(db, saleId);
  if (r == null) return '';
  final style = readReceiptStyle(db, width: 32);
  return plainText(layoutReceipt(r, style), 32).trimRight();
}

/// Opens WhatsApp or the email app with the receipt filled in. The cashier presses Send there.
/// Returns a message to show when it can't.
Future<String?> shareReceipt(AppDatabase db, String saleId, ShareWay way) async {
  final text = receiptMessage(db, saleId);
  if (text.isEmpty) return 'That sale was not found';
  final row = db.select(
      'SELECT s.number, c.phone FROM sale s LEFT JOIN customer c ON c.id = s.customer_id WHERE s.id = ?', [saleId]);
  final number = row.first['number'] as String;
  final phone = whatsappNumber((row.first['phone'] as String?) ?? '');
  final Uri uri = switch (way) {
    ShareWay.whatsapp => Uri.https('wa.me', phone == null ? '/' : '/$phone', {'text': '```\n$text\n```'}),
    ShareWay.email => Uri(scheme: 'mailto', query: _query({'subject': 'Receipt $number', 'body': text})),
  };
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) return way == ShareWay.whatsapp ? 'WhatsApp could not be opened on this $deviceWord' : 'No email app is set up on this $deviceWord';
  } catch (_) {
    return way == ShareWay.whatsapp ? 'WhatsApp could not be opened on this $deviceWord' : 'No email app is set up on this $deviceWord';
  }
  return null;
}

// mailto needs %20 for spaces, not +, so build the query by hand.
String _query(Map<String, String> q) =>
    q.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&');
