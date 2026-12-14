# UI refinements Herbert accepted (13 Dec 2026)

Every motion here switches off when Windows has animations turned off.

Done so far: 1–120 (all) (batch 1: 1–5, 7, 9; batch 2: 6, 8, 10–16; batch 3: 17–24; batch 4: 25–33; batch 5: 34–41; batch 6: 42–54; batch 7: 55–60; batch 8: 61–72; batch 9: 73–78; batch 10: 79, 80, 85, 86; batch 11: 81–84; batch 12: 87–89; batch 13: 90–93; batch 14: 94–97; batch 15: 98–101; batch 16: 102–103; batch 17: 104–108; batch 18: 109–110; batch 19: 111–112; batch 20: 113–116; batch 21: 117–120). All done. What comes next is in docs/GAPS_PLAN.md.

## Motion and transitions
1. Page change: the new page fades in and rises 8 px over 180 ms.
2. Dialogs grow in: scale 96% to 100% with a fade; the frosted background eases in.
3. Figures count up once when a dashboard or report opens (about 400 ms).
4. Sale done: an animated tick draws beside the change due, then the till clears.

## Feedback and responses
5. Styled notices: floating glass notices with a tone icon; they clear on page change.
6. Busy buttons: Save, Print and Pay show a spinner and can't be pressed twice.
7. Search boxes get a ✕ to clear; Esc clears too.
8. Undo on the till: removing a line or clearing the sale offers Undo for 5 seconds.

## Consistency
9. An app-style date picker: day first, Monday-start weeks, a Today button.
10. One way out of dialogs: Cancel with unsaved changes, Close without; main button right; Enter saves; Esc cancels.
11. Destructive actions (Void, Strike out, Stop using, Cancel voucher, Take off shelf) in red, with one confirmation.
12. Empty pages: a soft icon, one sentence and the next-step button.
13. Money fields show commas as you type and take digits only.
14. The same page header everywhere: title, search, filters or periods, actions; the main action rightmost and solid.
15. Field errors inline: the field turns red with a short reason under it.
16. Tooltips on every icon-only button, with its key where it has one.

## Tables and lists
17. Click a column heading to sort; click again to reverse; an arrow shows the order.
18. Up and Down move through rows; Enter opens the row.
19. Freeze the first column on wide tables that scroll sideways.
20. Each page remembers its tab, period and filters while the app is open.
21. A pinned totals row on money tables.
22. "12 of 32 shown" and the active filters as chips, each with ✕.
23. A right-click menu on rows with their actions.
24. Very light zebra shading on lists over 20 rows.

## Till
25. Low-stock hint: adding a medicine under its reorder level shows "only 4 left" in amber.

## Navigation and comfort
26. Text size setting: Normal, Large, Larger, per person.
27. Opening one menu group folds the others.
28. Counts in the menu (Reorder list 3, Expiry 2, Held sales 1).
29. Records opened from another page open in a side panel.
30. A resizable side menu (drag the edge; double-click to fold to icons), remembered per computer.
31. Links between records: customer, sale number and supplier names open them.
32. Lists keep their scroll position and selected row when you come back.
33. A home page per role: cashier to the Till, owner to the Dashboard; each person can change it.

## Forms
34. Unsaved-changes guard: "Leave without saving?"
35. Smart defaults: remember the last supplier, expense category and payment way.
36. Required fields marked; Save disabled with a tooltip saying what is missing.
37. Autocomplete for supplier, prescriber, clinic and payee names already used.

## Reports
38. Chart hover values: exact value and date in a small card.
39. Print-ready PDFs for every report: name, period, figures, table, page numbers.
40. A custom From–to date range next to the period buttons.
41. Compare with before: ▲/▼ change against the same length of time before.

## Printouts
42. An optional black-and-white receipt logo.
43. A QR code with the sale number at the foot of the receipt, for returns.
44. A live receipt preview at the real paper width in Receipt settings.

## Sign-in and lock
45. Pick your face: initials as round buttons, then the PIN.
46. PIN dots; a wrong PIN shakes them gently and clears.
47. Lock-screen clock: time, date, pharmacy name and today's sales count.
48. Auto-lock warning: a quiet ten-second countdown that any key or click cancels.
49. Quick switch user: click the name at top right to hand over with a PIN; the open sale stays.
50. After sign-in, a one-line greeting with the person's shift ("No shift open – open one?").
51. The PIN box warns when Caps Lock or Num Lock is off.
52. After 5 wrong PINs, the lock shows the minutes left; the owner can unlock early.

## Customer display
53. A big running total in the lower third; each line slides in as it is added.
54. When idle: the pharmacy name, logo, opening hours and a health tip, changing slowly.

## Help
55. A first-run tour of the till (search, cart, Pay, keys bar, menu); skippable and replayable from Help.
56. A ? beside each page title opens that page's help in a side panel.

## Settings
57. A settings search that jumps to the field and highlights it.
58. Saved or Unsaved changes shown per section.
59. Test buttons beside printer, drawer and display settings, with the result inline.
60. Reset a section to its defaults, after one confirmation.

## Dark looks
61. Softer off-white body text.
62. Chart fills and logos dimmed slightly.
63. Optional automatic dark at set hours, per computer.
64. Raised cards and pop-ups a little lighter than the page.
65. Status colours (green, amber, red) lightened in dark looks to keep WCAG contrast.
66. Scrollbars, field fills and date pickers in dark surface tones.
67. In dark looks the side menu sits one step darker than the page, so the till stays brightest.
68. Switching light and dark fades the colours over 250 ms.
69. Pop-up glass in dark looks: deeper tint and a faint light edge.
70. In dark looks the focused field and selected row glow softly in the accent colour.
71. Receipt and label previews keep white paper in dark looks, in a dark surround.
72. Night till mode: one click dims everything but the total and the Pay button.

## Stock
73. A thin stock bar under each medicine against its reorder level.
74. Expiry dates shade green (over a year), amber (under 6 months), red (under 3 months).
75. Clicking a medicine's stock opens its batches in a side panel.

## Money
76. The open shift shows a live card: float, cash sales, paid in and out, expected cash.

## Team and A4
77. Who is signed in today, since when, with their shift.
78. Opening and closing checklists when a shift opens or closes.
79. A4 invoice redesign: logo, clean table, bank and mobile money details, signature line.
80. A printable A4 delivery note for transfers and insurer claims.
81. Day close in steps: count cash, check mobile money, check bank, review differences, close.
82. Mobile money match: import the statement; matching sales are ticked off, missing ones flagged.
83. A monthly staff sales board, for the owner only.
84. Handover notes from the closing person to the next person who signs in.
85. A4 quotation redesign: invoice style, "Valid until", a short terms note.
86. A4 statements redesign: invoice style, with an ageing table (30, 60, 90 days).

## Sounds and alerts
87. A soft beep when a scan adds a line; a low tone when it isn't found; switchable per computer.
88. Alert centre: the bell groups alerts (stock, expiry, cold chain, refills) with "Mark all read".
89. A new alert slides in once at the top right, then goes to the bell.

## First setup
90. Setup wizard: pharmacy details, owner PIN, look, printer, import medicines or start with samples.
91. Try with sample data, then clear it all with one button before going live.
92. A dashboard checklist of what's left to set up, until done.
93. Import preview: the first rows as they will look, problems in red, before saving.

## Speed and polish
94. Instant search; long lists only draw the rows on screen.
95. A short branded splash while the database opens.
96. Reopen at the same size, position and monitor; full-screen on the till if closed that way.
97. Touch-friendly mode: bigger buttons and rows, an on-screen number pad on Pay.

## Till, second set
98. Edit a line's quantity or price in place; Enter keeps, Esc undoes.
99. Generic swap: "Cheaper: … 1,000 less" when a cheaper same-generic medicine is in stock; one click swaps.
100. A Pack / Units switch on each line.
101. Holding a sale asks for a short name, shown on Held sales.

## Accessibility
102. Spoken labels on every button, figure and table cell for Windows Narrator.
103. Out-of-stock search results show in-stock medicines with the same generic right under them.

## Reports, second set
104. Busy hours heatmap: weekdays by hours, shaded by sales.
105. Dead stock: stock with no sale in 60 or 90 days, with the value tied up.
106. Margin watch: medicines whose margin fell below a set level since their last delivery.
107. ABC analysis: medicines grouped A (top 80% of sales value), B and C.
108. Supplier price trend: cost paid per delivery for each medicine, and the cheapest supplier.

## Ordering
109. Tick lines on the reorder list and make one order per supplier, with a preview first.
110. Order status timeline: Made, Sent, Part received, Received, with dates.

## Audit and safety
111. Audit log filters by person, kind of action and day; risky actions marked.
112. A daily safety check for the owner: voids, discounts over 10%, refunds, cash differences.

## Labels and kits
113. Shelf labels for every price changed since the last print, in one click.
114. A real-size shelf label preview, several per sheet.
115. Each kit shows how many can be made from stock and which part runs out first.
116. Three shelf label layouts: price large, name large, or with barcode.

## Count and expiry
117. Stock count follows the shelf order, one shelf at a time, with progress.
118. Blind count option: expected stock hidden until the end.
119. Expiry timeline: value expiring in each month ahead.
120. The till line shows the expiry of the batch it sells from (nearest expiry first).
