// Generated from packages/schema/schema.sql by tool/sync_schema.sh. Do not edit: change the .sql file and run the script.
// test/schema_test.dart checks the two match.

const schemaVersion = 1;

const schemaSql = r'''
-- RxPos Pro data model, version 1. The one source for every app (see docs/data-model.md).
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
''';
