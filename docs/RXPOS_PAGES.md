# RxPOS pages and where they are in RxPos Pro

The RxPOS cloud site (rxposug.com) and the RxPOS Windows and Android apps are one program (DeeJayKyle/rxpos, read only).
This is its menu, entry by entry (`src/App.tsx`: `NAV`, and `HUBS` for entries whose pages show as tabs), with the
place each one has in RxPos Pro. RxPos Pro's menu (`apps/till/lib/ui/nav.dart`) has the same six headings
(Sell, Stock, People, Money, Reports, Settings) and every RxPOS page under its RxPOS name, but, at the owner's request
(14 Dec 2026, batch 41), related entries share one menu entry with their pages as tabs, so the menu is 21 entries
long, not 39:

| Heading | Entry | Its tabs |
|---|---|---|
| Sell | POS – Retail, POS – Wholesale, Shifts & Cash-up | (alone) |
| Sell | Sales | Sales History, Proformas, Drafts, Returns & Refunds |
| Sell | Prescriptions | Prescriptions & Refills, Controlled Drugs & Recalls, Drug Information, Drug Quiz |
| Stock | Medicines | Inventory, Medicine List, Quick Edit, Stock Card, Formulations |
| Stock | Kits & Labels | Kits, Shelves, Barcode Labels, Import Medicines |
| Stock | Purchases | Add Stock, Purchase History, Returns to Supplier |
| Stock | Stock Checks | Stock Count, Expiring / Expired, Weather & Storage |
| Stock | Reorder & Dead Stock | Reorder suggestions, Dead stock, Purchase orders |
| Stock | Branches | All Branches, Stock Transfers |
| People | Customers | Customers, Insurers, Loyalty & Vouchers |
| People | Suppliers | (alone) |
| People | Messages & Notes | Chat, Messages & SMS, Reminders, Notes & SOPs, Calendar |
| Money | Expenses & Payroll | Expenses, Expense Categories, Payroll & HR |
| Money | Banks & Cash | Banks, Deposits & Withdrawals, Cash Book, Loans |
| Money | Debtors & Creditors | Debtors, Creditors |
| Reports | Reports | Reports, Weekly Summary, Audit Log |
| Settings | Settings | Settings, Users & Roles, This Device & Updates |
| Settings | Get help | (alone) |

`test/compact_menu_test.dart` checks the list. The table below still maps each RxPOS menu entry to its page here.

Status: **same** = the entry and its page are there; **inside** = RxPOS's page is there, inside an RxPos Pro page, not
yet as its own tab; **to do** = not there yet (the batch it is planned for).

| Heading | RxPOS entry (tabs) | RxPos Pro page id | Status |
|---|---|---|---|
| | Dashboard | reports.dashboard | same, with RxPOS's Amount / Quantity / Profit switch on the best sellers (batch 36) |
| Sell | POS – Retail (F2 in RxPOS) | sell.till (F1) | same; the key stays F1 because F2 holds a sale on the till |
| Sell | POS – Wholesale (F3) | sell.wholesale | same: the till on wholesale prices; the Retail / Wholesale switch on the till moves between the two entries |
| Sell | Shifts & Cash-up (My shifts, All staff) | money.shifts | same: My shifts / All staff (batch 36; All staff for those who see the money) |
| Sell | Proformas | sell.quotes | same |
| Sell | Prescriptions: Prescriptions & Refills, Scan Prescription | sales.prescriptions | Scan Prescription (AI reading of a photo): to do, needs an AI service account |
| Sell | Drug Information: Drug Information, Drug Quiz | stock.druginfo, team.quiz | same |
| Stock | Medicines: Inventory, Medicine List, Quick Edit, Stock Card, Formulations | stock.medicines (Inventory), stock.list, stock.quickedit, stock.card, stock.formulations; Tidy Names opens from Medicine List (not a tab, as in RxPOS) | same, batch 35 (Medicine List with Needs review; Quick Edit grid with its rights, Generate missing barcodes, Discard, Save N changes, a yes over 50; Stock Card with batches, every movement, Count / adjust and CSV; Formulations with counts, add, rename, remove) |
| Stock | Add Stock (F4) | stock.receive | same (New delivery, Supplier prices) |
| Stock | Purchase History (Drafts, Supplier prices) | stock.purchases | same, with Deliveries / Drafts (batch 36: "Save as draft" on Add Stock; carry on or discard, audited) |
| Stock | Returns to Supplier | stock.returns | same |
| Stock | Stock Count | stock.count | same |
| Stock | Expiring / Expired | stock.expiry | same |
| Stock | Reorder & Dead Stock (Reorder suggestions, Dead stock, Purchase orders) | stock.reorder, stock.dead, stock.orders | same: the three tabs as in RxPOS (Purchase orders moved here from Purchase History) |
| Stock | Controlled Drugs & Recalls (register, Batch recall lookup) | sales.controlled | same |
| Stock | Kits | stock.kits | same (Delete kit, batch 37) |
| Stock | Shelves | stock.shelves | same |
| Stock | Barcode Labels | stock.labels | same |
| Stock | Import Medicines | stock.import | same |
| Stock | Weather & Storage | stock.storage | same |
| Stock | Branches: All Branches, Stock Transfers | stock.branches, stock.transfers | same (batch 39): this branch's sales today and this month, stock value, expired and low; other branches listed from the cloud |
| People | Customers | sales.customers | same |
| People | Suppliers | money.suppliers | same |
| People | Insurers | sales.insurers | same |
| People | Loyalty & Vouchers | sales.loyalty | same |
| People | Messages: Chat, Messages & SMS, Reminders | team.chat, team.messages, team.reminders | same (batch 39): templates, who gets it, WhatsApp one by one, SMS through RxPOS once linked |
| People | Notes & Calendar: Notes & SOPs, Calendar | team.notes, team.calendar | same |
| Money | Expenses: Expenses, Expense Categories | money.expenses, money.categories | same, batch 36 (Expense Categories was a dialog; now RxPOS's tab with total spent) |
| Money | Banks: Banks, Deposits & Withdrawals | money.accounts, money.banktx | same |
| Money | Loans | money.loans | same |
| Money | Debtors | money.debts | same (payment history, batch 37) |
| Money | Creditors | money.creditors | same |
| Money | Cash Book | money.cashbook | same |
| Money | Payroll & HR (Staff, Attendance & leave, Salary advances, Payroll) | money.payroll | same |
| Reports | Reports: Reports, Sales History, Weekly Summary | reports.sales, sales.history, reports.weekly | same tabs as RxPOS. RxPos Pro's own reports are views of the Reports page (Sales: Returns & refunds, Busy hours, Staff sales board; Stock: Stock health, Daily stock sheet); Drafts opens from Sales History. Sales Lines, Stock Value, Statements and Stock Losses are the RxPOS views of the same names |
| Reports | Audit Log | reports.audit | same, alone as in RxPOS; Safety check opens from it |
| Settings | Settings (Pharmacy, Payment methods, Menu, Receipts & stock, Messages & recovery, Alerts & storage, Online & Mobile Money, Data & backup) | settings.home (alone, as in RxPOS); Receipts & payments, Cloud & Backups, Modules and Look open from it | same (batch 38): Quick switches and RxPOS's groups, each opening the page that holds those settings |
| Settings | Users & Roles | settings.people | same: accounts come from RxPOS (batch 34) |
| Settings | This Device & Updates | settings.tills | same (batch 38): printers, the till, app version, keyboard, reset this device's layout; updates come as a new installer |
| Settings | Get help | team.help | same |

## The RxPOS cloud site from both apps

- RxPos Pro: the account menu (your name, top right) has **Open the RxPOS cloud site**, which opens this pharmacy's page
  (rxposug.com/<pharmacy>) in the web browser; there is the RxPOS web app and, for the RxPOS owner, the owner console.
  Signing in to RxPos Pro is with the same RxPOS account.
- The RxPOS apps (Windows, Android) are the RxPOS cloud site itself, in an app window: nothing to add there (and
  DeeJayKyle/rxpos is never changed from here).

## Deeper than the menu

Each RxPOS page's own tabs, as found in its source, for the batches that match them button by button:

- Sales History: Completed, Refunded, Edited, Held sales; Paid, Owing. Tick sales to Print receipts or Export (batch 37).
- Shifts: My shifts, All staff.
- Chat: Team, Clients, General (whole team).
- Controlled: Controlled drugs register, Batch recall lookup.
- Reorder: Reorder suggestions, Dead stock, Purchase orders; Cheapest supplier, Last supplier.
- Purchases: Drafts, Supplier prices.
- Payroll: Staff, Attendance & leave, Salary advances, Payroll.
- Reports: Sales, Money, Stock, Medicine, Category.
- Loyalty: Active, Used, Expired, Cancelled, All.
- Branches: Incoming, Sent.
- Settings: Pharmacy, Payment methods, Menu, Receipts & stock, Messages & recovery, Alerts & storage, Online & Mobile
  Money, Data & backup.
- Report emails: Every sale, Sales by medicine, Expenses, Expiring and low stock; every evening, Sundays.
