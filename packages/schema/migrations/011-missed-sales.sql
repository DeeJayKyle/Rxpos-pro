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
