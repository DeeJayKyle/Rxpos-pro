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
      );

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

  /// Units of stock the line takes.
  int get units => qty * packSize;
  bool get byPack => packSize > 1;

  int price(PriceList list) => list == PriceList.wholesale ? (wholesalePrice ?? retailPrice) : retailPrice;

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
      );

  CartLine copyWith({int? qty, int? pctOff}) => CartLine(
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
      );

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
      );
}

class Customer {
  const Customer(this.id, this.name);
  final String id;
  final String name;
}

/// The sale being rung up. Immutable: every change makes a new cart.
class Cart {
  const Cart({
    this.lines = const [],
    this.priceList = PriceList.retail,
    this.customer,
    this.saleDiscount = 0,
    this.lastAdded,
    this.quoteId,
  });

  final String? quoteId; // set when the sale was loaded from a quotation, which is marked sold with it
  final List<CartLine> lines;
  final PriceList priceList;
  final Customer? customer; // null: walk-in
  final int saleDiscount;
  final int? lastAdded; // index of the line added or changed last

  bool get isEmpty => lines.isEmpty;

  SaleFigures get figures => saleFigures(
        [for (final l in lines) LineInput(qty: l.qty, unitPrice: l.price(priceList), pctOff: l.pctOff, vatRateBp: l.vatRateBp)],
        saleDiscount: saleDiscount,
      );

  Cart copyWith({
    List<CartLine>? lines,
    PriceList? priceList,
    Customer? customer,
    bool walkIn = false,
    int? saleDiscount,
    int? lastAdded,
    bool clearLast = false,
    String? quoteId,
  }) =>
      Cart(
        lines: lines ?? this.lines,
        priceList: priceList ?? this.priceList,
        customer: walkIn ? null : (customer ?? this.customer),
        saleDiscount: saleDiscount ?? this.saleDiscount,
        lastAdded: clearLast ? null : (lastAdded ?? this.lastAdded),
        quoteId: quoteId ?? this.quoteId,
      );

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

  /// Units of [productId] in the cart, all lines together.
  int unitsOf(String productId) => lines.where((l) => l.productId == productId).fold(0, (a, l) => a + l.units);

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
    );
  }
}
