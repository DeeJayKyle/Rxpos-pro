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
