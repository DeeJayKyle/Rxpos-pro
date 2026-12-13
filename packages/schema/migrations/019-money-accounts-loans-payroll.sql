-- The money side: expense categories the administrator keeps, the accounts money sits in (cash at hand, mobile money,
-- banks), deposits and withdrawals between them, loans and their repayments, and payroll. Every balance is worked out
-- from the records; nothing keeps a running total. Money records are never changed, and a closed day takes no more.

-- What expenses are for. The administrator adds, renames and retires them; an expense keeps the name it was saved with.
CREATE TABLE expense_category (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (length(trim(name)) BETWEEN 1 AND 40),
  active     INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at INTEGER NOT NULL DEFAULT 0
);
INSERT INTO expense_category (id, name) VALUES
  ('cat-rent', 'Rent'), ('cat-power', 'Electricity and water'), ('cat-wages', 'Wages'), ('cat-transport', 'Transport'),
  ('cat-airtime', 'Airtime and internet'), ('cat-cleaning', 'Cleaning'), ('cat-repairs', 'Repairs'),
  ('cat-licences', 'Licences and fees'), ('cat-taxes', 'Taxes'), ('cat-bank', 'Bank charges'), ('cat-meals', 'Meals'),
  ('cat-salaries', 'Salaries'), ('cat-other', 'Other');

-- Where money sits. Three are always there: cash at hand (the drawer), mobile money and the main bank. Payments made
-- without naming an account go to the one for their method: cash, mobile money, or card and bank.
CREATE TABLE money_account (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (length(trim(name)) BETWEEN 1 AND 60),
  kind        TEXT NOT NULL CHECK (kind IN ('cash', 'mobile_money', 'bank')),
  number      TEXT NOT NULL DEFAULT '' CHECK (length(number) <= 40),
  bank_branch TEXT NOT NULL DEFAULT '' CHECK (length(bank_branch) <= 60),
  opening     INTEGER NOT NULL DEFAULT 0, -- what was in it before the first record here
  active      INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at  INTEGER NOT NULL DEFAULT 0
);
INSERT INTO money_account (id, name, kind) VALUES
  ('acct-cash', 'Cash at hand', 'cash'), ('acct-momo', 'Mobile money', 'mobile_money'), ('acct-bank', 'Bank', 'bank');
CREATE TRIGGER money_account_kept BEFORE DELETE ON money_account BEGIN SELECT RAISE(ABORT, 'accounts are never deleted'); END;
CREATE TRIGGER money_account_cash_stays BEFORE UPDATE OF kind, active ON money_account
WHEN old.id IN ('acct-cash', 'acct-momo', 'acct-bank') AND (new.kind <> old.kind OR new.active = 0) BEGIN
  SELECT RAISE(ABORT, 'the three main accounts always stay');
END;

-- A payment can name the account it went into or came out of; without one it is the account for its method.
ALTER TABLE expense ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE supplier_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE customer_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);
ALTER TABLE insurer_payment ADD COLUMN account_id TEXT REFERENCES money_account (id);

-- Cash paid in or out of the drawer by hand (a float top-up, cash to the safe). The drawer's own copies of expenses,
-- payments and refunds are not by hand: the money books count those once, from their own records.
ALTER TABLE cash_movement ADD COLUMN by_hand INTEGER NOT NULL DEFAULT 0 CHECK (by_hand IN (0, 1));

-- Money moved between accounts (W1-BK000001): a deposit takes cash to a bank, a withdrawal brings it back, a transfer
-- moves it between any two accounts.
CREATE TABLE bank_move (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  kind         TEXT NOT NULL CHECK (kind IN ('deposit', 'withdrawal', 'transfer')),
  from_account TEXT NOT NULL REFERENCES money_account (id),
  to_account   TEXT NOT NULL REFERENCES money_account (id),
  amount       INTEGER NOT NULL CHECK (amount > 0),
  reference    TEXT NOT NULL DEFAULT '' CHECK (length(reference) <= 60),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  shift_id     TEXT REFERENCES shift (id),
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  CHECK (from_account <> to_account)
);
CREATE INDEX bank_move_day ON bank_move (day);
CREATE TRIGGER bank_move_no_update BEFORE UPDATE ON bank_move BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER bank_move_no_delete BEFORE DELETE ON bank_move BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER bank_move_closed_day BEFORE INSERT ON bank_move
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

-- A loan taken (W1-LN000001). Interest is flat, on the whole loan, in hundredths of a percent: total due is
-- amount × (1 + interest ÷ 10,000).
CREATE TABLE loan (
  id           TEXT PRIMARY KEY,
  number       TEXT NOT NULL UNIQUE,
  lender       TEXT NOT NULL CHECK (length(trim(lender)) BETWEEN 1 AND 80),
  amount       INTEGER NOT NULL CHECK (amount > 0),
  interest_bp  INTEGER NOT NULL DEFAULT 0 CHECK (interest_bp BETWEEN 0 AND 100000),
  due_day      TEXT,
  account_id   TEXT NOT NULL REFERENCES money_account (id),
  purpose      TEXT NOT NULL DEFAULT '' CHECK (length(purpose) <= 200),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL, -- the day the money came in
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  shift_id     TEXT REFERENCES shift (id)
);
CREATE TRIGGER loan_no_update BEFORE UPDATE ON loan BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_no_delete BEFORE DELETE ON loan BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_closed_day BEFORE INSERT ON loan
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

CREATE TABLE loan_payment (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  loan_id    TEXT NOT NULL REFERENCES loan (id),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  account_id TEXT NOT NULL REFERENCES money_account (id),
  reference  TEXT NOT NULL DEFAULT '' CHECK (length(reference) <= 60),
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  shift_id   TEXT REFERENCES shift (id),
  note       TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE INDEX loan_payment_loan ON loan_payment (loan_id);
CREATE TRIGGER loan_payment_no_update BEFORE UPDATE ON loan_payment BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_payment_no_delete BEFORE DELETE ON loan_payment BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER loan_payment_closed_day BEFORE INSERT ON loan_payment
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN SELECT RAISE(ABORT, 'the day is closed'); END;

-- Payroll. Staff are the people paid (not necessarily till users). Attendance is one mark a person a day.
CREATE TABLE staff_member (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 80),
  job           TEXT NOT NULL DEFAULT '' CHECK (length(job) <= 60),
  phone         TEXT NOT NULL DEFAULT '' CHECK (length(phone) <= 30),
  started       TEXT,
  basic         INTEGER NOT NULL CHECK (basic >= 0),
  allowances    INTEGER NOT NULL DEFAULT 0 CHECK (allowances >= 0),
  overtime_rate INTEGER NOT NULL DEFAULT 0 CHECK (overtime_rate >= 0), -- pay for an hour
  paye          INTEGER NOT NULL DEFAULT 1 CHECK (paye IN (0, 1)),
  nssf          INTEGER NOT NULL DEFAULT 1 CHECK (nssf IN (0, 1)),
  nssf_no       TEXT NOT NULL DEFAULT '' CHECK (length(nssf_no) <= 30),
  tin           TEXT NOT NULL DEFAULT '' CHECK (length(tin) <= 30),
  paid_by       TEXT NOT NULL DEFAULT 'cash' CHECK (paid_by IN ('cash', 'mobile_money', 'bank', 'cheque')),
  pay_to        TEXT NOT NULL DEFAULT '' CHECK (length(pay_to) <= 60), -- bank or mobile money account
  active        INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  updated_at    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE attendance (
  id             TEXT PRIMARY KEY,
  staff_id       TEXT NOT NULL REFERENCES staff_member (id),
  day            TEXT NOT NULL,
  status         TEXT NOT NULL CHECK (status IN ('present', 'absent', 'leave', 'sick', 'off')),
  overtime_hours REAL NOT NULL DEFAULT 0 CHECK (overtime_hours >= 0 AND overtime_hours <= 24),
  updated_at     INTEGER NOT NULL,
  UNIQUE (staff_id, day)
);
CREATE TRIGGER attendance_paid_month BEFORE INSERT ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month = substr(new.day, 1, 7) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;
CREATE TRIGGER attendance_paid_month_change BEFORE UPDATE ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month IN (substr(old.day, 1, 7), substr(new.day, 1, 7)) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;
CREATE TRIGGER attendance_paid_month_delete BEFORE DELETE ON attendance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE month = substr(old.day, 1, 7) AND status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that month is paid');
END;

-- Pay given ahead (W1-SA000001): an expense under Salaries, taken back by the next payroll that is paid.
CREATE TABLE salary_advance (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  staff_id   TEXT NOT NULL REFERENCES staff_member (id),
  amount     INTEGER NOT NULL CHECK (amount > 0),
  expense_id TEXT NOT NULL UNIQUE REFERENCES expense (id),
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  note       TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE TRIGGER salary_advance_no_update BEFORE UPDATE ON salary_advance BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;
CREATE TRIGGER salary_advance_no_delete BEFORE DELETE ON salary_advance BEGIN SELECT RAISE(ABORT, 'money records are never changed'); END;

-- A month's payroll. A draft can be worked out again as often as needed; once paid it never changes.
CREATE TABLE payroll_run (
  id                   TEXT PRIMARY KEY,
  month                TEXT NOT NULL UNIQUE CHECK (month GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]'),
  working_days         INTEGER NOT NULL DEFAULT 26 CHECK (working_days BETWEEN 1 AND 31),
  deduct_absence       INTEGER NOT NULL DEFAULT 0 CHECK (deduct_absence IN (0, 1)),
  status               TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'paid')),
  prepared_at          INTEGER NOT NULL,
  prepared_by          TEXT NOT NULL REFERENCES app_user (id),
  paid_at              INTEGER,
  paid_day             TEXT,
  paid_by              TEXT REFERENCES app_user (id),
  salaries_expense_id  TEXT REFERENCES expense (id),
  statutory_expense_id TEXT REFERENCES expense (id),
  updated_at           INTEGER NOT NULL
);
CREATE TRIGGER payroll_run_paid_stays BEFORE UPDATE ON payroll_run WHEN old.status = 'paid' BEGIN
  SELECT RAISE(ABORT, 'a paid payroll is never changed');
END;
CREATE TRIGGER payroll_run_paid_kept BEFORE DELETE ON payroll_run WHEN old.status = 'paid' BEGIN
  SELECT RAISE(ABORT, 'a paid payroll is never changed');
END;

CREATE TABLE payroll_line (
  id             TEXT PRIMARY KEY,
  run_id         TEXT NOT NULL REFERENCES payroll_run (id),
  staff_id       TEXT NOT NULL REFERENCES staff_member (id),
  name           TEXT NOT NULL,
  job            TEXT NOT NULL DEFAULT '',
  basic          INTEGER NOT NULL,
  allowances     INTEGER NOT NULL,
  overtime_hours REAL NOT NULL DEFAULT 0,
  overtime       INTEGER NOT NULL,
  unpaid_days    INTEGER NOT NULL,
  absence        INTEGER NOT NULL,
  gross          INTEGER NOT NULL,
  paye           INTEGER NOT NULL,
  nssf_employee  INTEGER NOT NULL,
  nssf_employer  INTEGER NOT NULL,
  advances       INTEGER NOT NULL,
  net            INTEGER NOT NULL,
  present        INTEGER NOT NULL DEFAULT 0,
  leave          INTEGER NOT NULL DEFAULT 0,
  UNIQUE (run_id, staff_id),
  CHECK (gross = basic + allowances + overtime - absence),
  CHECK (net = gross - paye - nssf_employee - advances)
);
CREATE TRIGGER payroll_line_paid_in BEFORE INSERT ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = new.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
CREATE TRIGGER payroll_line_paid_change BEFORE UPDATE ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
CREATE TRIGGER payroll_line_paid_out BEFORE DELETE ON payroll_line
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;

-- The advances a run takes back. An advance is taken back by one paid run only.
CREATE TABLE payroll_advance (
  run_id     TEXT NOT NULL REFERENCES payroll_run (id),
  advance_id TEXT NOT NULL REFERENCES salary_advance (id),
  PRIMARY KEY (run_id, advance_id)
);
CREATE TRIGGER payroll_advance_paid_in BEFORE INSERT ON payroll_advance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = new.run_id AND status = 'paid')
  OR EXISTS (SELECT 1 FROM payroll_advance pa JOIN payroll_run r ON r.id = pa.run_id
             WHERE pa.advance_id = new.advance_id AND r.status = 'paid') BEGIN
  SELECT RAISE(ABORT, 'that advance was already taken back');
END;
CREATE TRIGGER payroll_advance_paid_out BEFORE DELETE ON payroll_advance
WHEN EXISTS (SELECT 1 FROM payroll_run WHERE id = old.run_id AND status = 'paid') BEGIN SELECT RAISE(ABORT, 'a paid payroll is never changed'); END;
