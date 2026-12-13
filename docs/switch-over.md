# Moving a pharmacy from RxPOS to RxPos Pro

RxPOS is only ever read. Nothing here changes the RxPOS app, its repository, its cloud or the tills running it, so the
pharmacy can go back to RxPOS at any point until the owner decides otherwise.

## 1. A trial run, while RxPOS keeps selling

1. Install RxPos Pro on one Windows PC from the build's installer. It keeps its data in its own folder
   (`%APPDATA%\RxPOS\RxPos Pro\v3`) and does not touch RxPOS.
2. Sign in as the owner (sample PIN 2468) and set the pharmacy's name, branch, receipt details and tax under Settings.
3. In RxPOS, open Settings, then Data and backup, and choose Download a backup.
4. In RxPos Pro, open Settings, then Bring over from RxPOS, choose that file, and read what will come over:
   - medicines and packs, stock by batch with its value at cost, customers and what they owe, suppliers and what is
     owed to them, staff, and past sales;
   - the notes under "Worth knowing", for example prices raised to include VAT, or balances that could not be placed.
5. Bring it over, close RxPos Pro and open it again.
6. Check it against RxPOS on the same day's backup:
   - Reports, then Stock value and movements: the stock value matches RxPOS's stock value report;
   - Sales and customers, then Customers and credit: each customer owes what RxPOS shows;
   - Money, then Suppliers and payments: what is owed to each supplier matches;
   - a few medicines: price, packs, batches and expiry dates are right;
   - Sales and customers, then Sales from RxPOS: past sales can be found by number, customer or medicine.
7. Give each member of staff a PIN under Settings, then Branches, users and roles. Staff who came over from RxPOS
   have no PIN until then.
8. Let staff practise on this trial till. Anything sold on it is practice: the real switch starts again from a fresh
   backup, so the trial data is thrown away.

If anything does not match, the trial is repeated after the fix. Settings, then Cloud and backups, can go back to the
database from before the import at any time.

## 2. The cloud (needs the owner's Cloudflare account and his go-ahead)

1. Deploy the cloud service in `cloud/` to the owner's Cloudflare account (`wrangler secret put ADMIN_TOKEN`, then
   `wrangler deploy`). The admin token is kept by the owner and never put in this repository.
2. Connect each till with `node scripts/connect-till.mjs`, then paste its address, pharmacy and till token under
   Settings, then Cloud and backups.
3. Backups then go to the cloud every day as well as to the PC.

Each till keeps its own stock ledger. Medicines, prices, customers, suppliers, staff and settings are shared between
tills through the cloud.

## 3. The switch, after closing time

1. Finish the day in RxPOS: all sales saved, the day closed, every till synced.
2. Download a fresh backup from RxPOS.
3. On the RxPos Pro till, go back to the backup from before the trial import (Settings, then Cloud and backups), close
   and reopen, then bring the fresh backup over as in step 1.4 to 1.6. A till that already has real sales of its own
   refuses an import, so this is only ever done on a till that has not started selling.
4. Do the checks in 1.6 again. They take a few minutes.
5. Count cash in the drawer and start the first shift in RxPos Pro the next morning.
6. Leave RxPOS installed and unchanged for at least a month, to look things up and as the way back.

## 4. The first week

- Look at the dashboard and the day close each evening.
- Do a stock count of one shelf a day; differences show on the count page with their value.
- Anything that looks wrong is reported with the sale or document number, which is on every screen and receipt.

## What still needs the real shop

- The receipt printer and the cash drawer: the app prints through the Windows printer driver and opens the drawer by
  the printer's kick code. Both are tested with a recording printer in the tests, and need one try on the shop's own
  printer (Settings, then Tills and printers, then Print a test page).
- Barcode scanners that type like a keyboard work as they are. One scan on the shop's scanner confirms it.
