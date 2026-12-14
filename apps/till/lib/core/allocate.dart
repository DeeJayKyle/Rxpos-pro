// Which batches a sale takes its stock from (packages/test-cases/stock.json).

class BatchStock {
  const BatchStock({required this.id, required this.expiry, required this.qty});
  final String id;
  final String? expiry; // YYYY-MM-DD, null: does not expire
  final int qty;
}

class Allocation {
  const Allocation(this.batchId, this.qty);
  final String batchId;
  final int qty;
  @override
  bool operator ==(Object other) => other is Allocation && other.batchId == batchId && other.qty == qty;
  @override
  int get hashCode => Object.hash(batchId, qty);
  @override
  String toString() => '$batchId x$qty';
}

class AllocationResult {
  const AllocationResult.ok(this.allocations, {this.short = 0})
      : error = null,
        available = 0;
  const AllocationResult.failed(this.error, this.available)
      : allocations = const [],
        short = 0;
  final List<Allocation> allocations;
  final int short; // sold beyond what the system shows (it lands on the newest batch)
  final String? error; // not_enough_stock, no_batch
  final int available;
  bool get ok => error == null;
}

bool isExpired(String? expiry, String today) => expiry != null && expiry.compareTo(today) < 0;

/// First to expire, first out. Expired batches are skipped unless [allowExpired], and even then come after every
/// batch in date. When the batches do not hold enough,
/// the shortfall goes on the newest eligible batch if [allowNegative], and otherwise the sale is refused.
AllocationResult allocate({
  required List<BatchStock> batches,
  required int want,
  required String today,
  required bool allowNegative,
  required bool allowExpired,
}) {
  if (want <= 0) throw ArgumentError('A sale takes at least one unit');
  final indexed = [
    for (var i = 0; i < batches.length; i++)
      if (allowExpired || !isExpired(batches[i].expiry, today)) (i, batches[i]),
  ]..sort((a, b) {
      // expired stock, when it may be sold at all, goes only after every batch still in date
      final xa = isExpired(a.$2.expiry, today), xb = isExpired(b.$2.expiry, today);
      if (xa != xb) return xa ? 1 : -1;
      final ea = a.$2.expiry, eb = b.$2.expiry;
      if (ea != eb) {
        if (ea == null) return 1;
        if (eb == null) return -1;
        return ea.compareTo(eb);
      }
      return a.$1.compareTo(b.$1);
    });
  final eligible = [for (final e in indexed) e.$2];
  final out = <Allocation>[];
  var left = want;
  for (final b in eligible) {
    if (left == 0) break;
    if (b.qty > 0) {
      final take = b.qty < left ? b.qty : left;
      out.add(Allocation(b.id, take));
      left -= take;
    }
  }
  if (left == 0) return AllocationResult.ok(out);
  final available = want - left;
  if (eligible.isEmpty) return AllocationResult.failed('no_batch', available);
  if (!allowNegative) return AllocationResult.failed('not_enough_stock', available);
  // a shortfall lands on the newest batch in date, never on an expired one when there is another
  final inDate = [for (final b in eligible) if (!isExpired(b.expiry, today)) b];
  final last = (inDate.isEmpty ? eligible : inDate).last.id;
  if (out.isNotEmpty && out.last.batchId == last) {
    out[out.length - 1] = Allocation(last, out.last.qty + left);
  } else {
    out.add(Allocation(last, left));
  }
  return AllocationResult.ok(out, short: left);
}
