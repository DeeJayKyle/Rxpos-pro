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

Still to build:
- [ ] Calmer dashboard and settings
- [ ] Matching charts
- [ ] Softer till background and cart line design
- [ ] Clearer stock badges
- [ ] Friendly dates
- [ ] Side menu labels (icons with small names) everywhere, not only beside the till
- [ ] Top bar redesign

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
Still to build:
- [ ] Smooth long lists, instant till search, faster sign-in, prepare pages after sign-in, connect early, heavy work off the screen,
      font trim, image shrinking, fast reports, slow-connection mode, sync on idle, compressed sync, offline web copy,
      speed report, device database tidy-up, smaller Windows update, smaller Android app, hub auto-discovery
