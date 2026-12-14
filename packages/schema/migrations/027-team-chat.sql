-- Team chat shared with the RxPOS apps (their "General" conversation), through the RxPOS link. A message is changed
-- only to edit or delete it (for everyone); sent_at is set when the RxPOS cloud has it.
CREATE TABLE team_message (
  id         TEXT PRIMARY KEY,
  at         INTEGER NOT NULL,
  from_id    TEXT NOT NULL,
  from_name  TEXT NOT NULL,
  text       TEXT NOT NULL DEFAULT '' CHECK (length(text) <= 4000),
  deleted    INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  updated_at INTEGER NOT NULL,
  sent_at    INTEGER -- NULL: waiting to go to RxPOS (messages from RxPOS come with it set)
);
CREATE INDEX team_message_at ON team_message (at);
CREATE INDEX team_message_waiting ON team_message (updated_at) WHERE sent_at IS NULL;
