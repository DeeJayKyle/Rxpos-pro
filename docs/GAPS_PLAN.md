# Compact app and missing pieces: the plan

Herbert's list of 14 Dec 2026 ("RxPOS features RxPos Pro still lacks", 111 gaps) and his request:
make the app compact (fewer pages, every feature kept), fill the gaps, walk every page and button,
then, last of all, sync to the cloud.

Herbert's rules still hold: nothing touches DeeJayKyle/rxpos, its cloud or its tills; no link to the live
RxPOS cloud until he says so; ask him before a release or anything needing secrets (EFRIS keys, MoMo and
SMS accounts are secrets); no tokens or pharmacy data in this public repo.

## Done so far

(Each batch adds a line here and a block in HANDOFF.md.)

- Batch 22: the compact menu with tabs. 22b: one flat list of 12 entries.
- Batch 23: prescription checked, register before the sale, expired stock per sale with a reason, manager PIN over the
  stock loss limit, a stock and safety rules section in settings.
- Batch 24 skipped (VAT categories, EFRIS) on Herbert's word.
- Batch 25: typed price on a line (new permission), the open sale kept through a restart, a new client from the till,
  "every sale needs a client" setting, mobile money transaction ID (4+) with "recorded by staff" on the receipt, credit
  over the limit (money staff go on, others say why; both audited), unknown barcode message, spelling-tolerant search,
  held sales with age, who held them and Throw away. Left for later: owner-edited payment methods and Bank transfer
  (needs the payment table rebuilt, its method list is fixed in the schema).
- Batch 26: cost and opening stock on the medicine form, prices filled from cost (markups, rounding), change the unit
  (box to tablet), a new medicine while receiving, invoice total check and "I checked every line", pack-cost slip and
  thin-margin warnings with a suggested price, reorder by a 30/60/90-day window in whole packs, a "Prices and ordering"
  settings section. Left: a separate strength field (the name carries the strength).
- Batch 27: Stock losses page (Owner checks): taken off, found, shrinkage against 2%, by reason and person, CSV. Loss
  watch in the bell (a day's loss over the limit; 10+ adjustments in an hour). Reports > Accounts: income statement and
  purchases by supplier beside the balance sheet and cash flow. Price check (Stock health) with the price that keeps
  the margin. Bell reminders: no delivery in 7 days, the order day.
- Batch 28: Sales history by days, person, payment, status, client and medicine, with a footer total, CSV and PDF;
  sellers without sales history see their own receipts of today. Correct a past sale (new permission): it opens on the
  till, and paying takes the old one back on a credit note and saves the corrected one, linked. Closed-day note on
  returns.
- Batch 29: Prescriptions page with Sales without one, Waiting, Refills left and All: a prescription can be brought in
  before it is dispensed (patient, prescriber, diagnosis, refills allowed, medicines with directions), dispensed or
  refilled on the till, completed early or cancelled; next refill due shown. Controlled register as PDF and CSV. Batch
  recall (medicine detail and Expiry page): what is left, who has the rest, every movement, PDF and CSV. Receipt: batch
  and expiry under each line (can be turned off), VAT letters A and E, balance on account after credit, returns made and
  REFUNDED on a reprint, receipt PDF from the sale-done panel (D). Cash drawer on pin 2 or 5.
- Batch 30: Clients keep email, address, birth date, kind (person, business, facility) and usual insurer (its schemes
  come first at the till), with what they have bought; suppliers a contact person, TIN and what was bought. Audit log
  by period, with CSV. "Your data as spreadsheets" saves every list as its own CSV in one folder. Dates shown as
  14 Dec 2026, 14/12/2026 or 2026-12-14, and text size, on the Look page. Keys: Alt+C, D, R, H, M, Alt+1..9 for the menu
  sections, F9 to charge, "?" for a sheet of every key. Manager and Dispenser roles, copy a role into a new one, and
  three rights split out: change selling prices, see costs and margins, correct stock by hand. A closed shift's cash
  count can be put right with a reason. Change many medicines at once: prices by a percent, category, reorder level, VAT.
- Batch 31, the walk: one whole day done for real (float, cash with change, mobile money, part cash part card, credit,
  insured with a co-pay, a void, a return, a debt paid, petty cash, a bank expense, a delivery, damaged stock), every
  figure on every page checked against the receipts, and all 56 pages looked at as the owner and as a cashier. The
  figures all agreed. Fixes: the insurer shows in sales history and the sales lines; voided and corrected sales no
  longer count as missing a prescription; voids are no longer also counted as returns on the staff month; the Help
  page opens the sheet of every key; switches that are off are easier to see; wording and plurals; narrow columns.
- Batch 32, the cloud (Part 4): the cloud refused six kinds of record the till writes (opening stock, unit changes,
  sale edits, prescription status, recounts), which would have stopped a till sending for good; fixed, with tests that
  keep the lists in step. A local copy of the cloud (`npm run local` in cloud/). A second PC joins a pharmacy from the
  welcome screen; the till code is checked when the cloud is saved; backups can be brought down from the cloud. Two
  tills tested end to end through the local cloud.
- Batch 33, RxPOS and RxPos Pro on one cloud: the RxPOS link (see RXPOS_COMPARISON.md). RxPos Pro speaks the RxPOS
  apps' own sync, so medicines, batches, stock movements, sales, returns, voids, clients, suppliers, client payments, expenses, vouchers, loyalty points, held sales (slips) and the team chat (plus Mobile Money requests through the RxPOS cloud and the client-screen shop window)
  go both ways and stock agrees in both, tested against RxPOS's own hub; RxPOS is unchanged. New: Team chat, and
  reminders by SMS through the RxPOS cloud.

## Part 1: a compact app (batch 22, made shorter in 22b)

The menu had 55 pages in 7 groups. It is now **one flat list of 12 entries**, with nothing to open or fold. The pages
of an entry are **tabs** along its top. Every page keeps its id, so alerts, links, permissions, modules and tests still
land in the right place: opening `stock.labels` opens Medicines on its Shelf labels tab.

| Entry | Tabs |
|---|---|
| Dashboard | (alone) |
| Till (F1) | (alone) |
| Sales | Sales history · Held sales · Quotations · Returns and refunds |
| Customers | Customers and credit · Insurers · Loyalty and vouchers · Reminders · Prescriptions · Controlled register |
| Medicines | Medicines and prices · Kits · Shelf labels · Shelves · Tidy names · Import · Drug information |
| Buying | Reorder list · Purchase orders · Receive · Returns to supplier · Transfers |
| Stock checks | Stock count · Expiry and adjustments · Cold chain |
| Money | Shifts and day close · Expenses · Suppliers · Debts · Banks · Cash book · Staff pay |
| Reports | Sales and profit · Sales lines · Weekly · Busy hours · Stock value · Stock health · Daily sheet · Accounts |
| Owner checks | Safety check · Audit log · Stock losses · Staff sales board |
| Team | Calendar · Notes and SOPs · Drug quiz · Get help |
| Settings | Users and roles · Tills and printers · Receipt, tax and payments · Cloud and backups · Modules · Look |

A tab a person may not open (permission or module off) is not shown; an entry with no tab left is not shown. The menu
badge of an entry adds up its tabs' badges, and each tab shows its own.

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

**Batch 24, VAT categories and EFRIS: skipped on Herbert's word (14 Dec 2026).** Prices stay VAT-inclusive with one
rate per medicine. EFRIS needs the tax categories, so it waits too. Do not start either unless Herbert asks.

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

Done (see "Done so far" and HANDOFF.md). The day is kept as `test/day_walk_test.dart`, so the figures stay checked.
Left as they are, on purpose: the sale count includes voided sales (they show as voided); Busy hours "Taken" does not
take off part returns; the sample bank shows -45,000 because it has no opening balance; Weekly opens on last week.
Still needs a real device: receipt and label printers, the cash drawer pin, the client screen, touch, Narrator,
and a real mobile money statement.

## Part 4: the cloud (last, only when Herbert says so)

Sharing sales, stock and money between tills, through the cloud. Built and tested against a local copy
first; never against the live RxPOS cloud until Herbert says so.

Done in batches 32 and 33 (see "Done so far"). Two ways to share, which can be used together:
- RxPos Pro's own cloud (`cloud/`, a Cloudflare Worker not yet deployed): every record, backups, several RxPos Pro tills.
- The RxPOS link: the pharmacy's RxPOS cloud, shared with the RxPOS apps (docs/RXPOS_COMPARISON.md).
Linking a real pharmacy to the live RxPOS cloud waits for Herbert's go-ahead; everything was tested on local copies.

## Not possible on this computer (needs Herbert, a service or a device)

- EFRIS sending (URA keys), Mobile Money requests and "received but not recorded" (MoMo account), SMS
  (SMS account), evening summary and report emails (mail service): need secrets and the cloud.
- Built-in catalogue of ~9,710 medicines: the list lives in RxPOS; Herbert to say if it may be copied.
- Android app, automatic updates, team chat and calls, password sign-in, provider console, plan
  renewal, website: separate projects.
- AI features (prescription photo, invoice photo, AI search, AI quiz): need an AI service and a key.
- Camera scanning and GS1 on a phone: with the Android app (GS1 text from a USB scanner can come earlier).
