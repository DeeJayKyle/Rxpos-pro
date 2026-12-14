# RxPOS against RxPos Pro, button by button (14 Dec 2026)

How it was done: every page of the RxPOS apps (`src/pages/*.tsx` and `src/pages/pos/*.tsx` in DeeJayKyle/rxpos at
091bf1c, RxPOS 1.43.0) had its buttons, tabs, row actions, form fields and headings taken out by a script (681
labels), and each label was looked for in the RxPos Pro pages that do the same job. 509 were found as they are. Each of
the other 172 was then checked by hand: most are the same thing in other words (RxPos Pro's "Close shift" asks for a
note in place of "Close anyway"; "Take off pay for days absent" is "Take unpaid absences off the basic pay"). What is
left is below, with what was done.

## Matched in this round (batches 37 to 39)

| RxPOS page | What RxPOS has | Done in RxPos Pro |
|---|---|---|
| People (Suppliers) | Total purchased per supplier | done, batch 37 |
| Finance (Debtors, Creditors) | Payment history of each debtor and creditor | done, batch 37 |
| Kits | Delete kit (past sales stay) | done, batch 37 |
| POS | Save the sale as a proforma from the till | done, batch 37 |
| Sales History | Tick sales, then Print receipts / Export | done, batch 37 |
| Inventory (Count / adjust) | Physical count, Add, Remove tabs | done, batch 37 |
| Reports (Stock Valuation) | By formulation | done, batch 37 |
| Settings | Sections: Pharmacy, Payment methods, Menu, Receipts & stock, Messages & recovery, Alerts & storage, Online & Mobile Money, Data & backup; Quick switches | done, batch 38 |
| This Device & Updates | This device's printers, screen and sign-in, reset this device's layout | done, batch 38 |
| All Branches | Each branch's stock and sales | done, batch 39 |
| Messages & SMS | One message to many clients | done, batch 39 |

## The same in other words (no change)

Calendar (Pro saves an .ics file; RxPOS's subscription link needs its cloud), Payroll (allowances, PAYE, absences),
Labels (50 × 30 mm), Import (preview, standard catalogue), Stock Count (counted, system, difference, result), Shifts
(a note or a second press to close short or over), Insurers, Storage, Reorder, Reports (losses: used, why, approved
by), Prescriptions (refills, directions, notes), Proformas, Purchases (delivery number, notes, owed), Reminders.

## Left out on purpose

- Owner Console (`OwnerConsole.tsx`): RxPOS's console for whoever runs the RxPOS cloud, not for a pharmacy.
- Learn and Welcome (`Learn.tsx`, `Welcome.tsx`): RxPOS's website pages (blog, download, "see it with your own
  medicines").
- Users & Roles account actions (sign out everywhere, delete user, email, phone): accounts are made and changed in
  RxPOS; RxPos Pro opens the RxPOS site for them ("Add or change accounts in RxPOS").
- Scan Prescription: reading a photo needs an AI service account, a secret Herbert must give.
- Shifts "Approve and create" (rebuilding old shifts from past sales): an RxPOS clean-up for data from before shifts.
- Dashboard card arranging (move earlier/later, sizes) and the phone rotation choices of This Device: RxPOS's web
  and phone layouts.

The labels script and the page map are kept in the session notes, not in this repository; run again by taking every
`<button>`, `label:`, `confirmText:` and heading out of the RxPOS pages and looking for each in the matching Pro page.
