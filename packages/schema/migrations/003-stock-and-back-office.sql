-- Step 3: deliveries, suppliers and what is owed to them, stock adjustments and counts, expenses, customer credit
-- and prescriptions. Every document here is saved once and never changed; a mistake is put right with a new document.

ALTER TABLE product ADD COLUMN cost INTEGER NOT NULL DEFAULT 0 CHECK (cost >= 0); -- last cost of one unit
ALTER TABLE product ADD COLUMN shelf TEXT NOT NULL DEFAULT '';
ALTER TABLE product ADD COLUMN rx_only INTEGER NOT NULL DEFAULT 0;    -- sold only against a prescription
ALTER TABLE product ADD COLUMN controlled INTEGER NOT NULL DEFAULT 0; -- on the controlled-drug register
ALTER TABLE product ADD COLUMN category TEXT NOT NULL DEFAULT '';

ALTER TABLE customer ADD COLUMN credit_limit INTEGER NOT NULL DEFAULT 0 CHECK (credit_limit >= 0); -- 0: no limit set
ALTER TABLE customer ADD COLUMN note TEXT NOT NULL DEFAULT '';
ALTER TABLE customer ADD COLUMN active INTEGER NOT NULL DEFAULT 1;

CREATE TABLE supplier (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  phone      TEXT NOT NULL DEFAULT '',
  email      TEXT NOT NULL DEFAULT '',
  address    TEXT NOT NULL DEFAULT '',
  active     INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
);
CREATE UNIQUE INDEX supplier_name ON supplier (name COLLATE NOCASE);

-- A delivery received from a supplier (goods received note, W1-GRN000001).
CREATE TABLE purchase (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  supplier_id  TEXT NOT NULL REFERENCES supplier (id),
  invoice_no   TEXT NOT NULL DEFAULT '',
  invoice_date TEXT NOT NULL, -- YYYY-MM-DD, never in the future
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  total        INTEGER NOT NULL CHECK (total >= 0),
  paid         INTEGER NOT NULL CHECK (paid >= 0 AND paid <= total), -- paid on the day; the rest is owed
  paid_with    TEXT NOT NULL DEFAULT '' CHECK (paid_with IN ('', 'cash', 'bank', 'mobile_money')),
  shift_id     TEXT REFERENCES shift (id),
  note         TEXT NOT NULL DEFAULT ''
);
CREATE INDEX purchase_supplier ON purchase (supplier_id);
CREATE TABLE purchase_line (
  id          TEXT PRIMARY KEY,
  purchase_id TEXT NOT NULL REFERENCES purchase (id),
  line_no     INTEGER NOT NULL,
  product_id  TEXT NOT NULL REFERENCES product (id),
  batch_id    TEXT NOT NULL REFERENCES batch (id),
  packs       INTEGER NOT NULL CHECK (packs > 0),
  pack_size   INTEGER NOT NULL CHECK (pack_size >= 1),
  qty         INTEGER NOT NULL CHECK (qty = packs * pack_size), -- units added to stock
  total       INTEGER NOT NULL CHECK (total >= 0),                -- what the line cost, as on the invoice
  unit_cost   INTEGER NOT NULL CHECK (unit_cost >= 0),            -- total / qty, rounded
  new_price   INTEGER CHECK (new_price >= 0),                     -- the retail price set with this delivery
  UNIQUE (purchase_id, line_no)
);

-- Money paid to a supplier against what is owed (W1-SP000001).
CREATE TABLE supplier_payment (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE,
  supplier_id TEXT NOT NULL REFERENCES supplier (id),
  amount      INTEGER NOT NULL CHECK (amount > 0),
  method      TEXT NOT NULL CHECK (method IN ('cash', 'bank', 'mobile_money')),
  reference   TEXT NOT NULL DEFAULT '',
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  shift_id    TEXT REFERENCES shift (id),
  note        TEXT NOT NULL DEFAULT ''
);

-- Stock taken off or put back by hand: damaged, expired, found, a correction (W1-ADJ000001).
CREATE TABLE stock_adjust (
  id      TEXT PRIMARY KEY,
  number  TEXT NOT NULL UNIQUE,
  at      INTEGER NOT NULL,
  day     TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES app_user (id),
  reason  TEXT NOT NULL,
  note    TEXT NOT NULL DEFAULT ''
);

-- A stock count. Each batch keeps the system figure at the moment it was counted, so selling can go on:
-- only the difference between the count and that figure is posted.
CREATE TABLE stock_count (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE, -- W1-SC000001
  name       TEXT NOT NULL,
  blind      INTEGER NOT NULL DEFAULT 1,
  status     TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'posted', 'cancelled')),
  started_at INTEGER NOT NULL,
  started_by TEXT NOT NULL REFERENCES app_user (id),
  ended_at   INTEGER,
  ended_by   TEXT REFERENCES app_user (id),
  summary    TEXT NOT NULL DEFAULT '{}'
);
CREATE TABLE stock_count_line (
  count_id   TEXT NOT NULL REFERENCES stock_count (id),
  batch_id   TEXT NOT NULL REFERENCES batch (id),
  product_id TEXT NOT NULL REFERENCES product (id),
  system_qty INTEGER NOT NULL, -- the batch's figure when it was counted
  counted    INTEGER NOT NULL CHECK (counted >= 0),
  at         INTEGER NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  PRIMARY KEY (count_id, batch_id)
);
CREATE TRIGGER stock_count_status BEFORE UPDATE ON stock_count
WHEN old.status <> 'open' OR new.status = 'open' OR new.id <> old.id OR new.number <> old.number OR new.started_at <> old.started_at
  OR new.started_by <> old.started_by OR new.blind <> old.blind OR new.ended_at IS NULL OR new.ended_by IS NULL BEGIN
  SELECT RAISE(ABORT, 'a count only moves from open to posted or cancelled');
END;
CREATE TRIGGER stock_count_no_delete BEFORE DELETE ON stock_count BEGIN SELECT RAISE(ABORT, 'counts are never deleted'); END;
CREATE TRIGGER stock_count_line_open_insert BEFORE INSERT ON stock_count_line
WHEN NOT EXISTS (SELECT 1 FROM stock_count WHERE id = new.count_id AND status = 'open') BEGIN
  SELECT RAISE(ABORT, 'the count is finished');
END;
CREATE TRIGGER stock_count_line_open_update BEFORE UPDATE ON stock_count_line
WHEN NOT EXISTS (SELECT 1 FROM stock_count WHERE id = old.count_id AND status = 'open') BEGIN
  SELECT RAISE(ABORT, 'the count is finished');
END;
CREATE TRIGGER stock_count_line_open_delete BEFORE DELETE ON stock_count_line
WHEN NOT EXISTS (SELECT 1 FROM stock_count WHERE id = old.count_id AND status = 'open') BEGIN
  SELECT RAISE(ABORT, 'the count is finished');
END;

-- Money spent: rent, power, transport, wages (W1-EX000001). Cash from the drawer is also a cash movement of its shift.
CREATE TABLE expense (
  id        TEXT PRIMARY KEY,
  number    TEXT NOT NULL UNIQUE,
  category  TEXT NOT NULL,
  payee     TEXT NOT NULL DEFAULT '',
  amount    INTEGER NOT NULL CHECK (amount > 0),
  method    TEXT NOT NULL CHECK (method IN ('cash', 'bank', 'mobile_money')),
  reference TEXT NOT NULL DEFAULT '',
  at        INTEGER NOT NULL,
  day       TEXT NOT NULL,
  user_id   TEXT NOT NULL REFERENCES app_user (id),
  shift_id  TEXT REFERENCES shift (id),
  note      TEXT NOT NULL DEFAULT ''
);
CREATE INDEX expense_day ON expense (day);

-- A customer paying off what they owe (W1-CP000001).
CREATE TABLE customer_payment (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE,
  customer_id TEXT NOT NULL REFERENCES customer (id),
  amount      INTEGER NOT NULL CHECK (amount > 0),
  method      TEXT NOT NULL CHECK (method IN ('cash', 'mobile_money', 'card', 'bank')),
  reference   TEXT NOT NULL DEFAULT '',
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  shift_id    TEXT REFERENCES shift (id),
  note        TEXT NOT NULL DEFAULT ''
);
CREATE INDEX customer_payment_customer ON customer_payment (customer_id);
CREATE INDEX sale_customer ON sale (customer_id);

-- The prescription a sale was made against.
CREATE TABLE prescription (
  id             TEXT PRIMARY KEY,
  sale_id        TEXT NOT NULL UNIQUE REFERENCES sale (id),
  patient        TEXT NOT NULL,
  prescriber     TEXT NOT NULL,
  prescriber_reg TEXT NOT NULL DEFAULT '', -- the prescriber's council number
  facility       TEXT NOT NULL DEFAULT '',
  issued_on      TEXT NOT NULL,            -- YYYY-MM-DD
  note           TEXT NOT NULL DEFAULT '',
  at             INTEGER NOT NULL,
  user_id        TEXT NOT NULL REFERENCES app_user (id)
);

-- Saved once, never changed.
CREATE TRIGGER purchase_no_update BEFORE UPDATE ON purchase BEGIN SELECT RAISE(ABORT, 'deliveries are never changed'); END;
CREATE TRIGGER purchase_no_delete BEFORE DELETE ON purchase BEGIN SELECT RAISE(ABORT, 'deliveries are never changed'); END;
CREATE TRIGGER purchase_line_no_update BEFORE UPDATE ON purchase_line BEGIN SELECT RAISE(ABORT, 'deliveries are never changed'); END;
CREATE TRIGGER purchase_line_no_delete BEFORE DELETE ON purchase_line BEGIN SELECT RAISE(ABORT, 'deliveries are never changed'); END;
CREATE TRIGGER supplier_payment_no_update BEFORE UPDATE ON supplier_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER supplier_payment_no_delete BEFORE DELETE ON supplier_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER stock_adjust_no_update BEFORE UPDATE ON stock_adjust BEGIN SELECT RAISE(ABORT, 'adjustments are never changed'); END;
CREATE TRIGGER stock_adjust_no_delete BEFORE DELETE ON stock_adjust BEGIN SELECT RAISE(ABORT, 'adjustments are never changed'); END;
CREATE TRIGGER expense_no_update BEFORE UPDATE ON expense BEGIN SELECT RAISE(ABORT, 'expenses are never changed'); END;
CREATE TRIGGER expense_no_delete BEFORE DELETE ON expense BEGIN SELECT RAISE(ABORT, 'expenses are never changed'); END;
CREATE TRIGGER customer_payment_no_update BEFORE UPDATE ON customer_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER customer_payment_no_delete BEFORE DELETE ON customer_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER prescription_no_update BEFORE UPDATE ON prescription BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER prescription_no_delete BEFORE DELETE ON prescription BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;

-- Nothing lands on a closed day, or in a closed shift.
CREATE TRIGGER purchase_closed_day BEFORE INSERT ON purchase
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER supplier_payment_closed_day BEFORE INSERT ON supplier_payment
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER stock_adjust_closed_day BEFORE INSERT ON stock_adjust
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;
CREATE TRIGGER expense_closed_day BEFORE INSERT ON expense
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER customer_payment_closed_day BEFORE INSERT ON customer_payment
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;

-- No customer pays back more than they owe; no supplier is paid more than is owed to them.
CREATE TRIGGER customer_payment_not_more_than_owed BEFORE INSERT ON customer_payment
WHEN new.amount > (
    (SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale s ON s.id = p.sale_id
      WHERE s.customer_id = new.customer_id AND p.method = 'credit')
  - (SELECT COALESCE(SUM(rp.amount), 0) FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id
      JOIN sale s ON s.id = r.sale_id WHERE s.customer_id = new.customer_id AND rp.method = 'credit')
  - (SELECT COALESCE(SUM(amount), 0) FROM customer_payment WHERE customer_id = new.customer_id)) BEGIN
  SELECT RAISE(ABORT, 'more than the customer owes');
END;
CREATE TRIGGER supplier_payment_not_more_than_owed BEFORE INSERT ON supplier_payment
WHEN new.amount > (
    (SELECT COALESCE(SUM(total - paid), 0) FROM purchase WHERE supplier_id = new.supplier_id)
  - (SELECT COALESCE(SUM(amount), 0) FROM supplier_payment WHERE supplier_id = new.supplier_id)) BEGIN
  SELECT RAISE(ABORT, 'more than is owed to the supplier');
END;
