-- Stock sent between branches of the same pharmacy (W1-TR000001). This till holds one branch's stock, so the
-- branch table keeps only this till's branch; the pharmacy's other branches are listed in other_branch, filled by
-- the shared cloud. A transfer is sent from one till and received at another: the sender writes stock_transfer and
-- its transfer_out movements; the receiver writes one transfer_receipt and its transfer_in movements, once.

CREATE TABLE other_branch (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  till_code  TEXT NOT NULL DEFAULT '',
  active     INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
);

CREATE TABLE stock_transfer (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE,
  from_branch TEXT NOT NULL,
  from_name   TEXT NOT NULL,
  to_branch   TEXT NOT NULL,
  to_name     TEXT NOT NULL,
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_name   TEXT NOT NULL, -- the sender's name; the sender's user is not on the receiving till
  note        TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  CHECK (from_branch <> to_branch)
);
CREATE INDEX stock_transfer_to ON stock_transfer (to_branch, at);

-- One line per batch sent: the receiving till makes the same batch (number, expiry, cost) from it.
CREATE TABLE stock_transfer_line (
  id          TEXT PRIMARY KEY,
  transfer_id TEXT NOT NULL REFERENCES stock_transfer (id),
  line_no     INTEGER NOT NULL,
  product_id  TEXT NOT NULL,
  name        TEXT NOT NULL,
  unit        TEXT NOT NULL,
  batch_no    TEXT NOT NULL DEFAULT '',
  expiry      TEXT,
  cost        INTEGER NOT NULL CHECK (cost >= 0),
  qty         INTEGER NOT NULL CHECK (qty > 0)
);
CREATE INDEX stock_transfer_line_transfer ON stock_transfer_line (transfer_id, line_no);

CREATE TABLE transfer_receipt (
  id          TEXT PRIMARY KEY,
  transfer_id TEXT NOT NULL UNIQUE REFERENCES stock_transfer (id), -- received once
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_name   TEXT NOT NULL,
  short       INTEGER NOT NULL CHECK (short IN (0, 1)),
  note        TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);

CREATE TABLE transfer_receipt_line (
  id         TEXT PRIMARY KEY,
  receipt_id TEXT NOT NULL REFERENCES transfer_receipt (id),
  line_id    TEXT NOT NULL REFERENCES stock_transfer_line (id),
  qty        INTEGER NOT NULL CHECK (qty >= 0),
  batch_id   TEXT, -- the batch it went into on the receiving till; NULL when nothing arrived
  UNIQUE (receipt_id, line_id)
);

CREATE TRIGGER transfer_receipt_line_not_more BEFORE INSERT ON transfer_receipt_line
WHEN new.qty > (SELECT qty FROM stock_transfer_line WHERE id = new.line_id) BEGIN
  SELECT RAISE(ABORT, 'more arrived than was sent');
END;

CREATE TRIGGER stock_transfer_no_update BEFORE UPDATE ON stock_transfer BEGIN SELECT RAISE(ABORT, 'transfers are never changed'); END;
CREATE TRIGGER stock_transfer_no_delete BEFORE DELETE ON stock_transfer BEGIN SELECT RAISE(ABORT, 'transfers are never changed'); END;
CREATE TRIGGER stock_transfer_line_no_update BEFORE UPDATE ON stock_transfer_line BEGIN SELECT RAISE(ABORT, 'transfers are never changed'); END;
CREATE TRIGGER stock_transfer_line_no_delete BEFORE DELETE ON stock_transfer_line BEGIN SELECT RAISE(ABORT, 'transfers are never changed'); END;
CREATE TRIGGER transfer_receipt_no_update BEFORE UPDATE ON transfer_receipt BEGIN SELECT RAISE(ABORT, 'receipts are never changed'); END;
CREATE TRIGGER transfer_receipt_no_delete BEFORE DELETE ON transfer_receipt BEGIN SELECT RAISE(ABORT, 'receipts are never changed'); END;
CREATE TRIGGER transfer_receipt_line_no_update BEFORE UPDATE ON transfer_receipt_line BEGIN SELECT RAISE(ABORT, 'receipts are never changed'); END;
CREATE TRIGGER transfer_receipt_line_no_delete BEFORE DELETE ON transfer_receipt_line BEGIN SELECT RAISE(ABORT, 'receipts are never changed'); END;
