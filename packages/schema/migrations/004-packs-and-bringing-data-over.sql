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
