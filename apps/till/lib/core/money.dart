// The money rules every RxPos Pro app shares (packages/test-cases/money.json). Whole shillings only: no doubles.

/// VAT inside a VAT-inclusive [total], at [rateBp] basis points (1800 = 18%), rounded half up.
int vatIncluded(int total, int rateBp) {
  if (total <= 0 || rateBp <= 0) return 0;
  final d = 10000 + rateBp;
  return (2 * total * rateBp + d) ~/ (2 * d);
}

/// [pct] percent of [gross], rounded half up.
int percentOf(int gross, int pct) {
  if (gross <= 0 || pct <= 0) return 0;
  return (2 * gross * pct + 100) ~/ 200;
}

/// Spreads [discount] over [lines] by size. The leftover shillings go to the largest remainders (then the larger line,
/// then the earlier line), so the shares always add up to [discount] and no share is bigger than its line.
List<int> spreadDiscount(List<int> lines, int discount) {
  final sum = lines.fold<int>(0, (a, b) => a + b);
  if (discount <= 0 || sum <= 0) return List<int>.filled(lines.length, 0);
  if (discount > sum) throw ArgumentError('A discount of $discount is more than the $sum it applies to');
  final shares = [for (final g in lines) g * discount ~/ sum];
  var left = discount - shares.fold<int>(0, (a, b) => a + b);
  final order = List<int>.generate(lines.length, (i) => i)
    ..sort((a, b) {
      final ra = lines[a] * discount % sum, rb = lines[b] * discount % sum;
      if (ra != rb) return rb.compareTo(ra);
      if (lines[a] != lines[b]) return lines[b].compareTo(lines[a]);
      return a.compareTo(b);
    });
  for (final i in order) {
    if (left == 0) break;
    shares[i]++;
    left--;
  }
  return shares;
}

/// How an insured sale of [total] splits between the insurer and the client. The co-pay is the greater of [copayFixed]
/// and [copayBp] basis points of the total (rounded half up), never more than the total. The insurer pays the rest, up
/// to [limit] a sale (0: no limit); the client pays anything above the limit as well.
({int insurer, int client}) insuranceSplit(int total, {required int copayBp, int copayFixed = 0, int limit = 0}) {
  if (total <= 0) return (insurer: 0, client: total < 0 ? total : 0);
  final pct = copayBp <= 0 ? 0 : (2 * total * copayBp + 10000) ~/ 20000;
  var copay = pct > copayFixed ? pct : copayFixed;
  if (copay > total) copay = total;
  var insurer = total - copay;
  if (limit > 0 && insurer > limit) insurer = limit;
  return (insurer: insurer, client: total - insurer);
}

/// One line of a sale before it is saved.
class LineInput {
  const LineInput({required this.qty, required this.unitPrice, this.pctOff = 0, this.vatRateBp = 0});
  final int qty;
  final int unitPrice;
  final int pctOff;
  final int vatRateBp;
}

/// The worked-out figures of one line.
class LineFigures {
  const LineFigures({required this.gross, required this.discount, required this.vat, required this.total});
  final int gross;
  final int discount;
  final int vat;
  final int total;
}

/// The worked-out figures of a sale. Totals are sums of the lines, never recomputed from rates.
class SaleFigures {
  const SaleFigures(this.lines);
  final List<LineFigures> lines;
  int get subtotal => lines.fold(0, (a, l) => a + l.gross);
  int get discount => lines.fold(0, (a, l) => a + l.discount);
  int get vat => lines.fold(0, (a, l) => a + l.vat);
  int get total => lines.fold(0, (a, l) => a + l.total);
}

SaleFigures saleFigures(List<LineInput> lines, {int saleDiscount = 0}) {
  final gross = [for (final l in lines) l.qty * l.unitPrice];
  final lineOff = [for (var i = 0; i < lines.length; i++) percentOf(gross[i], lines[i].pctOff)];
  final net = [for (var i = 0; i < lines.length; i++) gross[i] - lineOff[i]];
  final shares = spreadDiscount(net, saleDiscount);
  return SaleFigures([
    for (var i = 0; i < lines.length; i++)
      LineFigures(
        gross: gross[i],
        discount: lineOff[i] + shares[i],
        vat: vatIncluded(net[i] - shares[i], lines[i].vatRateBp),
        total: net[i] - shares[i],
      ),
  ]);
}

enum PayMethod {
  cash('cash', 'Cash'),
  mobileMoney('mobile_money', 'Mobile money'),
  card('card', 'Card'),
  credit('credit', 'Credit');

  const PayMethod(this.code, this.label);
  final String code;
  final String label;
}

/// One way to pay as the pharmacy names it ("MTN MoMo", "Airtel Money", "Bank transfer"), with the type that decides
/// how the till treats it: cash gives change, mobile money can ask the client's phone, credit goes on the client's
/// account, card is any other (card, bank, insurance cheque...). As RxPOS's payment methods by name and type.
class PayOption {
  const PayOption(this.method, [this.name = '']);
  final PayMethod method;
  final String name; // '' shows the type's own name
  String get label => name.trim().isEmpty ? method.label : name.trim();

  /// From RxPOS's and the settings' {name, type}; type is cash, momo or mobile_money, card or other, credit.
  static PayOption? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = switch (j['type']) {
      'cash' => PayMethod.cash,
      'momo' || 'mobile_money' => PayMethod.mobileMoney,
      'credit' => PayMethod.credit,
      'card' || 'other' => PayMethod.card,
      _ => null,
    };
    if (m == null) return null;
    final name = '${j['name'] ?? ''}'.trim();
    return PayOption(m, name == m.label ? '' : name);
  }

  Map<String, Object?> toJson() => {'name': label, 'type': method.code};

  @override
  bool operator ==(Object other) => other is PayOption && other.method == method && other.label == label;
  @override
  int get hashCode => Object.hash(method, label);
}

class PaymentPart {
  const PaymentPart(this.method, this.tendered, {this.reference = '', this.name = ''});
  final PayMethod method;
  final int tendered;
  final String reference;
  final String name; // the pharmacy's name for the method; '' for the type's own
  String get label => name.isEmpty ? method.label : name;
}

/// What is paid so far, what is still due and the change to give. Only cash gives change: the other methods can never
/// take more than what is left to pay.
class Tender {
  Tender(this.total, this.parts);
  final int total;
  final List<PaymentPart> parts;

  int get nonCash => parts.where((p) => p.method != PayMethod.cash).fold(0, (a, p) => a + p.tendered);
  int get cash => parts.where((p) => p.method == PayMethod.cash).fold(0, (a, p) => a + p.tendered);
  int get received => nonCash + cash;
  bool get nonCashTooMuch => nonCash > total;
  bool get paid => !nonCashTooMuch && received >= total;
  int get due => received >= total ? 0 : total - received;
  int get change => paid ? received - total : 0;

  /// The amount each part pays towards the sale (cash minus the change), in order.
  List<int> amounts() {
    var left = total;
    final out = <int>[];
    for (final p in parts.where((p) => p.method != PayMethod.cash)) {
      out.add(p.tendered);
      left -= p.tendered;
    }
    for (final p in parts.where((p) => p.method == PayMethod.cash)) {
      final a = p.tendered < left ? p.tendered : left;
      out.add(a);
      left -= a;
    }
    return out;
  }

  /// The parts in the same order as [amounts].
  List<PaymentPart> get ordered =>
      [...parts.where((p) => p.method != PayMethod.cash), ...parts.where((p) => p.method == PayMethod.cash)];
}

/// 11300 -> "11,300"; -200 -> "−200" (a real minus sign).
String shillings(int amount) {
  final neg = amount < 0;
  final s = (neg ? -amount : amount).toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return neg ? '−$b' : b.toString();
}

/// "11,300" or "11300" or "11 300" -> 11300. Null when it is not a whole number of shillings.
int? parseShillings(String text) {
  final t = text.replaceAll(RegExp(r'[,\s]'), '');
  if (t.isEmpty || !RegExp(r'^\d{1,12}$').hasMatch(t)) return null;
  return int.parse(t);
}

/// "1 sale", "3 sales": a count with the word that fits it, the number grouped like money.
String counted(int n, String one, [String? many]) => '${shillings(n)} ${n == 1 ? one : (many ?? '${one}s')}';

/// A count of a medicine's unit, as people say it: "1 strip", "2 strips", "3 boxes", "5 ml". Units written as
/// measures (ml, mg, g, kg, l, IU) and words that are already plural stay as they are.
String units(int n, String unit) {
  final u = unit.trim();
  if (n == 1 || n == -1 || u.isEmpty) return '${shillings(n)} $u';
  return '${shillings(n)} ${pluralUnit(u)}';
}

/// The plural of a unit word: strip to strips, box to boxes, sachet to sachets; measures and plurals unchanged.
String pluralUnit(String unit) {
  final words = unit.split(' ');
  final last = words.last;
  final lower = last.toLowerCase();
  const measures = {'ml', 'mg', 'g', 'kg', 'l', 'iu', 'mcg', 'cm', 'm'};
  String plural;
  if (measures.contains(lower) || lower.endsWith('s') || !RegExp(r'[a-z]$').hasMatch(lower)) {
    plural = last;
  } else if (lower.endsWith('ch') || lower.endsWith('sh') || lower.endsWith('x') || lower.endsWith('z')) {
    plural = '${last}es';
  } else if (lower.endsWith('y') && !RegExp(r'[aeiou]y$').hasMatch(lower)) {
    plural = '${last.substring(0, last.length - 1)}ies';
  } else {
    plural = '${last}s';
  }
  return [...words.take(words.length - 1), plural].join(' ');
}

/// The same words with a capital first letter, for the start of a cell or a line.
String upFirst(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
