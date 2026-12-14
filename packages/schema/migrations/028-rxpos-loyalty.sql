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
