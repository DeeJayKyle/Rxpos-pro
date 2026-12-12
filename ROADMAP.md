# Roadmap

Android first, then Windows, then the web (a separate repository). Each step ends with tests passing in CI.

## Android

1. [x] New repository from the retired Flutter app (screens, Drift SQLite on the device, sync protocol 2 with the
       same cloud).
2. [x] Direct receipt printing and the cash drawer (Bluetooth, USB, network ESC/POS), with a test print.
3. [x] CI green: analyze, 647 tests, tests against the real cloud code, Android APK (12 Dec 2026). The app was retired on 25 Nov and the
       React app and cloud have moved on since, so expect some fixes here.
4. [ ] Try the APK on a real till: sign in, first download, a cash sale with the receipt printed and the drawer
       opened, a sale offline then synced, a barcode scan with the camera and with a USB scanner.
5. [ ] Catch up with RxPOS 1.21 to 1.43 (the Flutter app stopped at 1.20 on 25 Nov). See "Catch-up list" below.
6. [ ] Release signing (the repository's Android signing secrets) and a decision on the app id: its own
       (`io.github.rxpos.flutter`) or replacing the retired pilot (`io.github.rxpos.rxpos`).
7. [ ] Its own update channel, then turn `selfUpdate` back on.

## Windows

8. [ ] Windows build in CI (the `windows/` folder is already here), and direct printing to a Windows printer.
9. [ ] Installer and updates.

## Web

10. [ ] Plan the web version in its own repository.

## Catch-up list (RxPOS 1.21 to 1.43)

RxPos Pro shares the cloud with the live RxPOS tills, so first come the changes that keep money, stock and
permissions right when both apps work on the same records. Then the features people use at the till, then the rest.

### A. Same records, same rules (needed for 1.0)

- [ ] Roles 1.32 to 1.41: the new switches (dashboard, dashboard.sales, shifts.expected, shifts.edit, prices.edit,
      costs.edit, approve, vouchers), `upgradeRole`/`permsVersion`, so a role saved here never drops a switch.
- [ ] Selling units 1.22 (`src/packs.ts`): sell by pack, "not sold loose", Change unit of issue.
- [ ] Split payments, part returns with credit notes, Pay cash in / out, the drawer's full cash 1.23
      (`tenders.ts`, `returns.ts`, `cashmoves.ts`, `dayclose.ts`).
- [ ] VAT per item 1.31 (`tax.ts`): standard, zero-rated or exempt, on receipts and reports.
- [ ] Stock controls 1.25: a reason for every loss, manager approval over the limit, Stock losses report,
      Write off all expired, recount of big count lines; the stock audit fixes of 1.24.
- [ ] Costs 1.39 and 1.40: each sale costed from its batch, a batch takes its latest bought cost, a box price is never
      one tablet's cost, a delivery's cost correction sets the medicine's cost.
- [ ] Shifts 1.41: a report (Z) when a shift closes, closed shifts locked unless "Edit closed shifts".
- [ ] Sales a cashier may see 1.32: only their own receipts from today without "See all sales"; blind cash-up.

### B. At the till and in the office

- [ ] Sale slips (S-XXXXXX), "Customer asked, we had none", sold-below-zero alert, commission report 1.27.
- [ ] Loyalty points and vouchers 1.31.
- [ ] Idle sign-out and no lock screen 1.31.
- [ ] Dashboard for dispensers without sales 1.33; short menu per role 1.42, simple menu 1.43.
- [ ] Balance sheet, cash flow, Cash Book PDF 1.29.
- [ ] Mobile Money requests kept in the cloud 1.31; receipts show EFRIS numbers once the cloud fiscalises 1.31.
- [ ] Encrypt the device database 1.23.
- [ ] The RxPOS look (Light, Dark, High contrast) 1.43.

### C. Not for this app

Website, owner console, TypeScript, Capacitor, Windows code signing, cloud backups and the cloud's own fixes: the
cloud and website stay with RxPOS. Hover tips and the floating Dock are for the computer version (Windows step).
