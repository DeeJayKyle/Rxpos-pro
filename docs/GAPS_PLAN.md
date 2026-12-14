# Compact app and missing pieces: the plan

Herbert's list of 14 Dec 2026 ("RxPOS features RxPos Pro still lacks", 111 gaps) and his request:
make the app compact (fewer pages, every feature kept), fill the gaps, walk every page and button,
then, last of all, sync to the cloud.

Herbert's rules still hold: nothing touches DeeJayKyle/rxpos, its cloud or its tills; no link to the live
RxPOS cloud until he says so; ask him before a release or anything needing secrets (EFRIS keys, MoMo and
SMS accounts are secrets); no tokens or pharmacy data in this public repo.

## Done so far

(Each batch adds a line here and a block in HANDOFF.md.)

- Batch 22: the compact menu, 55 pages in 18 entries with tabs.
- Batch 23: prescription checked, register before the sale, expired stock per sale with a reason, manager PIN over the
  stock loss limit, a stock and safety rules section in settings.

## Part 1: a compact app (batch 22)

The menu had 57 pages. They become 18 menu entries. Pages that belong together become **tabs** of one entry.
Every page keeps its id, so alerts, links, permissions, modules and tests still land in the right place:
opening `stock.labels` opens the Medicines entry on its Labels tab.

| Menu group | Entry | Tabs |
|---|---|---|
| Sell | Till | (alone) |
| Sell | Held, quotes and returns | Held sales · Quotations · Returns and refunds |
| Sales | Sales history | (alone) |
| Sales | Customers | Customers and credit · Insurers · Loyalty and vouchers · Reminders |
| Sales | Prescriptions | Prescriptions · Controlled-drug register |
| Stock | Medicines | Medicines and prices · Kits · Shelf labels · Shelves · Tidy names · Import · Drug information |
| Stock | Buying | Reorder list · Purchase orders · Receive a delivery · Returns to supplier · Transfers |
| Stock | Checks | Stock count · Expiry and adjustments · Cold chain |
| Money | Shifts and day close | (alone) |
| Money | Spending and debts | Expenses · Suppliers and payments · Debtors and creditors |
| Money | Banks and pay | Banks and accounts · Cash book · Staff pay |
| Team | Team | Calendar · Notes and SOPs · Drug quiz · Staff sales board |
| Team | Get help | (alone) |
| Reports | Dashboard | (alone) |
| Reports | Sales reports | Sales and profit · Sales lines · Weekly summary · Busy hours |
| Reports | Stock reports | Stock value and movements · Stock health · Daily stock sheet |
| Reports | Accounts and checks | Balance sheet and cash flow · Safety check · Audit log |
| Settings | Settings | Users · Tills and printers · Receipt, tax and payments · Cloud and backups · Modules · Look |

A tab a person may not open (permission or module off) is not shown; an entry with no tab left is not shown.
The menu badge of an entry adds up its tabs' badges, and each tab shows its own.

## Part 2: the gaps, in batches

Grouped by what can be built and tested on this computer now. Importance from the list: 1 critical,
2 high, 3 medium, 4 low.

**Batch 23, safety at the till (critical)**
- Prescription-only medicine: "Prescription checked?" confirm before charging, Cancel focused.
- Controlled drug: register details (patient, ID or phone, prescriber, reg no., Rx no.) required before
  charging, pre-filled from the client.
- Expired stock: per-sale "Sell expired" confirm with a reason (3+ letters), audited, sale flagged; only
  once unexpired stock is used up. The pharmacy switch stays as "may be sold at all".
- Stock losses: a hand adjustment or count line losing more than the loss limit (UGX 50,000 at cost) needs
  a manager PIN; setting for the limit.

**Batch 24, VAT categories and EFRIS groundwork (critical)**
- Tax category per medicine: standard (01), zero (02), exempt (03), with a default; the receipt marks lines
  S, Z or E and shows VAT per category. Prices stay VAT-inclusive (Pro's design); the categories are what
  EFRIS needs.
- EFRIS module built offline: on/off switch with start date, a queue of sales and credit notes, the T109
  invoice and credit-note shapes, the receipt block ("not fiscalised yet" until sent). **Sending to URA needs
  the pharmacy's EFRIS keys: ask Herbert before connecting.**

**Batch 25, the till (high)**
- Change the price on a cart line (new permission "Change prices at the till").
- Keep the open sale if the app closes or crashes; restore it on reopen.
- Add a new client from the till; "Client details at the till: off / optional / required".
- Payment methods the owner can edit (name, kind, the account the money goes to), Bank transfer added.
- Mobile money typed reference: 4+ characters, receipt says "recorded by staff".
- Over a client's credit limit: finance users go on (sale flagged), others give a reason (audited).
- Unknown barcode: "No medicine has the barcode N" instead of a name search.
- Spelling-tolerant search (ph=f, double letters, "500 mg"=500mg), strength, form and category words.
- Held sales: discard with confirm (audited), age shown, red after 4 hours.

**Batch 26, medicines and stock (high)**
- Medicine form: cost price, markup fill (retail and wholesale markup settings, price rounding), opening
  stock with batch and expiry, dosage form and strength fields.
- Change unit of issue (box to tablet) rescaling batches, prices and movements.
- New medicine from a delivery line while receiving; delivery checks: invoice total vs lines,
  "I have checked every line", pack-cost slip warning, suggested selling price.
- Reorder: 30/60/90-day window, round up to whole packs.
- Stock settings: markups, rounding, target margin, loss limits, delivery-gap days, order day.

**Batch 27, reports and loss watch (high and medium)**
- Price check: medicines priced below cost or below the target margin, with the price for the target.
- Stock losses report: taken off, found, shrinkage % against 2%, by reason, by person; CSV.
- Loss watch on the dashboard and bell: daily loss over the limit, 10+ adjustments in an hour.
- Income statement: sales ex VAT, cost of sales, gross profit, expenses by category, expired written off,
  net profit, VAT collected. Purchases report by supplier (paid and on credit).
- Stock home reminders: no delivery in 7 days, order day.

**Batch 28, sales history and editing (high)**
- Sales history: date range, filters (cashier, payment, customer, status), search by medicine, footer total,
  CSV and PDF; staff without sales_view see their own receipts today.
- Edit a past sale (new permission; not for split, returned or closed-day sales), audited.
- Refund sheet: closed-day warning.

**Batch 29, prescriptions, register and receipt (high)**
- Prescriptions: status (pending, dispensed, completed, cancelled), refills allowed and used, next due,
  diagnosis, Dispense and Refill steps.
- Controlled register: CSV and PDF for the inspector; batch recall (stock left and every sale of a batch).
- Receipt: batch and expiry per line, directions, VAT letters, balance on credit, returns made, refunded
  block, receipt PDF from the sale-done panel, drawer pin 2 or 5.

**Batch 30, records, settings and keys (medium and low)**
- Customer fields: email, address, date of birth, type, default insurer; total bought. Supplier: contact
  person, TIN, total purchased.
- Audit log: date range, CSV.
- Your data as spreadsheets: one CSV per list in a folder.
- This device: text size, date format; keys Alt+C, Alt+D, Alt+R, Alt+H, Alt+1..9, F9 charge, ? sheet.
- Roles: Manager and Dispenser, copy a role; split permissions (prices, costs, stock adjust, sales edit,
  price at the till).
- Shifts: edit a closed shift's count with a reason.
- Bulk edit of medicines (price %, category, reorder level, VAT).

## Part 3: the walk (batch 31)

Page by page, tab by tab, button by button, with screenshots: every action done for real against the
sample pharmacy, every figure checked against the receipts, fixes made as found. The automatic walk test
keeps pressing every button on every page and tab.

## Part 4: the cloud (last, only when Herbert says so)

Sharing sales, stock and money between tills, through the cloud. Built and tested against a local copy
first; never against the live RxPOS cloud until Herbert says so.

## Not possible on this computer (needs Herbert, a service or a device)

- EFRIS sending (URA keys), Mobile Money requests and "received but not recorded" (MoMo account), SMS
  (SMS account), evening summary and report emails (mail service): need secrets and the cloud.
- Built-in catalogue of ~9,710 medicines: the list lives in RxPOS; Herbert to say if it may be copied.
- Android app, automatic updates, team chat and calls, password sign-in, provider console, plan
  renewal, website: separate projects.
- AI features (prescription photo, invoice photo, AI search, AI quiz): need an AI service and a key.
- Camera scanning and GS1 on a phone: with the Android app (GS1 text from a USB scanner can come earlier).
