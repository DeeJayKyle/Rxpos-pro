/// Turns a Ugandan phone number as people type it (0772 123456, +256 772 123 456) into 256772123456 for WhatsApp.
/// Returns null when it isn't a number WhatsApp could use.
String? whatsappNumber(String raw, {String country = '256'}) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  String full;
  if (digits.startsWith('00')) {
    full = digits.substring(2);
  } else if (digits.startsWith(country)) {
    full = digits;
  } else if (digits.startsWith('0')) {
    full = country + digits.substring(1);
  } else if (digits.length == 9) {
    full = country + digits;
  } else {
    full = digits;
  }
  return full.length >= 11 && full.length <= 15 ? full : null;
}
