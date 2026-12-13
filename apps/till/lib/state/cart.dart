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
  });

  factory CartLine.of(ProductHit p, int qty) => CartLine(
        productId: p.id,
        name: p.name,
        unit: p.unit,
        retailPrice: p.retailPrice,
        wholesalePrice: p.wholesalePrice,
        vatRateBp: p.vatRateBp,
        qty: qty,
      );

  final String productId;
  final String name;
  final String unit;
  final int retailPrice;
  final int? wholesalePrice;
  final int vatRateBp;
  final int qty;
  final int pctOff;

  int price(PriceList list) => list == PriceList.wholesale ? (wholesalePrice ?? retailPrice) : retailPrice;

  CartLine copyWith({int? qty, int? pctOff}) => CartLine(
        productId: productId,
        name: name,
        unit: unit,
        retailPrice: retailPrice,
        wholesalePrice: wholesalePrice,
        vatRateBp: vatRateBp,
        qty: qty ?? this.qty,
        pctOff: pctOff ?? this.pctOff,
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

  /// Adds [qty] of [p]; the same medicine twice makes one line.
  Cart add(ProductHit p, int qty) {
    final i = lines.indexWhere((l) => l.productId == p.id);
    if (i >= 0) return setQty(i, lines[i].qty + qty);
    return copyWith(lines: [...lines, CartLine.of(p, qty)], lastAdded: lines.length);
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
