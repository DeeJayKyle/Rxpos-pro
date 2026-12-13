-- Problems this device met: errors the app caught, and reports a person sent by hand. Kept on this device only and
-- waiting to go to the pharmacy's own cloud once it is connected. Holds no customer, patient or sales data: emails,
-- phone numbers and long numbers are scrubbed out before a report is saved.
CREATE TABLE crash_report (
  id       TEXT PRIMARY KEY,
  kind     TEXT NOT NULL CHECK (kind IN ('error', 'flutter', 'sent_by_hand')),
  message  TEXT NOT NULL CHECK (length(message) <= 500),
  stack    TEXT NOT NULL DEFAULT '' CHECK (length(stack) <= 4000),
  page     TEXT NOT NULL DEFAULT '',
  build    TEXT NOT NULL DEFAULT '',
  platform TEXT NOT NULL DEFAULT '',
  note     TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 500),
  at       INTEGER NOT NULL,
  day      TEXT NOT NULL,
  sent_at  INTEGER
);
CREATE INDEX crash_report_at ON crash_report (at);
