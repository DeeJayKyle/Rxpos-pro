# RxPos Pro data model and stock ledger rules

This is the contract every RxPos Pro app follows: the Windows till first, then Android and the web portal. The numbered SQL
steps in `packages/schema/migrations/` are the one source for the tables (a new database runs every step; an older one
runs only the steps it lacks, each in its own transaction, so no data is lost when the app is updated), and `packages/test-cases` holds the cases every app must
pass, so the versions can never drift apart.

## Basics

| Thing | Rule |
| --- | --- |
| Money | Whole Uganda shillings, stored as integers. No floating point anywhere money is counted. |
| Quantities | Integers in the unit the medicine is sold in (strip, bottle, sachet). Splitting packs comes later as a unit table, added by a migration. |
| Times | Milliseconds since 1970 UTC. Each document also stores its local day (`YYYY-MM-DD`, Kampala time) for day close and reports. |
| Ids | UUIDv7 (time-ordered), made on the device, so two tills never clash and nothing waits for the cloud. |
| Document numbers | Till prefix plus a counter per till: `W1-000124`. Counted inside the same transaction as the document, so no gaps or repeats. |
| VAT | Prices include VAT. Rates are stored in basis points (1800 = 18%). VAT in a line = round(line total x rate / (10000 + rate)). Exempt is 0. |
| Rounding | Half up, to the shilling, once per line. Totals are sums of lines, never recomputed from rates. |

## The stock ledger

Stock is never typed in or overwritten. Every change is a movement, and the stock of a batch is the sum of its
movements.

1. **Append only.** The database refuses any edit or delete of a movement (a trigger aborts it).
2. **Mistakes are reversed, not edited.** A void or correction adds movements with the opposite sign that point back to
   the ones they undo (`reverses_id`). Each movement can be reversed once.
3. **One document, one transaction.** A sale, its lines, its payments, its stock movements, its document number and its
   change records are written together or not at all. A power cut leaves either the whole sale or nothing.
4. **A running quantity per batch.** `batch.qty` is kept by a trigger on every movement, so the till reads stock in one
   lookup. A recheck compares it with the sum of movements and reports any difference (it should always be zero).
5. **First to expire, first out.** A sale takes stock from the batch that expires first. Expired batches are skipped
   unless the administrator allows selling them.
6. **Selling more than the system shows.** Allowed by default with a warning, because the shelf can be right when the
   computer is wrong (an unrecorded delivery). The shortfall lands on the newest batch, which goes below zero and shows
   in the stock problems report. The administrator can switch this off, and then the sale is refused.
7. **Counts freeze what was expected.** A stock count records the expected quantity at the moment it starts and posts
   only the difference, so sales during the count are not lost.
8. **Closed days are locked.** After day close, no movement can be dated in that day. Corrections go into today.

Movement kinds: `receive`, `sale`, `sale_return`, `adjust`, `count`, `transfer_out`, `transfer_in`, `expire`,
`reverse`.

## Documents

- **Sale**: number, till, cashier, customer (or walk-in), price list (retail or wholesale), lines, payments, totals.
  A sale is never changed after it is saved. A void is its own record (`sale_void`) with its reversing movements.
- **Held sale**: a cart saved for later. It touches no stock and no money until it is paid.
- **Payment**: cash, mobile money, card or credit. A sale can be split across several. Cash records what was handed
  over, so change is exact. The payments of a sale must add up to its total.
- **Sale line**: copies the name, price and VAT rate at the moment of sale, so later price changes never rewrite history.
  A sale discount is spread over the lines by size, with the leftover shillings going to the largest lines, so lines
  always add up to the total exactly.

## People, PINs and the audit log

- Everyone signs in with their own 4 to 8 digit PIN. Only a salted PBKDF2-SHA256 hash is kept. Easy PINs (one digit
  repeated, runs like 1234) are refused.
- Five wrong PINs lock that name for five minutes and are written to the audit log. A new PIN from the owner lifts it.
- What each role may do is a list of permissions the administrator ticks. The owner always has every permission, and
  the last active owner can't be removed or demoted, so the pharmacy can never lock itself out.
- `audit_log` is append-only: sign-ins, wrong PINs, people, roles, settings, refunds, voids and day closes.
- Shifts, returns, refunds and quotations get their own immutable tables (step 2). A return can never take back more
  than was sold on that sale line, in quantity or in money, and the day can't close while a shift is open.

## Change records (for sync)

Every document saved writes one change record in the same transaction: a UUIDv7 id, the entity, its id and the full
document as JSON. The format is `packages/schema/change-record.schema.json`. The cloud applies a record once, by id,
so sending one twice is harmless. Records leave the till in order and are marked sent only when the cloud confirms.

## Settings the administrator controls

Settings live in one table as JSON values, each with a default in the app, so a new setting never needs a migration.
The first ones: allow selling more than the stock shows, allow selling expired stock, the warning period for expiry,
quick cash amounts, print receipt by default, open the cash drawer by default, the largest discount each role may give,
and which menu items each role sees.

## Shifts, cash in and out, and closing the day

- A shift belongs to a till: one open shift per till (a partial unique index). It opens with the float already in the drawer.
- Every sale and every return saved while a shift is open carries its `shift_id`. The database refuses a sale or return
  for a shift that is already closed.
- Cash paid in or out (`cash_movement`) needs an open shift and a reason; "Other" needs a note. Paying out more than the
  drawer should hold is refused.
- Expected cash = opening float + cash taken on sales − cash given back on returns + paid in − paid out. It is worked out
  in the same transaction that closes the shift, and saved with the count. A closed shift is never changed or deleted.
- Closing a day needs every shift of that day (and earlier) closed. The day keeps a JSON snapshot of its figures.
  After that the database refuses any sale, return, stock movement, cash movement or new shift dated that day.
  A closed day is never changed or deleted. (Reopening a day with a reason comes with the administrator tools.)
- Settings: `shift.required` (default true) makes the till ask for a shift before taking payment; `shift.blind`
  (default false) closes shifts without showing the expected cash to staff who lack the money permission.
