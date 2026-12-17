# RxPOS: the items you chose (16 Dec 2026)

Built in batches. Each batch is tested before the next starts. Nothing is released without your go-ahead.

## Batch A: window size and fit (built)
- [x] Never open off-screen: a window saved on a screen that is gone (or mostly off it) opens on the main screen
- [x] Text size: **already existed** (This device → Screen). Ctrl + / Ctrl − / Ctrl 0 and Ctrl + wheel now change that same setting, instead of a second window zoom
- [x] Till full-screen mode: This device → Quick switches → Full screen, remembered; F11 switches it too
- [x] Open in a new window: right-click any page → "Open in a new window" (Windows app: a window of its own; web: a new tab)
- [x] Escape always closes: pop-ups already did; now open menus and panels (theme, notifications, export, filters, help) do too
- [x] Long names fit: the cart's medicine name wraps to two lines; the slim menu beside the till shows short names (Drug Info, Reorder, This Device) instead of cut-off ones
- [x] Dialog fit, half-screen (640 px), phone sideways, large monitor: measured on every page; they already fit, now guarded by a test
- [x] Resizable cart, saved column widths, menu folded to icons: **already existed** (drag the line beside the sale; drag a column edge; the menu's fold button)
- [x] Fit test: every page at 1024×768, 1280×720, 640×720, 1920×1080 and a phone sideways (tests/screen-fit.mjs, 25 checks)
- [x] Enter moves to the next field: forms already did; now labelled fields in pop-ups without a form do too (search and scan boxes keep Enter)
- [x] Resizable side menu width: drag the menu's edge; double-click it for the usual width; remembered on the device

## Batch B: look and feel
Built:
- [x] Light or dark side menu (This device → Navigation → Side menu colour)
- [x] Report covers: A4 PDFs show the pharmacy's logo and the branch

Already existed (checked in the code, nothing to build):
- Aligned numbers (same-width digits in every number column)
- Readable colours check (a test checks every theme's contrast)
- One button style (styles/system.css)
- Smoother page changes (pages and cards ease in)
- Receipt on screen after a sale, with Print, WhatsApp and SMS; the success tick
- Compact tables (This device → Compact)
- Rounded or square (This device → Look → Corners: Soft or Crisp)
- Payment method colours (till buttons and the receipts list)
- Depth levels (three shadow levels)
- Logo on printed receipts

Built in this round (each with a This device choice to go back):
- [x] Calmer dashboard: white figure tiles with a colour edge, labels whole (Bold keeps the solid tiles); calmer switches in Settings
- [x] Matching charts: Reports' bars write days as the dashboard does and pick out the best day
- [x] Softer till: each sale line its own rounded row, lighter tint
- [x] Clearer stock badges: dot / triangle LOW / square OUT, not colour alone
- [x] Friendly dates: Today, Yesterday, Tomorrow in lists (full date in the tooltip; printouts keep the date)
- [x] Side menu names under the icons when the menu is folded, on every page
- [x] Top bar: where you are on the left, search in the middle, status and account on the right

## Batch C: navigation and behaviour
Already existed: breadcrumbs in the top bar (e.g. Stock › Inventory), right-click menus on lists and pages, swipe on list rows,
bulk edit of medicines (price, fields, VAT), Add Stock saves a draft as you type, stock counts save each line.
Built: Enter moves to the next field (Batch A).
Still to build:
- [x] Undo instead of confirm for everyday removals: a single formulation or expense category goes with "Deleted - Undo"; anything with effects (medicines, money, people) still asks
- [x] Warn before leaving an unsaved form: a pop-up form with changes asks "Leave without saving?" on Escape, ×, the backdrop or a swipe down

## Batch D: till, staff and configuration
Already existed: bigger buttons on touch screens, quick PIN sign-in, built-in roles (Cashier, Pharmacist…) to start from.
Still to build:
- [x] Opening hours per branch (Branches → a branch's Hours → Edit): Open now / Closed now on the card, a note on the till when closed (it still sells), the closing reminder uses the branch's time
- [x] Stock alert levels per branch (Branches → Prices & alert levels): low stock, reorder and the dashboard use the branch's own level
- [x] Branch-specific prices, **off by default** (Branches → Own prices at each branch): retail only; the cloud checks sales against them
- Language choice: left out for now (your answer)

## Batch E: speed
Already existed: pages load only when opened, sync sends only what changed, the device keeps recent sales only, the shop hub.
Also already existed: long lists show 100 rows then more as you scroll; the till's search index is built when idle;
pages' code loads in the background after sign-in; photos and logos are shrunk before saving; heavy jobs wait for a quiet
moment; old table copies are tidied from the device; the cloud compresses what it sends.
Built:
- [x] Font trim: Latin and Latin Extended only (about 85 KB less everywhere)
- [x] Connect early: the Windows and Android apps open the cloud connection while starting
- [x] Slow-connection mode (Automatic on 2G or data saving): pages load when opened, photos show their letter
- [x] Speed report: This device → Speed
Not built (each needs more than a change in this repo, or carries risk worth a separate decision):
- Offline web copy (a service worker could keep an old version running on tills: needs its own update plan)
- Compressed uploads (the cloud must accept compressed requests first)
- Smaller Android app (shrinking code needs a device to check nothing breaks), smaller Windows update (already sends only the changed parts)
- Hub auto-discovery on the shop network, faster sign-in, heavy work in a background thread, fast reports

## Released

RxPOS 1.46.0 released and deployed on 17 Dec 2026 (rxpos PR #140, squash a397de0; build run 49966227642 all green). Fixes from the last full run before release: Speed card moved after Updates; the Clinic look keeps today's sales as its solid teal card; sale lines back to their old height; the till's Dock stays up at the screen edge.

## 1.47 (the rest of Batch E, plus the owner's look requests)

Built:
- [x] Every theme in three colours (main / second / accent), as in the RxPOS colour collection; sheets in plans/themes-1.47/
- [x] The dashboard's colour tiles are the default again (Calm stays a This device choice)
- [x] Compressed uploads: the cloud and the hub take gzip uploads; the apps pack anything over 16 KB once the cloud says so
- [x] Smaller Android app: R8 removes unused code (no renaming, every plugin kept); the build checks every plugin is in the APK
- [x] Fast reports: the daily chart in one pass; the report's figures cached per dates, branch and records

Decided not to build:
- Offline web copy: the web version keeps nothing on the computer (owner's rule since 1.5.1) and has no records offline to sell from
- Hub auto-discovery: an address announced on the shop Wi-Fi could be any device posing as the hub and collecting passwords
- Faster sign-in: the time is the deliberate password check and lockout checks; the connection already opens early (1.46)
- More work in a background thread: the heaviest job (daily undo copy) already runs in one; reports gained more from one pass

Still needs a real device: the Android app after shrinking (open, sign in, sell, print, scan, update), receipt printer and
cash drawer, the Windows installer.
