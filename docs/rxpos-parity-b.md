# Parity work by the second session (parity-b)

A second session works beside the Claude Code session that runs the parity plan. To stay out of its way it takes
items from the far end of the plan, on its own branch `claude/rxpos-parity-b` (cut from `main`), and lists each item
here before starting it. Claude Code: skip anything marked "in progress (parity-b)" below.

## Items

| Item | State |
|---|---|
| Team chat messages as in RxPOS: private chats (dm:), reactions, reply, copy, forward, pin, star, edit within 24 h, delete for everyone within 48 h or for me, read ticks, search, starred, pinned bar, unread count on the menu; synced with RxPOS's messages, chatMarks, chatPins and chatReads | done on this branch (see below) |
| Voice calls (WebRTC) | waits for Herbert's yes to a new package; not started |
| Prescription check, controlled-drug register, manager approval for big stock losses, expired-stock reasons, VAT categories | already on `main` (batches 23, 29 and 43); nothing to do |

## Notes for whoever merges

- `claude/rxpos-parity-wip` adds `031-user-deleted.sql`, but `main` already has `031-kit-deleted.sql` (up to 036).
  Renumber it to the next free number when that branch is merged.
- This branch adds migration `038-team-chat-more.sql`, leaving 037 for batch 48 (`rxpos_record`, see HANDOFF.md). The
  schema script numbers steps by their order, so the two merge cleanly as long as nobody else takes 038.
- Batch 48 plans to keep every RxPOS record in `rxpos_record`. The chat tables (messages, chatMarks, chatPins,
  chatReads) are now applied to their own tables here, so batch 48 can leave them out or keep a copy as well.

## Team chat (done on this branch)

- `lib/data/team_chat.dart`: conversations "team" (General) and "dm:<id>:<id>" (ids sorted, `TeamChat.dmId`), replies
  (`replyTo` {id, fromName, text}), forwards, reactions and stars (`team_mark`, RxPOS chatMarks, id
  "<msg>:<user>"), pins (`team_pin`, chatPins, id "<conv>:<msg>"), read marks (`team_read`, chatReads, id
  "<conv>:<user>") and "delete for me" (`team_hidden`, never shared). RxPOS's limits: edit own for 24 hours, delete
  for everyone for 48.
- `lib/sync/rxpos_link.dart`: messages keep RxPOS's whole record (`team_message.rec`), so editing or deleting a message
  that has a photo or a call keeps them; deleting for everyone drops the photo and quote, as RxPOS does. Private chats
  come down only when one of the two signs in on this PC; client conversations (WhatsApp and SMS logs) stay in RxPOS.
- `lib/ui/sales/chat_page.dart`: the conversation list (General, then private chats with unread counts), search,
  starred, pinned bar, reply and edit bars (Esc cancels, Enter sends, Shift+Enter a new line), and RxPOS's message menu
  on right-click, long press or ⋮. Photos and voice notes from RxPOS show as a line; open them in the RxPOS apps.
- Tests: `test/team_chat_test.dart`. Not tried against the real RxPOS hub here: `test/rxpos_link_test.dart` needs an
  RxPOS checkout with its packages installed, which was not done here.
- Not done: sending photos and voice notes from RxPos Pro (RxPOS uploads them to /api/files), "typing…" and instant
  delivery over RxPOS's live socket (the link's regular sync carries them instead), voice calls.
