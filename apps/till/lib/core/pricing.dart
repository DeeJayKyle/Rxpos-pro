/// Prices from costs: a markup on the cost, rounded up so the till never sells a shilling under it.
library;

/// The cost plus [markupPct] percent, rounded up to a whole [roundTo] shillings (1 for none).
int priceFromCost(int cost, int markupPct, {int roundTo = 1}) {
  if (cost <= 0) return 0;
  final raw = cost * (100 + markupPct);
  final shillings = (raw + 99) ~/ 100; // up to the next shilling
  final step = roundTo < 1 ? 1 : roundTo;
  return ((shillings + step - 1) ~/ step) * step;
}

/// What the price keeps after the cost, as a percent of the price. Null when either is unknown.
int? marginOf(int price, int cost) => price <= 0 || cost <= 0 ? null : ((price - cost) * 100 / price).round();

/// The lowest price, rounded up to [roundTo], that keeps at least [marginPct] percent of itself after [cost].
int priceForMargin(int cost, int marginPct, {int roundTo = 1}) {
  if (cost <= 0) return 0;
  final m = marginPct.clamp(0, 95);
  final raw = (cost * 100 + (100 - m) - 1) ~/ (100 - m);
  final step = roundTo < 1 ? 1 : roundTo;
  return ((raw + step - 1) ~/ step) * step;
}
