/// A delivery checked by scanning each pack against its purchase order (RxPOS's delivery check, src/deliverycheck.ts
/// `checkSummary`): what is short of the order, more than it, and not on it at all. Nothing here refuses a delivery;
/// the lines are shown before saving, so a missing carton is found while the driver is still there.
class ScannedLine {
  const ScannedLine({required this.name, required this.onOrder, required this.packs, required this.scanned});
  final String name;
  final bool onOrder;
  final int packs; // packs on the line, as typed
  final int scanned; // packs scanned
}

/// The lines worth a second look. Empty when nothing was scanned (the delivery was checked by eye) or all match.
List<String> scanCheck(List<ScannedLine> lines) {
  if (!lines.any((l) => l.scanned > 0)) return const [];
  String packs(int n) => '$n pack${n == 1 ? '' : 's'}';
  return [
    for (final l in lines)
      if (l.onOrder && l.packs > 0 && l.scanned < l.packs)
        '${l.name}: ${l.scanned} of ${packs(l.packs)} scanned, ${l.packs - l.scanned} short. Is a carton missing?'
      else if (l.onOrder && l.scanned > l.packs)
        '${l.name}: ${l.scanned} scanned, more than the ${packs(l.packs)} on the line.'
      else if (!l.onOrder && l.scanned > 0)
        '${l.name}: ${packs(l.scanned)} scanned, not on the purchase order.',
  ];
}
