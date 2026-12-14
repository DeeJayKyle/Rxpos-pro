-- More about each client and supplier; roles beyond the four built in; a closed shift's count put right.

-- Clients: how to reach them, who they are, and the insurer they usually come with.
ALTER TABLE customer ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE customer ADD COLUMN address TEXT NOT NULL DEFAULT '';
ALTER TABLE customer ADD COLUMN birth_date TEXT;                                   -- YYYY-MM-DD
ALTER TABLE customer ADD COLUMN kind TEXT NOT NULL DEFAULT 'person'
  CHECK (kind IN ('person', 'business', 'facility'));                               -- a person, a company, a clinic
ALTER TABLE customer ADD COLUMN insurer_id TEXT REFERENCES insurer (id);            -- offered first at the till

-- Suppliers: the person to ask for, and their tax number.
ALTER TABLE supplier ADD COLUMN contact TEXT NOT NULL DEFAULT '';
ALTER TABLE supplier ADD COLUMN tin TEXT NOT NULL DEFAULT '';

-- A person's role can be one the administrator made (Manager, Dispenser, or a copy of another). Its permissions are
-- kept with the settings; the built-in role stays in app_user.role as the one it was made from.
ALTER TABLE app_user ADD COLUMN custom_role TEXT;

-- A closed shift's cash count, put right with a reason. The latest recount stands in place of the count; the shift
-- itself is never changed.
CREATE TABLE shift_recount (
  id       TEXT PRIMARY KEY,
  shift_id TEXT NOT NULL REFERENCES shift (id),
  counted  INTEGER NOT NULL CHECK (counted >= 0),
  reason   TEXT NOT NULL CHECK (length(reason) BETWEEN 3 AND 200),
  at       INTEGER NOT NULL,
  user_id  TEXT NOT NULL REFERENCES app_user (id)
);
CREATE INDEX shift_recount_shift ON shift_recount (shift_id);
CREATE TRIGGER shift_recount_no_update BEFORE UPDATE ON shift_recount BEGIN SELECT RAISE(ABORT, 'a recount is never changed'); END;
CREATE TRIGGER shift_recount_no_delete BEFORE DELETE ON shift_recount BEGIN SELECT RAISE(ABORT, 'a recount is never changed'); END;
