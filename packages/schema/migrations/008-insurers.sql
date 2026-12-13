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
