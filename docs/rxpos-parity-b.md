# Parity work by the second session (parity-b)

A second session works beside the Claude Code session that runs the parity plan. To stay out of its way it takes
items from the far end of the plan, on its own branch `claude/rxpos-parity-b` (cut from `main`), and lists each item
here before starting it. Claude Code: skip anything marked "in progress (parity-b)" below.

## Items

| Item | State |
|---|---|
| Team chat messages as in RxPOS: private chats (dm:), reactions, reply, copy, forward, pin, star, edit within 24 h, delete for everyone within 48 h or for me, read ticks, search, starred, pinned bar; synced with RxPOS's messages, chatMarks, chatPins and chatReads | in progress (parity-b) |
| Voice calls (WebRTC) | waits for Herbert's yes to a new package; not started |
| Prescription check, controlled-drug register, manager approval for big stock losses, expired-stock reasons, VAT categories | already on `main` (batches 23, 29 and 43); nothing to do |

## Notes for whoever merges

- `claude/rxpos-parity-wip` adds `031-user-deleted.sql`, but `main` already has `031-kit-deleted.sql` (up to 036).
  Renumber it to the next free number when that branch is merged.
- This branch adds migration `037-team-chat-more.sql`. If `main` takes 037 first, renumber this one.
