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
