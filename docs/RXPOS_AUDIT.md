# RxPOS against RxPos Pro, button by button (14 Dec 2026)

How it was done: every page of the RxPOS apps (`src/pages/*.tsx` and `src/pages/pos/*.tsx` in DeeJayKyle/rxpos at
091bf1c, RxPOS 1.43.0) had its buttons, tabs, row actions, form fields and headings taken out by a script (681
labels), and each label was looked for in the RxPos Pro pages that do the same job. 509 were found as they are. Each of
the other 172 was then checked by hand: most are the same thing in other words (RxPos Pro's "Close shift" asks for a
note in place of "Close anyway"; "Take off pay for days absent" is "Take unpaid absences off the basic pay"). What is
left is below, with what was done.

## Matched in this round (batches 37 to 39)

| RxPOS page | What RxPOS has | Done in RxPos Pro |
|---|---|---|
| People (Suppliers) | Total purchased per supplier | done, batch 37 |
| Finance (Debtors, Creditors) | Payment history of each debtor and creditor | done, batch 37 |
| Kits | Delete kit (past sales stay) | done, batch 37 |
| POS | Save the sale as a proforma from the till | done, batch 37 |
| Sales History | Tick sales, then Print receipts / Export | done, batch 37 |
| Inventory (Count / adjust) | Physical count, Add, Remove tabs | done, batch 37 |
| Reports (Stock Valuation) | By formulation | done, batch 37 |
| Settings | Sections: Pharmacy, Payment methods, Menu, Receipts & stock, Messages & recovery, Alerts & storage, Online & Mobile Money, Data & backup; Quick switches | done, batch 38 |
| This Device & Updates | This device's printers, screen and sign-in, reset this device's layout | done, batch 38 |
| All Branches | Each branch's stock and sales | done, batch 39 |
| Messages & SMS | One message to many clients | done, batch 39 |

## The same in other words (no change)

Calendar (Pro saves an .ics file; RxPOS's subscription link needs its cloud), Payroll (allowances, PAYE, absences),
Labels (50 × 30 mm), Import (preview, standard catalogue), Stock Count (counted, system, difference, result), Shifts
(a note or a second press to close short or over), Insurers, Storage, Reorder, Reports (losses: used, why, approved
by), Prescriptions (refills, directions, notes), Proformas, Purchases (delivery number, notes, owed), Reminders.

## Left out on purpose

- Owner Console (`OwnerConsole.tsx`): RxPOS's console for whoever runs the RxPOS cloud, not for a pharmacy.
- Learn and Welcome (`Learn.tsx`, `Welcome.tsx`): RxPOS's website pages (blog, download, "see it with your own
  medicines").
- Users & Roles account actions (sign out everywhere, delete user, email, phone): accounts are made and changed in
  RxPOS; RxPos Pro opens the RxPOS site for them ("Add or change accounts in RxPOS").
- Scan Prescription: reading a photo needs an AI service account, a secret Herbert must give.
- Shifts "Approve and create" (rebuilding old shifts from past sales): an RxPOS clean-up for data from before shifts.
- Dashboard card arranging (move earlier/later, sizes) and the phone rotation choices of This Device: RxPOS's web
  and phone layouts.

The labels script and the page map are kept in the session notes, not in this repository; run again by taking every
`<button>`, `label:`, `confirmText:` and heading out of the RxPOS pages and looking for each in the matching Pro page.

# Round 2: every word on every RxPOS page, and the data behind it (15 Dec 2026)

How it was done: a script read every RxPOS page and what it imports (TypeScript syntax tree, not text search) and
took out every word a person sees: labels, headings, table columns, figures, notes, help, toasts, confirmations
(3,876 strings). 1,660 were found as they are in RxPos Pro. Each of the rest was read by hand with the page it is on,
and the data behind each figure and table (src/reports.ts, src/tax.ts, src/stock.ts) was compared with what RxPos Pro
works out. Most are the same thing in other words, or RxPOS cloud features already listed as left out. What is left
is below; each line names the batch that builds it.

## Data the two apps did not share correctly (fixed in batch 43)

- VAT. RxPOS classifies each medicine (taxCategory: standard, zero-rated, exempt; EFRIS 01, 02, 03), keeps one
  standard rate for the pharmacy (settings.taxRate) and a default for medicines not classified yet
  (settings.defaultTaxCategory, "standard" unless chosen). Each sale keeps its lines' categories, the rate, and VAT by
  category (taxBreakdown). RxPos Pro sent each medicine a rate (taxRate) that RxPOS never reads, and read a rate that
  RxPOS medicines do not have, so every medicine edited in RxPOS came back with 0% VAT. Batch 43 gives RxPos Pro the
  same categories, settings and sale breakdown, both ways.

## Still different, on purpose or for Herbert to decide

- VAT on top or inside: RxPOS adds VAT to the price at the till (total = subtotal − discount + VAT); RxPos Pro's
  prices already include VAT and the receipt shows the VAT inside. Changing it would change every till price, so it
  waits for Herbert. The categories and the reports are the same either way.
- Sales made in the RxPOS apps are not in RxPos Pro's sales reports (their stock moves and points are taken). To be
  weighed in batch 46 and left for Herbert: taking them in read-only would put them in the sales, profit and VAT
  reports (useful once both apps sell at one pharmacy), but they would not be in the shifts' cash, so the cash-up and
  the sales report would stop agreeing. Ask him which he wants before building it.

## To build (batches 44 to 47)

| Where | What RxPOS has | Batch |
|---|---|---|
| Reports, Sales | Average sale, Discounts given, Refunds figures; daily sales chart; by payment with share; by staff with commission; retail vs wholesale; VAT by category | 43, 44 (done) |
| Reports, Profit & margins | Gross profit and margin against the target; profit by medicine and by category, discounts shared off, CSV | 44 (done) |
| Reports, Consumption (ABC) | value used at cost; Used, Per day, Share, In stock, Days left; Class A count and value; Running out; Not sold; Fast movers; In stock but not sold | 44 (done) |
| Reports, Stock valuation | Potential profit; Expired stock at cost; retail value of unexpired stock only | 44 (done) |
| Reports, Losses | Cost of sales figure; Approved by | 44 (done) |
| Reports, Income statement | Total operating expenses; VAT by category | 43, 44 (done) |
| Dashboard | period picker; sales, gross profit, expenses, transactions against the period before; top medicines by qty, amount or profit; latest sales; busy hours; stock health; sell these first; stock controls card | 45 (done) |
| Settings | payment methods by name and type; till sells in units or packs; reorder levels set from sales every week; staff commission % (44, done); no-delivery reminder (45, done); restore every setting; client details off, optional or required | 46 (done) |
| Reorder, Stock count | set reorder levels from sales with a review; Need reordering and order value figures (46, done); count a shelf, a formulation, expiring, highest value or a spot check; scan as you go | 46, 47 (done) |
| Kits | can make now; last 30 days sold, takings, profit; earliest expiry; kit sales | 47 (done) |
| Customers | date of birth; type (Retail, Wholesale, Clinic / Hospital, Insurance); Type, Allergies, Total bought columns | 47 (done) |
| Inventory, Purchases | bulk price as an amount; suggested price from cost and markup with Use; last bought from | 47 (done) |
| Till | GS1 2D pack codes (47, done: the till and searches find the medicine, Add Stock fills batch and expiry; the till does not yet sell that very batch first); camera scanning on tablets (not built: needs a scanner package and a real tablet to check) | 47 |

Left out (RxPOS cloud, secrets or hardware): EFRIS sending, AI invoice and prescription reading, SMS, report emails,
calls, the Google Sheet link, the online sync page, Owner Console, Learn and Welcome.
