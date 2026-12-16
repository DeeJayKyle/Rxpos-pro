# RxPos Pro ↔ RxPOS parity map (14 Dec 2026)

Mapped from the RxPOS source (DeeJayKyle/rxpos 1.43.0, read only) against RxPos Pro `main` at 1b7237b.
Branch `claude/rxpos-parity-wip` holds items 1–6. Test only with a trial pharmacy made in the RxPOS owner console, never a real pharmacy.

## Already on main (another session, commit 1b7237b, "batch 34" in docs/HANDOFF.md)
- New computer opens on the RxPOS sign-in (email or username + password, pharmacy code, "Which pharmacy?", two-step,
  Forgot password); first sign-in downloads the pharmacy; offline sign-in after one online sign-in; setup wizard,
  sample data and "Join" removed. Not yet tried against live rxposug.com.

## Gaps found, and how RxPOS does each one
1. **Version line**: `lib/ui/shell.dart` shows `RxPos Pro $appVersion · Windows`. RxPOS shows name + version only.
2. **Logo**: Pro uses a plain "Rx" tile. RxPOS mark = 64-unit tile, radius 15, gradient #0F766E→#0D9488→#10B981, white
   cross (rrects 24,12,40,52 and 12,24,52,40, r 2.5), capsule (27,18,10,28, r 5) rotated 45°, teal top / amber #F59E0B
   bottom, white 1.6 stroke. Show it in the top bar, splash and sign-in.
3. **Mouse wheel can't reach the bottom**: pages are laid out to the window height; at 125–150 % display scaling the
   window is shorter and the bottom is clipped. Fix: wrap each page in a min-height (≈640) scroll view in the shell.
4. **Users page can't delete**: RxPOS Users & Roles has a delete per row:
   - confirm title `Delete {name}?`, text `They will no longer be able to sign in on any device. Their past sales stay
     in the records.`, button `Delete user`, audit `User deleted`
   - hidden on your own row and on admin rows (those say `Managed by RxPOS provider`)
   - goes to the cloud as `{t:'users', id, deleted:true}`; the RxPOS cloud accepts it from a pass with users.manage
     and refuses it for an admin (worker/index.ts `adminChangeRefused`)
   - right-click row menu: Edit, then Delete in red
5. **Cloud and backups page** should be RxPOS Settings > **Online & data**:
   - Online sync: Pharmacy, Signed in as, Status, last sync, `Sync now`
   - Mobile Money & SMS: from `GET /api/config` → `mtn`/`mtnEnv`, `airtel`/`airtelEnv`, `sms`; note "Merchant keys are
     added by your RxPOS provider…"
   - App version; Backup with `Download a backup`; `Your data, as spreadsheets`
   - no Pro-cloud address / connection code / Stop sharing on a computer signed in with RxPOS
6. **Keyboard** (RxPOS `src/keymap.ts`, `src/pages/POS.tsx`):
   - pages: F2 retail till, F3 wholesale till, F4 Add Stock, F6 Sales History, F7 Inventory
   - G then D/C/U/N/M/P/X/H/E/R/T: Dashboard, Customers, Suppliers, Insurers, Medicines, Purchases, Expiry, Shifts,
     Expenses, Reports, Settings
   - anywhere: Ctrl+K search, ? help, Alt+←/→ back/forward, F5 or Ctrl+R sync
   - lists: ↑↓ Home End, Enter open, E edit, Delete, N new, / search, Space tick, Ctrl+A, Esc
   - till: F8 search box, F9 or Ctrl+Enter charge, F10 proforma, Alt+H hold, Alt+C client, Alt+D discount, Alt+R last
     receipt, Alt+1..9 payment method. Pro's till uses F2 hold, F3 client, F4 discount, F6 insurance, F8 returns, F12
     pay, which clash with RxPOS's page keys.
7. **Mouse** (RxPOS): page right-click menu (page items, Back, Search, Sync now, Pin/Unpin page, Print this page); row
   menu (Edit (E), Tick/Untick, Copy, Export row CSV, Delete (Del) in red); single click opens a row; tables scroll
   inside the card with a sticky header; 100 rows then "Show 100 more".
8. **Team chat**: Pro has the General room only. RxPOS: synced tables messages/chatReads/chatMarks/chatPins;
   conversations `team`, `dm:`+sorted user ids, `client:<id>`; message menu reactions, Reply, Copy, Forward, Pin, Star,
   Edit (own, <24 h), Info, Delete (for everyone <48 h, or for me); live socket `/api/live` (ticket from
   `/api/live-ticket`), 8 s polling fallback; attachments via `/api/files`.
9. **Voice calls**: RxPOS uses WebRTC, ICE servers from `/api/rtc/config`, signalling over the live socket
   `{type:'rtc', kind, to, callId, data}` or `POST /api/rtc` / `GET /api/rtc?since`; kinds
   ring/offer/answer/hangup/decline/busy/ice/reoffer/reanswer; 45 s ring timeout; Mute, Hang up, Decline, Answer.
   Needs a Flutter WebRTC package (a new dependency: ask Herbert first).

## Done (items 1–6), now on branch `claude/rxpos-parity-b`
Brought onto batch 49 on 15 Dec: the delete-user step is migration `040-user-deleted.sql` (main took 031 to 039), the
words follow batch 49's rule that no screen names RxPOS ("Managed by your provider", "the cloud"), F2 and F3 open the
POS – Retail and POS – Wholesale pages that main now has, G then P opens Purchase History and G then T Settings. The
version line on This Device & Updates drops "Windows" too. Test: `test/rxpos_keys_test.dart`.
Items 8 and 9 (team chat, calls, files) are done on the same branch; see docs/rxpos-parity-b.md.

Item 7 (mouse), 15 Dec: a right click on a page's empty space opens RxPOS's page menu (Back, Forward, Search, Sync now,
Keyboard keys). Every list (the shared `RowList`, about 76 lists) now has RxPOS's row menu on a right click: Open, the
page's own actions, Copy, Copy as CSV, then Delete in red last, with the keys shown; the row keeps the cursor, and E edits,
Delete deletes, Ctrl+C copies, Enter opens. Lists already scroll inside their card with a fixed header, and draw only the
rows on screen, so RxPOS's "Show 100 more" is not needed. Not done: Pin page and Print this page in the page menu, Space to
tick and Ctrl+A in lists (Pro's lists have no tick boxes), N for new.

### As first built on 14 Dec
- `lib/ui/widgets/rxpos_logo.dart`: the RxPOS mark, used in the top bar, splash and sign-in; version line is `RxPos Pro $appVersion`.
- `lib/ui/shell.dart`: `RoomyPage` wraps every page in a scroll view when the window is under 640 px tall; page keys
  F2/F3/F4/F6/F7, F5 and Ctrl+R sync, Alt+←/→ history, G-then-letter (`goLetters` in `lib/ui/widgets/key_sheet.dart`).
- Till keys moved to RxPOS's: F8 search, F9/Ctrl+Enter/F12 charge, F10 proforma, Alt+H hold, Alt+C client, Alt+D discount,
  Alt+I insurance, Alt+T returns, F2/F3 retail/wholesale price list on the till. Help text, tour and tests updated.
- Delete user: migration `031-user-deleted.sql`, `People.delete` (refuses self and owners, audits `user_deleted`), the
  RxPOS tombstone in `lib/sync/rxpos_link.dart` (never for admins), the people page delete button and right-click menu.
- `lib/ui/settings/cloud_page.dart`: on a computer signed in with RxPOS it shows RxPOS's "Online & data" page.
- `lib/data/docs.dart`: `shareUser` no longer sends `pass_hash`, `pass_salt` or `signed_in_at` to Pro's own cloud.
- Tests: `test/user_delete_test.dart` (new), screens test updated. `flutter analyze` has no errors or warnings and the
  full `flutter test` run passes (481, 3 skipped) as of this commit.

## What used to fail, now fixed
The screens test threw "Using ref when a widget is unmounted": the cloud page's lazy `url`/`pharmacy` controllers were
first built in `dispose()` on the Online & data path. They are now built in `initState`, and the `/api/config` read
checks `mounted`.

## Still to do
1. **Row and page mouse menus (item 7)**: done on `claude/rxpos-parity-b`: right-click anywhere on a page (Back, Forward,
   Search, Sync now, Keys) and on any list row (Open, Edit, Copy, Copy as CSV, Delete); E, Delete, Ctrl+C, Enter, arrows,
   Home and End on lists; on the till Alt+R prints the last receipt again and Alt+1…9 charges by that payment method.
   Lists already keep their headings in place and load rows as they scroll, so RxPOS's "Show 100 more" is not needed.
2. **Team chat (item 8)** and **voice calls (item 9)**: done on `claude/rxpos-parity-b`, with photos, files and voice notes.
3. **The other tills' records (batch 51)**: done on `claude/rxpos-parity-b` (lib/sync/rxpos_more.dart): storage readings,
   calendar, customers turned away, notes, the audit log, insurers and schemes, formulations, branches, purchase orders,
   staff and attendance. Left in "Everything in the cloud" only, because they hang on sales or money this till does not
   hold: prescriptions, sale checks, EFRIS receipts, report emails, payroll runs and advances, transfers and stock counts.
4. **The other tills' money (batch 50)**: done on `claude/rxpos-parity-b` (lib/sync/rxpos_money.dart): bank and mobile
   money accounts, deposits, withdrawals and transfers, loans and repayments, deliveries, payments to suppliers (never
   more than is owed here) and returns to suppliers. Money records here are never changed, so each comes in once, as
   first saved; stock is not touched (the other tills' stock movements bring it). Shifts, cash in and out of a drawer and
   closed days stay each till's own, as its cash-up does; nothing lands on a day this till has closed.
4a. **What Pro makes goes up (batch 53)**: done on `claude/rxpos-parity-b` (lib/sync/rxpos_out.dart): deliveries,
   payments to suppliers, insurers and lenders, accounts, bank moves, loans, supplier returns, purchase orders,
   insurers, staff, attendance, storage readings, calendar events, note pages and missed sales go to the cloud in its
   own shapes. N and / on lists. Still not sent: prescriptions, stock counts and transfers (their stock goes), payroll
   runs and advances, the audit log.
5. **Try it live**: only with a trial pharmacy Herbert creates in the RxPOS owner console; never a real pharmacy's data.
   Ask Herbert before signing in to rxposug.com.
6. **Release 1.1.0**: published 15 Dec 2026 (on the v1.0.0 tag).
7. **Other tills' sales (batch 54)**: client and insurer balances, Sales History, the dashboard, the cash book and
   account balances now count them. Standard medicines from other tills: done in batch 55 (from the list, by id).
   Prescriptions, shifts, day closes, counts and transfers are shared both ways since 1.2.0 (batch #5).
8. **Everything the web app shows (batch 63)**: the sign-in download was checked end to end (every kind, all history,
   paged to the end). The whole standard list is now laid under the pharmacy's own, as the other tills show it, and
   other tills' proformas show on the Proformas page. Still only under "Everything in the cloud": other tills' shifts,
   stock counts, day closes, cash moves and payroll.

## Rules (from docs/HANDOFF.md)
Never change DeeJayKyle/rxpos or its cloud or live tills. No tokens, passwords or pharmacy data in this public repo. Leave
the `windows` and `catch-up-143` branches alone. Keep the stock and money tests strict. Don't run `dart format` on whole
files. Leave `apps/till/windows/flutter/generated_*` out of commits.
