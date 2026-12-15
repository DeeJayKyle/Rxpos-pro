import '../core/money.dart';

/// The one plain line a report opens with, from its own figures (RxPOS src/reportSummary.ts, the same wording).

int? _pct(int cur, int prev) => prev > 0 ? ((cur - prev) * 100 / prev).round() : null;
String _change(int? p) => p == null ? '' : p == 0 ? 'level on the period before' : '${p > 0 ? 'up' : 'down'} ${p.abs()}% on the period before';
String _ugx(int v) => 'UGX ${shillings(v)}';

/// Sales: "UGX 1,200,000 from 85 sales, up 12% on the period before; Paracetamol 500 mg sold most."
String salesSummary({required int sales, required int prevSales, required int receipts, String? topProduct}) {
  if (receipts == 0) return 'No sales in these dates.';
  final c = _change(_pct(sales, prevSales));
  return '${_ugx(sales)} from $receipts sale${receipts == 1 ? '' : 's'}${c.isEmpty ? '' : ', $c'}'
      '${topProduct == null || topProduct.isEmpty ? '' : '; $topProduct sold most'}.';
}

/// Profit: "A profit of UGX 300,000 (25% of sales), up 4% on the period before."
String profitSummary({required int sales, required int profit, int? margin, int? prevProfit}) {
  if (sales <= 0) return 'No sales in these dates, so no profit yet.';
  final then = prevProfit == null ? '' : ', ${_change(_pct(profit, prevProfit)).isEmpty ? 'the first period with figures' : _change(_pct(profit, prevProfit))}';
  return '${profit >= 0 ? 'A profit of ' : 'A loss of '}${_ugx(profit.abs())}${margin == null ? '' : ' ($margin% of sales)'}$then.';
}

/// Stock: "UGX 4,267,900 of stock at cost; UGX 120,000 has expired."
String stockSummary({required int stockValue, required int expiredValue}) => stockValue > 0
    ? '${_ugx(stockValue)} of stock at cost${expiredValue > 0 ? '; ${_ugx(expiredValue)} has expired' : ''}.'
    : 'No stock in hand.';

/// Sales by product: "Paracetamol 500 mg sold most: 12% of the sales."
String productsSummary({String? topProduct, int? share}) => topProduct == null || topProduct.isEmpty
    ? 'Nothing sold in these dates.'
    : '$topProduct sold most${share == null || share == 0 ? '' : ': $share% of the sales'}.';

/// Sales lines: "340 medicine lines sold in these dates."
String linesSummary(int lines) => lines > 0 ? '$lines medicine line${lines == 1 ? '' : 's'} sold in these dates.' : 'Nothing sold in these dates.';

/// Purchases: "UGX 2,400,000 bought, most from Abacus Pharma."
String purchasesSummary({required int bought, String? topSupplier}) => bought > 0
    ? '${_ugx(bought)} bought${topSupplier == null || topSupplier.isEmpty ? '' : ', most from $topSupplier'}.'
    : 'No deliveries received in these dates.';

/// Expenses: "UGX 450,000 spent; Rent the largest."
String expensesSummary({required int spent, String? topCategory}) => spent > 0
    ? '${_ugx(spent)} spent${topCategory == null || topCategory.isEmpty ? '' : '; $topCategory the largest'}.'
    : 'No expenses in these dates.';
