-- Team chat as in the RxPOS apps: private chats between two people (conv "dm:<id>:<id>", the ids sorted), replies,
-- forwards and edits on a message; reactions and stars (chatMarks), pinned messages (chatPins) and read ticks
-- (chatReads), all shared through the RxPOS link. rec keeps RxPOS's own record of a message (attachments, calls), so
-- what this app does not show goes back unchanged when a message is edited or deleted here.
ALTER TABLE team_message ADD COLUMN conv TEXT NOT NULL DEFAULT 'team';
ALTER TABLE team_message ADD COLUMN reply_to TEXT; -- JSON {id, fromName, text}
ALTER TABLE team_message ADD COLUMN forwarded INTEGER NOT NULL DEFAULT 0 CHECK (forwarded IN (0, 1));
ALTER TABLE team_message ADD COLUMN edited_at INTEGER;
ALTER TABLE team_message ADD COLUMN rec TEXT;
CREATE INDEX team_message_conv ON team_message (conv, at);

-- One person's reaction and star on one message (RxPOS chatMarks, id "<message id>:<user id>"). gone: taken off.
CREATE TABLE team_mark (
  id         TEXT PRIMARY KEY,
  msg_id     TEXT NOT NULL,
  user_id    TEXT NOT NULL,
  user_name  TEXT NOT NULL DEFAULT '',
  conv       TEXT NOT NULL DEFAULT 'team',
  emoji      TEXT NOT NULL DEFAULT '',
  star       INTEGER NOT NULL DEFAULT 0 CHECK (star IN (0, 1)),
  gone       INTEGER NOT NULL DEFAULT 0 CHECK (gone IN (0, 1)),
  updated_at INTEGER NOT NULL,
  sent_at    INTEGER
);
CREATE INDEX team_mark_msg ON team_mark (msg_id);
CREATE INDEX team_mark_waiting ON team_mark (updated_at) WHERE sent_at IS NULL;

-- A pinned message (RxPOS chatPins, id "<conv>:<message id>"). gone: unpinned.
CREATE TABLE team_pin (
  id         TEXT PRIMARY KEY,
  conv       TEXT NOT NULL,
  msg_id     TEXT NOT NULL,
  by_name    TEXT NOT NULL DEFAULT '',
  at         INTEGER NOT NULL,
  gone       INTEGER NOT NULL DEFAULT 0 CHECK (gone IN (0, 1)),
  updated_at INTEGER NOT NULL,
  sent_at    INTEGER
);
CREATE INDEX team_pin_waiting ON team_pin (updated_at) WHERE sent_at IS NULL;

-- How far one person has read a conversation (RxPOS chatReads, id "<conv>:<user id>"): the date of the last message seen.
CREATE TABLE team_read (
  id         TEXT PRIMARY KEY,
  conv       TEXT NOT NULL,
  user_id    TEXT NOT NULL,
  at         INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  sent_at    INTEGER
);
CREATE INDEX team_read_waiting ON team_read (updated_at) WHERE sent_at IS NULL;

-- "Delete for me": hidden for this person on this computer only; never shared.
CREATE TABLE team_hidden (
  msg_id  TEXT NOT NULL,
  user_id TEXT NOT NULL,
  at      INTEGER NOT NULL,
  PRIMARY KEY (msg_id, user_id)
);
