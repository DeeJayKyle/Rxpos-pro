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
