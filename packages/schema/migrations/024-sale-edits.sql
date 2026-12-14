-- A past sale is corrected without changing it: the whole sale comes back on a credit note and the corrected sale is
-- saved as a new one. This row links the three, with who did it and why.
CREATE TABLE sale_edit (
  id          TEXT PRIMARY KEY,
  old_sale_id TEXT NOT NULL UNIQUE REFERENCES sale (id),
  return_id   TEXT NOT NULL REFERENCES sale_return (id),
  new_sale_id TEXT NOT NULL UNIQUE REFERENCES sale (id),
  at          INTEGER NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  reason      TEXT NOT NULL CHECK (length(reason) BETWEEN 3 AND 200)
);
CREATE TRIGGER sale_edit_no_update BEFORE UPDATE ON sale_edit BEGIN SELECT RAISE(ABORT, 'a correction is never changed'); END;
CREATE TRIGGER sale_edit_no_delete BEFORE DELETE ON sale_edit BEGIN SELECT RAISE(ABORT, 'a correction is never changed'); END;
