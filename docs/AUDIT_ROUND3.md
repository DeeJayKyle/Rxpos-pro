# Audit round 3: RxPos Pro against the RxPOS code (15 Dec 2026)

Asked: "Audit the whole code and compare it with the RxPos code, find out the shortcomings of RxPos pro and fix them.
Then merge and publish". RxPOS read only (DeeJayKyle/rxpos, commit 091bf1c): each of its 120 modules in `src/` was
probed against RxPos Pro's `apps/till/lib`, then the misses were read in both. Earlier rounds (docs/RXPOS_AUDIT.md,
docs/rxpos-parity.md) covered pages, buttons and the cloud's records; this round is by module.

## Shortcomings found, and what was done

| RxPOS module | What RxPOS does | RxPos Pro before | Batch |
|---|---|---|---|
| update.ts | Tells each device a newer version is out and offers it | Nothing: a new version was found only by looking at GitHub | 56 (done) |
| whatsnew.ts | The highlights of the new version, once per device after an update | Nothing | 56 (done) |
| deliverycheck.ts, deliverychecks.ts | Check a delivery by scanning each pack: counted against each line, extra packs, a summary | Packs scanned against an order were counted per line, but nothing said what was short, over or not on the order before saving; drafts forgot the count | 57 (done) |
| shiftreport.ts (editedShift) | Correct a closed shift's count with a reason, keeping the first count | Already there (found on reading closer): Shifts > Recount keeps the first count, the reason, who and when (`Shifts.recount`, table shift_recount) | none needed |
| drugclass.ts, medgroups.tsx | Medicines grouped and sorted by pharmacological class, therapeutic area, form or shelf | A flat list | 58, 59 (done: Inventory, Shelves, Stock Count) |
| reportSummary.ts | Each report opens with one plain line from its own figures | The figures only | 58, 59 (done: every report RxPOS gives one) |

| pagemenu.ts, App.tsx | Pin this page, Print this page | Back, Forward, Search, Sync, Keys only | 59 (done) |

| camscan.tsx | Scan barcodes with the device camera | A USB scanner only | 60 (done; still to try on a real phone and webcam) |

| invoiceScan.ts, invoiceMatch.ts, invoicedates.ts | Read a supplier's invoice (photo or PDF) with the cloud's AI into Add Stock lines to check | Lines typed one by one | 61 (done; the reading runs in the pharmacy cloud, so it works only with the till linked, and it has not been tried against the live cloud) |

## Found and left, with the reason

| RxPOS module | Why not now |
|---|---|
| vault.ts (records encrypted on the device) | Needs an encrypted SQLite build (SQLCipher) for Windows and Android and a key kept by the system; a wrong step locks a pharmacy out of its own records. For Herbert to decide, and to try on a spare computer first. |
| plan.ts, appDownloads.ts, welcomeroute.ts, webpolicy.ts | The RxPOS owner console and website, not a till. |
| historywindow.ts, history.ts, snapshot | How RxPOS's browser app keeps its size down; Pro keeps everything in SQLite. |
| Already in Pro under its own names | cash moves, credit limits, clinical check, day close, document numbers, drug information, EFRIS, ESC/POS, first-expiry-first-out, help, idle lock, insurance, key map, kits, merges, tidy names, missed sales, notes, oversold check, packs, payroll, PDFs, purchase orders, shop window, reorder levels, partial returns, refills, search, shift reports, statements, stock controls, blind counts, VAT categories, split tender, themes, weather, two-step sign-in, team chat, calls |
