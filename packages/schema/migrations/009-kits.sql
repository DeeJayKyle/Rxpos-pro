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
