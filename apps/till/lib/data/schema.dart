// Generated from packages/schema/migrations by tool/sync_schema.sh. Do not edit: add or change a .sql step and run
// the script. test/schema_test.dart checks the two match.

/// The steps that build the database, in order. A new install runs them all; an older one runs the ones it lacks.
const migrations = <String>[
  // 001-foundation.sql
  r'''
-- RxPos Pro data model, step 1 of the numbered steps in this folder. The one source for every app (see docs/data-model.md).
-- Money: whole Uganda shillings. Quantities: units sold. Times: ms since 1970 UTC. Ids: UUIDv7 text.

CREATE TABLE meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE setting (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL, -- JSON
  updated_at INTEGER NOT NULL
);

CREATE TABLE branch (
  id        TEXT PRIMARY KEY,
  name      TEXT NOT NULL,
  pharmacy  TEXT NOT NULL,
  till_code TEXT NOT NULL -- prefix of this till's document numbers, e.g. W1
);

CREATE TABLE app_user (
  id               TEXT PRIMARY KEY,
  name             TEXT NOT NULL,
  role             TEXT NOT NULL CHECK (role IN ('owner', 'admin', 'pharmacist', 'cashier')),
  max_discount_pct INTEGER NOT NULL DEFAULT 0 CHECK (max_discount_pct BETWEEN 0 AND 100),
  active           INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE product (
  id              TEXT PRIMARY KEY,
  name            TEXT NOT NULL,
  generic         TEXT NOT NULL DEFAULT '',
  form            TEXT NOT NULL DEFAULT '',  -- Capsules, Suspension, Tablets
  pack            TEXT NOT NULL DEFAULT '',  -- strip of 10, 100 ml bottle
  unit            TEXT NOT NULL DEFAULT 'pc', -- what one sold unit is called: strip, bottle, sachet
  barcode         TEXT,
  retail_price    INTEGER NOT NULL CHECK (retail_price >= 0),
  wholesale_price INTEGER CHECK (wholesale_price >= 0),
  vat_rate_bp     INTEGER NOT NULL DEFAULT 0 CHECK (vat_rate_bp BETWEEN 0 AND 10000),
  reorder_level   INTEGER NOT NULL DEFAULT 0,
  favourite_rank  INTEGER, -- shown on the till when set, lowest first
  active          INTEGER NOT NULL DEFAULT 1,
  updated_at      INTEGER NOT NULL
);
CREATE UNIQUE INDEX product_barcode ON product (barcode) WHERE barcode IS NOT NULL;

CREATE VIRTUAL TABLE product_fts USING fts5 (
  name, generic, barcode,
  content = 'product', content_rowid = 'rowid',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3'
);
CREATE TRIGGER product_fts_insert AFTER INSERT ON product BEGIN
  INSERT INTO product_fts (rowid, name, generic, barcode) VALUES (new.rowid, new.name, new.generic, new.barcode);
END;
CREATE TRIGGER product_fts_delete AFTER DELETE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode);
END;
CREATE TRIGGER product_fts_update AFTER UPDATE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode);
  INSERT INTO product_fts (rowid, name, generic, barcode) VALUES (new.rowid, new.name, new.generic, new.barcode);
END;

CREATE TABLE batch (
  id         TEXT PRIMARY KEY,
  product_id TEXT NOT NULL REFERENCES product (id),
  batch_no   TEXT NOT NULL DEFAULT '',
  expiry     TEXT, -- YYYY-MM-DD, NULL when it does not expire
  cost       INTEGER NOT NULL DEFAULT 0 CHECK (cost >= 0),
  qty        INTEGER NOT NULL DEFAULT 0, -- running quantity, kept only by the stock_movement trigger
  created_at INTEGER NOT NULL
);
CREATE INDEX batch_product ON batch (product_id, expiry);

CREATE TABLE day_close (
  day       TEXT PRIMARY KEY, -- YYYY-MM-DD local
  closed_at INTEGER NOT NULL,
  user_id   TEXT NOT NULL REFERENCES app_user (id)
);

CREATE TABLE stock_movement (
  id          TEXT PRIMARY KEY,
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  batch_id    TEXT NOT NULL REFERENCES batch (id),
  product_id  TEXT NOT NULL REFERENCES product (id),
  qty         INTEGER NOT NULL CHECK (qty <> 0), -- positive in, negative out
  kind        TEXT NOT NULL CHECK (kind IN ('receive', 'sale', 'sale_return', 'adjust', 'count',
                                            'transfer_out', 'transfer_in', 'expire', 'reverse')),
  doc_type    TEXT NOT NULL,
  doc_id      TEXT NOT NULL,
  line_id     TEXT,
  reverses_id TEXT UNIQUE REFERENCES stock_movement (id), -- each movement is reversed at most once
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  note        TEXT NOT NULL DEFAULT ''
);
CREATE INDEX stock_movement_batch ON stock_movement (batch_id);
CREATE INDEX stock_movement_doc ON stock_movement (doc_type, doc_id);

CREATE TRIGGER stock_movement_closed_day BEFORE INSERT ON stock_movement
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;
CREATE TRIGGER stock_movement_reverse_matches BEFORE INSERT ON stock_movement
WHEN new.reverses_id IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM stock_movement m
  WHERE m.id = new.reverses_id AND m.batch_id = new.batch_id AND m.qty = -new.qty) BEGIN
  SELECT RAISE(ABORT, 'a reversal must undo exactly one movement');
END;
CREATE TRIGGER stock_movement_running_qty AFTER INSERT ON stock_movement BEGIN
  UPDATE batch SET qty = qty + new.qty WHERE id = new.batch_id;
END;
CREATE TRIGGER stock_movement_no_update BEFORE UPDATE ON stock_movement BEGIN
  SELECT RAISE(ABORT, 'stock movements are append-only');
END;
CREATE TRIGGER stock_movement_no_delete BEFORE DELETE ON stock_movement BEGIN
  SELECT RAISE(ABORT, 'stock movements are append-only');
END;

CREATE TABLE customer (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  phone      TEXT NOT NULL DEFAULT '',
  updated_at INTEGER NOT NULL
);

CREATE TABLE doc_counter (
  doc_type  TEXT NOT NULL,
  till_code TEXT NOT NULL,
  next      INTEGER NOT NULL CHECK (next >= 1),
  PRIMARY KEY (doc_type, till_code)
);

CREATE TABLE sale (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE,
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  branch_id   TEXT NOT NULL REFERENCES branch (id),
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  customer_id TEXT REFERENCES customer (id), -- NULL: walk-in
  price_list  TEXT NOT NULL CHECK (price_list IN ('retail', 'wholesale')),
  subtotal    INTEGER NOT NULL CHECK (subtotal >= 0),
  discount    INTEGER NOT NULL CHECK (discount >= 0 AND discount <= subtotal),
  vat         INTEGER NOT NULL CHECK (vat >= 0),
  total       INTEGER NOT NULL CHECK (total = subtotal - discount)
);
CREATE INDEX sale_day ON sale (day);

CREATE TABLE sale_line (
  id          TEXT PRIMARY KEY,
  sale_id     TEXT NOT NULL REFERENCES sale (id),
  line_no     INTEGER NOT NULL,
  product_id  TEXT NOT NULL REFERENCES product (id),
  name        TEXT NOT NULL,
  unit        TEXT NOT NULL,
  qty         INTEGER NOT NULL CHECK (qty > 0),
  unit_price  INTEGER NOT NULL CHECK (unit_price >= 0),
  discount    INTEGER NOT NULL CHECK (discount >= 0 AND discount <= qty * unit_price),
  vat_rate_bp INTEGER NOT NULL,
  vat         INTEGER NOT NULL CHECK (vat >= 0),
  total       INTEGER NOT NULL CHECK (total = qty * unit_price - discount),
  UNIQUE (sale_id, line_no)
);

CREATE TABLE payment (
  id        TEXT PRIMARY KEY,
  sale_id   TEXT NOT NULL REFERENCES sale (id),
  method    TEXT NOT NULL CHECK (method IN ('cash', 'mobile_money', 'card', 'credit')),
  amount    INTEGER NOT NULL CHECK (amount > 0),
  tendered  INTEGER NOT NULL CHECK (tendered >= amount), -- cash handed over; equals amount for other methods
  reference TEXT NOT NULL DEFAULT ''
);
CREATE INDEX payment_sale ON payment (sale_id);

CREATE TABLE sale_void (
  id      TEXT PRIMARY KEY,
  sale_id TEXT NOT NULL UNIQUE REFERENCES sale (id),
  at      INTEGER NOT NULL,
  day     TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES app_user (id),
  reason  TEXT NOT NULL
);

-- Saved documents are never changed: a void is its own record with reversing movements.
CREATE TRIGGER sale_no_update BEFORE UPDATE ON sale BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER sale_no_delete BEFORE DELETE ON sale BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER sale_line_no_update BEFORE UPDATE ON sale_line BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER sale_line_no_delete BEFORE DELETE ON sale_line BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER payment_no_update BEFORE UPDATE ON payment BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER payment_no_delete BEFORE DELETE ON payment BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;

CREATE TABLE held_sale (
  id         TEXT PRIMARY KEY,
  at         INTEGER NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  label      TEXT NOT NULL,
  cart       TEXT NOT NULL -- JSON: the cart as it was; touches no stock or money until paid
);

CREATE TABLE change_record (
  seq       INTEGER PRIMARY KEY AUTOINCREMENT, -- the order records leave this till
  id        TEXT NOT NULL UNIQUE,
  at        INTEGER NOT NULL,
  entity    TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  payload   TEXT NOT NULL, -- JSON, see change-record.schema.json
  sent_at   INTEGER        -- set when the cloud confirms
);
''',
  // 002-people-returns-quotes-shifts.sql
  r'''
-- Step 2: PIN sign-in and the audit log; returns and refunds; quotations; shifts, cash in and out.

-- People: a PIN for every user (stored only as a salted PBKDF2-SHA256 hash), and a lock after repeated wrong PINs.
ALTER TABLE app_user ADD COLUMN pin_hash TEXT;
ALTER TABLE app_user ADD COLUMN pin_salt TEXT;
ALTER TABLE app_user ADD COLUMN pin_failures INTEGER NOT NULL DEFAULT 0;
ALTER TABLE app_user ADD COLUMN locked_until INTEGER; -- ms; sign-in refused until then
ALTER TABLE app_user ADD COLUMN phone TEXT NOT NULL DEFAULT '';
ALTER TABLE app_user ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;

-- Who did what. Append-only, like the stock ledger.
CREATE TABLE audit_log (
  id        TEXT PRIMARY KEY,
  at        INTEGER NOT NULL,
  day       TEXT NOT NULL,
  user_id   TEXT REFERENCES app_user (id),
  action    TEXT NOT NULL, -- sign_in, pin_wrong, refund, quote, setting, user, shift_close, day_close ...
  entity    TEXT NOT NULL DEFAULT '',
  entity_id TEXT NOT NULL DEFAULT '',
  summary   TEXT NOT NULL, -- one plain sentence, shown on the Audit log page
  detail    TEXT NOT NULL DEFAULT '{}' -- JSON
);
CREATE INDEX audit_log_at ON audit_log (at);
CREATE TRIGGER audit_log_no_update BEFORE UPDATE ON audit_log BEGIN SELECT RAISE(ABORT, 'the audit log is append-only'); END;
CREATE TRIGGER audit_log_no_delete BEFORE DELETE ON audit_log BEGIN SELECT RAISE(ABORT, 'the audit log is append-only'); END;

-- Shifts: one open shift per till at a time. Closing records the count once and can't be redone.
CREATE TABLE shift (
  id            TEXT PRIMARY KEY,
  till_code     TEXT NOT NULL,
  user_id       TEXT NOT NULL REFERENCES app_user (id),
  opened_at     INTEGER NOT NULL,
  day           TEXT NOT NULL,
  opening_float INTEGER NOT NULL CHECK (opening_float >= 0),
  closed_at     INTEGER,
  closed_by     TEXT REFERENCES app_user (id),
  expected_cash INTEGER,
  counted_cash  INTEGER CHECK (counted_cash >= 0),
  note          TEXT NOT NULL DEFAULT ''
);
CREATE UNIQUE INDEX shift_one_open ON shift (till_code) WHERE closed_at IS NULL;
CREATE TRIGGER shift_close_once BEFORE UPDATE ON shift WHEN old.closed_at IS NOT NULL BEGIN
  SELECT RAISE(ABORT, 'a closed shift is never changed');
END;
CREATE TRIGGER shift_only_close BEFORE UPDATE ON shift
WHEN new.id <> old.id OR new.till_code <> old.till_code OR new.user_id <> old.user_id OR new.opened_at <> old.opened_at
  OR new.opening_float <> old.opening_float OR new.closed_at IS NULL OR new.counted_cash IS NULL OR new.expected_cash IS NULL BEGIN
  SELECT RAISE(ABORT, 'a shift can only be closed, with its count');
END;
CREATE TRIGGER shift_no_delete BEFORE DELETE ON shift BEGIN SELECT RAISE(ABORT, 'shifts are never deleted'); END;

ALTER TABLE sale ADD COLUMN shift_id TEXT REFERENCES shift (id);

-- Cash put into or taken out of the drawer during a shift, other than sales and refunds.
CREATE TABLE cash_movement (
  id       TEXT PRIMARY KEY,
  shift_id TEXT NOT NULL REFERENCES shift (id),
  at       INTEGER NOT NULL,
  day      TEXT NOT NULL,
  user_id  TEXT NOT NULL REFERENCES app_user (id),
  kind     TEXT NOT NULL CHECK (kind IN ('paid_in', 'paid_out')),
  amount   INTEGER NOT NULL CHECK (amount > 0),
  reason   TEXT NOT NULL
);
CREATE TRIGGER cash_movement_open_shift BEFORE INSERT ON cash_movement
WHEN EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the shift is closed');
END;
CREATE TRIGGER cash_movement_no_update BEFORE UPDATE ON cash_movement BEGIN SELECT RAISE(ABORT, 'cash movements are never changed'); END;
CREATE TRIGGER cash_movement_no_delete BEFORE DELETE ON cash_movement BEGIN SELECT RAISE(ABORT, 'cash movements are never changed'); END;

-- Returns: each return is its own credit note. The sale is never changed, so closed days stay closed.
CREATE TABLE sale_return (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE, -- W1-CN000001
  sale_id     TEXT NOT NULL REFERENCES sale (id),
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  shift_id    TEXT REFERENCES shift (id),
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  approver_id TEXT REFERENCES app_user (id), -- the manager who approved a large refund
  reason      TEXT NOT NULL,
  note        TEXT NOT NULL DEFAULT '',
  amount      INTEGER NOT NULL CHECK (amount >= 0), -- the value returned, money back and credit cancelled together
  vat         INTEGER NOT NULL CHECK (vat >= 0)
);
CREATE INDEX sale_return_sale ON sale_return (sale_id);

CREATE TABLE return_line (
  id           TEXT PRIMARY KEY,
  return_id    TEXT NOT NULL REFERENCES sale_return (id),
  sale_line_id TEXT NOT NULL REFERENCES sale_line (id),
  qty          INTEGER NOT NULL CHECK (qty > 0),
  amount       INTEGER NOT NULL CHECK (amount >= 0),
  vat          INTEGER NOT NULL CHECK (vat >= 0),
  UNIQUE (return_id, sale_line_id)
);
CREATE INDEX return_line_sale_line ON return_line (sale_line_id);
-- Never more back than was sold, in units or in money.
CREATE TRIGGER return_line_not_more_than_sold BEFORE INSERT ON return_line
WHEN (SELECT COALESCE(SUM(qty), 0) FROM return_line WHERE sale_line_id = new.sale_line_id) + new.qty
       > (SELECT qty FROM sale_line WHERE id = new.sale_line_id)
  OR (SELECT COALESCE(SUM(amount), 0) FROM return_line WHERE sale_line_id = new.sale_line_id) + new.amount
       > (SELECT total FROM sale_line WHERE id = new.sale_line_id) BEGIN
  SELECT RAISE(ABORT, 'more returned than was sold');
END;

CREATE TABLE refund_payment (
  id        TEXT PRIMARY KEY,
  return_id TEXT NOT NULL REFERENCES sale_return (id),
  method    TEXT NOT NULL CHECK (method IN ('cash', 'mobile_money', 'card', 'credit')), -- credit: cancels what is owed
  amount    INTEGER NOT NULL CHECK (amount > 0)
);
CREATE TRIGGER sale_return_no_update BEFORE UPDATE ON sale_return BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER sale_return_no_delete BEFORE DELETE ON sale_return BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER return_line_no_update BEFORE UPDATE ON return_line BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER return_line_no_delete BEFORE DELETE ON return_line BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER refund_payment_no_update BEFORE UPDATE ON refund_payment BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER refund_payment_no_delete BEFORE DELETE ON refund_payment BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;

-- Quotations (proformas): prices held for a few days, no stock or money touched until sold.
CREATE TABLE quote (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE, -- W1-Q000001
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id),
  customer_id TEXT REFERENCES customer (id),
  price_list  TEXT NOT NULL CHECK (price_list IN ('retail', 'wholesale')),
  subtotal    INTEGER NOT NULL CHECK (subtotal >= 0),
  discount    INTEGER NOT NULL CHECK (discount >= 0 AND discount <= subtotal),
  vat         INTEGER NOT NULL CHECK (vat >= 0),
  total       INTEGER NOT NULL CHECK (total = subtotal - discount),
  valid_until TEXT NOT NULL, -- YYYY-MM-DD, last day the prices hold
  cart        TEXT NOT NULL, -- JSON: the cart as quoted, loaded back onto the till to sell
  status      TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'sold', 'cancelled')),
  sale_id     TEXT REFERENCES sale (id)
);
CREATE TABLE quote_line (
  id          TEXT PRIMARY KEY,
  quote_id    TEXT NOT NULL REFERENCES quote (id),
  line_no     INTEGER NOT NULL,
  product_id  TEXT NOT NULL REFERENCES product (id),
  name        TEXT NOT NULL,
  unit        TEXT NOT NULL,
  qty         INTEGER NOT NULL CHECK (qty > 0),
  unit_price  INTEGER NOT NULL CHECK (unit_price >= 0),
  discount    INTEGER NOT NULL CHECK (discount >= 0 AND discount <= qty * unit_price),
  vat_rate_bp INTEGER NOT NULL,
  vat         INTEGER NOT NULL CHECK (vat >= 0),
  total       INTEGER NOT NULL CHECK (total = qty * unit_price - discount),
  UNIQUE (quote_id, line_no)
);
-- A quote's figures never change; only its status moves on, once, from open.
CREATE TRIGGER quote_status_only BEFORE UPDATE ON quote
WHEN old.status <> 'open' OR new.total <> old.total OR new.cart <> old.cart OR new.number <> old.number
  OR new.subtotal <> old.subtotal OR new.discount <> old.discount OR new.vat <> old.vat OR new.at <> old.at
  OR new.day <> old.day OR new.user_id <> old.user_id OR new.price_list <> old.price_list
  OR new.valid_until <> old.valid_until OR new.customer_id IS NOT old.customer_id
  OR (new.status = 'sold' AND new.sale_id IS NULL) OR (new.status <> 'sold' AND new.sale_id IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'a quote only moves from open to sold or cancelled');
END;
CREATE TRIGGER quote_no_delete BEFORE DELETE ON quote BEGIN SELECT RAISE(ABORT, 'quotes are cancelled, never deleted'); END;
CREATE TRIGGER quote_line_no_update BEFORE UPDATE ON quote_line BEGIN SELECT RAISE(ABORT, 'quotes are never changed'); END;
CREATE TRIGGER quote_line_no_delete BEFORE DELETE ON quote_line BEGIN SELECT RAISE(ABORT, 'quotes are never changed'); END;

-- A closed day keeps what it showed when it was closed, and stays closed.
ALTER TABLE day_close ADD COLUMN snapshot TEXT NOT NULL DEFAULT '{}'; -- JSON: the day's figures at closing
CREATE TRIGGER day_close_no_update BEFORE UPDATE ON day_close BEGIN SELECT RAISE(ABORT, 'a closed day is never changed'); END;
CREATE TRIGGER day_close_no_delete BEFORE DELETE ON day_close BEGIN SELECT RAISE(ABORT, 'a closed day is never changed'); END;

-- Nothing new lands on a closed day or in a closed shift.
CREATE TRIGGER sale_closed_day BEFORE INSERT ON sale
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER sale_return_closed_day BEFORE INSERT ON sale_return
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
CREATE TRIGGER cash_movement_closed_day BEFORE INSERT ON cash_movement
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;
CREATE TRIGGER shift_closed_day BEFORE INSERT ON shift
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;
CREATE TRIGGER shift_close_after_open BEFORE UPDATE ON shift
WHEN new.closed_at < old.opened_at BEGIN
  SELECT RAISE(ABORT, 'a shift cannot close before it opened');
END;

-- Closing a day needs every shift of that day closed.
CREATE TRIGGER day_close_needs_closed_shifts BEFORE INSERT ON day_close
WHEN EXISTS (SELECT 1 FROM shift WHERE day <= new.day AND closed_at IS NULL) BEGIN
  SELECT RAISE(ABORT, 'close every shift before closing the day');
END;
''',
  // 003-stock-and-back-office.sql
  r'''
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
''',
  // 004-packs-and-bringing-data-over.sql
  r'''
-- Step 4: medicines sold by the strip or box as well as one unit at a time, and bringing a pharmacy's data over from
-- today's RxPOS: opening balances for customers and suppliers, and an archive of the sales made before the switch.

-- Packs. Stock is always counted in single units (tablets, sachets); a pack is a named number of them with its own price.
ALTER TABLE product ADD COLUMN loose INTEGER NOT NULL DEFAULT 1; -- 1: may be sold one unit at a time
ALTER TABLE product ADD COLUMN sell_as INTEGER;                   -- pack size a new till line starts on; NULL: one unit

CREATE TABLE product_pack (
  id              TEXT PRIMARY KEY,
  product_id      TEXT NOT NULL REFERENCES product (id),
  name            TEXT NOT NULL,                              -- Strip, Box, Bottle
  size            INTEGER NOT NULL CHECK (size >= 2),         -- units in one pack
  retail_price    INTEGER CHECK (retail_price >= 0),          -- NULL: the unit price times the size
  wholesale_price INTEGER CHECK (wholesale_price >= 0),
  UNIQUE (product_id, size)
);

-- A line sold or quoted by the pack counts packs in qty; the stock it takes is qty times pack_size.
ALTER TABLE sale_line ADD COLUMN pack_size INTEGER NOT NULL DEFAULT 1 CHECK (pack_size >= 1);
ALTER TABLE quote_line ADD COLUMN pack_size INTEGER NOT NULL DEFAULT 1 CHECK (pack_size >= 1);

-- One bringing-over of data from today's RxPOS. Done once, on a till with no sales of its own yet.
CREATE TABLE import_run (
  id        TEXT PRIMARY KEY,
  at        INTEGER NOT NULL,
  day       TEXT NOT NULL,
  user_id   TEXT NOT NULL REFERENCES app_user (id),
  source    TEXT NOT NULL,      -- the file's name
  file_hash TEXT NOT NULL,      -- SHA-256 of the file, so the same file is never brought over twice
  summary   TEXT NOT NULL       -- JSON: what came over and every warning shown before it was confirmed
);
CREATE TRIGGER import_run_no_update BEFORE UPDATE ON import_run BEGIN SELECT RAISE(ABORT, 'imports are never changed'); END;
CREATE TRIGGER import_run_no_delete BEFORE DELETE ON import_run BEGIN SELECT RAISE(ABORT, 'imports are never deleted'); END;

-- What a customer owed the pharmacy, or the pharmacy owed a supplier, on the day the data came over.
-- Positive: owed (by the customer, or to the supplier). Negative: paid in advance.
CREATE TABLE opening_balance (
  id        TEXT PRIMARY KEY,
  party     TEXT NOT NULL CHECK (party IN ('customer', 'supplier')),
  party_id  TEXT NOT NULL,
  amount    INTEGER NOT NULL CHECK (amount <> 0),
  at        INTEGER NOT NULL,
  import_id TEXT NOT NULL REFERENCES import_run (id),
  note      TEXT NOT NULL DEFAULT ''
);
CREATE UNIQUE INDEX opening_balance_party ON opening_balance (party, party_id);
CREATE TRIGGER opening_balance_no_update BEFORE UPDATE ON opening_balance BEGIN SELECT RAISE(ABORT, 'opening balances are never changed'); END;
CREATE TRIGGER opening_balance_no_delete BEFORE DELETE ON opening_balance BEGIN SELECT RAISE(ABORT, 'opening balances are never deleted'); END;

-- Sales made in today's RxPOS before the switch, kept to look up and reprint. They count in no figure of this app:
-- their stock and money are already in the opening stock and balances.
CREATE TABLE old_sale (
  id        TEXT PRIMARY KEY,
  number    TEXT NOT NULL,
  at        INTEGER NOT NULL,
  day       TEXT NOT NULL,
  customer  TEXT NOT NULL DEFAULT '',
  cashier   TEXT NOT NULL DEFAULT '',
  total     INTEGER NOT NULL,
  paid      INTEGER NOT NULL,
  methods   TEXT NOT NULL DEFAULT '',
  status    TEXT NOT NULL DEFAULT '',  -- '' or refunded
  lines     TEXT NOT NULL,             -- JSON: [{name, qty, unit, price, total}]
  import_id TEXT NOT NULL REFERENCES import_run (id)
);
CREATE INDEX old_sale_day ON old_sale (day);
CREATE TRIGGER old_sale_no_update BEFORE UPDATE ON old_sale BEGIN SELECT RAISE(ABORT, 'old sales are never changed'); END;
CREATE TRIGGER old_sale_no_delete BEFORE DELETE ON old_sale BEGIN SELECT RAISE(ABORT, 'old sales are never deleted'); END;
''',
  // 005-reopen-a-day-and-voids.sql
  r'''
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
''',
  // 006-purchase-orders.sql
  r'''
-- Purchase orders to suppliers (W1-PO000001). One order is for one supplier.
-- Requested (asked for by someone who may not approve) -> Draft -> Sent -> Received. Until it is received an order can be
-- deleted, which keeps the row as 'deleted' so its number is never reused or lost. Printing or copying changes nothing.
CREATE TABLE purchase_order (
  id          TEXT PRIMARY KEY,
  number      TEXT NOT NULL UNIQUE,
  supplier_id TEXT NOT NULL REFERENCES supplier (id),
  status      TEXT NOT NULL CHECK (status IN ('requested', 'draft', 'sent', 'received', 'deleted')),
  created_at  INTEGER NOT NULL,
  created_by  TEXT NOT NULL REFERENCES app_user (id),
  approved_at INTEGER,
  approved_by TEXT REFERENCES app_user (id),
  sent_at     INTEGER,
  sent_by     TEXT REFERENCES app_user (id),
  received_at INTEGER,
  purchase_id TEXT UNIQUE REFERENCES purchase (id),
  deleted_at  INTEGER,
  deleted_by  TEXT REFERENCES app_user (id),
  note        TEXT NOT NULL DEFAULT '',
  updated_at  INTEGER NOT NULL,
  CHECK (status <> 'received' OR purchase_id IS NOT NULL),
  CHECK (status <> 'deleted' OR deleted_by IS NOT NULL)
);
CREATE INDEX purchase_order_status ON purchase_order (status, supplier_id);

CREATE TABLE purchase_order_line (
  id         TEXT PRIMARY KEY,
  order_id   TEXT NOT NULL REFERENCES purchase_order (id),
  line_no    INTEGER NOT NULL,
  product_id TEXT NOT NULL REFERENCES product (id),
  qty        INTEGER NOT NULL CHECK (qty BETWEEN 1 AND 10000000), -- units of the medicine
  unit_cost  INTEGER CHECK (unit_cost >= 0),                     -- the expected cost a unit; NULL when no price is known
  UNIQUE (order_id, line_no),
  UNIQUE (order_id, product_id)
);

-- The status only moves forward, and a received or deleted order never changes again.
CREATE TRIGGER purchase_order_flow BEFORE UPDATE ON purchase_order
WHEN NOT (
  NEW.id = OLD.id AND NEW.number = OLD.number AND NEW.supplier_id = OLD.supplier_id AND NEW.created_at = OLD.created_at
  AND NEW.created_by = OLD.created_by AND OLD.status NOT IN ('received', 'deleted')
  AND (NEW.status = OLD.status
    OR (OLD.status = 'requested' AND NEW.status = 'draft')
    OR (OLD.status = 'draft' AND NEW.status = 'sent')
    OR (OLD.status IN ('draft', 'sent') AND NEW.status = 'received')
    OR (NEW.status = 'deleted'))
)
BEGIN SELECT RAISE(ABORT, 'This purchase order cannot change that way'); END;

CREATE TRIGGER purchase_order_no_delete BEFORE DELETE ON purchase_order
BEGIN SELECT RAISE(ABORT, 'Purchase orders are kept; mark one as deleted instead'); END;

-- Lines can change only while the order is requested or a draft.
CREATE TRIGGER purchase_order_line_add BEFORE INSERT ON purchase_order_line
WHEN (SELECT status FROM purchase_order WHERE id = NEW.order_id) NOT IN ('requested', 'draft')
BEGIN SELECT RAISE(ABORT, 'Lines of a sent purchase order cannot change'); END;

CREATE TRIGGER purchase_order_line_change BEFORE UPDATE ON purchase_order_line
WHEN (SELECT status FROM purchase_order WHERE id = OLD.order_id) NOT IN ('requested', 'draft') OR NEW.order_id <> OLD.order_id
BEGIN SELECT RAISE(ABORT, 'Lines of a sent purchase order cannot change'); END;

CREATE TRIGGER purchase_order_line_remove BEFORE DELETE ON purchase_order_line
WHEN (SELECT status FROM purchase_order WHERE id = OLD.order_id) NOT IN ('requested', 'draft')
BEGIN SELECT RAISE(ABORT, 'Lines of a sent purchase order cannot change'); END;

-- A delivery that fills an order must be the same supplier's.
CREATE TRIGGER purchase_order_same_supplier BEFORE UPDATE OF purchase_id ON purchase_order
WHEN NEW.purchase_id IS NOT NULL AND (SELECT supplier_id FROM purchase WHERE id = NEW.purchase_id) <> NEW.supplier_id
BEGIN SELECT RAISE(ABORT, 'That delivery is from another supplier'); END;
''',
  // 007-no-bringing-over.sql
  r'''
-- RxPos Pro runs alongside RxPOS as its own product, so nothing is brought over from RxPOS. The tables that held an
-- import, its opening balances and the archive of RxPOS sales are removed (with their triggers).
DROP TABLE IF EXISTS opening_balance;
DROP TABLE IF EXISTS old_sale;
DROP TABLE IF EXISTS import_run;
''',
  // 008-insurers.sql
  r'''
-- Step 8: insurers and their schemes. An insured sale bills part of its total to the insurer; the client pays the rest
-- at the till. What an insurer owes is the shares billed to it, less what came back on returns, less its payments.

ALTER TABLE customer ADD COLUMN insurance_no TEXT NOT NULL DEFAULT '';

CREATE TABLE insurer (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL CHECK (trim(name) <> ''),
  phone      TEXT NOT NULL DEFAULT '',
  email      TEXT NOT NULL DEFAULT '', -- where claims are sent
  archived   INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1)), -- not offered at the till
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE UNIQUE INDEX insurer_name ON insurer (lower(trim(name)));
CREATE TRIGGER insurer_no_delete BEFORE DELETE ON insurer BEGIN SELECT RAISE(ABORT, 'insurers are archived, never deleted'); END;

-- Co-pay: the greater of the fixed amount and the percentage of the total, never more than the total. The insurer
-- pays the rest, up to the cover limit per sale (0: no limit); the client pays anything above the limit.
CREATE TABLE insurer_scheme (
  id          TEXT PRIMARY KEY,
  insurer_id  TEXT NOT NULL REFERENCES insurer (id),
  name        TEXT NOT NULL CHECK (trim(name) <> ''),
  copay_bp    INTEGER NOT NULL CHECK (copay_bp BETWEEN 0 AND 10000), -- basis points: 1000 = 10%
  copay_fixed INTEGER NOT NULL DEFAULT 0 CHECK (copay_fixed >= 0),
  cover_limit INTEGER NOT NULL DEFAULT 0 CHECK (cover_limit >= 0),
  archived    INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1)),
  updated_at  INTEGER NOT NULL
);
CREATE UNIQUE INDEX insurer_scheme_name ON insurer_scheme (insurer_id, lower(trim(name)));
CREATE TRIGGER insurer_scheme_no_delete BEFORE DELETE ON insurer_scheme BEGIN SELECT RAISE(ABORT, 'schemes are archived, never deleted'); END;
CREATE TRIGGER insurer_scheme_same_insurer BEFORE UPDATE OF insurer_id ON insurer_scheme WHEN new.insurer_id <> old.insurer_id BEGIN
  SELECT RAISE(ABORT, 'a scheme stays with its insurer');
END;

-- The part of a sale billed to an insurer, with the scheme's terms as they were at the time of the sale. Saved in the
-- sale's own transaction, after its payments: the payments and the share together make up the total exactly.
CREATE TABLE sale_insurance (
  sale_id      TEXT PRIMARY KEY REFERENCES sale (id),
  insurer_id   TEXT NOT NULL REFERENCES insurer (id),
  scheme_id    TEXT NOT NULL REFERENCES insurer_scheme (id),
  insurer_name TEXT NOT NULL,
  scheme_name  TEXT NOT NULL,
  member_no    TEXT NOT NULL CHECK (trim(member_no) <> ''),
  copay_bp     INTEGER NOT NULL,
  copay_fixed  INTEGER NOT NULL,
  cover_limit  INTEGER NOT NULL,
  share        INTEGER NOT NULL CHECK (share > 0)
);
CREATE INDEX sale_insurance_insurer ON sale_insurance (insurer_id);
CREATE TRIGGER sale_insurance_adds_up BEFORE INSERT ON sale_insurance
WHEN (SELECT customer_id FROM sale WHERE id = new.sale_id) IS NULL
  OR new.share + (SELECT COALESCE(SUM(amount), 0) FROM payment WHERE sale_id = new.sale_id)
       <> (SELECT total FROM sale WHERE id = new.sale_id)
  OR (SELECT insurer_id FROM insurer_scheme WHERE id = new.scheme_id) IS NOT new.insurer_id BEGIN
  SELECT RAISE(ABORT, 'an insured sale needs a client, and its payments and the insurer''s share must make up the total');
END;
CREATE TRIGGER sale_insurance_no_update BEFORE UPDATE ON sale_insurance BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER sale_insurance_no_delete BEFORE DELETE ON sale_insurance BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;

-- The insurer's part of a return: it comes off the bill first, in proportion, before any money goes back.
CREATE TABLE return_insurance (
  return_id TEXT PRIMARY KEY REFERENCES sale_return (id),
  amount    INTEGER NOT NULL CHECK (amount > 0)
);
CREATE TRIGGER return_insurance_not_more_than_billed BEFORE INSERT ON return_insurance
WHEN new.amount + (SELECT COALESCE(SUM(ri.amount), 0) FROM return_insurance ri JOIN sale_return r ON r.id = ri.return_id
                   WHERE r.sale_id = (SELECT sale_id FROM sale_return WHERE id = new.return_id))
     > COALESCE((SELECT share FROM sale_insurance WHERE sale_id = (SELECT sale_id FROM sale_return WHERE id = new.return_id)), 0)
  OR new.amount > (SELECT amount FROM sale_return WHERE id = new.return_id) BEGIN
  SELECT RAISE(ABORT, 'more taken off the insurer''s bill than was billed');
END;
CREATE TRIGGER return_insurance_no_update BEFORE UPDATE ON return_insurance BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;
CREATE TRIGGER return_insurance_no_delete BEFORE DELETE ON return_insurance BEGIN SELECT RAISE(ABORT, 'returns are never changed'); END;

-- An insurer paying what it owes (W1-IP000001).
CREATE TABLE insurer_payment (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  insurer_id TEXT NOT NULL REFERENCES insurer (id),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  method     TEXT NOT NULL CHECK (method IN ('cash', 'mobile_money', 'card', 'bank')),
  reference  TEXT NOT NULL DEFAULT '',
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  shift_id   TEXT REFERENCES shift (id),
  note       TEXT NOT NULL DEFAULT ''
);
CREATE INDEX insurer_payment_insurer ON insurer_payment (insurer_id);
CREATE TRIGGER insurer_payment_no_update BEFORE UPDATE ON insurer_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER insurer_payment_no_delete BEFORE DELETE ON insurer_payment BEGIN SELECT RAISE(ABORT, 'payments are never changed'); END;
CREATE TRIGGER insurer_payment_closed_day BEFORE INSERT ON insurer_payment
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day)
  OR EXISTS (SELECT 1 FROM shift WHERE id = new.shift_id AND closed_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'the day or the shift is closed');
END;
''',
  // 009-kits.sql
  r'''
-- Kits: a set of medicines (and services) sold as one item, from the stock of its medicines. A kit has no stock or
-- batches of its own: "can make" is worked out from its medicines.

ALTER TABLE product ADD COLUMN is_kit INTEGER NOT NULL DEFAULT 0 CHECK (is_kit IN (0, 1));

CREATE TABLE kit (
  product_id      TEXT PRIMARY KEY REFERENCES product (id),
  color           INTEGER NOT NULL DEFAULT 0,  -- one of the kit colours, by number
  warning         TEXT NOT NULL DEFAULT '',    -- what to tell the client before selling it
  ack             INTEGER NOT NULL DEFAULT 0 CHECK (ack IN (0, 1)), -- the cashier must tick that the client was told
  fixed_price     INTEGER CHECK (fixed_price >= 0),     -- NULL: the sum of its parts
  fixed_wholesale INTEGER CHECK (fixed_wholesale >= 0), -- NULL: the fixed price, else the sum of wholesale prices
  updated_at      INTEGER NOT NULL
);
CREATE TRIGGER kit_no_delete BEFORE DELETE ON kit BEGIN SELECT RAISE(ABORT, 'switch a kit off instead of deleting it'); END;

-- The medicines in a kit, and services (a consultation, a dressing) with their own price. Replaced as a whole on edit.
CREATE TABLE kit_item (
  id         TEXT PRIMARY KEY,
  kit_id     TEXT NOT NULL REFERENCES kit (product_id),
  line_no    INTEGER NOT NULL,
  product_id TEXT REFERENCES product (id),  -- NULL for a service
  name       TEXT NOT NULL,                 -- the service's name; the medicine's name for a medicine
  qty        INTEGER NOT NULL DEFAULT 1 CHECK (qty > 0),
  price      INTEGER NOT NULL DEFAULT 0 CHECK (price >= 0), -- services only
  CHECK (product_id IS NOT NULL OR length(trim(name)) > 0)
);
CREATE UNIQUE INDEX kit_item_medicine ON kit_item (kit_id, product_id) WHERE product_id IS NOT NULL;
CREATE INDEX kit_item_kit ON kit_item (kit_id, line_no);
CREATE TRIGGER kit_item_not_a_kit BEFORE INSERT ON kit_item
WHEN new.product_id IS NOT NULL AND (SELECT is_kit FROM product WHERE id = new.product_id) = 1 BEGIN
  SELECT RAISE(ABORT, 'a kit cannot hold another kit');
END;

-- A kit has no batches of its own.
CREATE TRIGGER batch_not_for_kits BEFORE INSERT ON batch
WHEN (SELECT is_kit FROM product WHERE id = new.product_id) = 1 BEGIN
  SELECT RAISE(ABORT, 'a kit has no stock of its own');
END;

-- What each kit sold was made of, as sold: medicines with the quantity in one kit (after any swap at the till) and
-- services. Returns put back exactly these medicines.
CREATE TABLE sale_kit_part (
  id            TEXT PRIMARY KEY,
  sale_line_id  TEXT NOT NULL REFERENCES sale_line (id),
  product_id    TEXT REFERENCES product (id), -- NULL for a service
  name          TEXT NOT NULL,
  qty_per_kit   INTEGER NOT NULL CHECK (qty_per_kit > 0),
  price         INTEGER NOT NULL DEFAULT 0 CHECK (price >= 0), -- services
  swapped_from  TEXT NOT NULL DEFAULT ''      -- the kit's own medicine this one stood in for, by name
);
CREATE INDEX sale_kit_part_line ON sale_kit_part (sale_line_id);
CREATE TRIGGER sale_kit_part_no_update BEFORE UPDATE ON sale_kit_part BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
CREATE TRIGGER sale_kit_part_no_delete BEFORE DELETE ON sale_kit_part BEGIN SELECT RAISE(ABORT, 'sales are never changed'); END;
''',
  // 010-supplier-returns.sql
  r'''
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
''',
  // 011-missed-sales.sql
  r'''
-- Missed sales: a client asked for a medicine the pharmacy had none of ('out'), or does not stock at all
-- ('not_stocked', with the name as typed). The reorder list adds them to demand. Notes are never changed.

CREATE TABLE missed_sale (
  id         TEXT PRIMARY KEY,
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  product_id TEXT REFERENCES product (id),
  name       TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
  qty        INTEGER NOT NULL DEFAULT 1 CHECK (qty > 0),
  reason     TEXT NOT NULL CHECK ((reason = 'out' AND product_id IS NOT NULL) OR (reason = 'not_stocked' AND product_id IS NULL))
);
CREATE INDEX missed_sale_day ON missed_sale (day);
CREATE INDEX missed_sale_product ON missed_sale (product_id, day);

CREATE TRIGGER missed_sale_no_update BEFORE UPDATE ON missed_sale BEGIN SELECT RAISE(ABORT, 'notes are never changed'); END;
CREATE TRIGGER missed_sale_no_delete BEFORE DELETE ON missed_sale BEGIN SELECT RAISE(ABORT, 'notes are never changed'); END;
''',
  // 012-practice-sales.sql
  r'''
-- Training mode: practice sales stay on this till only. They are never a sale, never move stock or money,
-- never reach the cloud, and only the last 20 are kept.
CREATE TABLE practice_sale (
  n        INTEGER PRIMARY KEY,           -- TRAINING-n
  at       INTEGER NOT NULL,
  user_id  TEXT NOT NULL,
  total    INTEGER NOT NULL CHECK (total >= 0),
  receipt  TEXT NOT NULL                  -- the receipt as shown, in JSON
);
''',
  // 013-allergies.sql
  r'''
-- The client's recorded allergies, for the live safety check at the till ("none known" when asked and there are none).
ALTER TABLE customer ADD COLUMN allergies TEXT NOT NULL DEFAULT '';
''',
  // 014-loyalty-and-vouchers.sql
  r'''
-- Loyalty points and vouchers. A client's points are never stored as a balance: they are the sum of the entries made
-- by their sales and returns, so two tills can never disagree. Rewards come off a sale inside its discount, and
-- sale_reward says how much of that discount was a reward rather than staff discount.

CREATE TABLE voucher (
  id           TEXT PRIMARY KEY,
  code         TEXT NOT NULL UNIQUE CHECK (code GLOB 'V-[A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9]'),
  worth        INTEGER NOT NULL CHECK (worth > 0),
  expires      TEXT,                                  -- last day it can be used; NULL: no end
  customer_id  TEXT REFERENCES customer (id),         -- NULL: anyone
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  created_at   INTEGER NOT NULL,
  created_by   TEXT NOT NULL REFERENCES app_user (id),
  cancelled_at INTEGER,
  cancelled_by TEXT REFERENCES app_user (id)
);
CREATE INDEX voucher_customer ON voucher (customer_id);
CREATE TRIGGER voucher_no_delete BEFORE DELETE ON voucher BEGIN SELECT RAISE(ABORT, 'a voucher is never deleted: cancel it'); END;
-- The only change a voucher takes is being cancelled, once.
CREATE TRIGGER voucher_only_cancel BEFORE UPDATE ON voucher
WHEN old.cancelled_at IS NOT NULL OR new.cancelled_at IS NULL OR new.cancelled_by IS NULL
  OR new.id IS NOT old.id OR new.code IS NOT old.code OR new.worth IS NOT old.worth OR new.expires IS NOT old.expires
  OR new.customer_id IS NOT old.customer_id OR new.note IS NOT old.note OR new.created_at IS NOT old.created_at
  OR new.created_by IS NOT old.created_by BEGIN
  SELECT RAISE(ABORT, 'a voucher can only be cancelled, once');
END;

-- A voucher is used once. The use goes only when everything on that sale has come back (a void or a full return),
-- which makes the voucher good again.
CREATE TABLE voucher_use (
  voucher_id TEXT PRIMARY KEY REFERENCES voucher (id),
  sale_id    TEXT NOT NULL REFERENCES sale (id),
  at         INTEGER NOT NULL
);
CREATE TRIGGER voucher_use_live BEFORE INSERT ON voucher_use
WHEN EXISTS (SELECT 1 FROM voucher WHERE id = new.voucher_id AND cancelled_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'that voucher was cancelled');
END;
CREATE TRIGGER voucher_use_no_update BEFORE UPDATE ON voucher_use BEGIN SELECT RAISE(ABORT, 'a voucher use is never changed'); END;
CREATE TRIGGER voucher_use_back_only BEFORE DELETE ON voucher_use
WHEN EXISTS (
  SELECT 1 FROM sale_line sl WHERE sl.sale_id = old.sale_id
    AND sl.qty > (SELECT COALESCE(SUM(rl.qty), 0) FROM return_line rl WHERE rl.sale_line_id = sl.id)
) BEGIN
  SELECT RAISE(ABORT, 'a voucher comes back only when the whole sale has come back');
END;

CREATE TABLE sale_reward (
  sale_id    TEXT NOT NULL REFERENCES sale (id),
  kind       TEXT NOT NULL CHECK (kind IN ('voucher', 'points')),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  points     INTEGER CHECK ((kind = 'points' AND points > 0) OR (kind = 'voucher' AND points IS NULL)),
  voucher_id TEXT REFERENCES voucher (id) CHECK ((kind = 'voucher') = (voucher_id IS NOT NULL)),
  code       TEXT,
  PRIMARY KEY (sale_id, kind)
);
CREATE TRIGGER sale_reward_no_update BEFORE UPDATE ON sale_reward BEGIN SELECT RAISE(ABORT, 'a sale is never changed'); END;
CREATE TRIGGER sale_reward_no_delete BEFORE DELETE ON sale_reward BEGIN SELECT RAISE(ABORT, 'a sale is never changed'); END;
CREATE TRIGGER sale_reward_within_discount BEFORE INSERT ON sale_reward
WHEN (SELECT discount FROM sale WHERE id = new.sale_id)
     < new.amount + (SELECT COALESCE(SUM(amount), 0) FROM sale_reward WHERE sale_id = new.sale_id) BEGIN
  SELECT RAISE(ABORT, 'a reward cannot be more than the discount on the sale');
END;

-- Points earned and spent on a sale; taken back or given back by its returns.
CREATE TABLE loyalty_entry (
  id          TEXT PRIMARY KEY,
  customer_id TEXT NOT NULL REFERENCES customer (id),
  sale_id     TEXT NOT NULL REFERENCES sale (id),
  return_id   TEXT REFERENCES sale_return (id),
  at          INTEGER NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('earn', 'spend', 'earn_back', 'spend_back')),
  points      INTEGER NOT NULL CHECK ((kind IN ('earn', 'spend_back') AND points > 0) OR (kind IN ('spend', 'earn_back') AND points < 0)),
  CHECK ((kind IN ('earn', 'spend')) = (return_id IS NULL))
);
CREATE INDEX loyalty_entry_customer ON loyalty_entry (customer_id);
CREATE INDEX loyalty_entry_sale ON loyalty_entry (sale_id);
CREATE TRIGGER loyalty_entry_no_update BEFORE UPDATE ON loyalty_entry BEGIN SELECT RAISE(ABORT, 'points entries are never changed'); END;
CREATE TRIGGER loyalty_entry_no_delete BEFORE DELETE ON loyalty_entry BEGIN SELECT RAISE(ABORT, 'points entries are never changed'); END;
''',
  // 015-aliases-directions-drug-info.sql
  r'''
-- Other names a medicine is known by, so the till finds it whatever the client calls it; directions written for a
-- line of a sale, which print on the receipt and on a label; and drug information looked up online, kept on this
-- till so it shows again without the internet.

ALTER TABLE product ADD COLUMN aliases TEXT NOT NULL DEFAULT '' CHECK (length(aliases) <= 400); -- names, one per ';'

DROP TRIGGER product_fts_insert;
DROP TRIGGER product_fts_delete;
DROP TRIGGER product_fts_update;
DROP TABLE product_fts;
CREATE VIRTUAL TABLE product_fts USING fts5 (
  name, generic, barcode, aliases,
  content = 'product', content_rowid = 'rowid',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3'
);
CREATE TRIGGER product_fts_insert AFTER INSERT ON product BEGIN
  INSERT INTO product_fts (rowid, name, generic, barcode, aliases) VALUES (new.rowid, new.name, new.generic, new.barcode, new.aliases);
END;
CREATE TRIGGER product_fts_delete AFTER DELETE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode, aliases)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode, old.aliases);
END;
CREATE TRIGGER product_fts_update AFTER UPDATE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode, aliases)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode, old.aliases);
  INSERT INTO product_fts (rowid, name, generic, barcode, aliases) VALUES (new.rowid, new.name, new.generic, new.barcode, new.aliases);
END;
INSERT INTO product_fts (product_fts) VALUES ('rebuild');

-- Directions for one line of a sale. Written with the sale and never changed, like the line itself.
CREATE TABLE sale_line_directions (
  sale_line_id TEXT PRIMARY KEY REFERENCES sale_line (id),
  dose         TEXT NOT NULL DEFAULT '' CHECK (length(dose) <= 60),
  often        TEXT NOT NULL DEFAULT '' CHECK (length(often) <= 60),
  days         INTEGER CHECK (days IS NULL OR days BETWEEN 1 AND 365),
  patient      TEXT NOT NULL DEFAULT '' CHECK (length(patient) <= 80),
  warnings     TEXT NOT NULL DEFAULT '' CHECK (length(warnings) <= 400), -- warning keys, one per ';'
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE TRIGGER sale_line_directions_no_update BEFORE UPDATE ON sale_line_directions
BEGIN SELECT RAISE(ABORT, 'directions are kept as they were given'); END;
CREATE TRIGGER sale_line_directions_no_delete BEFORE DELETE ON sale_line_directions
BEGIN SELECT RAISE(ABORT, 'directions are kept as they were given'); END;
CREATE TRIGGER sale_line_directions_closed_day BEFORE INSERT ON sale_line_directions
WHEN EXISTS (SELECT 1 FROM day_close c JOIN sale s ON s.day = c.day JOIN sale_line l ON l.sale_id = s.id
             WHERE l.id = new.sale_line_id)
BEGIN SELECT RAISE(ABORT, 'day is closed'); END;

-- Drug information looked up online. Only this till's copy: it is never sent to the other tills.
CREATE TABLE drug_info_cache (
  term       TEXT PRIMARY KEY,  -- what was looked up, lower case
  found      INTEGER NOT NULL CHECK (found IN (0, 1)),
  body       TEXT NOT NULL DEFAULT '', -- the label sections as JSON when found
  fetched_at INTEGER NOT NULL
);
''',
  // 016-tidy-names-and-merges.sql
  r'''
-- Tidy names and merge duplicates. A merge moves every batch of the medicines that go into the one that stays, with
-- transfer movements under doc_type 'merge'; the ones that go are kept, switched off and pointed at the one that
-- stays, because past sales, deliveries and counts still name them.

ALTER TABLE product ADD COLUMN merged_into TEXT REFERENCES product (id);

CREATE TABLE product_merge (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  kept_id    TEXT NOT NULL REFERENCES product (id),
  gone_id    TEXT NOT NULL REFERENCES product (id),
  gone_name  TEXT NOT NULL,
  units      INTEGER NOT NULL DEFAULT 0, -- units moved across
  CHECK (kept_id <> gone_id)
);
CREATE INDEX product_merge_kept ON product_merge (kept_id);
CREATE TRIGGER product_merge_no_update BEFORE UPDATE ON product_merge BEGIN SELECT RAISE(ABORT, 'merges are never changed'); END;
CREATE TRIGGER product_merge_no_delete BEFORE DELETE ON product_merge BEGIN SELECT RAISE(ABORT, 'merges are never changed'); END;
CREATE TRIGGER product_merge_closed_day BEFORE INSERT ON product_merge
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;

-- Names a person turned down in Tidy names, so they are not suggested again (local to this till).
CREATE TABLE name_check_dismissed (
  product_id TEXT NOT NULL,
  name       TEXT NOT NULL,
  PRIMARY KEY (product_id, name)
);
''',
  // 017-delivery-corrections.sql
  r'''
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
''',
  // 018-branch-transfers.sql
  r'''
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
''',
  // 019-money-accounts-loans-payroll.sql
  r'''
-- The money side: expense categories the administrator keeps, the accounts money sits in (cash at hand, mobile money,
-- banks), deposits and withdrawals between them, loans and their repayments, and payroll. Every balance is worked out
-- from the records; nothing keeps a running total. Money records are never changed, and a closed day takes no more.

-- What expenses are for. The administrator adds, renames and retires them; an expense keeps the name it was saved with.
CREATE TABLE expense_category (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (length(trim(name)) BETWEEN 1 AND 40),
  active     INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at INTEGER NOT NULL DEFAULT 0
);
INSERT INTO expense_category (id, name) VALUES
  ('cat-rent', 'Rent'), ('cat-power', 'Electricity and water'), ('cat-wages', 'Wages'), ('cat-transport', 'Transport'),
  ('cat-airtime', 'Airtime and internet'), ('cat-cleaning', 'Cleaning'), ('cat-repairs', 'Repairs'),
  ('cat-licences', 'Licences and fees'), ('cat-taxes', 'Taxes'), ('cat-bank', 'Bank charges'), ('cat-meals', 'Meals'),
  ('cat-salaries', 'Salaries'), ('cat-other', 'Other');

-- Where money sits. Three are always there: cash at hand (the drawer), mobile money and the main bank. Payments made
-- without naming an account go to the one for their method: cash, mobile money, or card and bank.
CREATE TABLE money_account (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (length(trim(name)) BETWEEN 1 AND 60),
  kind        TEXT NOT NULL CHECK (kind IN ('cash', 'mobile_money', 'bank')),
  number      TEXT NOT NULL DEFAULT '' CHECK (length(number) <= 40),
  bank_branch TEXT NOT NULL DEFAULT '' CHECK (length(bank_branch) <= 60),
  opening     INTEGER NOT NULL DEFAULT 0, -- what was in it before the first record here
  active      INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at  INTEGER NOT NULL DEFAULT 0
);
INSERT INTO money_account (id, name, kind) VALUES
  ('acct-cash', 'Cash at hand', 'cash'), ('acct-momo', 'Mobile money', 'mobile_money'), ('acct-bank', 'Bank', 'bank');
CREATE TRIGGER money_account_kept BEFORE DELETE ON money_account BEGIN SELECT RAISE(ABORT, 'accounts are never deleted'); END;
CREATE TRIGGER money_account_cash_stays BEFORE UPDATE OF kind, active ON money_account
WHEN old.id IN ('acct-cash', 'acct-momo', 'acct-bank') AND (new.kind <> old.kind OR new.active = 0) BEGIN
  SELECT RAISE(ABORT, 'the three main accounts always stay');
END;

-- A payment can name the account it went into or came out of; without one it is the account for its method.
ALTER TABLE expense ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE supplier_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE customer_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE insurer_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);

-- Cash paid in or out of the drawer by hand (a float top-up, cash to the safe). The drawer's own copies of expenses,
-- payments and refunds are not by hand: the money books count those once, from their own records.
ALTER TABLE cash_movement ADD COLUMN by_hand INTEGER NOT NULL DEFAULT 0 CHECK (by_hand IN (0, 1));

-- Money moved between accounts (W1-BK000001): a deposit takes cash to a bank, a withdrawal brings it back, a transfer
-- moves it between any two accounts.
CREATE TABLE bank_move (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  kind         TEXT NOT NULL CHECK (kind IN ('deposit', 'withdrawal', 'transfer')),
  from_account TEXT NOT NULL REFERENCES money_account (id),
  to_account   TEXT NOT NULL REFERENCES money_account (id),
  amount       INTEGER NOT NULL CHECK (amount > 0),
  reference    TEXT NOT NULL DEFAULT '' CHECK (length(reference) <= 60),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  shift_id     TEXT REFERENCES shift (id),
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  CHECK (from_account <> to_account)
);
CREATE INDEX bank_move_day ON bank_move (day);
CREATE TRIGGER bank_move_no_update BEFORE UPDATE ON bank_move BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER bank_move_no_delete BEFORE DELETE ON bank_move BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER bank_move_closed_day BEFORE INSERT ON bank_move
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

-- A loan taken (W1-LN000001). Interest is flat, on the whole loan, in hundredths of a percent: total due is
-- amount × (1 + interest ÷ 10,000).
CREATE TABLE loan (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  lender       TEXT NOT NULL CHECK (length(trim(lender)) BETWEEN 1 AND 80),
  amount       INTEGER NOT NULL CHECK (amount > 0),
  interest_bp  INTEGER NOT NULL DEFAULT 0 CHECK (interest_bp BETWEEN 0 AND 100000),
  due_day      TEXT,
  account_id   TEXT NOT NULL REFERENCES money_account (id),
  purpose      TEXT NOT NULL DEFAULT '' CHECK (length(purpose) <= 200),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL, -- the day the money came in
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  shift_id     TEXT REFERENCES shift (id)
);
CREATE TRIGGER loan_no_update BEFORE UPDATE ON loan BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_no_delete BEFORE DELETE ON loan BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_closed_day BEFORE INSERT ON loan
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

CREATE TABLE loan_payment (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  loan_id    TEXT NOT NULL REFERENCES loan (id),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  account_id TEXT NOT NULL REFERENCES money_account (id),
  reference  TEXT NOT NULL DEFAULT '' CHECK (length(reference) <= 60),
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  shift_id   TEXT REFERENCES shift (id),
  note       TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE INDEX loan_payment_loan ON loan_payment (loan_id);
CREATE TRIGGER loan_payment_no_update BEFORE UPDATE ON loan_payment BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_payment_no_delete BEFORE DELETE ON loan_payment BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_payment_closed_day BEFORE INSERT ON loan_payment
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

-- Payroll. Staff are the people paid (not necessarily till users). Attendance is one mark a person a day.
CREATE TABLE staff_member (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 80),
  job           TEXT NOT NULL DEFAULT '' CHECK (length(job) <= 60),
  phone         TEXT NOT NULL DEFAULT '' CHECK (length(phone) <= 30),
  started       TEXT,
  basic         INTEGER NOT NULL CHECK (basic >= 0),
  allowances    INTEGER NOT NULL DEFAULT 0 CHECK (allowances >= 0),
  overtime_rate INTEGER NOT NULL DEFAULT 0 CHECK (overtime_rate >= 0), -- pay for an hour
  paye          INTEGER NOT NULL DEFAULT 1 CHECK (paye IN (0, 1)),
  nssf          INTEGER NOT NULL DEFAULT 1 CHECK (nssf IN (0, 1)),
  nssf_no       TEXT NOT NULL DEFAULT '' CHECK (length(nssf_no) <= 30),
  tin           TEXT NOT NULL DEFAULT '' CHECK (length(tin) <= 30),
  paid_by       TEXT NOT NULL DEFAULT 'cash' CHECK (paid_by IN ('cash', 'mobile_money', 'bank', 'cheque')),
  pay_to        TEXT NOT NULL DEFAULT '' CHECK (length(pay_to) <= 60), -- bank or mobile money account
  active        INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE attendance (
  id             TEXT PRIMARY KEY,
  staff_id       TEXT NOT NULL REFERENCES staff_member (id),
  day            TEXT NOT NULL,
  status         TEXT NOT NULL CHECK (status IN ('present', 'absent', 'leave', 'sick', 'off')),
  overtime_hours REAL NOT NULL DEFAULT 0 CHECK (overtime_hours >= 0 AND overtime_hours <= 24),
  updated_at     INTEGER NOT NULL,
  UNIQUE (staff_id, day)
);
CREATE TRIGGER attendance_paid_month BEFORE INSERT ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month = substr(new.day, 1, 7) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;
CREATE TRIGGER attendance_paid_month_change BEFORE UPDATE ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month IN (substr(old.day, 1, 7), substr(new.day, 1, 7)) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;
CREATE TRIGGER attendance_paid_month_delete BEFORE DELETE ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month = substr(old.day, 1, 7) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;

-- Pay given ahead (W1-SA000001): an expense under Salaries, taken back by the next payroll that is paid.
CREATE TABLE salary_advance (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  staff_id   TEXT NOT NULL REFERENCES staff_member (id),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  expense_id TEXT NOT NULL UNIQUE REFERENCES expense (id),
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  note       TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE TRIGGER salary_advance_no_update BEFORE UPDATE ON salary_advance BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER salary_advance_no_delete BEFORE DELETE ON salary_advance BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;

-- A month's payroll. A draft can be worked out again as often as needed; once paid it never changes.
CREATE TABLE payroll_run (
  id                   TEXT PRIMARY KEY,
  month                TEXT NOT NULL UNIQUE CHECK (month GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]'),
  working_days         INTEGER NOT NULL DEFAULT 26 CHECK (working_days BETWEEN 1 AND 31),
  deduct_absence       INTEGER NOT NULL DEFAULT 0 CHECK (deduct_absence IN (0, 1)),
  status               TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'paid')),
  prepared_at          INTEGER NOT NULL,
  prepared_by          TEXT NOT NULL REFERENCES app_user (id),
  paid_at              INTEGER,
  paid_day             TEXT,
  paid_by              TEXT REFERENCES app_user (id),
  salaries_expense_id  TEXT REFERENCES expense (id),
  statutory_expense_id TEXT REFERENCES expense (id),
  updated_at           INTEGER NOT NULL
);
CREATE TRIGGER payroll_run_paid_stays BEFORE UPDATE ON payroll_run WHEN old.status = 'paid' BEGIN
  SELECT RAISE(ABORT, 'a paid payroll is never changed');
END;
CREATE TRIGGER payroll_run_paid_kept BEFORE DELETE ON payroll_run WHEN old.status = 'paid' BEGIN
  SELECT RAISE(ABORT, 'a paid payroll is never changed');
END;

CREATE TABLE payroll_line (
  id             TEXT PRIMARY KEY,
  run_id         TEXT NOT NULL REFERENCES payroll_run (id),
  staff_id       TEXT NOT NULL REFERENCES staff_member (id),
  name           TEXT NOT NULL,
  job            TEXT NOT NULL DEFAULT '',
  basic          INTEGER NOT NULL,
  allowances     INTEGER NOT NULL,
  overtime_hours REAL NOT NULL DEFAULT 0,
  overtime       INTEGER NOT NULL,
  unpaid_days    INTEGER NOT NULL,
  absence        INTEGER NOT NULL,
  gross          INTEGER NOT NULL,
  paye           INTEGER NOT NULL,
  nssf_employee  INTEGER NOT NULL,
  nssf_employer  INTEGER NOT NULL,
  advances       INTEGER NOT NULL,
  net            INTEGER NOT NULL,
  present        INTEGER NOT NULL DEFAULT 0,
  leave          INTEGER NOT NULL DEFAULT 0,
  UNIQUE (run_id, staff_id),
  CHECK (gross = basic + allowances + overtime - absence),
  CHECK (net = gross - paye - nssf_employee - advances)
);
CREATE TRIGGER payroll_line_paid_in BEFORE INSERT ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = new.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
CREATE TRIGGER payroll_line_paid_change BEFORE UPDATE ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
CREATE TRIGGER payroll_line_paid_out BEFORE DELETE ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;

-- The advances a run takes back. An advance is taken back by one paid run only.
CREATE TABLE payroll_advance (
  run_id     TEXT NOT NULL REFERENCES payroll_run (id),
  advance_id TEXT NOT NULL REFERENCES salary_advance (id),
  PRIMARY KEY (run_id, advance_id)
);
CREATE TRIGGER payroll_advance_paid_in BEFORE INSERT ON payroll_advance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = new.run_id AND status = 'paid')
  OR EXISTS (SELECT 1 FROM payroll_advance pa JOIN payroll_run r ON r.id = pa.run_id
             WHERE pa.advance_id = new.advance_id AND r.status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that advance was already taken back');
END;
CREATE TRIGGER payroll_advance_paid_out BEFORE DELETE ON payroll_advance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
''',
  // 020-care-storage-calendar-notes.sql
  r'''
-- Refill reminders, debt reminders, the cold-chain log, outside weather, the team calendar, notes and SOPs, and the
-- drug quiz.

-- How often a chronic medicine is bought again (days); NULL: not a repeat medicine.
ALTER TABLE product ADD COLUMN refill_days INTEGER CHECK (refill_days IS NULL OR refill_days BETWEEN 1 AND 365);
-- How often a prescription is refilled (days); NULL: no refills.
ALTER TABLE prescription ADD COLUMN refill_days INTEGER CHECK (refill_days IS NULL OR refill_days BETWEEN 1 AND 365);

-- A reminder sent to a customer by WhatsApp or SMS, kept so the list can say when they were last reminded.
CREATE TABLE customer_reminder (
  id          TEXT PRIMARY KEY,
  customer_id TEXT NOT NULL REFERENCES customer (id),
  kind        TEXT NOT NULL CHECK (kind IN ('refill', 'debt')),
  channel     TEXT NOT NULL CHECK (channel IN ('whatsapp', 'sms')),
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id)
);
CREATE INDEX customer_reminder_customer ON customer_reminder (customer_id, kind, at);
CREATE TRIGGER customer_reminder_no_update BEFORE UPDATE ON customer_reminder BEGIN SELECT RAISE(ABORT, 'reminders are never changed'); END;
CREATE TRIGGER customer_reminder_no_delete BEFORE DELETE ON customer_reminder BEGIN SELECT RAISE(ABORT, 'reminders are never changed'); END;

-- Room, fridge and store temperatures for the cold chain, per branch. A reading is never changed; it can be struck
-- out with a reason, and stays on record.
CREATE TABLE storage_reading (
  id           TEXT PRIMARY KEY,
  branch_id    TEXT NOT NULL,
  place        TEXT NOT NULL CHECK (place IN ('room', 'fridge', 'store', 'outside')),
  temp_tenths  INTEGER NOT NULL CHECK (temp_tenths BETWEEN -400 AND 700), -- 4.5 C is 45
  humidity     INTEGER CHECK (humidity IS NULL OR humidity BETWEEN 0 AND 100),
  in_range     INTEGER NOT NULL CHECK (in_range IN (0, 1)),
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  struck_at    INTEGER,
  struck_by    TEXT REFERENCES app_user (id),
  struck_why   TEXT NOT NULL DEFAULT ''
);
CREATE INDEX storage_reading_at ON storage_reading (branch_id, at);
CREATE TRIGGER storage_reading_kept BEFORE UPDATE ON storage_reading
WHEN old.struck_at IS NOT NULL OR new.id <> old.id OR new.place <> old.place OR new.temp_tenths <> old.temp_tenths
  OR new.humidity IS NOT old.humidity OR new.in_range <> old.in_range OR new.at <> old.at OR new.user_id <> old.user_id
  OR new.struck_at IS NULL OR trim(new.struck_why) = '' BEGIN
  SELECT RAISE(ABORT, 'a reading is never changed, only struck out once with a reason');
END;
CREATE TRIGGER storage_reading_no_delete BEFORE DELETE ON storage_reading BEGIN SELECT RAISE(ABORT, 'readings are kept'); END;

-- Outside weather, one record per branch every six hours (slot 2026-12-13T06).
CREATE TABLE weather_log (
  branch_id   TEXT NOT NULL,
  slot        TEXT NOT NULL,
  temp_tenths INTEGER NOT NULL,
  humidity    INTEGER,
  rain_pct    INTEGER,
  summary     TEXT NOT NULL DEFAULT '',
  at          INTEGER NOT NULL,
  PRIMARY KEY (branch_id, slot)
);

-- Team events on the calendar. Refills and expiries are worked out, not stored.
CREATE TABLE calendar_event (
  id           TEXT PRIMARY KEY,
  title        TEXT NOT NULL CHECK (trim(title) <> '' AND length(title) <= 120),
  day          TEXT NOT NULL,
  start_time   TEXT, -- HH:MM; NULL: all day
  end_time     TEXT,
  repeat       TEXT NOT NULL DEFAULT 'none' CHECK (repeat IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  repeat_until TEXT,
  notes        TEXT NOT NULL DEFAULT '' CHECK (length(notes) <= 1000),
  created_by   TEXT NOT NULL REFERENCES app_user (id),
  deleted      INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  updated_at   INTEGER NOT NULL,
  CHECK (end_time IS NULL OR start_time IS NOT NULL),
  CHECK (repeat_until IS NULL OR repeat_until >= day)
);
CREATE INDEX calendar_event_day ON calendar_event (day);
CREATE TRIGGER calendar_event_no_delete BEFORE DELETE ON calendar_event BEGIN SELECT RAISE(ABORT, 'events are marked deleted, not removed'); END;

-- Notes and SOPs: pages under pages, each a list of blocks kept as JSON.
CREATE TABLE note_page (
  id         TEXT PRIMARY KEY,
  parent_id  TEXT REFERENCES note_page (id),
  title      TEXT NOT NULL DEFAULT '' CHECK (length(title) <= 120),
  icon       TEXT NOT NULL DEFAULT 'page',
  cover      TEXT NOT NULL DEFAULT '',
  blocks     TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(blocks) AND length(blocks) <= 200000),
  position   INTEGER NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL REFERENCES app_user (id),
  deleted    INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  updated_at INTEGER NOT NULL,
  CHECK (parent_id IS NULL OR parent_id <> id)
);
CREATE INDEX note_page_parent ON note_page (parent_id, position);
CREATE TRIGGER note_page_no_delete BEFORE DELETE ON note_page BEGIN SELECT RAISE(ABORT, 'pages are marked deleted, not removed'); END;

-- Drug quiz results, for the team board.
CREATE TABLE quiz_result (
  id      TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES app_user (id),
  score   INTEGER NOT NULL CHECK (score >= 0),
  total   INTEGER NOT NULL CHECK (total > 0 AND score <= total),
  source  TEXT NOT NULL DEFAULT 'offline',
  at      INTEGER NOT NULL,
  day     TEXT NOT NULL
);
CREATE TRIGGER quiz_result_no_update BEFORE UPDATE ON quiz_result BEGIN SELECT RAISE(ABORT, 'quiz results are never changed'); END;
CREATE TRIGGER quiz_result_no_delete BEFORE DELETE ON quiz_result BEGIN SELECT RAISE(ABORT, 'quiz results are never changed'); END;
''',
  // 021-crash-reports.sql
  r'''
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
''',
  // 022-speed-indexes.sql
  r'''
-- Indexes for a pharmacy with years of sales: the cost of each sold line (sales lines, returns), a medicine's
-- history and rate of sale (reorder, weekly, stock pages) and the day-by-day reports (stock sheet, cash book).
-- Only indexes: no table or row changes.
CREATE INDEX stock_movement_line ON stock_movement (line_id) WHERE line_id IS NOT NULL;
CREATE INDEX stock_movement_product_day ON stock_movement (product_id, day);
CREATE INDEX stock_movement_day ON stock_movement (day);
CREATE INDEX sale_line_product ON sale_line (product_id);
CREATE INDEX sale_return_day ON sale_return (day);
CREATE INDEX purchase_day ON purchase (day);
''',
  // 023-register-before-sale.sql
  r'''
-- A controlled medicine is not charged until the register details are in: the patient's ID or phone and the
-- number on the prescription join what a prescription already held.
ALTER TABLE prescription ADD COLUMN patient_id TEXT NOT NULL DEFAULT '';
ALTER TABLE prescription ADD COLUMN rx_no TEXT NOT NULL DEFAULT '';
''',
  // 024-sale-edits.sql
  r'''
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
''',
  // 025-prescription-status.sql
  r'''
-- Prescriptions get a life of their own: one can be brought in and wait (pending) before it is dispensed, it can
-- allow refills, and it is closed (completed) or cancelled. Nothing is ever changed: each step is a new row.
ALTER TABLE prescription ADD COLUMN diagnosis TEXT NOT NULL DEFAULT '';
ALTER TABLE prescription ADD COLUMN refills_allowed INTEGER NOT NULL DEFAULT 0 CHECK (refills_allowed BETWEEN 0 AND 12);
ALTER TABLE prescription ADD COLUMN refill_of TEXT REFERENCES prescription (id); -- this sale refilled that prescription
ALTER TABLE prescription ADD COLUMN pending_id TEXT;                             -- dispensed from that waiting prescription
CREATE INDEX prescription_refill_of ON prescription (refill_of);

-- A prescription brought in and not dispensed yet: waiting for stock, for money or for the patient to come back.
CREATE TABLE rx_pending (
  id              TEXT PRIMARY KEY,
  patient         TEXT NOT NULL CHECK (length(patient) >= 2),
  patient_id      TEXT NOT NULL DEFAULT '', -- national ID or phone
  customer_id     TEXT REFERENCES customer (id),
  prescriber      TEXT NOT NULL CHECK (length(prescriber) >= 2),
  prescriber_reg  TEXT NOT NULL DEFAULT '',
  rx_no           TEXT NOT NULL DEFAULT '',
  facility        TEXT NOT NULL DEFAULT '',
  issued_on       TEXT NOT NULL,
  diagnosis       TEXT NOT NULL DEFAULT '',
  refills_allowed INTEGER NOT NULL DEFAULT 0 CHECK (refills_allowed BETWEEN 0 AND 12),
  refill_days     INTEGER CHECK (refill_days IS NULL OR refill_days BETWEEN 1 AND 365),
  note            TEXT NOT NULL DEFAULT '',
  at              INTEGER NOT NULL,
  user_id         TEXT NOT NULL REFERENCES app_user (id)
);
CREATE TABLE rx_pending_line (
  id         TEXT PRIMARY KEY,
  pending_id TEXT NOT NULL REFERENCES rx_pending (id),
  line_no    INTEGER NOT NULL,
  product_id TEXT NOT NULL REFERENCES product (id),
  qty        INTEGER NOT NULL CHECK (qty > 0), -- single units
  directions TEXT NOT NULL DEFAULT ''
);
CREATE INDEX rx_pending_line_pending ON rx_pending_line (pending_id);

-- What happened to a prescription: a waiting one dispensed or cancelled; a dispensed one closed early or cancelled.
CREATE TABLE rx_status (
  id      TEXT PRIMARY KEY,
  rx_id   TEXT NOT NULL,  -- rx_pending.id or prescription.id
  status  TEXT NOT NULL CHECK (status IN ('dispensed', 'completed', 'cancelled')),
  sale_id TEXT REFERENCES sale (id),
  at      INTEGER NOT NULL,
  user_id TEXT NOT NULL REFERENCES app_user (id),
  reason  TEXT NOT NULL DEFAULT ''
);
CREATE INDEX rx_status_rx ON rx_status (rx_id);

CREATE TRIGGER rx_pending_no_update BEFORE UPDATE ON rx_pending BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER rx_pending_no_delete BEFORE DELETE ON rx_pending BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER rx_pending_line_no_update BEFORE UPDATE ON rx_pending_line BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER rx_pending_line_no_delete BEFORE DELETE ON rx_pending_line BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER rx_status_no_update BEFORE UPDATE ON rx_status BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
CREATE TRIGGER rx_status_no_delete BEFORE DELETE ON rx_status BEGIN SELECT RAISE(ABORT, 'prescriptions are never changed'); END;
''',
  // 026-records-roles-recounts.sql
  r'''
-- More about each client and supplier; roles beyond the four built in; a closed shift's count put right.

-- Clients: how to reach them, who they are, and the insurer they usually come with.
ALTER TABLE customer ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE customer ADD COLUMN address TEXT NOT NULL DEFAULT '';
ALTER TABLE customer ADD COLUMN birth_date TEXT;                                   -- YYYY-MM-DD
ALTER TABLE customer ADD COLUMN kind TEXT NOT NULL DEFAULT 'person'
  CHECK (kind IN ('person', 'business', 'facility'));                               -- a person, a company, a clinic
ALTER TABLE customer ADD COLUMN insurer_id TEXT REFERENCES insurer (id);            -- offered first at the till

-- Suppliers: the person to ask for, and their tax number.
ALTER TABLE supplier ADD COLUMN contact TEXT NOT NULL DEFAULT '';
ALTER TABLE supplier ADD COLUMN tin TEXT NOT NULL DEFAULT '';

-- A person's role can be one the administrator made (Manager, Dispenser, or a copy of another). Its permissions are
-- kept with the settings; the built-in role stays in app_user.role as the one it was made from.
ALTER TABLE app_user ADD COLUMN custom_role TEXT;

-- A closed shift's cash count, put right with a reason. The latest recount stands in place of the count; the shift
-- itself is never changed.
CREATE TABLE shift_recount (
  id       TEXT PRIMARY KEY,
  shift_id TEXT NOT NULL REFERENCES shift (id),
  counted  INTEGER NOT NULL CHECK (counted >= 0),
  reason   TEXT NOT NULL CHECK (length(reason) BETWEEN 3 AND 200),
  at       INTEGER NOT NULL,
  user_id  TEXT NOT NULL REFERENCES app_user (id)
);
CREATE INDEX shift_recount_shift ON shift_recount (shift_id);
CREATE TRIGGER shift_recount_no_update BEFORE UPDATE ON shift_recount BEGIN SELECT RAISE(ABORT, 'a recount is never changed'); END;
CREATE TRIGGER shift_recount_no_delete BEFORE DELETE ON shift_recount BEGIN SELECT RAISE(ABORT, 'a recount is never changed'); END;
''',
  // 027-team-chat.sql
  r'''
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
''',
  // 028-rxpos-loyalty.sql
  r'''
-- Loyalty shared with the RxPOS apps, through the RxPOS link. Points a client earned and spent on a sale made at an
-- RxPOS till count in their balance here (one row per RxPOS sale, kept up to date when that sale is refunded), and a
-- voucher used at an RxPOS till cannot be used here again.
CREATE TABLE outside_points (
  id          TEXT PRIMARY KEY,                     -- the RxPOS sale
  customer_id TEXT NOT NULL REFERENCES customer (id),
  points      INTEGER NOT NULL,                     -- earned less spent; 0 once the sale was refunded
  ref         TEXT NOT NULL DEFAULT '',             -- the RxPOS sale's number
  at          INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL
);
CREATE INDEX outside_points_customer ON outside_points (customer_id);

CREATE TABLE voucher_outside_use (
  voucher_id TEXT PRIMARY KEY REFERENCES voucher (id),
  at         INTEGER NOT NULL,
  ref        TEXT NOT NULL DEFAULT ''                -- the RxPOS sale's number
);
CREATE TRIGGER voucher_use_not_outside BEFORE INSERT ON voucher_use
WHEN EXISTS (SELECT 1 FROM voucher_outside_use WHERE voucher_id = new.voucher_id) BEGIN
  SELECT RAISE(ABORT, 'that voucher was already used at an RxPOS till');
END;
''',
  // 029-held-sale-slips.sql
  r'''
-- Sales slips across tills, shared with the RxPOS apps (their held-sale "drafts") through the RxPOS link. A held sale
-- has a slip code (S- and six letters, worked out from its id the way the RxPOS apps do), so a customer can carry the
-- slip to any counter. sent_at is set when the RxPOS cloud has the held sale; a held sale taken back or thrown away
-- the RxPOS cloud had leaves a line in held_sale_gone until the RxPOS cloud has been told.
ALTER TABLE held_sale ADD COLUMN sent_at INTEGER;
ALTER TABLE held_sale ADD COLUMN held_by TEXT NOT NULL DEFAULT '';  -- who held it at an RxPOS till ('' when held here)
CREATE INDEX held_sale_waiting ON held_sale (at) WHERE sent_at IS NULL;

CREATE TABLE held_sale_gone (
  id      TEXT PRIMARY KEY,
  at      INTEGER NOT NULL,
  sent_at INTEGER
);
CREATE TRIGGER held_sale_goes AFTER DELETE ON held_sale WHEN old.sent_at IS NOT NULL BEGIN
  INSERT OR REPLACE INTO held_sale_gone (id, at, sent_at)
  VALUES (old.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER), NULL);
END;
''',
  // 030-rxpos-accounts.sql
  r'''
-- People sign in with their RxPOS accounts (email or username and password), as in the RxPOS apps. Accounts are made in
-- RxPOS: staff by the pharmacy's administrator, administrators by the RxPOS owner; they come down with the link.
-- rxpos_role is the role RxPOS gives them. pass_hash and pass_salt are this computer's own check of the password, made
-- when the person signs in online here, so they can sign in again without the internet (the RxPOS cloud never sends a
-- password or its hash). signed_in_at puts the people who sign in here first on the sign-in screen.
ALTER TABLE app_user ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE app_user ADD COLUMN username TEXT NOT NULL DEFAULT '';
ALTER TABLE app_user ADD COLUMN rxpos_role TEXT;
ALTER TABLE app_user ADD COLUMN pass_hash TEXT;
ALTER TABLE app_user ADD COLUMN pass_salt TEXT;
ALTER TABLE app_user ADD COLUMN signed_in_at INTEGER;
''',
  // 031-kit-deleted.sql
  r'''
-- A kit can be deleted, as in RxPOS: it is no longer sold or listed, and its past sales and the stock its medicines
-- used stay as they are (the kit's product row stays for them, switched off).
ALTER TABLE kit ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0;
''',
  // 032-vat-categories.sql
  r'''
-- VAT by category, as in RxPOS (and URA EFRIS): each medicine is standard-rated, zero-rated or exempt, and the
-- pharmacy has one standard rate (Settings). tax_category NULL: not classified yet, so the pharmacy's default for
-- unclassified medicines applies. vat_rate_bp stays as the rate each medicine carries now, worked out from the two.
-- Each sale line keeps the category it was sold under, for VAT by category in the reports and the RxPOS apps.
-- A medicine that had VAT becomes standard-rated and one without becomes exempt, so no price or sale changes.
ALTER TABLE product ADD COLUMN tax_category TEXT CHECK (tax_category IN ('standard', 'zero', 'exempt'));
ALTER TABLE sale_line ADD COLUMN tax_category TEXT;
UPDATE product SET tax_category = CASE WHEN vat_rate_bp > 0 THEN 'standard' ELSE 'exempt' END;
INSERT OR IGNORE INTO setting (key, value, updated_at)
  SELECT 'vat.standard_bp', CAST(vat_rate_bp AS TEXT), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)
  FROM product WHERE vat_rate_bp > 0 GROUP BY vat_rate_bp ORDER BY COUNT(*) DESC LIMIT 1;
UPDATE product SET vat_rate_bp = COALESCE((SELECT CAST(value AS INTEGER) FROM setting WHERE key = 'vat.standard_bp'), 1800)
  WHERE tax_category = 'standard';
''',
  // 033-loss-approver.sql
  r'''
-- Who approved a stock loss over the limit with their PIN (Reports > Stock losses, "Approved by", as in RxPOS).
-- Before this step it was only written in the audit log.
ALTER TABLE stock_adjust ADD COLUMN approver_id TEXT REFERENCES app_user (id);
ALTER TABLE stock_count ADD COLUMN approver_id TEXT REFERENCES app_user (id);
''',
  // 034-payment-names.sql
  r'''
-- The name a payment method has at this pharmacy ("MTN MoMo", "Airtel Money", "Bank transfer"), as RxPOS's payment
-- methods by name and type. method stays the type (cash, mobile_money, card, credit); '' means the type's own name.
ALTER TABLE payment ADD COLUMN label TEXT NOT NULL DEFAULT '';
''',
  // 035-client-type.sql
  r'''
-- A client's type as RxPOS keeps it (Customers > Type): retail, wholesale, clinic (Clinic / Hospital) or insurance;
-- '' when none is set. The kind (a person, a business, a clinic) stays as it was.
ALTER TABLE customer ADD COLUMN client_type TEXT NOT NULL DEFAULT ''
  CHECK (client_type IN ('', 'retail', 'wholesale', 'clinic', 'insurance'));
''',
  // 036-count-scope.sql
  r'''
-- What a stock count covers, as RxPOS's "New stock count" offers: everything in stock, one shelf, one formulation,
-- expiring stock, the highest value items, a random spot check, or scan as you go. The medicines it covers are listed
-- when it starts; a full count lists none and covers all.
ALTER TABLE stock_count ADD COLUMN scope TEXT NOT NULL DEFAULT 'all'
  CHECK (scope IN ('all', 'shelf', 'form', 'expiring', 'value', 'random', 'empty'));
ALTER TABLE stock_count ADD COLUMN scope_label TEXT NOT NULL DEFAULT '';
CREATE TABLE stock_count_item (
  count_id   TEXT NOT NULL REFERENCES stock_count (id),
  product_id TEXT NOT NULL REFERENCES product (id),
  PRIMARY KEY (count_id, product_id)
);
''',
  // 037-rxpos-records.sql
  r'''
-- Everything the RxPOS cloud sends, kept as it came: one row per record of each of RxPOS's tables (products, sales,
-- shifts, banks, payroll and the rest), its newest copy. RxPos Pro's own tables are still filled from the kinds it
-- uses; this keeps the rest, so nothing made in the RxPOS apps is lost here. Secrets (password hashes, PINs) are left
-- out before a record is kept.
CREATE TABLE rxpos_record (
  t       TEXT NOT NULL,
  id      TEXT NOT NULL,
  rec     TEXT NOT NULL DEFAULT '{}',
  at      INTEGER NOT NULL DEFAULT 0,
  deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (t, id)
);
CREATE INDEX rxpos_record_t ON rxpos_record (t, at);
''',
  // 038-one-product.sql
  r'''
-- RxPos Pro and the pharmacy's other tills are one product: nothing here names another app. The person that work from
-- the other tills is put under, a voucher already used elsewhere, slips held at another till and files in the team
-- chat are worded so. Records that are never changed (payments, expenses, stock movements) keep the words they had.
UPDATE app_user SET name = 'Other tills' WHERE id = 'rxpos-link' AND name = 'RxPOS apps';
DROP TRIGGER voucher_use_not_outside;
CREATE TRIGGER voucher_use_not_outside BEFORE INSERT ON voucher_use
WHEN EXISTS (SELECT 1 FROM voucher_outside_use WHERE voucher_id = new.voucher_id) BEGIN
  SELECT RAISE(ABORT, 'that voucher was already used at another till');
END;
UPDATE held_sale SET held_by = replace(held_by, ' at RxPOS', ' at another till') WHERE held_by LIKE '% at RxPOS';
UPDATE team_message SET text = replace(text, ' in RxPOS]', ' at another till]') WHERE text LIKE '% in RxPOS]';
''',
  // 039-team-chat-more.sql
  r'''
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
''',
  // 040-user-deleted.sql
  r'''
-- A user deleted on the Users page, as RxPOS deletes one: they can no longer sign in on any device, and their past
-- sales stay in the records under their name. The row stays so those records keep their name; lists leave it out.
ALTER TABLE app_user ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0;
''',
  // 041-rxpos-owed.sql
  r'''
-- What clients and insurers owe on the sales made at the pharmacy's other tills, as the RxPOS apps count it
-- (src/insurance.ts clientOwes and insurerShare): the total less what was paid less the insurer's share for the client,
-- and the insurer's share for the insurer; nothing for a sale refunded whole. One row per sale kept in rxpos_record, so
-- a client's balance and credit limit here agree with every other till. Kept up to date by lib/sync/rxpos_link.dart.
CREATE TABLE rxpos_owed (
  id          TEXT PRIMARY KEY,
  customer_id TEXT,
  client      INTEGER NOT NULL DEFAULT 0,
  insurer_id  TEXT,
  insurer     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX rxpos_owed_customer ON rxpos_owed (customer_id);
CREATE INDEX rxpos_owed_insurer ON rxpos_owed (insurer_id);
INSERT INTO rxpos_owed (id, customer_id, client, insurer_id, insurer)
SELECT id, customer_id,
  CASE WHEN refunded THEN 0 ELSE CAST(ROUND(total - paid - share) AS INTEGER) END,
  insurer_id,
  CASE WHEN refunded THEN 0 ELSE CAST(ROUND(share) AS INTEGER) END
FROM (
  SELECT id,
    NULLIF(NULLIF(json_extract(rec, '$.customerId'), 'walk-in'), '') AS customer_id,
    COALESCE(json_extract(rec, '$.status') = 'refunded', 0) AS refunded,
    COALESCE(CAST(json_extract(rec, '$.total') AS REAL), 0) AS total,
    COALESCE(CAST(json_extract(rec, '$.paid') AS REAL), CAST(json_extract(rec, '$.total') AS REAL), 0) AS paid,
    CASE WHEN json_type(rec, '$.insurance') = 'object' THEN json_extract(rec, '$.insurance.insurerId') END AS insurer_id,
    CASE WHEN json_type(rec, '$.insurance') <> 'object' OR json_type(rec, '$.insurance') IS NULL THEN 0
      WHEN json_extract(rec, '$.returnOf') IS NOT NULL THEN MIN(0, COALESCE(CAST(json_extract(rec, '$.insurance.share') AS REAL), 0))
      ELSE MAX(0, COALESCE(CAST(json_extract(rec, '$.insurance.share') AS REAL), 0)) END AS share
  FROM rxpos_record WHERE t = 'sales' AND deleted = 0
);

-- A client's debt counts credit sales made at other tills too. Payments the cloud brings are always taken,
-- since the till that took them already checked them.
DROP TRIGGER customer_payment_not_more_than_owed;
CREATE TRIGGER customer_payment_not_more_than_owed BEFORE INSERT ON customer_payment
WHEN new.user_id <> 'rxpos-link' AND new.amount > (
    (SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale s ON s.id = p.sale_id
      WHERE s.customer_id = new.customer_id AND p.method = 'credit')
  - (SELECT COALESCE(SUM(rp.amount), 0) FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id
      JOIN sale s ON s.id = r.sale_id WHERE s.customer_id = new.customer_id AND rp.method = 'credit')
  - (SELECT COALESCE(SUM(amount), 0) FROM customer_payment WHERE customer_id = new.customer_id)
  + (SELECT COALESCE(SUM(o.client), 0) FROM rxpos_owed o WHERE o.customer_id = new.customer_id
      AND NOT EXISTS (SELECT 1 FROM sale WHERE id = o.id) AND NOT EXISTS (SELECT 1 FROM sale_return WHERE id = o.id))) BEGIN
  SELECT RAISE(ABORT, 'more than the customer owes');
END;
''',
  // 042-rxpos-takings.sql
  r'''
-- The money taken and paid back by the sales made at the pharmacy's other tills, one row per tender, as the RxPOS
-- apps' cash book counts it (src/finance.ts ledger, src/tenders.ts tendersOf): a sale's takings into the account each
-- tender names, a credit note's money paid back, and a sale refunded whole paid back again. Credit is owed, not paid,
-- so it has no row. Read from rxpos_record, so it is always as the cloud last sent it; this till's own sales and returns
-- are left out where the ledger reads it (lib/data/money.dart).
CREATE VIEW rxpos_takings AS
WITH s AS (
  SELECT id, rec,
    COALESCE(json_extract(rec, '$.number'), '') AS number,
    json_extract(rec, '$.customerName') AS client,
    json_extract(rec, '$.returnOf') AS return_of,
    json_extract(rec, '$.returnOfNumber') AS return_of_number,
    COALESCE(json_extract(rec, '$.status') = 'refunded', 0) AS refunded,
    json_extract(rec, '$.date') AS sold,
    COALESCE(json_extract(rec, '$.refundedAt'), json_extract(rec, '$.date')) AS refunded_at,
    json_extract(rec, '$.bankId') AS bank_id,
    COALESCE(json_type(rec, '$.payments') = 'array' AND json_array_length(rec, '$.payments') > 0, 0) AS split
  FROM rxpos_record
  WHERE t = 'sales' AND deleted = 0 AND COALESCE(json_extract(rec, '$.imported'), 0) = 0 AND json_extract(rec, '$.date') IS NOT NULL
),
tender AS (
  SELECT s.id, s.number, s.client, s.return_of, s.return_of_number, s.refunded, s.sold, s.refunded_at, s.split,
    COALESCE(json_extract(p.value, '$.method'), 'Other') AS method,
    COALESCE(json_extract(p.value, '$.type'), CASE WHEN lower(json_extract(p.value, '$.method')) = 'cash' THEN 'cash' ELSE 'other' END) AS type,
    CAST(ROUND(CAST(json_extract(p.value, '$.amount') AS REAL)) AS INTEGER) AS amount,
    COALESCE(json_extract(p.value, '$.bankId'), s.bank_id) AS bank_id
  FROM s, json_each(s.rec, '$.payments') p
  WHERE s.split AND COALESCE(json_extract(p.value, '$.type'), '') <> 'credit'
  UNION ALL
  SELECT id, number, client, return_of, return_of_number, refunded, sold, refunded_at, split,
    CASE WHEN lower(COALESCE(json_extract(rec, '$.payment'), 'Cash')) = 'credit' THEN 'Cash' ELSE COALESCE(json_extract(rec, '$.payment'), 'Cash') END,
    CASE WHEN lower(COALESCE(json_extract(rec, '$.payment'), 'Cash')) IN ('credit', 'cash') THEN 'cash' ELSE 'other' END,
    CAST(ROUND(COALESCE(CAST(json_extract(rec, '$.paid') AS REAL), CAST(json_extract(rec, '$.total') AS REAL), 0)) AS INTEGER),
    bank_id
  FROM s WHERE NOT s.split
),
entry AS (
  SELECT id, sold AS at_iso, 'Return ' || number || ' of ' || COALESCE(return_of_number, 'a sale') || ' (another till)' AS what,
    'Refunds' AS kind, 0 AS i, -amount AS o, method, type, bank_id
  FROM tender WHERE return_of IS NOT NULL AND amount <> 0
  UNION ALL
  SELECT id, sold, 'Sale ' || number || COALESCE(' · ' || client, '') || ' (another till)', 'Sales', amount, 0, method, type, bank_id
  FROM tender WHERE return_of IS NULL AND amount > 0
  UNION ALL
  SELECT id, refunded_at, 'Refund of sale ' || number || ' (another till)', 'Refunds', 0, amount, method, type, bank_id
  FROM tender WHERE return_of IS NULL AND refunded AND amount > 0
)
SELECT id AS sale_id,
  date(at_iso, 'localtime') AS day,
  CAST(ROUND((julianday(at_iso) - 2440587.5) * 86400000) AS INTEGER) AS at,
  what, kind, i, o,
  CASE
    WHEN bank_id = 'cash-drawer' THEN 'acct-cash'
    WHEN bank_id IS NOT NULL AND EXISTS (SELECT 1 FROM money_account WHERE id = bank_id) THEN bank_id
    WHEN type = 'cash' OR lower(method) = 'cash' THEN 'acct-cash'
    WHEN lower(method) IN ('mobile money', 'momo', 'mtn momo', 'airtel money') OR type = 'momo' THEN 'acct-momo'
    ELSE 'acct-bank'
  END AS account
FROM entry;
''',
];

/// The data version a database is at after every step (PRAGMA user_version).
const schemaVersion = 42;
