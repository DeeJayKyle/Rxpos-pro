-- Corrections to a past delivery (W1-DC000001). A delivery is never changed: each correction is its own record,
-- with one line for every delivery line it changes, adds or takes off, and stock movements under doc_type
-- 'purchase_correction'. What is owed to the supplier takes in each correction's change to the total.

CREATE TABLE purchase_correction (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  purchase_id  TEXT NOT NULL REFERENCES purchase (id),
  supplier_id  TEXT NOT NULL REFERENCES supplier (id),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  reason       TEXT NOT NULL CHECK (length(trim(reason)) BETWEEN 3 AND 200),
  total_change INTEGER NOT NULL -- the new delivery total minus the one before this correction
);
CREATE INDEX purchase_correction_purchase ON purchase_correction (purchase_id, at);
CREATE INDEX purchase_correction_supplier ON purchase_correction (supplier_id);

-- The line as it stands after the correction. line_key is the delivery line's id, or this row's id for a line the
-- correction added, so later corrections of an added line carry the same key. qty 0 means the line was taken off.
CREATE TABLE purchase_correction_line (
  id            TEXT PRIMARY KEY,
  correction_id TEXT NOT NULL REFERENCES purchase_correction (id),
  line_key      TEXT NOT NULL,
  what          TEXT NOT NULL CHECK (what IN ('changed', 'added', 'removed')),
  product_id    TEXT NOT NULL REFERENCES product (id),
  batch_id      TEXT REFERENCES batch (id), -- NULL when removed
  packs         INTEGER NOT NULL CHECK (packs >= 0),
  pack_size     INTEGER NOT NULL CHECK (pack_size >= 1),
  qty           INTEGER NOT NULL CHECK (qty = packs * pack_size),
  total         INTEGER NOT NULL CHECK (total >= 0),
  unit_cost     INTEGER NOT NULL CHECK (unit_cost >= 0),
  CHECK ((what = 'removed') = (qty = 0)),
  CHECK (what = 'removed' OR batch_id IS NOT NULL)
);
CREATE INDEX purchase_correction_line_key ON purchase_correction_line (line_key);

CREATE TRIGGER purchase_correction_no_update BEFORE UPDATE ON purchase_correction BEGIN SELECT RAISE(ABORT, 'corrections are never changed'); END;
CREATE TRIGGER purchase_correction_no_delete BEFORE DELETE ON purchase_correction BEGIN SELECT RAISE(ABORT, 'corrections are never changed'); END;
CREATE TRIGGER purchase_correction_line_no_update BEFORE UPDATE ON purchase_correction_line BEGIN SELECT RAISE(ABORT, 'corrections are never changed'); END;
CREATE TRIGGER purchase_correction_line_no_delete BEFORE DELETE ON purchase_correction_line BEGIN SELECT RAISE(ABORT, 'corrections are never changed'); END;
CREATE TRIGGER purchase_correction_closed_day BEFORE INSERT ON purchase_correction
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;

DROP TRIGGER supplier_payment_not_more_than_owed;
CREATE TRIGGER supplier_payment_not_more_than_owed BEFORE INSERT ON supplier_payment
WHEN new.amount > (
    (SELECT COALESCE(SUM(total - paid), 0) FROM purchase WHERE supplier_id = new.supplier_id)
  + (SELECT COALESCE(SUM(total_change), 0) FROM purchase_correction WHERE supplier_id = new.supplier_id)
  - (SELECT COALESCE(SUM(amount), 0) FROM supplier_payment WHERE supplier_id = new.supplier_id)
  - (SELECT COALESCE(SUM(total), 0) FROM supplier_return WHERE supplier_id = new.supplier_id AND settled = 'credit')) BEGIN
  SELECT RAISE(ABORT, 'more than is owed to the supplier');
END;
