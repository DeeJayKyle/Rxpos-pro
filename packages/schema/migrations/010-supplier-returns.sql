-- Returns to supplier (W1-RT000001): stock sent back to the supplier it came from, settled by a credit note (we owe
-- them less) or by money back. Each line takes stock out of one batch with a movement of kind 'adjust' and
-- doc_type 'supplier_return'. Records are never changed.

CREATE TABLE supplier_return (
  id             TEXT PRIMARY KEY,
  number         TEXT NOT NULL UNIQUE,
  supplier_id    TEXT NOT NULL REFERENCES supplier (id),
  at             INTEGER NOT NULL,
  day            TEXT NOT NULL,
  user_id        TEXT NOT NULL REFERENCES app_user (id),
  settled        TEXT NOT NULL CHECK (settled IN ('credit', 'refund')),
  credit_note_no TEXT NOT NULL DEFAULT '',
  refund_method  TEXT NOT NULL DEFAULT '' CHECK ((settled = 'credit' AND refund_method = '')
                                               OR (settled = 'refund' AND refund_method IN ('cash', 'bank', 'mobile_money'))),
  shift_id       TEXT REFERENCES shift (id),
  total          INTEGER NOT NULL CHECK (total >= 0),
  note           TEXT NOT NULL DEFAULT ''
);
CREATE INDEX supplier_return_supplier ON supplier_return (supplier_id);

CREATE TABLE supplier_return_line (
  id          TEXT PRIMARY KEY,
  return_id   TEXT NOT NULL REFERENCES supplier_return (id),
  line_no     INTEGER NOT NULL,
  product_id  TEXT NOT NULL REFERENCES product (id),
  batch_id    TEXT NOT NULL REFERENCES batch (id),
  qty         INTEGER NOT NULL CHECK (qty > 0),
  unit_credit INTEGER NOT NULL CHECK (unit_credit >= 0),
  total       INTEGER NOT NULL CHECK (total = qty * unit_credit),
  reason      TEXT NOT NULL CHECK (reason IN ('Expired', 'Short expiry', 'Damaged', 'Wrong item delivered', 'Recall', 'Other')),
  UNIQUE (return_id, line_no)
);

CREATE TRIGGER supplier_return_no_update BEFORE UPDATE ON supplier_return BEGIN SELECT RAISE(ABORT, 'supplier returns are never changed'); END;
CREATE TRIGGER supplier_return_no_delete BEFORE DELETE ON supplier_return BEGIN SELECT RAISE(ABORT, 'supplier returns are never changed'); END;
CREATE TRIGGER supplier_return_line_no_update BEFORE UPDATE ON supplier_return_line BEGIN SELECT RAISE(ABORT, 'supplier returns are never changed'); END;
CREATE TRIGGER supplier_return_line_no_delete BEFORE DELETE ON supplier_return_line BEGIN SELECT RAISE(ABORT, 'supplier returns are never changed'); END;
CREATE TRIGGER supplier_return_closed_day BEFORE INSERT ON supplier_return
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER supplier_return_line_not_a_kit BEFORE INSERT ON supplier_return_line
WHEN (SELECT is_kit FROM product WHERE id = new.product_id) = 1
  OR (SELECT product_id FROM batch WHERE id = new.batch_id) <> new.product_id BEGIN
  SELECT RAISE(ABORT, 'the batch is not of that medicine');
END;

-- What is owed to a supplier now takes off credit notes from returns.
DROP TRIGGER supplier_payment_not_more_than_owed;
CREATE TRIGGER supplier_payment_not_more_than_owed BEFORE INSERT ON supplier_payment
WHEN new.amount > (
    (SELECT COALESCE(SUM(total - paid), 0) FROM purchase WHERE supplier_id = new.supplier_id)
  - (SELECT COALESCE(SUM(amount), 0) FROM supplier_payment WHERE supplier_id = new.supplier_id)
  - (SELECT COALESCE(SUM(total), 0) FROM supplier_return WHERE supplier_id = new.supplier_id AND settled = 'credit')) BEGIN
  SELECT RAISE(ABORT, 'more than is owed to the supplier');
END;
