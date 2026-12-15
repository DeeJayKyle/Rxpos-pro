# RxPOS and RxPos Pro, side by side

Walk through RxPOS 1.43 (DeeJayKyle/rxpos, read only, commit 091bf1c) against RxPos Pro, December 2026. RxPOS was
not changed: it was read, and its own hub (`server/hub.mjs`, the RxPOS cloud's code on Node) was run on this
computer to test against.

## One cloud for both

RxPos Pro now has an **RxPOS link** (Settings > Cloud and backups > Share with the RxPOS apps). It signs in with an
RxPOS administrator's account (the password is used once and not kept) and speaks the RxPOS apps' own sync,
protocol 2 (`POST /api/sync`: each change applied once by its op id, pulled by the cloud's cursor). Nothing in RxPOS
needed to change, so the RxPOS apps keep working as they are.

| Goes from RxPos Pro to RxPOS | Comes from RxPOS to RxPos Pro |
|---|---|
| Medicines (price, wholesale, cost, barcode, form, unit, category, shelf, Rx only, controlled, VAT) | Medicines and their changes (newer change wins) |
| Batches with expiry and cost | Batches |
| Every stock movement (sale, return, void, delivery, opening stock, count, correction, transfer, write-off) | Stock movements of this till's branch (other branches keep their own stock) |
| Sales with lines, batches taken, payments (one or split), insurer share, client | Sales made at RxPOS tills: kept and analysed in Reports > Sales > Other tills (their stock comes as movements; they are not in this till's cash-up) |
| Returns as RxPOS credit notes (`returnOf`), voids as refunded sales | |
| Clients (credit limit, allergies, insurance number) and suppliers | Clients and suppliers |
| Team chat (the General conversation) | Team chat |
| Clients paying what they owe | Clients paying what they owe (for credit given at RxPos Pro; a payment against an RxPOS-only debt stays in RxPOS) |
| Expenses (with their category) | Expenses |
| Vouchers issued, cancelled and used (with the sale that used one) | Vouchers issued, cancelled and used at RxPOS tills (one used there cannot be used here) |
| Held sales, as RxPOS held-sale drafts: the slip code (S- and six letters) is the same in both apps | Sales held at an RxPOS till of this branch, at today's prices; charged or thrown away in either app, they leave both |
| A sale's rewards (points spent, voucher) apart from its discount, and the points it earned | The points each RxPOS sale earned and spent count in the client's balance (a refund takes them back) |

Checked by `apps/till/test/rxpos_link_test.dart` against RxPOS's own hub: a till already selling links and sends
everything; cash, credit, mobile money, a return and a void arrive as RxPOS keeps them; a delivery, a sale, a price
change and a client made in an RxPOS app arrive in RxPos Pro; **stock is the same in both, medicine by medicine**;
what a client owes is the same in both after paying in either app; expenses go both ways; a voucher issued in either
app is used in the other once only; a sale held in either app is charged at the other by its slip code; **a client's loyalty points are the same in both**; the RxPOS cloud's own sale
checks (anomalies) find nothing out of place; nothing is sent or received twice.

People: RxPos Pro signs in with RxPOS accounts (email or username and password, two-step codes too); accounts are
made in RxPOS and come down to RxPos Pro; after one online sign-in on a computer, offline sign-in works there too.

Everything else RxPOS keeps (shifts, banks and loans, payroll, purchase orders, the audit log and the rest of its 50 kinds) comes too and is kept as it came: Settings > Cloud & Backups > See everything (batch 48). Not shared back (each app keeps its own): shifts and cash counts, banks and loans, settings. The loyalty rates (points per shilling, what a point is
worth, the fewest spent at a time) are set in each app: set them the same in both (RxPOS's defaults, 1 point per 1,000,
worth 10, from 100 points, are RxPos Pro's too).

How the edge cases are handled:
- A return of part of a sale: RxPos Pro takes back the points the returned part earned, and sends the sale again with
  the points it earns now, so a client's balance stays the same in both apps (RxPOS itself counts a sale's points from
  the sale, not from its credit notes).
- Several RxPos Pro tills: link each one (each with an RxPOS administrator's sign-in). They then share stock, points,
  vouchers and slips through the RxPOS cloud as RxPOS tills do (RxPos Pro's own cloud shares only medicines, clients,
  suppliers, insurers, staff and settings, so nothing is counted twice). A till that is not linked sees none of it.

## What RxPOS has, and where RxPos Pro is

| RxPOS feature | RxPos Pro |
|---|---|
| Till: retail and wholesale, barcode, full keyboard, held sales, proformas, refunds into the same batches | Yes |
| Sale slips (S-code charged at any till) | Yes: the same codes, printed with a QR code; across tills and with the RxPOS apps through the link |
| MTN and Airtel Mobile Money requests | **Yes, new** when linked: "Ask the client's phone" on the pay screen, through the RxPOS cloud's MTN or Airtel account; the transaction id fills itself in, and the RxPOS cloud is told which sale recorded it |
| Batches, first-expiry-first-out, expired stock blocked | Yes |
| Built-in catalogue of about 9,700 medicines | **Yes, new**: names, generic names, forms and units (no prices, which each pharmacy sets) suggested while adding a medicine |
| Excel and CSV import, labels, shelves, stock counts (blind, by shelf) | Yes |
| Supplier returns, price comparison, profit and margins | Yes |
| Daily owner summary at 9 pm, 7 am low-stock email, report emails | Through the link: the RxPOS cloud sends them from what it holds, which now includes RxPos Pro's sales and stock |
| Controlled register, batch recall | Yes |
| Sign-in, two-step sign-in | **Yes, the same accounts**: RxPOS email or username and password, two-step codes |
| Camera scanning, GS1 | Android only (not yet) |
| Team chat | **Yes, new**: Team > Team chat, shared with the RxPOS apps |
| Voice calls, photos and voice notes in chat | No (a file sent in RxPOS shows as "[file] in RxPOS") |
| Automatic updates | Needs GitHub releases: ask Herbert |
| Smart reorder, customers turned away, dead stock, purchase orders | Yes |
| Branches and transfers | Yes |
| Refill and debt reminders by WhatsApp | Yes |
| Reminders by SMS | **Yes, new**: through the RxPOS cloud's SMS account when linked |
| Loyalty points and vouchers | Yes, shared with RxPOS |
| Expenses, banks, loans, debtors, cash book, payroll | Yes; expenses and client payments are shared with RxPOS |
| Reports, balance sheet, cash flow, CSV everywhere | Yes |
| Audit log, roles and permissions | Yes |
| Idle-screen shop window | **Yes, new**: on the client's screen while no sale is open (Settings > Receipt and till > Client screen), medicines in stock with their prices between the health tips; never prescription-only or controlled medicines |
| Calendar, ICS link | Calendar yes; the private ICS link comes from the RxPOS cloud |
| Weather, fridge and room temperature log | Yes |
| URA EFRIS | Built to work offline; sending needs URA keys |
| AI prescription and invoice reading | Needs an AI account |
| Owner console, plans, website | RxPOS's own; not part of the till |

## Still to do, in order

1. Going live: on each till, Settings > Cloud and backups > Share with the RxPOS apps, with the pharmacy's RxPOS
   code and an RxPOS administrator's email and password (the address, https://rxposug.com, is filled in). That step is
   done by Herbert on the till: the password is his and is never kept. Until then only the local copy of the RxPOS
   cloud has been used.
2. Check on real hardware and accounts: a Mobile Money request needs the pharmacy's MTN or Airtel account in the
   RxPOS cloud (the local hub has none, so only the "not set up" answer has been tested); the client screen needs a
   second monitor.
3. Not built: AI reading of prescriptions and invoices (needs an AI account and its key), voice calls and voice notes
   in chat, Android camera scanning (comes with the Android version).
