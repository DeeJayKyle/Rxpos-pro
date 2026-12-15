# Parity work by the second session (parity-b)

A second session works beside the Claude Code session that runs the parity plan. To stay out of its way it takes
items from the far end of the plan, on its own branch `claude/rxpos-parity-b` (cut from `main`), and lists each item
here before starting it. Claude Code: skip anything marked "in progress (parity-b)" below.

## Items

| Item | State |
|---|---|
| Team chat messages as in RxPOS: private chats (dm:), reactions, reply, copy, forward, pin, star, edit within 24 h, delete for everyone within 48 h or for me, read ticks, search, starred, pinned bar, unread count on the menu; synced with RxPOS's messages, chatMarks, chatPins and chatReads | done on this branch (see below) |
| Photos, files and voice notes in team chat, as RxPOS's paperclip and mic buttons (package `record`) | done on this branch (Herbert said yes on 15 Dec) |
| Voice calls between staff (WebRTC, `flutter_webrtc`), as RxPOS's in-app calls | done on this branch (Herbert said yes to the package on 15 Dec) |
| Prescription check, controlled-drug register, manager approval for big stock losses, expired-stock reasons, VAT categories | already on `main` (batches 23, 29 and 43); nothing to do |

## Notes for whoever merges

- `claude/rxpos-parity-wip` adds `031-user-deleted.sql`, but `main` already has `031-kit-deleted.sql` (up to 036).
  Renumber it to the next free number when that branch is merged.
- This branch adds migration `039-team-chat-more.sql`, after main's 037 (batch 48) and 038 (batch 49). The schema
  script numbers steps by their order, so it merges cleanly as long as nobody else takes 039; if main takes 039 first,
  rename this file to the next free number and run tool/sync_schema.sh.
- Rebased on batch 49 (37ff638): the chat, call and file messages on this branch follow its rule that no screen names
  RxPOS ("the cloud", "the pharmacy account", "another till"), and test/batch49_test.dart passes.
- Batch 48 keeps every RxPOS record in `rxpos_record`, chat included. This branch also applies messages, chatMarks,
  chatPins and chatReads to the chat's own tables, which the chat page reads; the copy in `rxpos_record` does no harm.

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
  on right-click, long press or ⋮.
- Tests: `test/team_chat_test.dart`. Not tried against the real RxPOS hub here: `test/rxpos_link_test.dart` needs an
  RxPOS checkout with its packages installed, which was not done here.
- Not done: "typing…" and instant delivery over RxPOS's live socket (the link's regular sync carries messages instead).

## Photos, files and voice notes (done on this branch)

- `lib/sync/rxpos_files.dart` follows RxPOS's `src/attach.tsx`: files up to 15 MB go to `/api/files` in 600 KB
  pieces with the whole file's SHA-256 on the last, and the message carries `attachment` {path, name, type, size}
  (plus `voice: true` and `duration` for a voice note). The same file kinds as RxPOS: photos, PDFs, spreadsheets,
  documents, video and sound. Files go with the person's own sign-in pass, or the link's when they have none.
- Voice notes are recorded with the new package `record` as AAC in .m4a (audio/mp4), which the RxPOS apps play; up to
  3 minutes, then Listen, Discard or Send, as in RxPOS. Words typed go with the photo or note.
- Photos show in the bubble (fetched from the pharmacy's own RxPOS cloud only, kept for the run). A voice note or file
  opens in the program Windows uses for it (Play, Open), since RxPos Pro has no player of its own.
- Messages with a file cannot be edited, as in RxPOS. Tests: `test/chat_files_test.dart`.

## Voice calls (done on this branch)

- New package `flutter_webrtc` (pubspec.yaml). `flutter build windows` writes its lines into
  `windows/flutter/generated_*`, which stay out of commits as before.
- `lib/calls/calls.dart` follows RxPOS's `src/calls.tsx`: the same set-up messages through the RxPOS cloud's
  `/api/rtc` (ring, offer, answer, ice, hangup, decline, busy, reoffer, reanswer) and its network helpers from
  `/api/rtc/config`, so RxPos Pro and the RxPOS apps can call each other. The same times: ringback every 3 s, no answer
  after 45 s, an incoming ring for 46 s, rings older than 40 s ignored, 25 s to connect after answering, a new route
  after 3 s of lost signal and the end 12 s later. The same words on the screen and the same reasons when a call fails
  (no relay on the cloud means phones on mobile data cannot connect). A second caller hears "On another call".
- The caller writes the call line in the private chat (`call-<id>`, `{status, secs}`), which goes to RxPOS like any
  message.
- The cloud knows who is calling from the person's own sign-in pass, so calls work for people who signed in on this
  PC with their RxPOS password since the app opened (`callPassesProvider`, kept in memory only, never on disk). A PIN
  sign-in alone gives no pass; the call button then says to sign in with the password.
- The till looks for calls every 1.5 s, and every 0.6 s during a call (RxPOS does the same when its live socket is
  down). The call button is in the header of each private chat; the call screen (`lib/ui/call_screen.dart`) covers the
  app with Answer and Decline, then Mute and Hang up.
- `lib/calls/voice_link.dart` holds the WebRTC part behind `VoiceLink`, so `test/calls_test.dart` runs two
  computers through a fake RxPOS call line. Not tried with a real microphone or against the real RxPOS cloud here:
  try it on a trial pharmacy between two PCs, or a PC and the RxPOS phone app.
- Not done: ringing a closed RxPOS phone by push works from RxPOS's side already (the cloud pushes on every ring);
  RxPos Pro itself only rings while it is open. WhatsApp and phone-call buttons on a failed call (RxPOS shows them)
  wait for staff phone numbers on this side.
