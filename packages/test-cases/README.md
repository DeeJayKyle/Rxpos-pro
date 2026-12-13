# Shared test cases

Every RxPos Pro app (the Windows and Android till, the cloud, the web portal) runs these same cases, so the money and
stock rules can never differ between versions. Each file is a list of cases with an `input` and the `expect`ed result.

- `money.json`: VAT, line totals, discounts spread over lines, and change.
- `stock.json`: which batches a sale takes stock from (first to expire first out, expired stock, selling more than
  the system shows).
