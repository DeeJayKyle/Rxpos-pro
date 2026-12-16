# Handover: RxPos Pro (13 Dec 2026)

Notes for the next Claude Code session picking up this repo. Herbert (the owner) asked for the work to continue in
Claude Code. Read this, then README.md and docs/data-model.md.

## What RxPos Pro is

A fresh, faster pharmacy POS that rebuilds every behaviour of today's RxPOS (repo DeeJayKyle/rxpos), page by page,
down to the small details. Windows first; Android and web later, doing the same.

- It works **alongside** RxPOS, not instead of it. There is no "bring over from RxPOS" feature (removed in migration 007).
- Both apps will share **one cloud** (the one RxPOS uses today). RxPos Pro will speak the RxPOS sync format
  (protocol v2). That cloud connection is the **last** piece, as Herbert asked.

## Rules Herbert set

- Never change DeeJayKyle/rxpos, its cloud or its live tills. Read it only.
- Do not connect RxPos Pro to the live RxPOS cloud until Herbert says so. Build and test against a local copy.
- Ask Herbert before a GitHub release (app updates need one) and before anything that needs secrets.
- This repo is public: no tokens, passwords or pharmacy data in it.
- Leave the `windows` and `catch-up-143` branches alone. Work on `main`.
- Keep the stock and money tests strict. Say plainly what still needs a real printer or cash drawer to check.
- He wants every phase finished, working and polished, without stopping for approval in between.

## How the code is laid out

- `apps/till`: the Flutter Windows app (Flutter 3.47, Dart 3.13, Riverpod 3, sqlite3).
  - `lib/data`: one file per area (sales, stock, shifts, insurers, loyalty, notes, alerts, quiz, crash_log, ...).
    Every change that must sync writes a `change_record` row through `recordChange()` in `docs.dart`.
  - `lib/ui`: pages by menu section; `ui/nav.dart` lists every page and the permission it needs; `ui/shell.dart`
    routes them. `ui/theme.dart` holds the five looks of the colour collection (light and dark each); `Palette` colours are getters,
    so they are never `const`.
  - `test/`: unit tests per area, and `screens_test.dart`, which walks through ~60 screens, fails on any overflow or
    exception, and saves screen pictures.
- `packages/schema/migrations`: numbered SQL steps (001 to 022). After adding one, run `bash tool/sync_schema.sh`
  from `apps/till`.
- `cloud/`: the cloud side (has its own workflow).

## Checking work

Flutter is not installed in the cloud sessions used so far; the build machine does the checking. Push to `main` and
read the "Till" workflow: `flutter analyze --no-fatal-infos` (warnings fail it) then `flutter test`. The "Analyze,
test and screen pictures" job uploads the screen pictures. Do not dispatch runs by hand; a newer push cancels an older
run.

## Done

Phases 1 to 5 and most of the gap list: till, payments, receipts and A4 invoices, returns, held sales, quotations,
PIN sign-in, roles, shifts and day close, insurers, loyalty and vouchers, prescriptions and controlled drugs, clinical
safety, kits, customer display, training mode, medicines, deliveries, supplier prices and returns, purchase orders,
stock counts, reorder, expiry, transfers between branches, shelves, labels, import, tidy names, drug information,
cold chain and weather, money pages (expenses, suppliers, debts, banks and loans, cash book, payroll), reports
(dashboard, sales, lines, weekly, stock, daily sheet, balance sheet and cash flow, PDF export, audit log), reminders,
calendar, notes and SOPs, themes, alerts bell, Get help, drug quiz, problem reports.

The last fully green build is c44dce4. The commit after it (help, quiz, problem reports) failed only on one analyzer
warning in `lib/data/quiz.dart`, fixed in the handover commit; check that its run passes.

## Session of 13 Dec 2026 (second Claude Code session, cut short by its limit)

- Flutter **can** be installed in the cloud session: `git clone --depth 1 --branch 3.47.9
  https://github.com/flutter/flutter.git /root/sdk/flutter`, then `export PATH=/root/sdk/flutter/bin:$PATH`. Run
  `flutter pub get`, `flutter analyze --no-fatal-infos` and `flutter test` in `apps/till` before pushing. (`pub get`
  rewrites `windows/flutter/generated_*`; leave those out of commits. Don't run `dart format` on whole files: the
  repo isn't formatted that way and the diff explodes.)
- At 7dad704: cloud `npm run check`, `npm test` (11) and `npm run build` pass; the analyzer passes (infos only);
  `flutter test` had 2 failures (323 passed), so the handover commit was **not** green:
  1. `screens_test.dart` screen 59 (Get help): the Common questions column overflowed by 455 px. Fixed: it now scrolls.
  2. `help_quiz_test.dart` "problem reports are scrubbed...": `CrashLog` `where` read only `package:rxpos_pro/`
     frames, so a `file:` frame gave ''. Fixed (falls back to the first non-SDK frame). **Still failing** at the
     next assertion: `log.list().first.note` is '' after two `sendByHand` calls at the same `now` as the first
     error. Likely `list()` orders by `at` only, so ties come back in any order; order by `at DESC, rowid DESC`
     (or check what `list()` does) and rerun.
- Work was pushed to `claude/charming-fermi-3pnb6v` (this session's branch), not `main`; merge it once green.

## Session of 13 Dec 2026 (third Claude Code session)

- Took over `claude/charming-fermi-3pnb6v` on `claude/wonderful-galileo-cexcgl`.
- The last failure was in the test, not the app: an error was saved at `now + 1 day`, so it rightly comes before
  the hand-sent reports (saved at `now`) and the 30 later errors (saved at `now + i minutes`). The test now looks at
  the newest hand-sent report and saves the 30 errors on day 3. `list()` was already ordered by `at DESC, rowid DESC`.
- Local check: `flutter analyze --no-fatal-infos` gives infos only; `flutter test` passes all 325, including screens
  58 to 60 (quiz, help, dark till), which were looked at and are fine.

## Polish pass (13 Dec 2026, third session)

Herbert asked that everything else be finished and polished before the cloud connection, which stays last.

- Screen test now covers every page: 14 pages with no picture before (61 to 74), four pages in the dark look (75 to 78)
  and a warm look (79). It found and fixed: Look and colours ran 72 px off the right; Debtors and creditors and Cash
  book headers overflowed (the cash book's account picker moved above its figures).
- Fixed: cramped columns on Returns, Expenses, Controlled-drug register, Sales lines and the Daily stock sheet; the
  WhatsApp button on Reminders breaking over two lines; text drawn without the app font (cold-chain chart numbers,
  the till's loyalty buttons); figure cards of uneven height; long figures now shrink to fit their card.
- Till on a 768-high screen: the cart closes up (smaller gaps, pay button and total, no "Discount 0" row) so the
  medicines keep room.
- Motion: page changes respect the system's "show animations" setting where Flutter reports it.
- Speed: a new test sells a busy year (about 11,000 sales) and times history, reports, sales lines, the weekly summary,
  the stock sheet and the alerts bell. It found Sales lines at 3.2 s for a month (now 16 ms, migration 022 adds the
  missing indexes) and the Daily stock sheet at 385 ms (now 14 ms: it rolls stock forward instead of re-reading every
  movement each day; the test checks every day against the old figure).

## Five looks and the button walk (13 Dec 2026, third session)

- Looks: Herbert asked for only the five looks of the colour collection, keeping each one's three colours. Midnight
  Luxe (the default), Cobalt Horizon, Botanical Atelier, Violet Current and Bordeaux Studio. The 18 older looks and
  High contrast were removed; a pharmacy that had one saved falls back to Midnight Luxe. Each look uses all three
  colours: the main colour fills the side menu and the "Sales today" card, the second marks the chosen menu item and
  the chart bars, the third is the menu marker and the latest bar. Status colours (ok, warning, danger) follow the
  design spec. `look_test.dart` checks that the colours land where they should and that text passes WCAG contrast.
- `test/walk_test.dart` opens every page as the owner and presses each button and menu on a fresh copy of the page,
  saving a picture of each dialog to `test/walk` (not committed). It pressed 188 buttons on 51 pages. It found and
  fixed: text boxes freed while their dialog was still closing (now `disposeLater` in `widgets/dispose_later.dart`),
  and headers that overflowed on Shelf labels, Banks (Moves) and Statements (Cash flow).
- Unexpected problems now show a plain sentence at the bottom of the screen (`widgets/problem_note.dart`), e.g. "the
  file is open in another program, such as Excel".
- Dashboard rebuilt after the layout of Herbert's current RxPOS dashboard, in the look's colours: four solid tiles
  (today's sales in the main colour, today's expenses in the secondary, expiring soon in red, low stock in the accent),
  each opening its page; medicines on record and stock worth; sales by month beside a sales, expenses, deliveries and
  gross profit chart for the year; daily sales for 30 days beside the top 10 medicines; then "Needs attention".
  `Reports.byMonth` feeds it (tested in `reports_test.dart`); `dashboard_test.dart` draws it with a year of sales.
- The main button (Pay, Complete sale) is solid in the look's colour. Lists too narrow for their columns (a detail
  panel open beside them) now scroll sideways instead of overflowing: the walk now also taps rows, cards and the
  till's own buttons (325 presses, no problems).
- Three styles, each where it fits (all in `theme.dart`, so pages pick them up without their own code):
  - Soft UI for cards and buttons: `Palette.softBox()` (the surface colour, a clear 1 px border, two faint shadows
    tinted with the look's main colour) on figure cards, dashboard cards and tiles, help, quiz, calendar, weekly and
    side panels; filled and outlined buttons rise a little and settle when pressed.
  - Light glass for pop-ups only: every dialog opens through `showGlass` (`widgets/glass.dart`) over a frosted,
    tinted page, on a see-through panel with a bright edge. The blur is skipped when Windows turns animations off.
  - Flat for tables, forms and the till: lists, form boxes (one clear edge, the accent when typing) and the sale
    screen have no shadows.
  The picture tests draw real shadows (`debugDisableShadows = false`) so they show what Windows shows.

## Deep page walk (13 Dec 2026, third session)

Every page was looked at, light and dark, in every look, for cut-off text, wrong words and wrong numbers.

- Real fixes, not just looks:
  - Reorder list: a medicine at or under its reorder level is now ordered back up to twice that level, even when it
    has not sold lately (`stock.dart`, tested in `stock_test.dart`).
  - Dashboard "Medicines on record" left out kits, so it agrees with the Medicines page (32, not 34).
  - The drug quiz no longer offers "Kit" as a formulation.
  - Tidy names no longer turns a written-out word into a plural ("ORS sachet" stays; only short forms such as "sach"
    are written out).
  - Medicine labels say "2 strips", not "2 strip".
- Sales history: step through days or pick one, and search every day by sale number or customer. The day's total
  leaves out voided sales and money given back.
- Sales lines: two-line rows (sale and time, medicine and generic name, customer and who served), so nothing is cut;
  a row opens that sale.
- Dates people read are "13 Dec 2026" (`dayShown` in `core/clock.dart`): cash book, banks, staff pay, debtors,
  statements and report PDFs. File names keep 2026-12-13. Temperatures show °C. Counts read right in the singular
  ("1 batch", "1 expense", "2 customers · 1 insurer"). Unit counts read "3 boxes", "2 strips" (`units()`).
- Cold chain cards sit two by two so their notes fit; the calendar marks today with a circle and lets a lone event
  use the cell's room; loyalty vouchers show the note under the code; insurer sales and delivery lines no longer cut
  off; weekly summary names the week as "Last week · 30 Nov to 6 Dec"; reminders say "2 days late".
- On a dark look the dashboard's first tile is lifted a little so it stands out; on Bordeaux dark, expenses are drawn
  in amber so they can be told from sales.

## UI refinements (13 Dec 2026, third session)

Herbert accepted 120 refinements, listed in `docs/UI_PLAN.md`. They are being built in batches, in the order of that
list. The "Done so far" line at the top of `UI_PLAN.md` says which numbers are finished, so a new session can carry on
from the next one without asking.

- Batch 1 (1–5, 7, 9): page and dialog motion, figures counting up, the drawn tick when a sale is done, glass notices
  through `notify()` in `widgets/common.dart`, ✕ and Esc to clear search boxes, and the day picker in
  `widgets/day_picker.dart` (Monday first, Today button).
- Batch 2 (6, 8, 10–16): `BusyButton` in `widgets/common.dart` for PDF, CSV, print and invoice buttons; Undo after
  taking a line off the sale; `SaveDialog` says Cancel, saves on Enter (not in a note box), and shows its problem
  under the box it names (the first `Field` whose label is in the message), going away when that box is typed in;
  `confirmDanger()` and `dangerText()` for red actions with one question first; `EmptyState` with an icon and a next
  step on empty lists; money boxes (label names UGX) show commas as you type (`ShillingsFormatter`); one header
  height on every page; tooltips on every icon-only button.
- Batch 3 (17–24), all in `RowList` (`widgets/table.dart`), so every list has them:
  - Click a heading to sort, again to reverse, a third time for the usual order. `sortKey()` reads a cell's first
    words as a number, money, a date or text (tested in `table_sort_test.dart`). `sortable: false` keeps a list's
    order (the cash book's running balance, a count).
  - Up/Down/Home/End move a bar through the rows once a row is clicked; Enter opens the row.
  - Lists narrower than their columns hold the first column still and scroll the rest sideways.
  - `totals:` gives a pinned totals row (expenses, cash book, sales lines, stock sheet).
  - `total:` and `filters:` show "6 of 32 shown" and chips with ✕ (medicines, customers, suppliers, kits,
    insurers, debtors, sales lines).
  - `menu:` gives a right-click menu (medicines, customers, sales history).
  - Lists over 20 rows are lightly striped.
  - `recall()`/`keep()` remember each page's period, tab and filters while the app is open (nine report and money
    pages, the customers and debtors tabs, the sales lines filters).
- Batch 4 (25–33):
  - Till: once a sale takes a medicine to its reorder level or under, an amber "only 3 inhalers left after this sale"
    (once a medicine a sale; `notify(..., warn: true)`).
  - Text size (Normal, Large, Larger) is each person's, on this computer, in the look menu (`textSizeProvider`
    in `state/look.dart`; rows in lists grow with it).
  - Only the open menu group shows its pages, folding smoothly. Pages show counts from today's alerts (reorder
    list, expiry, held sales; `menuCountsProvider` in `shell.dart`), and a folded group shows the sum.
  - Customer, supplier and insurer names are links (`widgets/record_link.dart`) that open their page with the
    record in its side panel (sales history, sales lines, debtors, deliveries).
  - Drag the menu's edge to resize it (220 to 400 px); double-click the edge to keep it folded to icons. Kept per
    computer (`menuShapeProvider`).
  - Lists come back where they were scrolled, and medicines, customers, suppliers, insurers and kits keep the
    row that was open.
  - The dashboard or the till is still the usual first page; each person can pick "Start on this page after
    signing in" from their name menu (kept on this computer).
- Batch 5 (34–41):
  - Every `Field` tells its `SaveDialog` about itself. A form with something typed asks "Leave without saving?" on
    Cancel, Esc or a click outside. Boxes marked `required: true` show a red dot, and Save stays off (its tooltip
    names what is missing) until they are filled: amounts, names, the medicine price and the temperature.
  - The expense form starts on the kind and way of paying used last; deliveries and purchase orders start on the
    last supplier (kept on this computer; a supplier no longer on the list is dropped).
  - `Field(suggestions:)` offers names already used: payee, prescriber, clinic (`namesUsed()` in `table.dart`).
  - Line charts: resting the mouse marks the nearest day or month and shows its exact figures in a card.
  - PDFs (with page numbers) on every report: now also the stock sheet, expenses, expiry and reorder list.
  - `PeriodPicker` has a dates button for any From–to range (`Period.custom`, one choice for the app while open).
  - `Figure(change: (now, before))` shows ▲/▼ against the same number of days just before (`daysBefore()`): sales,
    returns and profit on Sales and profit; spent on Expenses.
  - To make room on Expenses, its period buttons leave out Yesterday and its main button says "New expense".
- Batch 6 (42–54):
  - Receipts can carry a logo (Settings > Receipt: choose a PNG or JPEG; `print/logo.dart` turns it into
    black-and-white dots, at most 384 wide, printed with GS v 0) and a QR code of the sale number for returns
    (GS ( k; not on training sales). The page shows the receipt to scale on 58 or 80 mm paper
    (`widgets/receipt_paper.dart`). Still needs a real printer to check the logo and the QR code.
  - Sign-in: round initials buttons; a wrong PIN turns the dots red, shakes them and clears them; a clock with the
    date, pharmacy and today's sales count; a note when an open sale stays on the till for whoever signs in; a
    warning when Num Lock is off (seen from the number pad) or Caps Lock is on.
  - Five wrong PINs: the panel shows the minutes left, and the owner can unlock early with their own PIN
    (`People.unlock`, audited as `pin_unlocked`).
  - Idle lock: a ten-second countdown at the top first; any key or click cancels it (`_LockingSoon` in `shell.dart`).
  - After signing in, a greeting with the shift on this till, or "No shift is open" with an Open one button.
  - Client screen: the running total sits big in the lower part and rolls to its new value; each line slides in.
    With no sale open it shows the pharmacy name, the receipt logo, opening hours (Settings > Receipt > Client
    screen, `display.hours`) and a health tip that changes every 12 seconds.
- Batch 7 (55–60):
  - Till tour (`widgets/tour.dart`): five steps that light up the search, the sale, Pay, the keys bar and the menu
    (`TourTarget` marks each part). It starts by itself the first time the till opens on a computer (device pref
    `tour.till`; never in tests) and can be replayed from the till's ? panel or Get help > Till tour.
  - A ? beside every page title with help opens a side panel (`widgets/page_help_panel.dart`) with numbered steps
    and the related questions (`data/page_help.dart`). A crowded header now shrinks its tools slightly instead of
    overflowing (`PageFrame`).
  - Ctrl+K also finds settings (`settings/settings_index.dart`): choosing one opens its page, scrolls to the row and
    makes it glow (`Spotlight`, `settingToShow` in `widgets/forms.dart`). `test/settings_index_test.dart` checks every
    entry names a real row.
  - `FormSection(unsaved:, onReset:)`: an amber "Unsaved changes" mark per section and "Reset to usual" after one
    confirmation, on Tills and printers and on Receipt, tax and payments.
  - Tills and printers: test buttons for the printer, the cash drawer and the client screen, each with its result
    beside it. The walk test skips "Show a test" so tests never open a second window. Still needs a real printer,
    drawer and second screen to check.
- Batch 8 (61–72), dark looks:
  - In `Look.collection` (theme.dart), dark looks get body text 14% toward the muted tone, chart fills at 82% over
    the page, a deeper glass veil (`0x8C000000`) with a lighter edge, fields filled with the card tone, scrollbars and
    date and time pickers in the look's tones, and a soft accent glow on the focused field (`GlowBorder`) and on the
    chosen row in lists (`RowList`).
  - Status colours were already lightened for dark; `look_test.dart` now checks green, amber and red at 4.5:1 on the
    page, cards and their soft fills in all ten looks, and that dark menus are darker and cards lighter than the page.
  - `LookMode.night` ("Dark at night"): dark between hours set per computer (device pref `look.night`, 19 to 7 at
    first), checked every minute (`nightNowProvider`). Settings > Look and colours has an "On this computer" section.
  - Switching between light and dark fades over 250 ms: `app.dart` keeps a picture of the last frame
    (`toImageSync`) and fades it out over the new colours. Not when Windows turns animations off.
  - Receipt and label previews stay white paper on a dark surround (`Palette.paperSurround`).
  - Night till: the moon button beside Retail/Wholesale dims everything on the till but the total and Pay
    (`widgets/dimmable.dart`, device pref `till.night`).
  - Fixed: the receipt preview from batch 6 cut off the right edge of each line (the theme's letter spacing); it now
    measures the real font and fits 32 or 48 letters exactly.
- Batch 9 (73–78), stock and shifts:
  - `widgets/stock_marks.dart`: `expiryTone` (red under 3 months or expired, amber under 6, green over a year),
    `StockBar` (a thin bar under the stock count, full at twice the reorder level, with a mark at the level) and
    `showBatches`, a side panel of a medicine's batches with an "Open in Medicines and prices" button.
  - The stock count on the till results, Medicines and prices, and the Reorder list opens that panel. Expiry dates
    there are coloured by `expiryTone`.
  - Dashboard: a live shift card on top (`widgets/shift_card.dart`: float + cash sales − given back + paid in −
    paid out = expected; hides the expected cash when blind counts are on) and an "On duty today" card
    (`onDuty` in `data/people.dart`: first and last sign-in from the audit, with that day's shift).
  - Opening and closing checklists in the start and close shift dialogs (`ShiftChecklist`). Unticked items do not
    block; they are written to the audit as `checklist_open` / `checklist_close` with `{'missed': [...]}`.
  - Tests: two new in `shifts_test.dart`. Full suite 346 pass; walk 495 presses, 0 problems.
- Batch 10 (79, 80, 85, 86), A4 papers. 81 to 84 moved to batch 11.
  - `print/a4.dart` is the shared layout: `A4Style` (pharmacy, the receipt's address, phone, TIN, footer and logo, plus
    `a4.bank`, `a4.momo` and `a4.terms` settings), `a4Head` (logo, pharmacy, paper name and facts), `a4Parties`,
    `a4Table` (dark head row, light bands), `a4Totals`, `a4HowToPay`, `a4Signatures` and `a4Document` (footer with page
    numbers). Dates on paper read "13 Dec 2026".
  - Invoice (`invoice_pdf.dart`) rebuilt on it, with how-to-pay details when there is a balance due.
  - `print/papers_pdf.dart`: `DeliveryNote.transfer` / `.sale` with `deliveryNotePdf` (no prices; a Received column to
    write in, filled once a transfer is received); `QuoteDoc` with `quotationPdf` ("Valid until" up top, the terms
    note); `statementPdf` with an ageing table.
  - `ageing()` in `data/backoffice.dart`: payments and returns clear the oldest credit first; what is left goes into
    0 to 30, 31 to 60, 61 to 90 and over 90 days.
  - Buttons: Delivery note in a sale's detail (when it has a customer or insurer) and in a transfer; an A4 icon on each
    quotation; "A4 statement" and a debt-age strip in a customer's panel. All go through `widgets/a4_out.dart`
    (`openA4`), which saves under Documents and opens the PDF.
  - Settings > Receipt, tax and payments has an "On A4 papers" section, also in the settings search.
  - `FormRow` now puts the words above the box when the row is too narrow for both side by side.
  - Tests: `invoice_test.dart` grew to 6 tests. Full suite 351 pass; walk 495 presses, 0 problems.
  - The PDFs were checked as pictures (pdftoppm). Printing them on a real A4 printer is still to be checked.
- Batch 11 (81–84), money and team. Data in `data/day_checks.dart`.
  - Day close in five steps (`money/day_close_steps.dart`, opened by Close on Money > Shifts): the cash each shift
    counted (`shiftCounts`), mobile money against the statement, card against the machine's total, the differences
    (a note is required when any), then the close. What was found goes in the audit log as `day_checks` after the
    `day_close` entry (`recordDayChecks`).
  - Mobile money match: `parseMomoStatement` reads a CSV by its column names (date/time, amount or credit,
    transaction id or reference, from), keeps money in only and skips account lines above the header.
    `matchMomo` pairs on the reference typed at the till first, then on the same amount at the nearest time (within
    3 hours); statement lines from other days are left out. The file is picked with `importFileProvider`.
    Not yet tried on a real MTN or Airtel export: the column names may need adding once Herbert sends one.
  - Staff sales board (`reports/staff_board_page.dart`, nav `team.board`, `needs: 'owner'`, so only the owner sees
    it): month by month, best first, with average, discounts, returns and voids (`staffBoard`).
  - Handover notes: a second box when closing a shift ("Note for the next person"). It is kept in the audit log
    (`handover`), and the next person to sign in within 24 hours sees it once (`handoverFor`, shown by the shell
    after sign-in; "Got it" writes `handover_read`).
  - Tests: `test/day_checks_test.dart` (6). Full suite 357 pass; walk 499 presses on 52 pages, 0 problems.
    The walk skips "Load the statement".
- Batch 12 (87–89), sounds and alerts.
  - Scan sounds (`core/sounds.dart`, `state/sounds_state.dart`): Windows' own `Beep` from kernel32 through
    `dart:ffi` on a short-lived isolate (no new package), a 1750 Hz blip when Enter adds a line and a 330 Hz low tone when
    nothing matches or the match is out of stock. On unless turned off per computer (device pref `till.sounds`,
    Settings > Tills and printers > At the till). Tests use `RecordingSounds`; elsewhere `SilentSounds`.
    Needs checking on a real Windows till: how loud Beep is depends on the PC's sound driver.
  - Alert centre: `Alert.group` and `groupAlerts` put alerts under Expiry, Stock, Cold chain and storage, Refills and
    Today, the topic with the most pressing alert first. Opening the bell no longer marks everything read: opening
    an alert marks it, and "Mark all read" marks the rest.
  - New alerts slide in at the top right (`widgets/alert_toast.dart`, `showAlertToast`), stay 8 seconds (longer while
    the pointer is on them) and stay in the bell. Still once a day per alert, and quiet from 9 pm to 7 am.
  - Tests: sounds in `till_flow_test.dart`, grouping in `alerts_test.dart`. Full suite 359 pass; walk 499, 0 problems.
- Batch 13 (90–93), first setup.
  - `main.dart` no longer puts the sample pharmacy in. An empty database opens on the setup wizard
    (`ui/setup/setup_wizard.dart`, `setupNeededProvider`) instead of the shell.
  - Welcome screen: "Set up my pharmacy" or "Try it with sample data first" (`startTrying`, `setup.state=trying`).
  - Five steps with a menu rail: Your pharmacy, Your PIN, Look, Printer (from the installed printers), Medicines
    (import a CSV next, or start empty). `startPharmacy` (`data/setup.dart`) writes the branch (till code is the
    branch's first letter + 1), the owner and PIN, receipt settings, printer, look and `setup.state=live`, and
    refuses a database that is not empty. After setup the shell opens `pageAfterSetup` (the import page).
  - Go live from samples: the dashboard's "Go live" opens the same steps; `stageGoLive` builds a fresh database at
    `<db>.restore` (this computer's own `device.*` choices carried over), and the app restarts so
    `Backups.applyStagedRestore` swaps it in, keeping the sample database beside it.
    Needs checking on Windows: the restart (`Process.start` detached, then exit).
  - Setup checklist card on the owner's dashboard (`widgets/setup_checklist.dart`): six items with a progress bar,
    a go-live banner while trying, Hide.
  - Import page: "Every row / Only the N with a problem" filter, problem rows in red, and a preview of the first three good rows as they will
    look on the till.
  - The printer step picks the printer that looks like a receipt printer. Imports now take a year and month expiry
    ("2027-08" means the end of August 2027).
  - Tests: `test/setup_test.dart` (7). Walk test skips "Go live". Full suite 366 pass; walk 499, 0 problems.

- Batch 14 (94–97), speed and polish.
  - Long lists: `RowList` makes a row's cells only when the row comes on screen (unless sorting, which needs them
    all once). Pages with a search keep their slower figures (whole-list count, stock worth) in a `Memo`
    (`widgets/memo.dart`) until the data changes: Medicines, Customers, Insurers, Kits, Suppliers. With 13,000
    medicines, a keystroke on Medicines went from about 150 ms to about 70 ms in a debug test run.
  - Splash (`ui/splash.dart`): drawn first, so the window opens at once while the database opens. If the database
    cannot be opened (for example already open in another window), it says so with what to try, instead of a blank
    window.
  - Window place (native, `windows/runner/window_place.cpp`): the till's window opens where it was closed (size,
    place, monitor, maximized), kept per Windows user in `HKCU\Software\RxPos Pro`. A monitor that has gone means the
    usual place. The client screen window is not affected. Needs checking on a real Windows PC (CI only compiles it).
  - Touch screen mode (`state/touch_state.dart`, device pref `touch`, Settings > Tills and printers > At the till):
    roomier theme density (buttons and fields about 12 px bigger), list rows 12 px taller, and on Pay a big number
    pad fills the left half (`NumberPad`, `PadKeys`). Needs checking on a real touch screen.
  - Tests: `test/lists_test.dart` (3), a touch test in `till_flow_test.dart`. Full suite 370 pass; walk 499, 0 problems.

- Batch 15 (98–101), till second set.
  - In place: the chosen line's "2 strips × 1,000" opens two boxes (how many, price). Enter keeps, Esc puts back, and
    the keys go back to the search. A lower price becomes the line's percent discount (rounded to a whole percent,
    within the person's own limit, and refused without the discount right); a higher one is refused (prices are set
    in Medicines and prices). No new money field: the sale is saved as before.
  - Cheaper same medicine (`Catalog.cheaperSame`, `Catalog.strengthOf`): offered on the chosen line when another
    medicine has the same generic, form, unit, pack and strength (read from the name), costs less, and has enough in
    stock. Retail prices only. One click swaps (`Cart.swapLine`: same amount, same pack size if it has one, keeps
    directions, drops the old discount), with Undo.
  - Pack or units: a two-way switch on every line that can be sold both ways (the menu when there are more choices).
  - F2 Hold asks for a short name (the client's name filled in), shown on Held sales.
  - Fixed on the way: the till's line callbacks used the cart as it was when the page was built, so two quick changes
    could undo each other; they read the cart as it is now.
  - Tests: `test/till_lines_test.dart` (6). Full suite 376 pass; walk 498, 0 problems.

- Batch 16 (102–103), accessibility.
  - Narrator names: list rows are read as one sentence, each heading with its cell ("Medicine: Albendazole 400 mg,
    Shelf: A2, …"), and carry the row's click; rows with an unheaded button column keep those buttons reachable.
    Every form row names its control by its words (switches, text boxes, dropdowns); tick boxes on People, Shelves,
    Look and Labels say what they tick; icon-only segments on Expiry are named; figures read as one phrase.
  - `test/narrator_test.dart` opens every page with semantics on and fails on any clickable thing or text box without
    a spoken name (0 now). It checks pages as they open, not dialogs. Needs a listen with Narrator on Windows.
  - Out-of-stock search results: up to three in-stock medicines with the same generic name show right under the
    first two that are out (the same form first), marked "In stock instead of …"; Down and Enter adds one.
  - Tests: narrator test, one more in `till_lines_test.dart`. Full suite 378 pass; walk 498, 0 problems.

- Batch 17 (104–108), reports second set.
  - New `lib/data/insights.dart` (no UI): `busyHours` (weekday by hour, voided sales left out), `deadStock` (in stock,
    no sale since a day, value at cost), `marginWatch` (today's price without VAT against the last delivery's unit
    cost, with the margin at the delivery before), `abc` (A = first 80% of sales without VAT, B to 95%, C the rest)
    and `priceTrends` (cost a unit per delivery, change first to last, cheapest supplier). `daysAgo(today, n)`.
  - Reports, Busy hours (`reports.busy`): 4 weeks / 3 months / 12 months; busiest hour and day, sales, taken; a
    shaded grid Monday to Sunday by opening hours, each square with a tooltip and a spoken name.
  - Reports, Stock health (`reports.health`): four views. Not selling (60/90/180 days, money tied up), Margin watch
    (floor 10–30%, kept in setting `reports.margin_floor`, default 20), ABC groups (period picker), Supplier prices
    (6 months / 1 / 2 years). A row opens the medicine. Both pages are optional in nav, need `reports`.
  - Tests: `test/insights_test.dart` (5). Full suite 383 pass; walk 524 on 54 pages, 0 problems.

- Batch 18 (109–110), ordering.
  - Reorder list: a tick box on every line that needs ordering (click a line to tick or untick it), "Tick all" and
    "Untick all", and "N of M lines ticked · about UGX …". Copy, and "Make purchase orders" (then "Order N ticked
    lines"), take only ticked lines. The preview shows each supplier's expected total, and all the orders' total.
  - Purchase orders: the detail panel shows a timeline: Made (or Asked for, then Approved), Sent, Received, or Deleted,
    each with its time and who; steps still to come are hollow. One delivery fills one order (`purchase_order.purchase_id`
    is unique), so "Part received" is worked out, not stored: a received order whose delivery brought fewer units of a
    line than ordered. It shows an amber "Part received" tag, the short lines ("Cetirizine 10 mg: 0 of 50 strips came")
    and "Order the rest", which makes a new draft to the same supplier for what is missing, noted "The rest of order …".
    `PurchaseOrders.timeline`, `shortLines`, `orderRest`; `OrderRow.short`/`partReceived`. No schema change.
  - Tests: two more in `orders_test.dart`, new `test/ordering_test.dart` (2 widget tests). Full suite 387 pass; walk 526,
    0 problems.

- Batch 19 (111–112), audit and safety.
  - Audit log (`lib/data/audit.dart`): `AuditKind` groups every action (sales, money, stock, orders, people, settings,
    everything else) and `riskyActions` marks voids, refunds, safety overrides, wrong or locked PINs, price changes,
    stock adjustments, cancelled counts, day reopen, purchase corrections, credit limits, cancelled vouchers, advances,
    loans, deleted orders, role and user changes, and merged medicines. `auditEntries` takes `userId`, `kind`,
    `riskyOnly`; `auditPeople`. The page is a flat RowList: Everyone/person, kind, "Risky only", day stepper plus a date
    picker, "N lines · N risky", "Show all"; risky lines carry a red flag and red text.
  - Safety check (`reports.safety`, needs `audit`; `lib/data/safety.dart`): one day's voids (who voided, who sold, why),
    sales with discounts over 5/10/15/20% (setting `reports.safety_discount`, default 10), refunds (voids left out; a
    void also writes a `sale_return`, linked by `sale_void.return_id`) and closed shifts whose count differed. Opens on
    yesterday; a line with a receipt opens the sale. The owner's bell (anyone with `audit`) shows "Safety check: N
    things from yesterday" when yesterday was not clear.
  - Tests: `test/safety_test.dart` (3 data, 1 widget). Full suite 391 pass; walk 549 on 55 pages, 0 problems.

- Batch 20 (113–116), labels and kits.
  - "Prices changed since the last print (N)" on Shelf labels adds, in one click, every active medicine whose retail
    price changed since labels were last made (audit `price_change` lines that start "Price of", so wholesale changes
    are left out) or is not the price on its last label. Making labels saves each label's price (setting
    `labels.printed`, a map) and the time (`labels.last_print`). `ShelfLabels.priceChanged`, `markPrinted`.
  - Three layouts (`LabelLayout`): Price large (the price always shows), Name large, With barcode (the old label).
    Barcodes are made only for the barcode layout. `LabelType` holds the type sizes, shared by the PDF and the preview.
    Layout and size are remembered (settings `labels.layout`, `labels.size`).
  - Preview: `ui/stock/label_face.dart`. `LabelFace` draws a label with the real bars (the `barcode` package, now a
    direct dependency; it already came with `pdf`), at real size (96 px to the inch) for rolls, the first three labels.
    A4 shows page 1 small (`LabelSheet`), and "See the sheet larger" opens it in a dialog. A medicine with no barcode
    yet shows faded stand-in bars. Real size is only real at 100% Windows display scale; check it with a ruler.
  - Kits: `KitInfo.runsOutFirst`, the medicine whose stock makes the fewest kits (only for kits of two or more
    medicines; not kept with a sale). Kits list has a "Runs out first" column; the panel tags that part and says
    "N in stock, enough for M" for each.
  - Tests: two in `labels_test.dart`, one line in `kits_test.dart`, new `test/labels_kits_page_test.dart` (2). Full
    suite 395 pass; walk 552, 0 problems.

- Batch 21 (117–120), count and expiry. The last of the UI plan.
  - Stock count: a "Blind count" switch when starting (on by default). Counting is "Shelf by shelf" (default) or
    "Find a medicine". Shelf by shelf walks the shelves in map order (`countByShelf` in `data/shelves.dart`: grid
    shelves by row then column, other places, then "No shelf"), with previous/next, a progress bar, "X of Y batches
    counted · a of b shelves done" and "Next: shelf A2". Fields go on with Enter. In a blind count the system figures
    stay hidden until posting; the post dialog then shows them for the lines that differ ("1 differs").
  - Expiry: a third view, Timeline (`ui/stock/expiry_timeline.dart`): value expiring each month for 12 months with
    expired first (`expiryMonths` in `insights.dart`), bars in the expiry colours; tap a bar for its batches, a row
    opens the medicine. The view is remembered on the device (`expiry_view`).
  - Till: each cart line shows the expiry it sells from ("Exp 08/27", "+1" when it spans batches), amber inside the
    warning, red when urgent (`Catalog.takesFrom`, first to expire first, later lines of the same medicine after the
    earlier ones). An open line shows it beside the total, to leave its second row for editing.
  - Tests: `test/count_expiry_test.dart` (6). Walk 562 on 55 pages, 0 problems.

- Batch 22, a compact menu (docs/GAPS_PLAN.md, part 1). Herbert's list of 111 gaps against RxPOS 1.43.0 is planned
  in `docs/GAPS_PLAN.md`; that file is now the work plan, with a "Done so far" list.
  - The 55 pages are 18 menu entries. Pages that belong together are tabs of one entry (`hubOf` in `ui/nav.dart`: page
    id to entry title; `tabTitleOf` for shorter tab names). Every page keeps its id, permission and module switch, so
    alerts, links and tests still open the right page: `stock.labels` opens Medicines on its Shelf labels tab.
  - `entriesOf(section)`, `entryTitle(entry)`, `tabsOf(session, pageId)`. An entry whose other tabs a person may not
    open shows as the plain page. `sectionOf` now looks pages up (Reminders moved to Sales and customers but keeps the
    id `team.reminders`).
  - `HubTabs` in `shell.dart` draws the tabs above the page, outside the page's fade, with each tab's badge. The menu
    badge of an entry adds up its tabs. Going back to an entry opens the tab last used on it (`_lastTab`, per run). A
    section that is a single entry (Settings) shows no row under it. `PageFrame` starts 16 px from the top under tabs.
  - Test: `test/compact_menu_test.dart` (3).
- Batch 23, safety at the till (critical gaps 3 to 6).
  - Prescription-only medicines (not controlled): F12 asks "Prescription checked?" first; Cancel has the focus so a
    scanner's Enter cannot confirm (`ui/till/sale_checks.dart`, `askRxChecked`).
  - Controlled medicines: F12 opens "Controlled drug: register details" (patient, ID or phone, prescriber, registration
    number, prescription number, clinic, date), filled from the client. Kept on the cart (`CartRegister`); `Sales.complete`
    refuses the sale without it (unless the register module is off) and saves it as the sale's prescription in the same
    transaction. Step 023 adds `prescription.patient_id` and `rx_no` (`packages/schema/migrations`, then
    `tool/sync_schema.sh`).
  - Expired stock: `allocate` now always takes batches in date first; expired ones come last and a shortfall never lands
    on them. With "Expired stock may be sold" on, F12 asks "Sell expired stock?" only when the stock in date runs out,
    with a reason of 3+ letters (`TillChecks.expiredNeeded`). The sale takes expired stock only with that reason
    (`Cart.expiredReason`), writes audit `sell_expired` (risky) and shows on the Safety check ("Expired sold").
  - Stock losses: one adjustment line or count line losing more than the loss limit at cost (setting
    `stock.loss_limit`, default UGX 50,000; 0 off; expired write-offs not counted) needs a manager's PIN when the person
    may not approve (`StockControl.adjustNeedsApproval`, `countNeedsApproval`, `approvers`; `adjust` and `post` take
    `approverId`/`approverPin` and check the PIN before changing anything; the audit line says "approved by"). The UI
    asks with `withManagerPin` (`ui/widgets/manager_pin.dart`). Note: the default roles that may adjust stock (owner,
    admin) may also approve, so the PIN is asked only of roles given stock rights without approve.
  - Settings > Receipt, tax and payments has a new "Stock and safety rules" section: expired stock may be sold, sell
    more than the system shows, expiry warning days, the loss limit and the refund limit (these had no screen before).
  - Tests: `test/sale_safety_test.dart` (8), `test/sale_safety_page_test.dart` (3); `backoffice_test.dart` updated for the
    register coming before the sale; `screens_test.dart` confirms the prescription; the shared case in
    `packages/test-cases/stock.json` now says expired stock goes after the stock in date. On a stock count the
    "Next: shelf" button moved up beside the progress line, so it stays in view under the tabs.
    Full suite 415 pass; walk 555 on 55 pages, 0 problems.

- Batch 22b, a shorter menu. One flat list of 12 entries, no groups to open: Dashboard, Till, Sales, Customers,
  Medicines, Buying, Stock checks, Money, Reports, Owner checks, Team, Settings (table in GAPS_PLAN.md). Each
  `NavSection` in `ui/nav.dart` is now one menu entry and its pages are the entry's tabs; `hubOf`/`entriesOf` are gone,
  `tabsOf` returns the section's visible pages. `_MenuRow` in `shell.dart` draws a row (icon, name, summed badge, key);
  the folded rail on the till is 53 px an item so all 12 fit at 768 px high. `tabTitleOf` shortens tab names so the
  eight Reports tabs fit at 1366 px. Going back to an entry opens its last tab (`_lastTab` by section id).

- Batch 25, the till (GAPS_PLAN.md). Batch 24 (VAT categories, EFRIS) is skipped on Herbert's word.
  - Typed price: new permission `price_edit` ("Type a new price on a line at the till"; admin and pharmacist by
    default, owner has all). `CartLine.priceOverride`, `listPrice`, `price`; `Cart.setPrice(i, price?)`. On the till the
    line price box sets the exact price for those who may, else it keeps the old percent-off. `Sales.complete` refuses a
    typed price without the permission and writes audit `till_price` (risky). The line says "price changed".
  - Open sale kept: `CartNotifier` saves the cart to the device pref `open_cart` on every change and restores it on
    start (`restored`); the till says "The sale that was open when RxPos closed is back on the till".
  - New client at the till: F3 picker has "Add a new client" (`showAddClient` in `ui/till/dialogs.dart`: name, phone,
    allergies; uses `Customers.save`, so the same checks). Setting `till.client_required` ("Every sale needs a client",
    Settings > Receipt, tax and payments > Stock and safety rules): F12 on a walk-in sale opens the picker first, and
    `Sales.complete` refuses a walk-in sale.
  - Mobile money: the reference is "Transaction ID from the message", 4+ characters or the sale is refused; the receipt
    adds "Payment recorded by staff (not confirmed by the network)". Older tests now give 4+ character references.
  - Credit limit: `CreditLimitPassed` (a `SaleRefused`). Staff with `money` go on; others must give `Cart.creditReason`
    (3+ letters, asked by the till). Both write audit `credit_over_limit` (risky) with the reason. The reason is dropped
    when the client changes.
  - Search: a barcode (6+ digits) finds an exact match or nothing, and the till says "No medicine has the barcode N".
    Fewer than 5 hits falls back to `Catalog._loose` using `Catalog.fold` (ph=f, ae/oe=e, y=i, ck=k, double letters,
    "500 mg"=500mg) across name, generic, form, category and other names.
  - Held sales: age (red after 4 hours), items, total, who held it, "Throw away" with a confirm (Keep it focused);
    `Sales.discardHeld` writes audit `held_discard`.
  - Not done: payment methods the owner edits and Bank transfer. The `payment.method` CHECK allows only cash,
    mobile_money, card and credit, so it needs a table rebuild migration; left for a later batch.
  - Tests: `test/till_rules_test.dart` (12), `test/till_client_page_test.dart` (2).

- Batch 26, medicines and stock (GAPS_PLAN.md).
  - Settings (`Settings` in `data/database.dart`, shown in Settings > Receipt, tax and payments > "Prices and ordering"):
    `price.retail_markup` 40, `price.wholesale_markup` 20, `price.round_to` 100, `price.target_margin` 25,
    `order.lead_days` 3, `order.cover_days` 14, `order.window_days` 30/60/90, `order.whole_packs` on.
  - `core/pricing.dart`: `priceFromCost` (rounds up), `marginOf`, `priceForMargin`.
  - Medicine form: "Cost of one" and "Prices from cost (+40%)"; for a new medicine, opening stock (quantity, batch,
    expiry). `ProductInput.cost` (audit `cost_change` on an edit) and `ProductInput.opening` (`OpeningStock`): a batch
    and a movement of kind receive, doc_type `opening_stock`, audit `opening_stock`, change record `opening_stock`.
  - Change the unit (medicine detail, "Change the unit"): `Medicines.changeUnit(session, id, newUnit, perOld, packName)`.
    Movements are append-only, so each batch gets a movement of kind adjust, doc_type `unit_change`, adding
    qty × (per − 1); batch costs, price, wholesale and cost are divided; reorder level and pack sizes multiplied; the
    old unit becomes a pack at its old prices and the till starts on it. Refused during an open count, with an open
    purchase order, or when a kit uses it. Past sale lines keep their old unit (reports of units sold mix units across
    the change). Change record `unit_change`. The stock card says "Unit changed" and "Opening stock".
  - Receiving: "New medicine" beside the medicine search; "Invoice total" (the lines must add up to it, else
    `receive` refuses); Save needs "I checked every line"; warnings for a line total that looks like one pack's cost and
    for a margin under the target, with the price that keeps it.
  - Reorder: `reorder(days:, wholePacks:)`; `ReorderRow.packSize` from the last delivery's pack (or the biggest pack).
    The page has "Rate of sale from the last 30/60/90 days" and starts from the settings; the Order column shows
    "2 × 28".
  - `packages/schema/change-record.schema.json` gained the entities `unit_change` and `opening_stock`.
  - Tests: `test/medicines_stock_test.dart` (11).

- Batch 27, reports and the loss watch (GAPS_PLAN.md). The menu stays at 12 entries; one page was added (56 now).
  - `data/losses.dart`: `stockLosses(db, from, to)` gives a `LossReport` (lines, taken off, found, net, `shrinkagePct`
    against the cost of sales, `byReason`, `byPerson`, `csv()`). Losses are movements of kind adjust, count and expire,
    leaving out supplier returns, unit changes and opening stock. `lossWatch(db, now, dailyLimit)` flags a day's net
    loss over the limit and one person's 10+ adjustment or count documents within 60 minutes.
  - New page `checks.losses` "Stock losses" (`ui/reports/losses_page.dart`) under Owner checks, with the CSV button.
  - Alerts (`data/alerts.dart`): `loss` (urgent, audit permission, opens Stock losses), `no_delivery` (no purchase in 7+
    days, receive permission), `order_day` (setting `order.day` 1–7, the reorder count). All in the Stock group.
  - Settings: `stock.daily_loss_limit` (UGX 100,000; 0 off) in Stock and safety rules; `order.day` in Prices and ordering.
  - Reports > Accounts (was "Balance sheet and cash flow", `statements_page.dart`): Income statement (opens first),
    Balance sheet, Cash flow, Purchases. `Reports.incomeStatement` (extension `Statements` in `data/reports.dart`): sales
    without VAT after returns, cost of sales, gross, expenses by category, expired written off, other stock lost, net,
    VAT collected shown apart. `purchasesBySupplier`: deliveries, bought, paid on delivery, on credit. Both save as PDF.
  - Stock health "Margin watch" is now "Price check": its floor starts at the target margin setting, it includes medicines
    with only a typed cost, and shows "Price for N%" (`MarginLine.priceFor`, with VAT, rounded up to the price rounding).
  - Tests: `test/losses_reports_test.dart` (8); `compact_menu_test` expects 56 pages.

- Batch 28, sales history and correcting a sale (GAPS_PLAN.md).
  - `Sales.find(from, to, query, medicine, userId, method, status)` (status all, kept, voided, returned, corrected);
    `recent()` calls it. `SaleSummary.corrected`, `status`, `counts` (0 for voided or corrected, else total less
    returns). `Sales.csv(list)`.
  - Sales history (`ui/pages.dart`): period picker, person, payment and status pickers, sale/customer search, medicine
    search, footer count and total, PDF and CSV. The page now needs only `sell`: without `sales_view` it shows the
    person's own sales of today and no filters (`people_test` changed to match).
  - Correcting: sales are append-only (triggers), so a correction never changes one. Migration 024 adds `sale_edit`
    (old sale, credit note, new sale, who, why; never changed). `data/sale_edit.dart` `SaleEdits`: `whyNot` (voided,
    corrected already, part returned, closed day, insurer, more than one payment method, voucher or points, kit),
    `cartFor` (lines at the prices charged as typed prices, client; discounts not carried), `save` (one transaction:
    full return with reason Other and note "Corrected: why", approved by the editor, then `Sales.complete`, then the
    link row, audit `sale_edit` (risky), change record `sale_edit`), `linkOf`. New permission `sales_edit` (owner, admin).
  - In Sales history the row menu has "Correct the sale": asks why, loads `cartFor` onto the till (`Cart.editing`,
    kept in the saved open cart) and opens the till. The till shows a banner with Cancel; paying calls `SaleEdits.save`.
    Sale detail says "Corrected: replaced by N" or "This corrects N" with the reason.
  - The return sheet warns when the sale's day is closed (the return lands in today's figures).
  - Audit kinds: `sale_edit` (sales), `unit_change`, `cost_change`, `opening_stock` (stock).
  - Tests: `test/sale_edit_test.dart` (3).

- Batch 29, prescriptions, register and receipt (GAPS_PLAN.md).
  - Migration 025: `prescription` gains `diagnosis`, `refills_allowed` (0–12), `refill_of` (a refill sale points to the
    first prescription), `pending_id`. New append-only tables `rx_pending` + `rx_pending_line` (a prescription brought
    in, not dispensed yet) and `rx_status` (dispensed with its sale, completed, cancelled; with why). Change-record
    entities `rx_pending`, `rx_status`.
  - `data/rx.dart` `RxBook`: `addPending`, `items`, `list(query, status)` (waiting ones and first prescriptions; refills
    are counted on the first), `card`, `refills`, `dispenseCart` (lines, directions as a note, client, register filled
    from the prescription), `refillCart` (the first sale's lines and directions at today's prices), `whyNoRefill`,
    `close(cancel:)`, static `checkSale` (inside the sale transaction) and `saveForSale` (one `prescription` row per sale
    from `Cart.rx` joined with the controlled register; marks a waiting one dispensed). Status: waiting; dispensed while
    refills are left; completed when used up or closed; cancelled.
  - `Cart.rx` (`CartRx`, kept in the saved open cart). `Sales.complete` checks and saves it. The till shows a green
    banner with "Take off" (sells the medicines without the prescription).
  - `Prescriptions.add` (recorded after the sale) takes diagnosis, refills allowed and the prescription number.
  - Prescriptions page: Sales without one / Waiting / Refills left / All, search, New prescription (medicine finder,
    quantity and directions per line), Dispense, Refill, menu Mark completed / Cancel it. Next due turns red when due.
  - Controlled register: PDF (one table per medicine) and CSV (`registerCsv` in backoffice.dart).
  - `data/recall.dart` `Recalls.find(batchNo)`, `of(batchId)` → `BatchRecall` (left, received, sold, brought back,
    `holders` with what each client still has, every movement, `csv()`). `ui/stock/recall_dialog.dart`: `showRecall`
    (from the recall icon on each batch in the medicine detail) and `findBatchToRecall` (Batch recall button on Expiry).
  - Receipt (`print/receipt.dart`): `ReceiptItem.batches` (`batchesOf`) and `vatBp`; letters A/E after amounts when the
    sale has VAT, with a key line; `owedAfter` (balance on account as it stood after a credit sale); `returns` and
    `refunded` (REFUNDED at the top, returns and "Kept after returns" at the foot of a reprint). `ReceiptStyle.batches`
    (setting `receipt.batches`, switch in Settings > Receipt). `print/receipt_pdf.dart` makes a roll-width PDF; the
    sale-done panel has "PDF (D)".
  - Cash drawer pin: `PrinterSetup.drawerPin` (setting `printer.drawer_pin`, 2 or 5) in Tills and printers;
    `EscPos.openDrawer(pin:)`. Needs a real drawer to confirm.
  - Audit kinds: `rx_pending`, `rx_cancelled`, `rx_completed` (sales).
  - Medicine detail: everything under the name now scrolls as one list (it overflowed at 768 px once the buttons
    wrapped to two rows).
  - Tests: `test/rx_receipt_test.dart` (9). Full suite 459 + 1 walk fix; walk 592 buttons on 56 pages, 0 problems.

- Batch 30, records, settings and keys (GAPS_PLAN.md).
  - Migration 026: customer gains `email`, `address`, `birth_date`, `kind` (person/business/facility), `insurer_id`;
    supplier gains `contact`, `tin`; app_user gains `custom_role`; new append-only table `shift_recount`. Change-record
    entity `shift_recount`.
  - Shifts: `Shifts.recount` (needs `day_close`, a reason, a closed shift on a day not closed) and `recounts`;
    `countedSql` (latest recount, else the count) is used by the shift list, safety and day checks. Shifts page:
    "Change the count" pencil. Audit `shift_recount` (money, risky).
  - Clients (`Customers.save`, `CustomerRow`, `customerKinds`) and suppliers (`saveSupplier`: TIN 10 digits) with the new
    fields; "Bought" figures. Insurance dialog puts the client's usual insurer first.
  - Audit log: `auditEntries(from:, to:)`, `auditCsv`; page has a period picker and CSV.
  - `data/export_all.dart` `allLists(db)`: 19 CSVs (no PINs). Cloud and backups: "Your data as spreadsheets"
    (`dataFolderOutputProvider`, writes to "RxPos Pro exports/<folder>").
  - Dates: `DayStyle` (words, slashes, iso) in `core/clock.dart`, global `dayStyle`, `dayFormat()`; `dayShown` follows it.
    Device pref `date_format`, `dayStyleProvider` in `state/look.dart`; Look page rows "Dates" and "My text size".
  - Keys: `ui/widgets/key_sheet.dart` (`altLetters`, `altPage`, `showKeySheet`). `shell.dart` `_onKey` handles Alt+letter,
    Alt+digit (the nth visible menu section) and "?" (not while typing in a box). Till: F9 charges, like F12.
  - Roles (`data/people.dart`): `baseRoles` (the four the database knows), `ExtraRole`, `extraRoles(db)` (setting
    `roles.extra`; Manager on admin and Dispenser on pharmacist to start), `allRoles`. A person with an extra role is
    stored as its base in `role` with the code in `custom_role`; `People.all` and `Session.forUser` show
    `COALESCE(custom_role, role)`. `copyRole`, `removeRole` (refused while someone holds it). New rights `price_set`,
    `cost_view`, `stock_adjust`: a role list saved before the split (no `+split` marker) keeps them when it had
    `stock_edit`/`stock_view`. `Medicines.save` refuses a price change (and a new medicine) without `price_set`;
    `adjust` and count `post` need `stock_adjust`; medicines page hides costs and margins without `cost_view`.
    Settings > Users and roles: role dropdown in the person dialog; the grid has a column per role, "Copy a role", and a
    tap on a made role's name removes it.
  - `Medicines.bulkChange` (prices by -90..+500%, rounded to the price rounding, wholesale and pack prices too; category,
    reorder level, VAT); audit `bulk_change` plus one `price_change` per medicine. Medicines page: "Change these N"
    applies to the list as filtered (`ui/stock/bulk_dialog.dart`).
  - Look page colour cards wrap their colour codes and buttons (they overflowed with larger text). Medicines page:
    the count and "Change these N" share one button so the toolbar fits 1366 px. `safety_test` taps "Yesterday" on the
    audit log's period picker.
  - Tests: `test/records_test.dart` (4), `test/roles_bulk_test.dart` (6). Full suite 470 (5 failed at first, all fixed
    and rerun); walk 606 buttons on 56 pages, 0 problems.

- Batch 31, the walk (GAPS_PLAN.md Part 3).
  - `test/day_walk_test.dart`: one whole day (shift float 100,000; cash with change; mobile money; part cash part card;
    credit to Grace; Jubilee 10% co-pay; a void; a return; Grace pays 2,000; petty cash 3,000; bank expense 45,000;
    delivery of 2x10 amoxicillin for 42,000; damaged paracetamol -1). Checks every receipt, totals by method, day, item
    and person, sales lines, weekly, the shift (difference 0), the day close, the income statement, client and supplier
    balances, the stock ledger and change records.
  - Screens of all 56 pages as owner and 3 as cashier, read figure by figure; all agreed with the receipts.
  - Fixes: `Sales.find` and `sales_lines.dart` carry the insurer (shown first in the payment); `Prescriptions.missing`
    leaves out voided (`sale_void`) and corrected (`sale_edit.old_sale_id`) sales; staff month returns leave out
    voids; Help page Keys panel has "Every key (?)" and lists F9; theme `switchTheme` gives an off switch a visible
    thumb and outline; Pharmacy id row on the Cloud page no longer squeezed; loyalty wording ("credit too; not what an
    insurer pays"), stock sheet note (expired stock), Sales lines "All prices"; plurals via `counted()` on receive,
    shelves, import, bulk change and the delivery audit line; wider columns on expiry, expenses and sales lines.
  - Cashiers keep `cost_view` by default (as before the split); turn it off in Users and roles if wanted.
  - Walk 607 buttons on 56 pages, 0 problems.

- Batch 32, the cloud (GAPS_PLAN.md Part 4).
  - `cloud/src/records.ts` lacked `unit_change`, `opening_stock`, `sale_edit`, `rx_pending`, `rx_status`, `shift_recount`
    (all in the schema): a push is all or nothing, so one of them stopped a till sending for good. Tests: the cloud's
    list equals the schema's (`cloud/test/store.test.ts`), and every entity the till's code writes is in both
    (`test/sync_test.dart`, scans lib/).
  - `cloud/scripts/local.ts` (`npm run local`): the Worker on Node with memory storage, 127.0.0.1 only. The till
    accepts `http://127.0.0.1`/`localhost` (`safeAddress`) for it; everything else must be https.
  - `tillOfToken` (GET /status); the Cloud page refuses a token made for another till. `joinPharmacy` (data/setup.dart)
    and `ui/setup/join_dialog.dart` ("This pharmacy already uses RxPos Pro on another PC? Join it" on the welcome
    screen): asks the cloud which till the token is for, pulls everything shared, needs an owner with a PIN to have
    arrived, then writes the branch. `Backups.inCloud` / `download` and "Show the backups in the cloud" / "Bring it
    here" on the Cloud page (warns when it is another till's backup).
  - `test/cloud_local_test.dart`: starts the local cloud (skipped without `cloud/node_modules`), K1 runs a day of
    every kind of record, K2 joins, a price changed on K2 reaches K1, a backup goes up and comes down. The Till
    workflow now installs Node 22 and the cloud's packages for it.
- Batch 33, RxPOS and RxPos Pro on one cloud (docs/RXPOS_COMPARISON.md).
  - `lib/sync/rxpos_link.dart`: `RxposAccount` (settings `rxpos.*`, till-only), `rxposSignIn` (POST /api/login; an
    RxPOS administrator, no two-step; the password is not kept), `RxposSync.run` (protocol 2: first a send of
    everything held, then change records after `rxpos.sent_seq`, ≤400 changes a request, a document never split, op
    ids `<change record id>:<n>`; pulls by `rxpos.cursor`; refused keys kept in `rxpos.refused`). Mapping out:
    `rxposProduct`, `rxposBatch`, `rxposMovement` (kinds to RxPOS types; a void's stock goes back under the sale's
    number), `rxposSale` (one payment or Split, insurer, status refunded when voided), `rxposCreditNote` (negative,
    `returnOf`), clients, suppliers, `rxposMessage`. Mapping in: `applyRxposChange` for products (barcode clash
    dropped), batches, movements (this branch only; doc_type `rxpos`; user `rxpos-link`; a movement with no batch goes
    on "No batch"; a closed day's movement lands today with a note), customers, suppliers, team messages.
  - Client payments (`payments`, kind customer, `partyId`) and expenses (`expenses` with `expenseCategories`
    `expcat-<name>`) both ways; ones that came from RxPOS are numbered `RXPOS-…` here and are not sent back. A payment
    against a debt RxPos Pro does not know of is set aside (the not-more-than-owed trigger).
  - Loyalty (migration 028): vouchers both ways (`rxposVoucher`; one from RxPOS is made under user `rxpos-link`, and
    its use at an RxPOS till goes in `voucher_outside_use`, which a trigger checks before `voucher_use`); a sale goes
    with `rewards` {points, pointsValue, voucherId, voucherCode, voucherValue} and `pointsEarned`, its `discount`
    without the rewards and its lines at full price (RxPOS's own checks add the lines up to the subtotal). RxPOS sales
    of a registered client go into `outside_points` (earned less spent, 0 once refunded), which `Loyalty.balance`,
    `leaders` and the receipt's balance add in.
  - Sales slips (migration 029): `slipCode` in `data/sales.dart` is RxPOS's own (FNV-1a over the id, checked against
    codes RxPOS made in `test/slip_test.dart`), `asSlipCode`, `Sales.bySlip`; `hold` returns the held sale. Typing a
    code at the till opens that held sale (`_enter` in `till_page.dart`); holding shows the code with Print slip;
    Held sales shows each code with Print slip (`PrintJobs.slip`, `layoutSlip`: code, lines, total and a QR code).
    Held sales go to RxPOS as `drafts` (kind sale) and come back from it (`_heldFromRxpos`, at today's prices, held_by
    "<name> at RxPOS"); one taken back or thrown away goes as a deleted draft through `held_sale_gone` (a trigger
    fills it for held sales the RxPOS cloud had).
  - Mobile Money requests: `rxposAskPhone` (POST /api/pay/request, network guessed from the number as RxPOS does:
    `rxposNetwork`, `rxposPhone`), `rxposPaymentStatus` (GET /api/pay/status), `rxposPaymentRecorded` (POST
    /api/pay/link). Pay screen: "Ask the client's phone" when the method is Mobile Money and the till is linked
    (`PayPanel.askPhone`; the till polls every 4 s for 3 minutes and fills in the transaction id; after the sale is
    saved it tells the cloud the sale).
  - Shop window: `data/shop_window.dart` (`shopWindow`: in stock, priced, not Rx-only, not controlled, not a kit;
    short expiry first, then margin ≥ 25 %, then by price), `DisplayView.featured`, the client screen's idle view
    shows two medicines then a health tip, every 8 s. Off until Settings > Receipt and till > Client screen > Shop
    window (`display.shop_window`). `test/shop_window_test.dart`.
  - After a return (not a void) the sale goes to RxPOS again with `pointsEarned` = earned + earned back + spent back,
    so RxPOS's per-sale count equals RxPos Pro's balance. Sales and held sales from another RxPos Pro till (source
    "RxPos Pro") are taken like RxPOS's own: RxPos Pro's own cloud does not carry stock, points or slips.
  - The RxPOS address is filled in with the RxPOS apps' own (`rxposLiveAddress`, https://rxposug.com).
  - Standard list: `assets/catalogue.json` (9,710 names, generic names, forms mapped to `productForms`, units; no
    prices or barcodes), `data/standard_catalogue.dart`; "Add a medicine" shows matches as chips under the name.
    `test/standard_catalogue_test.dart`.
  - `rxposSendSms` (POST /api/sms): Reminders page has an SMS button when linked.
  - Migration 027 `team_message`; `data/team_chat.dart`; Team > Team chat (`ui/sales/chat_page.dart`, page `team.chat`).
  - Settings > Cloud and backups: `ui/settings/rxpos_section.dart` (link, status, refused count, stop sharing). The
    30-second round (`SyncNotifier.tick`) runs the link too; the top bar counts what waits for either cloud.
  - `test/rxpos_link_test.dart`: starts RxPOS's hub from a read-only checkout (`RXPOS_CHECKOUT`, skipped without one;
    the Till workflow checks out DeeJayKyle/rxpos read only and runs `npm ci --ignore-scripts` there), makes a pharmacy
    with the owner API and drives an RxPOS app over /api/sync. Checks stock is equal in both apps and the RxPOS
    cloud's anomalies are empty.

## RxPOS sign-in instead of setup (14 Dec 2026, batch 34)

Asked for (from a photo of the 1.0.0 welcome screen): no "Set up my pharmacy", no sample data, no "Join it"; the app
opens on a sign-in to the RxPOS cloud, as the RxPOS apps do; only the owner sets up accounts. Done:
- A new computer opens on the RxPOS sign-in (`ui/rxpos_sign_in.dart`, `RxposSignInScreen`): email or username and
  password, the pharmacy's code when a username or an email at several pharmacies needs it, "Which pharmacy?",
  two-step codes, "Forgot password?" (opens the RxPOS web page). It signs in to https://rxposug.com
  (`rxposAddressProvider`; a build for checking against a local copy passes `--dart-define=RXPOS_URL=...`).
- The first sign-in makes the computer that pharmacy's (`rxposSignedIn` in `sync/rxpos_accounts.dart`: branch "Main",
  document prefix P + two letters of the device id, the link saved, `rxpos.home` = the RxPOS pharmacy id) and downloads
  it at once (medicines, stock, clients, suppliers and the people). Signing in with another pharmacy's account on that
  computer is refused. A computer still holding the sample pharmacy must clear it first (`stageEmpty` + restart; the
  old file is kept); one with a pharmacy made in 1.0.0's wizard asks, then joins it to the RxPOS pharmacy (its records
  go up, as the Settings link did).
- People come from RxPOS (`users` in `applyRxposChange` → `applyRxposUser`): admin → owner, manager → admin (Manager),
  pharmacist, dispenser → pharmacist (Dispenser), cashier and others → cashier; disabled or deleted → cannot sign in.
  RxPOS never sends passwords: when someone signs in online here, this computer keeps its own salted PBKDF2 check
  (migration 030: `pass_hash`, `pass_salt`, `signed_in_at`, `email`, `username`, `rxpos_role`), so they can sign in
  again offline (`rxposSignInOffline`, 5 wrong tries lock it here for 5 minutes). Someone who never signed in here
  needs the internet once.
- The locked till shows the same sign-in with the people who signed in here to tap (`recentRxposPeople`) and their
  quick PIN if one is set here. The link sends with the pass of the person signed in here who may do most
  (`rxpos.role`); a 401 marks it (`rxpos.token_bad`) and the next online sign-in renews it.
- Users page on a linked computer: no "Add a person" (a button opens RxPOS instead); an RxPOS person's name, role and
  sign-in are read only; their discount limit, phone and quick PIN can still be set here.
- Removed: `ui/setup/setup_wizard.dart`, `ui/setup/join_dialog.dart`, `joinPharmacy`, `stageGoLive`, the "Go live"
  banner and the owner-PIN checklist item. `rxposSignInProvider` is on in the app (main.dart); tests that build the app
  on the sample data leave it off and sign in with the sample PINs as before.
- Tests: `test/setup_test.dart` (a stand-in RxPOS: new computer, wrong password, download, roles, offline sign-in,
  username with the pharmacy's code, the administrator's pass kept; pictures 105 and 106), `test/rxpos_link_test.dart`
  (the same against RxPOS's own cloud code: the owner adds a cashier, both come down without any password, offline
  sign-in, another pharmacy's account refused).
- Not checked on a real computer yet: signing in to the live rxposug.com with a real pharmacy account.

## The RxPOS menu, entry by entry (14 Dec 2026, batch 34b)

Asked for: walk through the RxPOS cloud site and make RxPos Pro match it page by page, and reach the RxPOS cloud site
from the apps. The plan and the status of every RxPOS entry are in docs/RXPOS_PAGES.md. Done in this batch:
- `nav.dart`: the menu is RxPOS's (`src/App.tsx` NAV and HUBS): headings Sell, Stock, People, Money, Reports, Settings
  (`NavSection.group`, drawn in `SideMenu`), its entries in its order with its names, shared entries as tabs. 62 pages
  (57 before): new ids `sell.wholesale` (the till on wholesale prices; `isTill()` covers both), `stock.purchases`
  (`ReceivePage(history: true)`), `money.banktx` and `money.loans` (`AccountsPage(view: 1 / 2)`), `money.creditors`
  (`DebtsPage(owedToUs: false)`). Held sales are the Drafts tab beside Sales History, as in RxPOS. Pages RxPos Pro has
  beyond RxPOS are extra tabs after RxPOS's own. `tabTitleOf` is empty: titles are RxPOS's.
- The account menu has "Open the RxPOS cloud site" (`openRxposCloudSite`, rxposug.com/<pharmacy>).
- `test/compact_menu_test.dart` checks RxPOS's list entry by entry, tabs, the remembered tab and the wholesale till.
- Next (docs/RXPOS_PAGES.md): batch 35 the Medicines tabs (Medicine List, Quick Edit, Stock Card, Formulations), Dead
  stock, purchase drafts; 36 Reports tabs, Expense Categories, Shifts and Dashboard switches; 37 All Branches and
  Messages & SMS through RxPOS; 38 Settings tab by tab and This Device & Updates.

## The Medicines tabs and Dead stock (14 Dec 2026, batch 35)

RxPOS's Stock > Medicines entry has five tabs; RxPos Pro now has the same (docs/RXPOS_PAGES.md):
- `lib/ui/stock/medicine_tabs.dart`: `MedicineListPage` (stock.list: formulation, category, VAT, sold as, cost,
  wholesale, retail, stock; "Needs review" lists records with no barcode, category, cost or price, or a price under
  cost), `QuickEditPage` (stock.quickedit: a grid of cost, wholesale, retail, reorder level, shelf and barcode with the
  margin; In stock / All medicines; Generate missing barcodes; Discard; Save N changes, asking first over 50),
  `StockCardPage` (stock.card: pick a medicine, in stock here and the first three batches, every movement with Date,
  Type, Batch, Reference, By, In, Out, Balance; Count / adjust; CSV), `FormulationsPage` (stock.formulations).
  `openStockCard(ref, id)` opens the card on one medicine (the Inventory panel has a Stock card button).
- `Medicines.quickSave(session, {id: QuickChange})` (lib/data/stock.dart): one transaction, each column under its own
  right (cost: price_set and cost_view; prices: price_set; reorder, shelf, barcode: stock_edit), every price and cost
  change audited as a single one is, a `quick_edit` audit line, each medicine sent to the cloud. One bad line refuses
  the lot.
- `lib/data/formulations.dart`: the standard forms (`productForms`), the pharmacy's own (setting
  `stock.formulations`, name to description) and any form a medicine has, with counts. A rename carries the
  medicines; a standard one keeps its name; one still in use cannot be removed. The medicine editor offers them all.
- Reorder & Dead Stock: `stock.reorder` is titled Reorder suggestions, `stock.dead` is `StockHealthPage(deadOnly: true)`.
- 67 pages (62 before). Tests: `test/medicine_tabs_test.dart` (pictures 108 to 111), `test/compact_menu_test.dart`.
- Moved to batch 36: purchase drafts (unfinished deliveries), since a delivery is saved in one go today.

## Expense Categories and Shifts tabs (14 Dec 2026, batch 36, part 1)

- Expenses > Expense Categories (`money.categories`, `ExpenseCategoriesPage` in lib/ui/money/expenses_page.dart)
  replaces the categories dialog: name, total spent, add, rename, stop using / use again; Salaries and Other always kept.
- Shifts & Cash-up (renamed from "Shifts and day close") has RxPOS's My shifts / All staff switch; All staff is offered
  to those with the money right, and past shifts follow it.
- 68 pages. Tests: `test/money_tabs_test.dart`, `test/compact_menu_test.dart`.
- Still in batch 36: the Reports page's Sales / Money / Stock / Medicine / Category tabs, the Dashboard's Amount /
  Quantity / Profit switch, purchase drafts.

## Reports page, Dashboard switch and delivery drafts (14 Dec 2026, batch 36, part 2)

- Reports > Reports (`reports.sales`) is `ReportsHubPage` (lib/ui/reports/reports_hub.dart), RxPOS's
  REPORT_GROUPS: Sales (Sales Report, Sales lines, Sales by Product, Consumption (ABC)), Money (Purchase Report,
  Expenses Report, Profit & margins, Income Statement, Balance sheet, Cash flow), Stock (Stock Valuation, Stock
  losses). Each view is an RxPos Pro report shown inside it: `EmbeddedPage` (page_frame.dart) drops the inner page's
  margins and help and gives it RxPOS's name. `SalesReportPage(view:)`, `StatementsPage(only:)`,
  `StockHealthPage(only:)` open on one view. Views are offered by right (Expenses: money; Stock losses: audit).
- Dashboard: the best sellers by Amount, Quantity or Profit (`dashboardTopByProvider`; Profit needs reports).
- Delivery drafts (lib/data/delivery_drafts.dart, setting `stock.delivery_drafts`): "Save as draft" on Add Stock;
  Purchase History shows Deliveries / Drafts (N); a draft carries back into Add Stock (`draftToContinueProvider`) and
  goes when its delivery is saved; discarding asks and is audited. Owners see their own, money or settings see all.
  Stock never moves for a draft. Drafts stay on the computer they were made on (not sent to the cloud).
- Tests: `test/reports_hub_test.dart` (picture 112), `test/delivery_drafts_test.dart`.
- Next: see docs/RXPOS_AUDIT.md (batches 37 to 39).

## Audit gaps, part 1 (14 Dec 2026, batch 37)

From docs/RXPOS_AUDIT.md (the button-by-button re-run of the match):
- Suppliers: a Total purchased column.
- Debtors and Creditors: a Payment history list under the balances (`Money.paymentHistory(received:)`: customer and
  insurer payments, or supplier payments).
- Kits: Delete kit (migration 031 adds `kit.deleted`; `Kits.delete` turns the kit's product off, keeps its past sales,
  audits `kit_delete` and is sent as a change).
- Quotations are called Proformas everywhere the user reads them (menu, till's "Save proforma", lists, help); the
  printed title is PROFORMA INVOICE. Code names (`quote`, `quotes.dart`) are unchanged.
- Sales History: a tick box on each sale, a Status column and a "Print receipt" row action; with sales ticked a bar
  offers Print receipts (a copy of each), Export (CSV of the ticked sales) and Clear.
- Count / adjust (was Adjust stock): Physical count (filled with what the till holds; the difference is saved as a
  Correction with the note "Physical count"), Add and Remove tabs, as RxPOS's Inventory has.
- Stock Valuation: By formulation (`Reports.stockByFormulation`), on the page and in its PDF.
- Tests: `test/batch37_test.dart` (picture 113). Full suite 497 passed.
- Next: batch 38 (Settings sections and Quick switches; This Device & Updates), batch 39 (All Branches; Messages & SMS).

## Audit gaps, part 2 (14 Dec 2026, batches 38 and 39)

- Settings (`settings.home`, lib/ui/settings/settings_home.dart) is laid out as RxPOS's: Quick switches that save at
  once and are audited (Print receipts automatically, Blind cash-up, Open a shift before selling), then the groups
  Pharmacy, Selling & stock, Alerts & messages, Online & data and More, each opening the RxPos Pro page that holds
  those settings. The old Settings tab is now "Receipts & payments". RxPOS's "Automatic reorder levels" and "Hourly
  reminder" switches have no RxPos Pro feature behind them and are left out.
- This Device & Updates (printers_page.dart, page title now the same): App version, See every key, and "Reset this
  device's layout" (`forgetPages()` in widgets/table.dart: each page opens on its first tab, period and filters).
- Messages & SMS (`team.messages`, lib/ui/sales/messages_page.dart; lib/data/client_messages.dart): RxPOS's three
  starter templates, own templates (setting `messages.templates`, audited), placeholders {name} {pharmacy} {amount}
  {date}, characters and SMS count, preview, who gets it (all with a phone, chronic-medicine patients, clients who
  owe, choose clients), Send by WhatsApp one by one, Send by SMS (only once linked to RxPOS: `rxposSendSms`), Share
  to a WhatsApp group. Sends are audited (`client_messages`).
- All Branches (`stock.branches`, lib/ui/stock/branches_page.dart): this branch's sales today and this month, stock
  value, expired and low; the pharmacy's other branches (other_branch, filled by the cloud) are listed. A till keeps
  only its own branch's records, so other branches' figures and "Use on this device" stay with RxPOS.
- Tests: `test/settings_home_test.dart` (picture 114), `test/batch39_test.dart` (pictures 115, 116). compact_menu
  count 71. Full suite 502 passed.
- The audit's list is now all done. Next: rebuild release 1.0.0 (see "Still to do", item 2).

## Pages regrouped as RxPOS, and the app tidied (14 Dec 2026, batch 40)

- `NavPage.tab` (nav.dart): false for a page RxPOS has no tab for. It stays in its entry (rights, Modules, Ctrl+K, links
  work as before) but shows as a tab only while it is open; the menu entry does not remember it as its last tab.
  Every entry now has exactly RxPOS's tabs: Reports | Sales History | Weekly Summary; Audit Log and Settings alone;
  Reorder suggestions | Dead stock | Purchase orders (moved from Purchase History); Medicines without Tidy Names.
- Where the untabbed pages open from: the Reports page has RxPos Pro's own views after RxPOS's (Sales: Returns &
  refunds, Busy hours, Staff sales board; Stock: Stock health, Daily stock sheet; each follows its page's right and
  Modules switch via `ReportView.page`); Sales History has "Drafts (N)"; Medicine List "Tidy names"; Audit Log
  "Safety check"; Settings links Receipts & payments, Cloud & Backups, Modules (Menu) and Look.
- Every page heading is now its menu name (e.g. "Customers" not "Customers and credit"); the words used for settings
  pages in help, notices and the settings search follow.
- `dart fix` and hand fixes: `flutter analyze` reports no issues at all (was 123 style notes). The notes page uses
  `onReorderItem` (the old callback is deprecated).
- Test: `test/regroup_test.dart`; compact_menu, medicine_tabs and reports_hub updated. Full suite 503 passed.

## A shorter menu (14 Dec 2026, batch 41)

- At the owner's request ("sort them into groups so as to reduce the size of the menu list; put others inside others
  as tabs") the 39 menu entries became 21: related entries now share one entry, their pages as tabs. The table is in
  docs/RXPOS_PAGES.md. Only `sections` in nav.dart changed; page ids, rights, Modules, Ctrl+K, Alt+number (the n-th
  entry) and links are as before.
- Drafts and Returns & Refunds are tabs again (under Sales), so the Drafts button on Sales History went. Untabbed
  pages (Sales Lines, Stock Value, Statements, Stock Health, Daily Stock Sheet, Busy Hours, Safety Check, Stock Losses,
  Staff Sales Board, Tidy Names, the four settings pages) stay as in batch 40.
- Tests: compact_menu (entries and tabs), money_tabs, regroup and settings_home updated. Full suite 503 passed.

## The Android app (14 Dec 2026, batch 42)

- At the owner's request ("handle the android version; make sure it works exactly like the windows version") the same
  code now builds for Android (apps/till/android, app id com.rxpospro.till, Android 7 and later, landscape). Every
  page, right, report and the cloud link are the same code as Windows; only what the device does differs, all in
  `lib/core/device.dart` and `android/app/src/main/kotlin/com/rxpospro/till/MainActivity.kt`:
  - Receipt printer and cash drawer: "Bluetooth printer" (a printer paired in Android's Bluetooth settings, sent
    ESC/POS over Bluetooth SPP) or "Network printer" (TCP 9100, as on Windows). Windows offers "Windows printer" and
    "Network printer". `PrinterMode.here`, `printerModesProvider`; a Windows choice restored onto a tablet shows as
    No printer until one is picked. Android 12+ asks for the Bluetooth permission the first time.
  - PDFs, CSVs and the data export are saved in the app's folder (Android/data/com.rxpospro.till/files/RxPos Pro ...)
    and opened in a viewer or offered to share (email, WhatsApp, Drive) through a FileProvider.
  - The client's screen opens on a second display (HDMI or a till's built-in customer screen) as an Android
    Presentation running `customerDisplayMain`; with none connected it says so.
  - Scan sounds use Android's ToneGenerator; restart after sign-in relaunches the app.
  - Small screens: below 1280 x 720 the page is drawn at that size and shrunk to fit (`FitScreen`), so a 7-inch tablet
    shows the same page as Windows, smaller. 10-inch tablets (1280 x 800) draw as they are.
  - Wording: "this PC" becomes "this tablet"; the menu footer and This Device & Updates say Android; Look says
    "Follow Android".
- CI: the Till workflow's new "Android app" job builds `RxPos-Pro-1.0.0.apk` (artifact RxPos-Pro-Android), and the
  release job attaches it. The APK is signed with the build's debug key: a proper release key needs a secret, so that
  waits for Herbert. It installs by side-loading ("install unknown apps").
- Tests: android_test (printer choices per device, Bluetooth choice saved, picking a paired printer, and every page
  opened at 1280 x 800 and 1024 x 600 with no overflow). Fixed: Inventory's search row at 1280 wide. Full suite 508.
- Not checked on real hardware (no Android SDK or device here): the APK on a tablet, Bluetooth printing and the drawer,
  the second-display client screen, sounds, sharing files. The launcher icon is the Windows app icon.

## VAT by category, shared with RxPOS (15 Dec 2026, batch 43)

- Round 2 of the RxPOS match ("a thorough, deep, exact match ... to the least bit of data analysis") read every word
  on every RxPOS page and the data behind each figure: docs/RXPOS_AUDIT.md "Round 2" has the method, the list and
  which batch builds each line (44 reports, 45 dashboard, 46 settings and reorder, 47 kits, customers, inventory).
- It found VAT lost between the apps (RxPOS medicines carry a category, not a rate). Now as in RxPOS:
  - Migration 032: `product.tax_category` (standard, zero, exempt; NULL = not classified) and `sale_line.tax_category`.
    Medicines with VAT became standard, without it exempt; the most used rate became `vat.standard_bp`. No price or
    rate changed.
  - `lib/data/vat.dart`: `TaxCategory`, `Vat` (standard rate, default for unclassified medicines, `refresh()` keeps
    each medicine's `vat_rate_bp` in line). `vat_rate_bp` is still what the till and receipts read.
  - Medicine form: "VAT category" (Standard rate (18%), Zero-rated, Exempt, Not classified). Inventory's VAT column
    shows the category. Change many at once sets the category.
  - Settings > Receipts & payments > VAT: standard rate and the category of unclassified medicines; read-only when
    linked to RxPOS (the RxPOS apps' settings record sets them; Pro never sends it back).
  - RxPOS link: medicines go with `taxCategory`, come back with it (a record without one keeps Pro's); sales go with
    line categories, `taxRate` and `taxBreakdown` (net before VAT, VAT); RxPOS's settings bring the rate and default.
    Pro-to-Pro: a `vat.*` setting from another till refreshes the medicines.
  - Reports: Sales and profit has a "VAT by category" tab (and PDF table); the Income statement shows VAT by category.
    Old sales show as "Not classified (before VAT categories)", as in RxPOS.
- Open for Herbert: RxPOS adds VAT on top of the price; Pro's prices include it. Kept as it is.
- Tests: test/vat_test.dart (migration, save, bulk, sale lines, report after a return, RxPOS out and in, settings in,
  Pro-to-Pro).

## Report figures and tables as in RxPOS (15 Dec 2026, batch 44)

- Round 2's report lines (docs/RXPOS_AUDIT.md): the data analysis RxPOS's reports show, from RxPos Pro's own records.
  New `lib/data/analysis.dart` (`Analysis` on `Reports`), pages in `lib/ui/reports/analysis_pages.dart`.
- Sales report: figures Sales (receipts), Average sale, Discounts given, Refunds, Without VAT, Profit. By day has a
  daily sales chart (quiet days as 0); By payment shows each method's share; By person adds "Commission x%" when
  Settings > Prices and ordering > "Staff commission on sales, %" is set (`staff.commission_pct`, 0 = none); new
  Retail vs wholesale tab (less returns). The PDF carries all of them.
- Profit & margins is its own page now (`ProfitPage`): Gross profit, Gross margin against the target, Priced below
  cost, Below target; Profit by medicine and by category (sales without VAT after discounts and returns, cost of the
  batches sold), CSV; Price check (today's prices under the target margin). Stock Health's margin view stays.
- Consumption (ABC) works as RxPOS's (`ConsumptionPage`): units used (stock that left by sale less returns, kits'
  medicines one by one) × today's cost; A = value starting in the first 80%, B 95%, C rest. Columns Used, Per day,
  Value, Share, In stock, Days left; figures Consumption at cost, Class A, Running out (<14 days), Not sold (tied up);
  Fast movers and In stock but not sold tabs; CSV. (Stock Health's ABC by sales value stays there.)
- Stock Value: Stock at cost and at retail count unexpired batches only, plus Potential profit and Expired stock
  (cost); the all-stock figures, start and end stay on a second row.
- Stock losses: Cost of sales figure and an Approved by column (and in the CSV). Migration 033 stores the approver
  on `stock_adjust` and `stock_count` (before, only the audit log had it).
- Income statement: Total operating expenses (expenses, write-offs, other losses). Expenses: each category's share.
- Tests: test/analysis_test.dart (figures, profit sums equal the totals, ABC classes, stock worth, commission, every
  new tab opens); sale_safety (approved by), losses_reports (CSV columns).

## The dashboard as in the RxPOS apps (15 Dec 2026, batch 45)

- Round 2's Dashboard line (docs/RXPOS_AUDIT.md). New `lib/data/dashboard.dart`; the page is `DashboardPage` in
  `lib/ui/reports/report_pages.dart`.
- Period picker Today / 1M / 6M / 12M / YTD (`dashboardPeriodProvider`, key `dash-period`). Figures Sales (less
  returns), Gross profit, Expenses and Transactions, each with its change against the period before of the same
  length. Top medicines follow the period (Today shows this month) and say how many sold and the profit share.
- New cards: Stock health (RxPOS's score from out of stock, low, expired and expiring medicines, a one-line reading
  and what drives it), Latest sales (Paid, Owing, Refunded; View all opens Sales), Busy hours (last 7 days by hour),
  Stock controls (shrinkage this month against the 2% aim; deliveries against the cost of sales for 8 weeks with a
  chart; "No delivery has been recorded" when none for the set days with Add Stock; order day due; expiry check;
  batches sold below zero) and Sell these first (expiring within 90 days, in stock).
- Settings > Prices and ordering: "Remind when no delivery is recorded for, days" (`stock.delivery_gap_days`,
  default 7, 0 = off).
- Tests: test/dashboard_data_test.dart (periods, sums, health score, sell first, latest sales, stock controls);
  test/dashboard_test.dart taps each period and scrolls to the new cards (screenshot 93).

## Settings and reorder levels as in RxPOS (15 Dec 2026, batch 46)

- Round 2's Settings and Reorder lines (docs/RXPOS_AUDIT.md).
- Payment methods by name and type (Settings > Receipts & payments): each has a name shown on the till, the receipt
  and in Sales > By payment ("MTN MoMo", "Airtel Money", "Bank transfer") and a type (Cash, Mobile Money, Other,
  Credit) that decides how the till treats it. Setting `pay.list` [{name, type}]; `pay.methods` is kept in step for
  older readers. Migration 034 adds `payment.label` (the name; '' for the type's own). `PayOption` in
  core/money.dart; the pay panel shows one button a method and C / M / K / R step through the methods of a type.
  RxPOS's settings record brings its `paymentMethods` (then the list is read-only here) and `clientCapture`; a sale
  goes to RxPOS with each payment under its name. Refunds stay kept by type (a refund comes off the name's row when
  the type had one name in the period).
- Client details at the till: Off (walk-in only; F3 does nothing), Optional, Required (`till.client_capture`; the
  old `till.client_required` switch is still read).
- Retail till sells in single units or packs; wholesale till in packs or single units (`sell.retail`,
  `sell.wholesale`; a medicine's own "sell as" still comes first).
- Reorder levels from sales (`lib/data/reorder_levels.dart`): level = units sold a day over the last N days ×
  (delivery days + safety days), only medicines that sold. Settings: "Set reorder levels automatically every week from
  sales" (`order.auto_levels`, on as in RxPOS), "Use sales from the last, days" (`order.level_days`, 30), "Safety
  stock, extra days of sales" (`order.safety_days`, 7); also a quick switch on the Settings home. The weekly run
  starts 20 seconds after the app opens (real app only), for someone allowed to change medicines, notes
  `order.levels_at` (shared, so one till does it) and writes the audit log. Reorder page: figures Need reordering,
  Order value, Out of stock now, Reorder levels to update, and "Set levels from sales" with a review table.
- Settings home > Danger zone (owner): Restore default settings (`lib/data/settings_restore.dart`). Receipt, stock,
  message, alert and payment settings go back to their defaults on every till; kept: address, phone, TIN, logo, A4 bank
  and mobile money lines, VAT, the menu, looks, roles and this till's printer, cloud, RxPOS link and backups.
- Tests: test/settings_reorder_test.dart (screens 114 and 115).

## Customers, kits, Add Stock, counts and pack codes as in RxPOS (15 Dec 2026, batch 47)

- Round 2's last lines (docs/RXPOS_AUDIT.md).
- Customers: RxPOS's Type (Retail, Wholesale, Clinic / Hospital, Insurance; migration 035 adds `customer.client_type`,
  kept apart from the kind: person, business, clinic) in the form; the list shows Customer, Phone, Type, Allergies (in
  red), Total bought (after returns) and Owes. The RxPOS link now sends and takes `type`, `dob` and `insuranceNo`
  (the policy number), and `insurance` is the usual insurer's name, as RxPOS keeps them; a record without a field
  keeps what is here.
- Kits: a Kits / Kit sales switch; Kit sales for the last 7, 30, 90 or 365 days with Kits sold, Takings, Profit and
  a table. The kit's detail shows the earliest expiry of its medicines in stock (`Kits.earliestExpiry`).
- Add Stock: under each line's new price, "Use UGX x" (the line's unit cost + the retail markup in Settings, rounded
  as set) fills the price; nothing changes by itself. Under the unit cost, another supplier who last charged less:
  "Supplier: cost", with the date in the hint.
- Medicines > Change at once: "Or one price for all, UGX" (`bulkChange(priceAmount:)`; wholesale kept at or under it;
  kits are left alone; audited as "one price for all").
- Stock count scope (migration 036: `stock_count.scope`, `scope_label`, table `stock_count_item`): Full stock take,
  One shelf, One formulation, Expiring stock (within the expiry warning), Highest value items (N), Random spot check
  (N), Scan as you go. Shelf by shelf shows only the medicines covered (and anything already counted); "zero
  uncounted" still only touches medicines that were counted.
- GS1 pack codes: `lib/core/gs1.dart` (the RxPOS apps' rules) with the shared cases in
  packages/test-cases/gs1-cases.json. A scanned 2D code finds the medicine by its product number in any length (till,
  searches); at Add Stock it also fills the batch and expiry. Not done: the till selling that very batch first (the cart
  has no chosen batch yet), and camera scanning (needs a scanner package and a real tablet).
- Tests: test/batch47_test.dart (screens 116 and 117).
- Status: done. `flutter analyze` is clean and the full suite passes (557 tests). The kit detail now scrolls (it
  overflowed by 12 px with the earliest-expiry line). Round 2's table is done; what is left is for Herbert (open
  questions below, the Android signing key, rebuilding release 1.0.0 on github.com).

## Everything in the cloud is kept; other tills' sales analysed (15 Dec 2026, batch 48)

- Migration 037: table `rxpos_record (t, id, rec, at, deleted)`. The link keeps every record the RxPOS cloud sends, of
  every kind (RxPOS's 50 tables and any it adds later), its newest copy; a deletion in RxPOS marks it, the record stays.
  Passwords, PINs, hashes, salts, secrets, tokens and API keys are left out at any depth (`keepRxposRecord`,
  lib/sync/rxpos_link.dart). RxPos Pro's own tables are still filled as before from the kinds it uses.
- A till linked before this version downloads everything again from the start, once, and only keeps it (settings
  `rxpos.kept_all`, `rxpos.refetch_cursor`; a break carries on where it stopped). Nothing is taken twice: stock,
  points and the rest stay as they were. A new link keeps everything already.
- lib/data/rxpos_records.dart: `RxposRecords` (kinds in RxPOS's order with counts, records with search, RxPOS app
  sales) and `RxposSalesSummary` (sales, returns, refunded, takings with VAT, VAT, cost, profit, margin, average; by
  day, medicine, payment, cashier and branch). This till's own sales are left out.
- Reports > Sales > "Other tills" (lib/ui/reports/rxpos_pages.dart): days (today, 7, 30, 90, 365), the breakdown,
  and every sale with its lines. Not in this till's cash-up or its own reports (batch 49 brings them into those).
- Settings > Cloud & Backups > From the cloud: "N records of M kinds" and "See everything" ("Everything in the cloud":
  each kind, ticked when it also has its own page here; its records, searchable; each record's fields).
- Tests: test/batch48_test.dart (screens 118 and 119); test/rxpos_link_test.dart's third test against the local
  copy of the RxPOS cloud (sales, shifts, banks, payroll, events kept; no secrets; the summary; a till linked before
  this version; a later change and a deletion).

## Everything from the RxPOS cloud (plan, 15 Dec 2026, batches 48 to 51)

Asked: "Bring everything made on rxpos.com cloud into RxPos pro". The cloud keeps 50 kinds of record
(RxPOS src/store.tsx TABLES). Before batch 48 the link used 13 (users, products, settings, vouchers, drafts, sales (points
only), payments, expenses, messages, customers, suppliers, batches, movements) and dropped the rest. Still only against
the local copy of the RxPOS cloud: going live waits for Herbert.

- Batch 48 (done): keep every record the cloud sends, as it sent it (migration 037, table `rxpos_record`; secrets such as
  password hashes are left out), download everything again once so older records come too, and show it: Reports >
  Sales > "RxPOS app sales" (sales made at RxPOS tills, analysed: takings, profit, by day, payment, cashier, branch,
  medicine, refunds) and Settings > Cloud > "Everything from RxPOS" (each kind, how many, and its records).
- RULE from the owner (15 Dec 2026, verbatim in part): "we are literally making another app that does what RxPos does
  ... we can't refer to rxpos ... we can't say rxpos app sales or data. This is a pro version of the same thing."
  So no screen, message, note or report may name RxPOS as another app. Records from the cloud are the pharmacy's own,
  made at its other tills and devices. Code names (rxpos_link.dart, the rxpos_record table, settings `rxpos.*`) may
  stay; docs for developers may still point at the RxPOS code base it is matched against.
- Batch 49 (done): (a) remove "RxPOS" from every screen and stored note: about 100 strings in 23 files
  (`grep -rn "'[^']*RxPOS[^']*'" lib`), e.g. Settings "Share with the RxPOS apps", notes such as "Paid in RxPOS", chat
  "[file] in RxPOS", rxpos_sign_in.dart, page_help.dart, nav.dart; use "the cloud", "another till", "online". Update the
  tests that look for those words. (b) Put the other tills' sales into the main reports as the pharmacy's own: Sales
  Report, Sales by Product, profit, busy hours, staff board, a client's history, with "This till / All tills" (default
  All tills when there are any); each till's cash-up stays its own. Then the "Other tills" view can go.
- Batch 50 (next): money from the other tills (kept in rxpos_record): banks and their entries, loans, cash in and out, shifts, closed days, purchases and
  supplier returns, shown in RxPos Pro's money pages.
- Batch 51: the rest: purchase orders, transfers, branches, stock counts, customers turned away, formulations, insurers,
  prescriptions, audit log, calendar events, temperature logs, notes, payroll and HR, report emails, sale checks,
  EFRIS receipts.

## One product; other tills' sales in the main reports (15 Dec 2026, batch 49)

- No screen, message or stored note names RxPOS any more (the owner's rule): about 100 strings in 23 files now say "the
  cloud", "another till", "online", "your pharmacy account" (sign-in, Settings > Cloud & Backups "Share with the other
  tills", People, payments and VAT notes, chat, SMS, branches, menu help). Notes the link writes: "Paid at another till",
  "At another till by …", "… at another till", "Issued at another till"; the person their work is put under is "Other
  tills"; payment and expense numbers from the cloud start "CLOUD-" (older "RXPOS-" ones are still recognised).
  Migration 038 renames that person, rewords the "voucher already used" stop, and rewords held slips and chat files
  already kept; records that are never changed (payments, expenses, stock movements) keep the words they had.
  test/batch49_test.dart reads every quoted string in lib/ and fails on "RxPOS" (comments and schema.dart are left
  alone: they are for developers).
- `Reports(db, allTills: true)` counts the sales and credit notes kept from the other tills as the pharmacy's own:
  totals, by day and month, by medicine (one line per medicine across tills; one not known here keeps its name), by
  person (same name, same person), by payment (their names mapped to cash, mobile money, card, bank, credit), by hour,
  VAT by category (their `taxBreakdown`; none = not classified), retail vs wholesale, average and daily sales, profit.
  A sale refunded whole there counts for nothing; this till's own sales sent back by the cloud are never counted twice.
  `busyHours(allTills:)`, `staffBoard(allTills:)` (a refund there shows as a void), `Customers.list(allTills:)` (Total
  bought, last sale) and `Customers.purchases()` too.
- "This till / All tills" (lib/ui/widgets/tills_switch.dart) on Sales Report, Sales by Product, Profit & margins, Busy
  hours, Staff sales board and Customers; one choice for all of them; shown only when other tills' sales are kept here,
  and then All tills unless This till is picked. A client now has Statement / Purchases (every till, "another till"
  marked). Cash-up, shifts and day close are each till's own and never count the other tills. The "Other tills" report
  view is gone (its figures are in the reports); `RxposSalesSummary` stays as data.
- Tests: test/batch49_test.dart (screens 120 and 121). test/batch48_test.dart keeps the cloud listing (119) only.

## Parity with the cloud, the other tills' money and records, release 1.1.0 (15 Dec 2026, batches 50 to 52)

Herbert's rule (15 Dec): RxPos Pro keeps its own look and its own wording for tabs, pages and buttons, but it must do
every function the cloud does. Done on branch `claude/rxpos-parity-b` (docs/rxpos-parity.md has the item list):
- Batch 50, the other tills' money (lib/sync/rxpos_money.dart): accounts (`banks`; the cloud's cash drawer is Cash at
  hand), deposits, withdrawals and transfers (`bankTx`), loans and loan repayments, deliveries (`purchases`, lines as
  received, stock untouched: the other tills' movements bring it), payments to suppliers (never more than is owed here)
  and supplier returns. Money records are never changed here, so each comes in once, as first saved; later edits stay
  in "Everything in the cloud". Shifts, cash moves and closed days stay each till's own. Nothing lands on a closed day.
  Tests: test/batch50_test.dart.
- Batch 51, the rest (lib/sync/rxpos_more.dart): storage readings, calendar, customers turned away, notes, audit log,
  insurers and schemes, formulations, branches, purchase orders (forward only), staff and attendance (not in a paid
  month). Left in "Everything in the cloud" only: prescriptions, sale checks, EFRIS receipts, report emails, payroll
  runs and advances, transfers and stock counts (they hang on sales or money this till does not hold).
  Tests: test/batch51_test.dart. The change order in `_apply` now puts accounts, loans and deliveries before payments.
- Batch 52, parity of the screens: team chat (DMs, replies, reactions, pins, stars, edit, delete, photos, files, voice
  notes; migration 039) and staff voice calls (flutter_webrtc and record packages, Herbert said yes); login-first start;
  delete a user (migration 040); Settings > Online & data; the logo; the version line without "Windows"; right-click
  menus on pages and rows with E, Delete, Ctrl+C; F2/F3 open the retail and wholesale till; Alt+R last receipt and
  Alt+1…9 payment method on the till. Tests: test/rxpos_keys_test.dart, test/calls_test.dart, test/team_chat_test.dart, test/chat_files_test.dart.
- Version 1.1.0 (pubspec, installer, CI, shell.dart, crash_log.dart); notes in docs/releases/v1.1.0.md. Published only
  with Herbert's yes.
- Batch 53, what Pro makes goes up to the cloud (lib/sync/rxpos_out.dart, the reverse of batches 50 and 51): deliveries
  (`purchases`, with their batches and movements), payments to suppliers, insurers and lenders (`payments`), accounts
  (`banks`; Cash at hand is the cloud's `cash-drawer` and is never sent), deposits, withdrawals and transfers (`bankTx`),
  loans, supplier returns, purchase orders (a deleted one is deleted there), insurers with their schemes, staff
  (`employees`), attendance (named `<staff>-<day>` as the cloud does), storage readings (`tempLogs`, never once struck),
  calendar events, note pages (icons as the cloud's emoji, and back) and missed sales. The first send takes this till's
  own records only, never those kept from the cloud. Before this, Pro sent only medicines, clients, suppliers, vouchers,
  sales, returns, voids, client payments, expenses, deleted users, held sales and chat. Still not sent: prescriptions,
  stock counts and transfers (their stock movements go), payroll runs and advances, the audit log.
  Tests: test/batch53_test.dart (each record made here comes into a second till as that till's record from the cloud).
- The cloud's list keys on every page (lib/ui/list_keys.dart): N presses the page's own New or Add button, / goes to the
  page's search box, Esc lets go of a row. Not at the till. Tests: test/list_keys_test.dart.

## Android version (merged into main 15 Dec 2026, from branch `claude/android`)

Herbert asked for an Android version that does everything the Windows till does. It is the same Flutter app in
`apps/till`, built for Android too. On 15 Dec 2026 he asked to finish Windows first, then make Android match it and
release both at once. The layout work from `claude/android` was merged on `claude/android-up` on top of the finished
Windows code. Where the two Android starts overlapped, main's native side was kept:

- `apps/till/android/`: app id `com.rxpospro.till`, Kotlin in `kotlin/com/rxpospro/till/MainActivity.kt` (batch 42):
  channels `rxpos/printer` (list, print to paired Bluetooth and network printers, drawer through the printer),
  `rxpos/files` (open, share, shareMany through FileProvider), `rxpos/app` (restart, tone) and `rxpos/display`. The
  branch's `com.rxpos.rxpos_pro` Kotlin (USB printers, `rxpos/device`) was not taken; USB receipt printers on Android
  are still to do. Test builds are signed with the debug key; a real release key needs Herbert (a secret, never in this
  public repo). The manifest also asks for the microphone (staff calls and voice notes).
- `lib/core/device.dart`: main's `savedFolder`, `openSaved`, `openSavedFolder`, `restartApp`, `deviceWord`, plus from
  the branch `DeviceKind`/`debugDeviceKind` (tests draw the Android version), `thisDevice`, `shareSavedFiles` and
  `keyless()` (drops "(F9)" style key hints from words on touch devices).
- `lib/ui/widgets/fit_screen.dart`: the batch-42 "shrink the Windows page to fit" is now off by default
  (`fitSmallScreensProvider` false); pages lay themselves out for phones and tablets instead. It is kept, and tested.
- `lib/ui/screen_size.dart`: phone (under 640 wide), small tablet (under 1000) and wide layouts, and the helpers below.
- `.github/workflows/android.yml`: builds the APK (1.1.0), runs `test/android` and starts the app on an emulator. The
  Till workflow's own Android job builds the APK that goes in a release.

Shared code changed for Android (Windows behaviour is the same):
- Layout: `shell.dart` (phone top bar `CompactTopBar` and menu drawer, folded menu on small tablets; the RxPos Pro
  logo on the wide top bar), `page_frame.dart` (phone header), `table.dart` `FigureRow` (two to a line when very
  narrow), `till_page.dart` (phone till with a sale bar; full-width payment under 1000 wide, with mobile-money
  prompts as on Windows; the key bar slides sideways).
- `touch_state.dart`: touch mode starts on for Android (an explicit setting still wins). `KeyCap` draws nothing on
  Android.
- Fitting any phone or tablet: pages decide by the room they actually have, not only by the screen. Helpers in
  `screen_size.dart`: `ToolRow` (a row of controls that wraps under 1000 px wide, on Windows too when the window is
  small), `Panes` (side panels become tabs on a phone, or under `least` px), `SideBySide` (boxes stack on a phone, or
  under `least` px), `Sideways` (a hand-made table keeps its width and scrolls sideways), `FillColumn` (a page with
  boxes above a list scrolls as a whole on a phone or a screen under 700 px tall), `Segments` (segment buttons scroll
  sideways under 1000 px), `ByWidth` (one layout or another by the room it gets) and `FieldRow` (form fields side by
  side, one under another when the form is narrow; not inside an `AlertDialog`, which measures its content first).
  `RowList` scrolls sideways when too narrow; `PeriodPicker` becomes one button with a list when its row won't fit;
  `ChartKey` stays on one line. The top bar shrinks search, the saved mark and the person to icons under 1250 px.
- Pages with their own narrow layout: sign-in (PIN pad under the people), till search results (two lines a medicine
  under 560 px), returns (two lines a sale under 900 px), people (two lines a person under 680 px), dashboard (tiles
  two by two), receipt settings (tabs under 900 px), the set-up card (bar under the title on a small phone), Quick Edit
  (the grid slides sideways), team chat (main's own phone layout).
- Checks (`test/android`, run by the Android workflow and the Till workflow): every page at five sizes (phone
  412x915, tablet 1280x800, small phone 360x740, upright tablet 800x1280, small tablet 1024x600), the first screen
  (signing in with the cloud account) at the same sizes, and 17 main pop-ups on a phone. Any layout problem fails.

Needs a real device to check: Bluetooth printing, the cash drawer kick, the client screen on a second display, beeps,
the barcode scanner (a USB or Bluetooth scanner types like a keyboard), and staff calls and voice notes.

## Other tills' sales in balances, Sales History, the dashboard and the cash book (15 Dec 2026, batch 54)
Herbert signed 1.1.0 in to his pharmacy and found it did not show all of the cloud. Read-only look at rxposug.com: the
pharmacy's sales came from an RxPOS till, so Pro only knew them through rxpos_record. Fixed:
- **What clients and insurers owe** (migration 041, `rxpos_owed`): one row per cloud sale, as RxPOS counts clientOwes and
  insurerShare; `owedSql` and `insurerOwedSql` add the rows that are not this till's own sale or return. Kept up to date by
  `keepRxposOwed` in lib/sync/rxpos_link.dart. The client payment check (trigger) counts them too, and payments the cloud
  brings (user `rxpos-link`) are always taken: before, a payment for another till's credit sale was refused and skipped.
- The pull now keeps every record before applying any, so a payment can count against a sale in the same batch.
- **Insurers' payments** taken at another till come in (`_otherPayment` kind insurer).
- **Sales History** and the **dashboard** list and count other tills' sales when "All tills" is picked (`Sales.otherTills`,
  `latestSales`, `periodSums`); they open read-only (`showOtherTillSale`), and receipts print only this till's sales.
- **Cash book and account balances** (migration 042, view `rxpos_takings`): each tender of another till's sale into its
  account, credit notes and whole refunds paid back, as RxPOS's ledger (src/finance.ts, src/tenders.ts). Imported history
  is left out.
Tests: test/batch54_test.dart.
Not done yet: RxPOS lays its 9,710 standard medicines under every pharmacy's own; Pro offers them only when adding a
medicine (a medicine of that list the cloud refers to but never sent comes in as "Medicine cat-N"). Proformas,
prescriptions, stock counts, transfers, shifts, closed days and payroll from other tills are still only in "Everything in
the cloud".

## The standard medicines list, as the other tills lay it (15 Dec 2026, batch 55)

The other tills lay the 9,710 standard medicines under each pharmacy's own, as `cat-1` … `cat-9710` (RxPOS
src/store.tsx `withCatalog`, `baseProduct`), and never send one nobody changed. Pro knew only the names, so a standard
medicine sold or received at another till came in as "Medicine cat-N" at no price (batch 54's note).
- assets/catalogue.json now holds, per row (row N is cat-N, the same order as the cloud's list): name, generic name,
  form, unit (Pro's own forms), and the list's retail price, wholesale price, cost and barcode.
- lib/data/standard_catalogue.dart: `CatalogueEntry` knows its `id` (cat-N) and is laid as the cloud lays it
  (wholesale = the list's or the retail price; cost = the list's or 80% of wholesale; barcode = the list's or "2" and
  the number in 11 digits). `StandardCatalogue.byId`, `loaded`; `load()` falls back to the file outside the app.
- The link (lib/sync/rxpos_link.dart) loads the list before each round. A cat-N the cloud refers to (movements, batches,
  deliveries, purchase orders) is made from the list (`standardMedicineRecord`), unchanged (time 0).
  `fillStandardMedicines` fixes those that came in earlier (unchanged ones only). The first send leaves out standard
  medicines nobody changed (`id GLOB 'cat-[0-9]*' AND updated_at = 0`), as the other tills do.
- Medicines > New, on a till that shares through the cloud: a name picked from the standard list also fills its prices,
  cost and barcode, and the medicine takes the list's id (`ProductInput.standardId`), so every till has one medicine.
  Not shared: as before, only the name, generic name, form and unit are filled.
- Not done: laying all 9,710 under the pharmacy's own medicines in Inventory and at the till before anyone uses one
  (as the other tills show them). It would put thousands of medicines with no stock on every list, count and figure;
  left for Herbert to decide. Hidden catalogue medicines (`catalogHidden`) only matter once that is done.
- Also: the 18 analyzer notices left on main were fixed (quotes, const, doc comments, one typed list).
- Tests: test/batch55_test.dart; test/rxpos_link_test.dart's fourth test against the local copy of the cloud.
  The full suite is now 670 tests and takes about 8 minutes: run it with a timeout of 10 minutes or more.
  test/screens is now kept in git on main: do not delete it before a commit (older cleanup notes said to).

## A newer version is out; what is new (15 Dec 2026, batch 56)

Audit round 3 (docs/AUDIT_ROUND3.md) found RxPos Pro never told a pharmacy a new version was out (RxPOS src/update.ts)
and never said what an update brought (src/whatsnew.ts).
- lib/data/updates.dart: `checkForUpdate` asks GitHub for the newest release of DeeJayKyle/rxpos-pro (`latestReleaseUrl`,
  with a user-agent, which GitHub requires). It never throws: no internet is "offline". `compareVersions` compares part
  by part (1.10 is newer than 1.9). `Release.downloadFor(android:)` picks the APK on Android, else the installer, else the
  portable zip, else the release page. Drafts and pre-releases are skipped. Nothing downloads or installs by itself.
- lib/state/update_state.dart: `updateProvider`. No internet after a newer version was found keeps it.
- The shell looks a minute after opening, then every six hours, only where the cloud is on (`autoSyncProvider`, as the
  other background jobs). The top bar then shows "Update to X" (lib/ui/widgets/updates.dart `UpdateChip`), which opens a
  box with the release's highlights ("- " lines of its notes) and the download for this computer.
- Settings > This device & updates > App version: "Look for a newer version" (`UpdateRow`).
- Dashboard: "New in RxPos Pro 1.3.0" (`WhatsNewCard`), once on each computer (setting `till.whats_new_seen`), only where
  sales were made before today (a new pharmacy is told nothing). `whatsNewVersion` and `whatsNewItems` in
  lib/data/updates.dart: change both with each release.
- Tests: test/batch56_test.dart (tests run as Android, so the APK is picked). Screens 122 and 123.
- Not checked for real: the download opening in the browser on Windows and Android (it uses url_launcher as the
  WhatsApp reminders do).

## The delivery scan check; medicines grouped by class; the report line (15 Dec 2026, batches 57 and 58)

Batch 57 (RxPOS src/deliverycheck.ts `checkSummary`):
- lib/data/delivery_check.dart `scanCheck`: on a delivery that fills a purchase order and where at least one pack was
  scanned, the lines short of what was typed, over it, and not on the order. Add Stock shows them in "Look at these
  before saving" with the other warnings; nothing is refused. A delivery checked by eye (no scan) gets no line.
- Delivery drafts now keep the packs scanned (`scanned` in the draft's lines).
- Correcting a closed shift's count was already there (Shifts > Recount, `Shifts.recount`): the audit doc is corrected.
- Tests: test/batch57_test.dart. Screen 124.

Batch 58 (RxPOS src/drugclass.ts, src/medgroups.tsx, src/reportSummary.ts):
- lib/data/drug_class_rules.dart holds RxPOS's 71 class rules, 20 category-word rules and 21 therapeutic areas,
  generated from drugclass.ts (keep them the same if RxPOS changes them). lib/data/drug_class.dart: `drugClassOf`
  (the medicine's own category wins, else its generic name and name), `groupOf`, `groupMedicines`.
- Medicines > Inventory: "Sort by" Name, Pharmacological class, Therapeutic area, Dosage form or Shelf (kept on this
  computer, `medicines.order`). Grouped lists show a heading per group with its count; tap it to fold. Column sorting
  is off while grouped.
- lib/data/report_summary.dart: `salesSummary`, `profitSummary`, `stockSummary`. Sales and profit and the Stock report
  open with that line (`ReportLine`). The other reports still open with their figures.
- Not done: grouping in Stock Count and Shelves (RxPOS has it there too).
- Tests: test/batch58_test.dart. Screen 125.

## Grouping everywhere, the line on every main report, Pin and Print this page (15 Dec 2026, batch 59)

The missing pieces from batches 57 and 58, and two of the page menu's items:
- lib/ui/widgets/medicine_groups.dart: `Grouped`, `groupedRows`, `headingCells`, `MedicineOrderPicker`, shared by
  Inventory and Shelves (Sort by, headings that fold, kept per computer: `medicines.order`, `shelves.order`).
- Stock Count, "Shelf by shelf" can now "Go by" shelf, pharmacological class, therapeutic area or dosage form
  (`countByShelf(db, id, by:)`, `CountShelf.isShelf`; kept as `count.by`).
- Report lines (lib/data/report_summary.dart, lib/ui/widgets/report_line.dart): Sales by Product (which sold most and
  its share), Sales lines, Purchases, Expenses, Profit & margins and the Income statement, beside Sales and Stock.
  Balance sheet and Cash flow have none in RxPOS either.
- Page menu (right click on a page): Pin this page / Unpin this page (lib/state/pins.dart, setting `till.pins`, at most
  eight, this till only), shown under PINNED at the top of the menu; Print this page saves a picture of the page as an A4
  PDF under Documents\RxPos Pro pages and opens it (lib/print/page_pdf.dart; the page sits in a RepaintBoundary).
- Tests: test/batch59_test.dart. Screen 126.

## Scanning with the camera (15 Dec 2026, batch 60)

RxPOS scans barcodes with the device camera (src/camscan.tsx); Pro needed a USB scanner.
- New packages: camera (Android) and camera_windows (webcams), and zxing_lib, a pure Dart barcode reader (EAN-13/8,
  UPC, Code 128/39/93, ITF, Codabar, QR, DataMatrix including GS1 pack codes). The image package was already there
  through another package and is now named.
- lib/scan/barcode_read.dart `readBarcode(photo)`: decodes the photo, shrinks it to 1600 px, reads it, and tries it
  turned a quarter for a pack held upright.
- lib/ui/widgets/camera_scan.dart: `CameraScanButton` (shown only on Android and Windows, `cameraScanOnProvider`) opens
  the camera box (`showCameraScanner`): back camera first, "Other camera", "Light" (torch), a frame to hold the barcode
  in; a still about every half second read in a background isolate; a click and a buzz when read. Tests replace
  `cameraScannerProvider`.
- Where: the till's search (as if scanned and Enter pressed: medicines and slips, `TillPageState.scannedCode`), Add
  Stock (a GS1 pack code fills batch and expiry; a plain barcode adds its medicine), Inventory's search, and Stock
  Count's Find. `SearchBox` takes an `extra` button.
- Android: the CAMERA permission comes from the camera package's own manifest; minSdk 24 is enough.
- Not checked on real hardware: a real phone camera and a Windows webcam (focus, light, speed). The reading itself is
  tested with barcodes drawn by the barcode package.
- Tests: test/batch60_test.dart.

## Reading a supplier's invoice (15 Dec 2026, batch 61)

RxPOS reads a photo or PDF of an invoice into Add Stock (src/invoiceScan.ts, src/invoiceMatch.ts, the cloud's
`POST /api/ai/invoice`). Pro now does the same through the same cloud: no AI key on the till, the pharmacy cloud does
the reading (two models, cross-checked) and needs the till linked (Settings, Cloud & Backups) by an account allowed to
receive stock.
- lib/data/invoice_match.dart: a port of RxPOS invoiceMatch.ts (`rankProducts`, `matchProduct`, `matchSupplier`,
  `wordLike` with look-alike letters, invoice short forms, strengths), search.ts `fold` (`foldWords`, it keeps %) and
  invoicedates.ts `normDate` (a month alone is the 30th, the 28th in February), and `fillFromLast`.
- lib/data/invoice_read.dart: `invoicePage` (a picture to a JPEG data URL, 2000 px at most, small photos enlarged,
  under 2 MB), `readInvoice` (two pages at a time to `/api/ai/invoice` with the link's pass; 120 s a page),
  `InvoiceReading.merge`, `matchInvoice` (medicine only when safe, else "Is it"; packs or units by the known cost;
  a price far from the last cost marked "pack"; a doubtful batch or expiry from the last delivery, marked), learned
  names (`learnName`, setting `invoice.learned`, saved when the delivery is saved), `lastBatchOf`.
- lib/scan/invoice_pages.dart: photos and PDFs to pages (6 at most); PDF pages drawn by the new `printing` package
  (PDFium). A digital PDF's own text layer is not sent yet (RxPOS sends it); the picture is.
- Camera: `showCameraPhoto` / `cameraPhotoProvider` in camera_scan.dart (the scanner box in photo mode, "Take the
  photo").
- lib/ui/stock/invoice_scan.dart and receive_page.dart: "Read an invoice" beside "Add a medicine" (choose photos or a
  PDF, or photograph it); the banner (invoice number, read twice, lines to check, lines against the invoice total);
  unmatched lines with "Is it" chips, "Find the medicine" and "Leave out"; each read line shows the invoice's words,
  what to check, "Mark checked" and "Or is it". Saving is refused while a line has no medicine or a marked line is not
  checked. Supplier, invoice number, date (not after today) and total are filled from the invoice. Drafts keep all of it.
- Not tried against the live cloud (Herbert's rule): tested with a stand-in reader. The Windows build now fetches
  PDFium for the printing package.
- Tests: test/batch61_test.dart. Screen 127-invoice-read.png.

## The records encrypted on the device (15 Dec 2026, batch 62)

RxPOS seals its records on the device (src/vault.ts). Pro now can too, switched on by the owner.
- SQLite is now SQLite3 Multiple Ciphers (pubspec.yaml `hooks: user_defines: sqlite3: source: sqlite3mc`, prebuilt by
  the sqlite3 package; ChaCha20-Poly1305). Every test runs on it. `AppDatabase.file(path, key:)`, `db.rekey(key)` (leaves
  WAL for the change and checks the file header after), `AppDatabase.checkFile(path, key:)`.
- lib/data/vault.dart: `Vault.open` (used by main.dart), `switchOn(db, backupPassword)`, `switchOff`,
  `changeBackupPassword`; keys in `SystemKeyStore` (flutter_secure_storage: DPAPI for this Windows account, Android
  Keystore), `MemoryKeyStore` in tests. Rules: the key is saved and read back before the file is encrypted; it is
  forgotten only after the file is plain again; a start that finds a key and a plain file encrypts it (a stop half-way,
  a restore, a fresh start); a missing or wrong key stops at the splash with the reason (`VaultLocked`) and changes
  nothing.
- Backups (lib/sync/backup.dart): while on, each copy is locked with the backup password (VACUUM INTO, then rekey of the
  copy), so it restores on another computer. `stageRestore(..., typed:)` opens a locked backup with the typed password,
  else the kept password or device key, checks it, and stages it with this device's key (plain where not encrypted).
  Cloud & Backups asks for the password when needed.
- lib/ui/settings/vault_section.dart: "Records on this computer" in Cloud & Backups (both versions of the page), owner
  only: what it means and the risks first, the backup password typed twice (8 letters or more), "New backup password",
  "Stop encrypting"; each step in the audit log.
- Android: `android:allowBackup="false"` and `fullBackupContent="false"` (as RxPOS), so phone backups do not copy the
  records out.
- Not tried on a real Windows computer or Android device (DPAPI, Keystore, the native sqlite3mc library in the builds).
  Try it first on a spare computer with a backup at hand.
- Tests: test/batch62_test.dart. Screen 128-records-encrypted.png.

## Version 1.3.0 (15 Dec 2026)

Batches 55 to 62. The version is 1.3.0 in apps/till/pubspec.yaml (1.3.0+5), windows/installer/rxpos.iss, both
workflows and the `APP_VERSION` defaults in lib/ui/shell.dart and lib/data/crash_log.dart. Notes:
docs/releases/v1.3.0.md. Published by pushing the tag v1.3.0; the Till workflow builds and attaches the installer, the
portable zip and the APK. For the next release, also change `whatsNewVersion` and `whatsNewItems` in
lib/data/updates.dart, and the widget test in test/batch56_test.dart offers a version above the app's own.
The full suite now takes more than 10 minutes in this container: run it in two halves (the file list split in two).
Published 15 Dec 2026 (github.com/DeeJayKyle/Rxpos-pro/releases/tag/v1.3.0) by the owner on github.com, tag v1.3.0 on
main (bf40f76). The APK step first failed on a Gradle download (network); re-running the failed job attached
RxPos-Pro-Setup-1.3.0.exe, RxPos-Pro-1.3.0-portable.zip and RxPos-Pro-1.3.0.apk.

## All of the cloud's medicines and other tills' proformas, as the other tills show them (16 Dec 2026, batch 63)

Herbert (15 Dec): after signing in, RxPos Pro did not show all of the pharmacy's data as the web app does, old records
included. Checked end to end: the sign-in download takes every record of every kind from the start (no date cut-off,
paged until the cloud says there is no more, all kept in rxpos_record). What differed was what Pro's pages show.
- The standard medicines: `layStandardMedicines` (lib/sync/rxpos_link.dart), run each round once the list is loaded,
  lays every cat-N the owner has not hidden (`catalogHidden`) under the pharmacy's own, out of stock, at the list's
  prices, at time 0 (never sent, no change record), as RxPOS `withCatalog` does. One hidden later, or the whole list
  switched off (licence `features.catalog: false`), is taken away again if nothing refers to it and nobody changed it.
  Medicines > New on a laid one takes it over (same id, sent once) in place of saying it is already on the list.
  This settles the batch 55 open question (Herbert asked for everything the web app shows).
- Proformas: `Quotes.list` adds the other tills' proformas (`Quotes.otherTills`, from rxpos_record), newest first with
  the till's own; they never expire (RxPOS keeps no validity date); Converted shows the sale it became. The page shows
  "Open · another till" and a View with its lines only: selling one here would not mark it converted there.
- Tests: test/batch63_test.dart.
- Shifts: other tills' closed shifts under All staff on the Shifts page (`Shifts.otherTills`).
- Version 1.3.1 (docs/releases/v1.3.1.md; What's new in lib/data/updates.dart).
- Still only under "Everything in the cloud": other tills' stock counts, day closes, cash moves and payroll.

## Still to do

1. Done: merged into `main`; the Till workflow is green there (run #202).
2. Done: RxPos Pro 1.0.0 is released (github.com/DeeJayKyle/Rxpos-pro/releases/tag/v1.0.0), made on github.com by
   the owner on tag v1.0.0 (commit 01dff69); the Till workflow's "Publish the release" job attached
   RxPos-Pro-Setup-1.0.0.exe, RxPos-Pro-1.0.0-portable.zip and the notes from docs/releases/v1.0.0.md. It is marked as
   a pre-release. For a later release: raise the version in pubspec.yaml, windows/installer/rxpos.iss, the CI
   "Version" step and the defaults in shell.dart and crash_log.dart; add docs/releases/vX.Y.Z.md; then (with Herbert's
   go-ahead) push the tag, or, from a cloud session that cannot push tags, have him publish a release for the new tag
   on github.com (target main). An in-app updater is still to do.
   Rebuild of 1.0.0 (asked for on 14 Dec 2026 after the RxPOS audit, batches 37 to 39): the notes in
   docs/releases/v1.0.0.md were brought up to date and main holds the new code. The release is rebuilt by deleting
   the v1.0.0 release and its tag on github.com and publishing a new v1.0.0 release targeting main; the Till workflow
   then attaches the new installer and zip.
3. The shared cloud connection: built (batches 32 and 33) and tested on local copies. Linking a real pharmacy to the
   live RxPOS cloud waits for Herbert's go-ahead. Expenses, client payments, loyalty, vouchers and sales slips are shared; Mobile Money requests and the
   shop window are built. What is left is in docs/RXPOS_COMPARISON.md ("Still to do").
   With it come the features that need the cloud: SMS and messages, team chat, scheduled report emails, the daily owner
   summary, other branches' live stock, the Google Sheet link, the calendar link, sending problem reports, and
   Windows notifications for alerts.
4. Android: built (batch 42); needs a check on a real tablet and printer, and a release signing key (Herbert). Web: not started.

## Open questions for Herbert

- Printers and PCs: which receipt printer and cash drawer models the pharmacies use, so printing can be checked on real
  hardware.
- URA EFRIS fiscal receipts: built to work offline, but sending needs each pharmacy's URA credentials.
- Several tills in one branch: how stock should be shared between them before the cloud connection exists.
- The cloud: his go-ahead before RxPos Pro connects to the live RxPOS cloud (on Cloudflare).
- AI features (prescription and invoice scanning, AI search) need an AI service account.
