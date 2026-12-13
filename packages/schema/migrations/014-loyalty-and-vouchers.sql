-- Loyalty points and vouchers. A client's points are never stored as a balance: they are the sum of the entries made
-- by their sales and returns, so two tills can never disagree. Rewards come off a sale inside its discount, and
-- sale_reward says how much of that discount was a reward rather than staff discount.

CREATE TABLE voucher (
  id           TEXT PRIMARY KEY,
  code         TEXT NOT NULL UNIQUE CHECK (code GLOB 'V-[A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9][A-Z2-9]'),
  worth        INTEGER NOT NULL CHECK (worth > 0),
  expires      TEXT,                                  -- last day it can be used; NULL: no end
  customer_id  TEXT REFERENCES customer (id),         -- NULL: anyone
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  created_at   INTEGER NOT NULL,
  created_by   TEXT NOT NULL REFERENCES app_user (id),
  cancelled_at INTEGER,
  cancelled_by TEXT REFERENCES app_user (id)
);
CREATE INDEX voucher_customer ON voucher (customer_id);
CREATE TRIGGER voucher_no_delete BEFORE DELETE ON voucher BEGIN SELECT RAISE(ABORT, 'a voucher is never deleted: cancel it'); END;
-- The only change a voucher takes is being cancelled, once.
CREATE TRIGGER voucher_only_cancel BEFORE UPDATE ON voucher
WHEN old.cancelled_at IS NOT NULL OR new.cancelled_at IS NULL OR new.cancelled_by IS NULL
  OR new.id IS NOT old.id OR new.code IS NOT old.code OR new.worth IS NOT old.worth OR new.expires IS NOT old.expires
  OR new.customer_id IS NOT old.customer_id OR new.note IS NOT old.note OR new.created_at IS NOT old.created_at
  OR new.created_by IS NOT old.created_by BEGIN
  SELECT RAISE(ABORT, 'a voucher can only be cancelled, once');
END;

-- A voucher is used once. The use goes only when everything on that sale has come back (a void or a full return),
-- which makes the voucher good again.
CREATE TABLE voucher_use (
  voucher_id TEXT PRIMARY KEY REFERENCES voucher (id),
  sale_id    TEXT NOT NULL REFERENCES sale (id),
  at         INTEGER NOT NULL
);
CREATE TRIGGER voucher_use_live BEFORE INSERT ON voucher_use
WHEN EXISTS (SELECT 1 FROM voucher WHERE id = new.voucher_id AND cancelled_at IS NOT NULL) BEGIN
  SELECT RAISE(ABORT, 'that voucher was cancelled');
END;
CREATE TRIGGER voucher_use_no_update BEFORE UPDATE ON voucher_use BEGIN SELECT RAISE(ABORT, 'a voucher use is never changed'); END;
CREATE TRIGGER voucher_use_back_only BEFORE DELETE ON voucher_use
WHEN EXISTS (
  SELECT 1 FROM sale_line sl WHERE sl.sale_id = old.sale_id
    AND sl.qty > (SELECT COALESCE(SUM(rl.qty), 0) FROM return_line rl WHERE rl.sale_line_id = sl.id)
) BEGIN
  SELECT RAISE(ABORT, 'a voucher comes back only when the whole sale has come back');
END;

CREATE TABLE sale_reward (
  sale_id    TEXT NOT NULL REFERENCES sale (id),
  kind       TEXT NOT NULL CHECK (kind IN ('voucher', 'points')),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  points     INTEGER CHECK ((kind = 'points' AND points > 0) OR (kind = 'voucher' AND points IS NULL)),
  voucher_id TEXT REFERENCES voucher (id) CHECK ((kind = 'voucher') = (voucher_id IS NOT NULL)),
  code       TEXT,
  PRIMARY KEY (sale_id, kind)
);
CREATE TRIGGER sale_reward_no_update BEFORE UPDATE ON sale_reward BEGIN SELECT RAISE(ABORT, 'a sale is never changed'); END;
CREATE TRIGGER sale_reward_no_delete BEFORE DELETE ON sale_reward BEGIN SELECT RAISE(ABORT, 'a sale is never changed'); END;
CREATE TRIGGER sale_reward_within_discount BEFORE INSERT ON sale_reward
WHEN (SELECT discount FROM sale WHERE id = new.sale_id)
     < new.amount + (SELECT COALESCE(SUM(amount), 0) FROM sale_reward WHERE sale_id = new.sale_id) BEGIN
  SELECT RAISE(ABORT, 'a reward cannot be more than the discount on the sale');
END;

-- Points earned and spent on a sale; taken back or given back by its returns.
CREATE TABLE loyalty_entry (
  id          TEXT PRIMARY KEY,
  customer_id TEXT NOT NULL REFERENCES customer (id),
  sale_id     TEXT NOT NULL REFERENCES sale (id),
  return_id   TEXT REFERENCES sale_return (id),
  at          INTEGER NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('earn', 'spend', 'earn_back', 'spend_back')),
  points      INTEGER NOT NULL CHECK ((kind IN ('earn', 'spend_back') AND points > 0) OR (kind IN ('spend', 'earn_back') AND points < 0)),
  CHECK ((kind IN ('earn', 'spend')) = (return_id IS NULL))
);
CREATE INDEX loyalty_entry_customer ON loyalty_entry (customer_id);
CREATE INDEX loyalty_entry_sale ON loyalty_entry (sale_id);
CREATE TRIGGER loyalty_entry_no_update BEFORE UPDATE ON loyalty_entry BEGIN SELECT RAISE(ABORT, 'points entries are never changed'); END;
CREATE TRIGGER loyalty_entry_no_delete BEFORE DELETE ON loyalty_entry BEGIN SELECT RAISE(ABORT, 'points entries are never changed'); END;
