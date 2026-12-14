import '../core/directions.dart';
import '../core/money.dart';
import '../data/catalog.dart';

class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.unit,
    required this.retailPrice,
    required this.wholesalePrice,
    required this.vatRateBp,
    required this.qty,
    this.pctOff = 0,
    this.packSize = 1,
    String? baseUnit,
    int? unitRetail,
    this.unitWholesale,
    this.packs = const [],
    this.loose = true,
    this.kit,
    this.told = false,
    this.directions,
    this.priceOverride,
  })  : baseUnit = baseUnit ?? unit,
        unitRetail = unitRetail ?? retailPrice;

  /// A line of [p], by the [pack] when one is given, else one unit at a time.
  factory CartLine.of(ProductHit p, int qty, {Pack? pack}) => CartLine(
        productId: p.id,
        name: p.name,
        unit: pack?.name ?? p.unit,
        retailPrice: pack?.price(PriceList.retail, p.retailPrice, p.wholesalePrice) ?? p.retailPrice,
        wholesalePrice: pack == null ? p.wholesalePrice : pack.price(PriceList.wholesale, p.retailPrice, p.wholesalePrice),
        vatRateBp: p.vatRateBp,
        qty: qty,
        packSize: pack?.size ?? 1,
        baseUnit: p.unit,
        unitRetail: p.retailPrice,
        unitWholesale: p.wholesalePrice,
        packs: p.packs,
        loose: p.loose,
        kit: p.kit,
      );

  final KitInfo? kit; // set when the line is a kit: what goes in it, for this sale
  final bool told; // the cashier ticked that the client was given the kit's warning
  final Directions? directions; // how to take it, for the receipt and a label
  final String productId;
  final String name;
  final String unit; // what qty counts: the pack's name, or the single unit
  final int retailPrice; // of one of what qty counts
  final int? wholesalePrice;
  final int vatRateBp;
  final int qty;
  final int pctOff;
  final int packSize; // units in one of what qty counts; 1 when sold loose
  final String baseUnit; // the single unit stock is counted in
  final int unitRetail;
  final int? unitWholesale;
  final List<Pack> packs; // the medicine's packs, to switch between
  final bool loose;

  /// A price typed at the till by someone who may change prices, in place of the list price; null: the list price.
  final int? priceOverride;

  /// The list price, before any price typed at the till.
  int listPrice(PriceList list) => list == PriceList.wholesale ? (wholesalePrice ?? retailPrice) : retailPrice;

  /// Units of stock the line takes.
  int get units => qty * packSize;
  bool get byPack => packSize > 1;

  int price(PriceList list) => priceOverride ?? listPrice(list);

  /// The ways this line can be sold: single units (null) when the medicine is sold loose, then each pack.
  List<Pack?> get choices => [if (loose || packs.isEmpty) null, ...packs];

  /// The same medicine sold by [pack] (null: single units), one of it.
  CartLine withPack(Pack? pack) => CartLine(
        productId: productId,
        name: name,
        unit: pack?.name ?? baseUnit,
        retailPrice: pack?.price(PriceList.retail, unitRetail, unitWholesale) ?? unitRetail,
        wholesalePrice: pack == null ? unitWholesale : pack.price(PriceList.wholesale, unitRetail, unitWholesale),
        vatRateBp: vatRateBp,
        qty: 1,
        pctOff: pctOff,
        packSize: pack?.size ?? 1,
        baseUnit: baseUnit,
        unitRetail: unitRetail,
        unitWholesale: unitWholesale,
        packs: packs,
        loose: loose,
        kit: kit,
        told: told,
        directions: directions,
      );

  CartLine copyWith({int? qty, int? pctOff, KitInfo? kit, bool? told, Directions? directions, bool noDirections = false,
          int? priceOverride, bool listPriceAgain = false}) =>
      CartLine(
        productId: productId,
        name: name,
        unit: unit,
        retailPrice: retailPrice,
        wholesalePrice: wholesalePrice,
        vatRateBp: vatRateBp,
        qty: qty ?? this.qty,
        pctOff: pctOff ?? this.pctOff,
        packSize: packSize,
        baseUnit: baseUnit,
        unitRetail: unitRetail,
        unitWholesale: unitWholesale,
        packs: packs,
        loose: loose,
        kit: kit ?? this.kit,
        told: told ?? this.told,
        directions: noDirections ? null : (directions ?? this.directions),
        priceOverride: listPriceAgain ? null : (priceOverride ?? this.priceOverride),
      );

  /// Units of [id] this line takes from stock: its own, or what its kits use of it.
  int unitsOf(String id) {
    final k = kit;
    if (k == null) return productId == id ? units : 0;
    return k.parts.where((p) => p.productId == id).fold(0, (a, p) => a + qty * p.qty);
  }

  Map<String, Object?> toJson() => {
        'productId': productId,
        'name': name,
        'unit': unit,
        'retailPrice': retailPrice,
        'wholesalePrice': wholesalePrice,
        'vatRateBp': vatRateBp,
        'qty': qty,
        'pctOff': pctOff,
        'packSize': packSize,
        'baseUnit': baseUnit,
        'unitRetail': unitRetail,
        'unitWholesale': unitWholesale,
        'packs': [for (final k in packs) k.toJson()],
        'loose': loose,
        if (kit != null) 'kit': kit!.toJson(),
        if (told) 'told': true,
        if (directions != null) 'directions': directions!.toJson(),
        if (priceOverride != null) 'priceOverride': priceOverride,
      };

  factory CartLine.fromJson(Map<String, Object?> j) => CartLine(
        productId: j['productId']! as String,
        name: j['name']! as String,
        unit: j['unit']! as String,
        retailPrice: j['retailPrice']! as int,
        wholesalePrice: j['wholesalePrice'] as int?,
        vatRateBp: j['vatRateBp']! as int,
        qty: j['qty']! as int,
        pctOff: (j['pctOff'] as int?) ?? 0,
        packSize: (j['packSize'] as int?) ?? 1,
        baseUnit: j['baseUnit'] as String?,
        unitRetail: j['unitRetail'] as int?,
        unitWholesale: j['unitWholesale'] as int?,
        packs: [
          for (final k in (j['packs'] as List<Object?>? ?? const []))
            Pack.fromJson((k! as Map<Object?, Object?>).cast<String, Object?>()),
        ],
        loose: (j['loose'] as bool?) ?? true,
        kit: KitInfo.fromJson(j['kit']),
        told: (j['told'] as bool?) ?? false,
        directions: j['directions'] is Map ? Directions.fromJson((j['directions']! as Map<Object?, Object?>).cast<String, Object?>()) : null,
        priceOverride: j['priceOverride'] as int?,
      );
}

class Customer {
  const Customer(this.id, this.name);
  final String id;
  final String name;
}

/// The insurer and scheme a sale is billed to, with the scheme's terms as they stood when it was chosen.
class CartInsurance {
  const CartInsurance({
    required this.insurerId,
    required this.insurerName,
    required this.schemeId,
    required this.schemeName,
    required this.copayBp,
    this.copayFixed = 0,
    this.limit = 0,
    this.memberNo = '',
  });
  final String insurerId;
  final String insurerName;
  final String schemeId;
  final String schemeName;
  final int copayBp;
  final int copayFixed;
  final int limit;
  final String memberNo;

  CartInsurance withMemberNo(String no) => CartInsurance(
      insurerId: insurerId, insurerName: insurerName, schemeId: schemeId, schemeName: schemeName,
      copayBp: copayBp, copayFixed: copayFixed, limit: limit, memberNo: no);

  Map<String, Object?> toJson() => {
        'insurerId': insurerId, 'insurerName': insurerName, 'schemeId': schemeId, 'schemeName': schemeName,
        'copayBp': copayBp, 'copayFixed': copayFixed, 'limit': limit, 'memberNo': memberNo,
      };

  static CartInsurance? fromJson(Object? o) {
    if (o is! Map) return null;
    final j = o.cast<String, Object?>();
    return CartInsurance(
      insurerId: j['insurerId']! as String,
      insurerName: (j['insurerName'] as String?) ?? '',
      schemeId: j['schemeId']! as String,
      schemeName: (j['schemeName'] as String?) ?? '',
      copayBp: (j['copayBp'] as int?) ?? 0,
      copayFixed: (j['copayFixed'] as int?) ?? 0,
      limit: (j['limit'] as int?) ?? 0,
      memberNo: (j['memberNo'] as String?) ?? '',
    );
  }
}

/// A voucher put on the sale. It is checked again when the sale is saved.
class CartVoucher {
  const CartVoucher({required this.id, required this.code, required this.worth, this.customerId});
  final String id;
  final String code;
  final int worth;
  final String? customerId; // set when the voucher is for one client only
}

/// The sale being rung up. Immutable: every change makes a new cart.
/// What the controlled-drug register needs about a sale, asked for before it is charged.
class CartRegister {
  const CartRegister({required this.patient, required this.patientId, required this.prescriber, this.prescriberReg = '',
      required this.rxNo, this.facility = '', required this.issuedOn});
  final String patient;
  final String patientId; // national ID or phone
  final String prescriber;
  final String prescriberReg;
  final String rxNo; // the number on the prescription
  final String facility;
  final String issuedOn; // YYYY-MM-DD

  /// What is still missing, or null when it is complete.
  String? get missing {
    if (patient.trim().length < 2) return "the patient's name";
    if (patientId.trim().length < 4) return "the patient's ID or phone";
    if (prescriber.trim().length < 2) return 'the prescriber';
    if (rxNo.trim().isEmpty) return 'the prescription number';
    if (DateTime.tryParse(issuedOn) == null) return 'the date on the prescription';
    return null;
  }
}

/// A past sale being corrected on the till: when paid, it is taken back in full and this cart is saved in its place.
class CartEditing {
  const CartEditing({required this.saleId, required this.number, required this.reason});
  final String saleId;
  final String number;
  final String reason;
  Map<String, Object?> toJson() => {'saleId': saleId, 'number': number, 'reason': reason};
  static CartEditing? fromJson(Object? j) => j is Map
      ? CartEditing(saleId: j['saleId']! as String, number: (j['number'] as String?) ?? '', reason: (j['reason'] as String?) ?? '')
      : null;
}

/// The prescription a sale is dispensing: a waiting one brought in earlier, a refill of one dispensed before, or a
/// new one typed at the till. Saved with the sale as its prescription.
class CartRx {
  const CartRx({
    this.pendingId,
    this.refillOf,
    required this.patient,
    this.patientId = '',
    required this.prescriber,
    this.prescriberReg = '',
    this.rxNo = '',
    this.facility = '',
    required this.issuedOn,
    this.diagnosis = '',
    this.refillsAllowed = 0,
    this.refillDays,
    this.note = '',
    this.label = '',
  });
  final String? pendingId;
  final String? refillOf;
  final String patient;
  final String patientId;
  final String prescriber;
  final String prescriberReg;
  final String rxNo;
  final String facility;
  final String issuedOn;
  final String diagnosis;
  final int refillsAllowed;
  final int? refillDays;
  final String note;
  final String label; // what the till shows: "Refill 2 of 3", "Waiting prescription"

  Map<String, Object?> toJson() => {
        'pendingId': pendingId, 'refillOf': refillOf, 'patient': patient, 'patientId': patientId, 'prescriber': prescriber,
        'prescriberReg': prescriberReg, 'rxNo': rxNo, 'facility': facility, 'issuedOn': issuedOn, 'diagnosis': diagnosis,
        'refillsAllowed': refillsAllowed, 'refillDays': refillDays, 'note': note, 'label': label,
      };
  static CartRx? fromJson(Object? j) => j is Map
      ? CartRx(
          pendingId: j['pendingId'] as String?,
          refillOf: j['refillOf'] as String?,
          patient: (j['patient'] as String?) ?? '',
          patientId: (j['patientId'] as String?) ?? '',
          prescriber: (j['prescriber'] as String?) ?? '',
          prescriberReg: (j['prescriberReg'] as String?) ?? '',
          rxNo: (j['rxNo'] as String?) ?? '',
          facility: (j['facility'] as String?) ?? '',
          issuedOn: (j['issuedOn'] as String?) ?? '',
          diagnosis: (j['diagnosis'] as String?) ?? '',
          refillsAllowed: (j['refillsAllowed'] as int?) ?? 0,
          refillDays: j['refillDays'] as int?,
          note: (j['note'] as String?) ?? '',
          label: (j['label'] as String?) ?? '',
        )
      : null;
}

class Cart {
  const Cart({
    this.lines = const [],
    this.priceList = PriceList.retail,
    this.customer,
    this.saleDiscount = 0,
    this.lastAdded,
    this.quoteId,
    this.insurance,
    this.voucher,
    this.pointsUsed = 0,
    this.pointWorth = 0,
    this.register,
    this.expiredReason,
    this.creditReason,
    this.editing,
    this.rx,
  });

  /// The prescription this sale dispenses, when it comes from one.
  final CartRx? rx;

  /// Set when this cart corrects a past sale.
  final CartEditing? editing;

  /// Why this sale may pass the client's credit limit, given by a seller who may not decide that alone.
  final String? creditReason;

  /// The controlled-drug register details, filled in before charging a sale with a controlled medicine.
  final CartRegister? register;

  /// Why expired stock is being sold on this sale, given at the till; null: only stock in date is sold.
  final String? expiredReason;

  /// Rewards come off after the discounts and before tax: the voucher first, then the points. They are kept apart
  /// from the staff discount, so role limits and discount reports never count them. Never kept with a held sale.
  final CartVoucher? voucher;
  final int pointsUsed; // loyalty points the client chose to spend
  final int pointWorth; // what one point takes off, as the rules stood when they were applied

  final CartInsurance? insurance; // null: not insured
  final String? quoteId; // set when the sale was loaded from a quotation, which is marked sold with it
  final List<CartLine> lines;
  final PriceList priceList;
  final Customer? customer; // null: walk-in
  final int saleDiscount;
  final int? lastAdded; // index of the line added or changed last

  bool get isEmpty => lines.isEmpty;
  bool get isNotEmpty => lines.isNotEmpty;

  /// What the insurer pays (0 when not insured).
  int get insurerShare {
    final i = insurance;
    if (i == null) return 0;
    return insuranceSplit(figures.total, copayBp: i.copayBp, copayFixed: i.copayFixed, limit: i.limit).insurer;
  }

  /// What the client pays at the till: the whole total, or what the insurer leaves.
  int get clientDue => figures.total - insurerShare;

  List<LineInput> get _inputs =>
      [for (final l in lines) LineInput(qty: l.qty, unitPrice: l.price(priceList), pctOff: l.pctOff, vatRateBp: l.vatRateBp)];

  /// What the sale comes to after the discounts and before any reward.
  int get beforeRewards => saleFigures(_inputs, saleDiscount: saleDiscount).total;

  /// What the voucher takes off: its worth, never more than the sale. Any value left over is lost.
  int get voucherOff {
    final v = voucher;
    if (v == null) return 0;
    final base = beforeRewards;
    return v.worth < base ? v.worth : base;
  }

  /// The points actually spent: never more than what is left of the sale after the voucher.
  int get pointsSpent {
    if (pointsUsed <= 0 || pointWorth <= 0) return 0;
    final room = (beforeRewards - voucherOff) ~/ pointWorth;
    return pointsUsed < room ? pointsUsed : room;
  }

  int get pointsOff => pointsSpent * pointWorth;
  int get rewards => voucherOff + pointsOff;
  bool get hasRewards => voucher != null || pointsUsed > 0;

  SaleFigures get figures => saleFigures(_inputs, saleDiscount: saleDiscount + rewards);

  Cart copyWith({
    List<CartLine>? lines,
    PriceList? priceList,
    Customer? customer,
    bool walkIn = false,
    int? saleDiscount,
    int? lastAdded,
    bool clearLast = false,
    String? quoteId,
    CartInsurance? insurance,
    bool notInsured = false,
    CartVoucher? voucher,
    bool noVoucher = false,
    int? pointsUsed,
    int? pointWorth,
    CartRegister? register,
    bool noRegister = false,
    String? expiredReason,
    bool noExpiredReason = false,
    String? creditReason,
    CartEditing? editing,
    bool noEditing = false,
    CartRx? rx,
    bool noRx = false,
  }) {
    final nextCustomer = walkIn ? null : (customer ?? this.customer);
    // A new client never spends the last one's points, nor a voucher that was for someone else.
    final sameClient = nextCustomer?.id == this.customer?.id;
    var v = noVoucher ? null : (voucher ?? this.voucher);
    if (!sameClient && v?.customerId != null && v!.customerId != nextCustomer?.id) v = null;
    return Cart(
      lines: lines ?? this.lines,
      priceList: priceList ?? this.priceList,
      customer: nextCustomer,
      saleDiscount: saleDiscount ?? this.saleDiscount,
      lastAdded: clearLast ? null : (lastAdded ?? this.lastAdded),
      quoteId: quoteId ?? this.quoteId,
      insurance: notInsured ? null : (insurance ?? this.insurance),
      voucher: v,
      pointsUsed: sameClient ? (pointsUsed ?? this.pointsUsed) : 0,
      pointWorth: pointWorth ?? this.pointWorth,
      register: noRegister ? null : (register ?? this.register),
      expiredReason: noExpiredReason ? null : (expiredReason ?? this.expiredReason),
      creditReason: sameClient ? (creditReason ?? this.creditReason) : creditReason,
      editing: noEditing ? null : (editing ?? this.editing),
      rx: noRx ? null : (rx ?? this.rx),
    );
  }

  Cart withVoucher(CartVoucher? v) => v == null ? copyWith(noVoucher: true) : copyWith(voucher: v);
  Cart withPoints(int points, int worth) => copyWith(pointsUsed: points < 0 ? 0 : points, pointWorth: worth);

  /// Adds [qty] of [p], by [pack] when given; the same medicine sold the same way twice makes one line.
  Cart add(ProductHit p, int qty, {Pack? pack}) {
    final size = pack?.size ?? 1;
    final i = lines.indexWhere((l) => l.productId == p.id && l.packSize == size);
    if (i >= 0) return setQty(i, lines[i].qty + qty);
    return copyWith(lines: [...lines, CartLine.of(p, qty, pack: pack)], lastAdded: lines.length);
  }

  /// Sells line [index] by [pack] instead (null: single units). Another line of the same medicine sold that way
  /// takes this one in.
  Cart setPack(int index, Pack? pack) {
    if (index < 0 || index >= lines.length) return this;
    final size = pack?.size ?? 1;
    final l = lines[index];
    if (l.packSize == size) return this;
    final other = lines.indexWhere((x) => x.productId == l.productId && x.packSize == size);
    if (other >= 0) {
      final next = [...lines]..removeAt(index);
      final j = other > index ? other - 1 : other;
      next[j] = next[j].copyWith(qty: next[j].qty + 1);
      return _keepDiscountValid(copyWith(lines: next, lastAdded: j));
    }
    final next = [...lines]..[index] = l.withPack(pack);
    return _keepDiscountValid(copyWith(lines: next, lastAdded: index));
  }

  /// Units of [productId] in the cart, all lines together, kits included.
  int unitsOf(String productId) => lines.fold(0, (a, l) => a + l.unitsOf(productId));

  /// Line [index] becomes [replacement] (a cheaper medicine that is the same thing): the same amount, in the same pack
  /// when it has one that size, and the same directions. A discount on the old line does not carry over.
  Cart swapLine(int index, ProductHit replacement) {
    if (index < 0 || index >= lines.length) return this;
    final old = lines[index];
    Pack? pack;
    for (final k in replacement.packs) {
      if (k.size == old.packSize) pack = k;
    }
    final line = (old.packSize > 1 && pack != null ? CartLine.of(replacement, old.qty, pack: pack) : CartLine.of(replacement, old.units))
        .copyWith(directions: old.directions);
    final next = [...lines]..[index] = line;
    return _keepDiscountValid(copyWith(lines: next, lastAdded: index));
  }

  /// For this sale only: [replacement] goes in kit line [index] in place of its part [part].
  Cart swapKitPart(int index, int part, ProductHit replacement) {
    if (index < 0 || index >= lines.length) return this;
    final k = lines[index].kit;
    if (k == null || part < 0 || part >= k.parts.length) return this;
    final old = k.parts[part];
    if (old.isService || replacement.kit != null) return this;
    final originalName = old.swappedFrom.isEmpty ? old.name : old.swappedFrom;
    final originalId = old.originalId ?? old.productId;
    final back = replacement.id == originalId;
    final next = [...k.parts]
      ..[part] = KitPart(productId: replacement.id, name: replacement.name, qty: old.qty,
          swappedFrom: back ? '' : originalName, originalId: back ? null : originalId);
    final lines2 = [...lines]..[index] = lines[index].copyWith(kit: k.withParts(next));
    return copyWith(lines: lines2, lastAdded: index);
  }

  /// Ticks (or unticks) that the client was given kit line [index]'s warning.
  Cart setTold(int index, bool told) {
    if (index < 0 || index >= lines.length) return this;
    final lines2 = [...lines]..[index] = lines[index].copyWith(told: told);
    return copyWith(lines: lines2);
  }

  /// Sets (or with null, clears) how line [index] is to be taken. Kits take none.
  Cart setDirections(int index, Directions? d) {
    if (index < 0 || index >= lines.length || lines[index].kit != null) return this;
    final lines2 = [...lines]..[index] = d == null ? lines[index].copyWith(noDirections: true) : lines[index].copyWith(directions: d);
    return copyWith(lines: lines2);
  }

  Cart setQty(int index, int qty) {
    if (index < 0 || index >= lines.length) return this;
    if (qty <= 0) return remove(index);
    final next = [...lines]..[index] = lines[index].copyWith(qty: qty);
    return _keepDiscountValid(copyWith(lines: next, lastAdded: index));
  }

  Cart setPctOff(int index, int pct) {
    if (index < 0 || index >= lines.length) return this;
    final next = [...lines]..[index] = lines[index].copyWith(pctOff: pct.clamp(0, 100));
    return _keepDiscountValid(copyWith(lines: next, lastAdded: index));
  }

  /// Sets the line's price to [price] exactly (no % off), or back to the list price when [price] is null.
  Cart setPrice(int index, int? price) {
    if (index < 0 || index >= lines.length) return this;
    final l = lines[index];
    final next = [...lines]
      ..[index] = price == null || price == l.listPrice(priceList)
          ? l.copyWith(pctOff: 0, listPriceAgain: true)
          : l.copyWith(pctOff: 0, priceOverride: price);
    return _keepDiscountValid(copyWith(lines: next, lastAdded: index));
  }

  Cart remove(int index) {
    if (index < 0 || index >= lines.length) return this;
    final next = [...lines]..removeAt(index);
    return _keepDiscountValid(copyWith(lines: next, clearLast: true));
  }

  /// A sale discount can never be more than what is left after the line discounts.
  Cart _keepDiscountValid(Cart c) {
    final base = Cart(lines: c.lines, priceList: c.priceList).figures.total;
    return c.saleDiscount > base ? c.copyWith(saleDiscount: base) : c;
  }

  Cart withPriceList(PriceList list) => _keepDiscountValid(copyWith(priceList: list));
  Cart withSaleDiscount(int amount) => _keepDiscountValid(copyWith(saleDiscount: amount < 0 ? 0 : amount));

  Map<String, Object?> toJson() => {
        'lines': [for (final l in lines) l.toJson()],
        'priceList': priceList.name,
        'customerId': customer?.id,
        'customerName': customer?.name,
        'saleDiscount': saleDiscount,
        if (quoteId != null) 'quoteId': quoteId,
        if (insurance != null) 'insurance': insurance!.toJson(),
        if (editing != null) 'editing': editing!.toJson(),
        if (rx != null) 'rx': rx!.toJson(),
      };

  factory Cart.fromJson(Map<String, Object?> j) {
    final lines = (j['lines'] as List<Object?>? ?? const [])
        .map((e) => CartLine.fromJson((e! as Map<Object?, Object?>).cast<String, Object?>()))
        .toList();
    final cid = j['customerId'] as String?;
    return Cart(
      lines: lines,
      priceList: j['priceList'] == 'wholesale' ? PriceList.wholesale : PriceList.retail,
      customer: cid == null ? null : Customer(cid, (j['customerName'] as String?) ?? ''),
      saleDiscount: (j['saleDiscount'] as int?) ?? 0,
      quoteId: j['quoteId'] as String?,
      insurance: CartInsurance.fromJson(j['insurance']),
      editing: CartEditing.fromJson(j['editing']),
      rx: CartRx.fromJson(j['rx']),
    );
  }
}
