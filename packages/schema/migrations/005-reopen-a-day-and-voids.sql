-- Reopening a closed day: only with a reason, recorded for good, and only by someone allowed to.
-- The reopen row keeps a copy of the close it undoes, so the day's earlier figures are never lost.
CREATE TABLE day_reopen (
  id        TEXT PRIMARY KEY,
  day       TEXT NOT NULL,
  at        INTEGER NOT NULL,
  user_id   TEXT NOT NULL REFERENCES app_user (id),
  reason    TEXT NOT NULL CHECK (length(trim(reason)) >= 3),
  closed_at INTEGER NOT NULL,
  closed_by TEXT NOT NULL,
  snapshot  TEXT NOT NULL
);
CREATE INDEX day_reopen_day ON day_reopen (day);
CREATE TRIGGER day_reopen_no_update BEFORE UPDATE ON day_reopen BEGIN SELECT RAISE(ABORT, 'a reopened day is never changed'); END;
CREATE TRIGGER day_reopen_no_delete BEFORE DELETE ON day_reopen BEGIN SELECT RAISE(ABORT, 'a reopened day is never changed'); END;
CREATE TRIGGER day_reopen_matches_close BEFORE INSERT ON day_reopen
WHEN NOT EXISTS (SELECT 1 FROM day_close WHERE day = new.day AND closed_at = new.closed_at AND user_id = new.closed_by
                 AND snapshot = new.snapshot) BEGIN
  SELECT RAISE(ABORT, 'only a closed day can be reopened, as it was closed');
END;

-- A closed day leaves the closed list only through a reopen row that copies it.
DROP TRIGGER day_close_no_delete;
CREATE TRIGGER day_close_no_delete BEFORE DELETE ON day_close
WHEN NOT EXISTS (SELECT 1 FROM day_reopen WHERE day = old.day AND closed_at = old.closed_at) BEGIN
  SELECT RAISE(ABORT, 'a closed day is only reopened with a reason');
END;
CREATE TRIGGER day_reopen_opens AFTER INSERT ON day_reopen BEGIN
  DELETE FROM day_close WHERE day = new.day AND closed_at = new.closed_at;
END;

-- A void is a whole sale taken back on its own day, before anything else came back. Its credit note does the stock
-- and money; the void row says why and who allowed it.
ALTER TABLE sale_void ADD COLUMN return_id TEXT REFERENCES sale_return (id);
ALTER TABLE sale_void ADD COLUMN approver_id TEXT REFERENCES app_user (id);
CREATE TRIGGER sale_void_no_update BEFORE UPDATE ON sale_void BEGIN SELECT RAISE(ABORT, 'a void is never changed'); END;
CREATE TRIGGER sale_void_no_delete BEFORE DELETE ON sale_void BEGIN SELECT RAISE(ABORT, 'a void is never changed'); END;
CREATE TRIGGER sale_void_same_day BEFORE INSERT ON sale_void
WHEN NOT EXISTS (SELECT 1 FROM sale WHERE id = new.sale_id AND day = new.day) BEGIN
  SELECT RAISE(ABORT, 'a sale can only be voided on the day it was made');
END;
CREATE TRIGGER sale_void_closed_day BEFORE INSERT ON sale_void
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;
