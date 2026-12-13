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
