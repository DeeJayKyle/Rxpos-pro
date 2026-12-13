-- Refill reminders, debt reminders, the cold-chain log, outside weather, the team calendar, notes and SOPs, and the
-- drug quiz.

-- How often a chronic medicine is bought again (days); NULL: not a repeat medicine.
ALTER TABLE product ADD COLUMN refill_days INTEGER CHECK (refill_days IS NULL OR refill_days BETWEEN 1 AND 365);
-- How often a prescription is refilled (days); NULL: no refills.
ALTER TABLE prescription ADD COLUMN refill_days INTEGER CHECK (refill_days IS NULL OR refill_days BETWEEN 1 AND 365);

-- A reminder sent to a customer by WhatsApp or SMS, kept so the list can say when they were last reminded.
CREATE TABLE customer_reminder (
  id          TEXT PRIMARY KEY,
  customer_id TEXT NOT NULL REFERENCES customer (id),
  kind        TEXT NOT NULL CHECK (kind IN ('refill', 'debt')),
  channel     TEXT NOT NULL CHECK (channel IN ('whatsapp', 'sms')),
  at          INTEGER NOT NULL,
  day         TEXT NOT NULL,
  user_id     TEXT NOT NULL REFERENCES app_user (id)
);
CREATE INDEX customer_reminder_customer ON customer_reminder (customer_id, kind, at);
CREATE TRIGGER customer_reminder_no_update BEFORE UPDATE ON customer_reminder BEGIN SELECT RAISE(ABORT, 'reminders are never changed'); END;
CREATE TRIGGER customer_reminder_no_delete BEFORE DELETE ON customer_reminder BEGIN SELECT RAISE(ABORT, 'reminders are never changed'); END;

-- Room, fridge and store temperatures for the cold chain, per branch. A reading is never changed; it can be struck
-- out with a reason, and stays on record.
CREATE TABLE storage_reading (
  id           TEXT PRIMARY KEY,
  branch_id    TEXT NOT NULL,
  place        TEXT NOT NULL CHECK (place IN ('room', 'fridge', 'store', 'outside')),
  temp_tenths  INTEGER NOT NULL CHECK (temp_tenths BETWEEN -400 AND 700), -- 4.5 C is 45
  humidity     INTEGER CHECK (humidity IS NULL OR humidity BETWEEN 0 AND 100),
  in_range     INTEGER NOT NULL CHECK (in_range IN (0, 1)),
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200),
  at           INTEGER NOT NULL,
  day          TEXT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES app_user (id),
  struck_at    INTEGER,
  struck_by    TEXT REFERENCES app_user (id),
  struck_why   TEXT NOT NULL DEFAULT ''
);
CREATE INDEX storage_reading_at ON storage_reading (branch_id, at);
CREATE TRIGGER storage_reading_kept BEFORE UPDATE ON storage_reading
WHEN old.struck_at IS NOT NULL OR new.id <> old.id OR new.place <> old.place OR new.temp_tenths <> old.temp_tenths
  OR new.humidity IS NOT old.humidity OR new.in_range <> old.in_range OR new.at <> old.at OR new.user_id <> old.user_id
  OR new.struck_at IS NULL OR trim(new.struck_why) = '' BEGIN
  SELECT RAISE(ABORT, 'a reading is never changed, only struck out once with a reason');
END;
CREATE TRIGGER storage_reading_no_delete BEFORE DELETE ON storage_reading BEGIN SELECT RAISE(ABORT, 'readings are kept'); END;

-- Outside weather, one record per branch every six hours (slot 2026-12-13T06).
CREATE TABLE weather_log (
  branch_id   TEXT NOT NULL,
  slot        TEXT NOT NULL,
  temp_tenths INTEGER NOT NULL,
  humidity    INTEGER,
  rain_pct    INTEGER,
  summary     TEXT NOT NULL DEFAULT '',
  at          INTEGER NOT NULL,
  PRIMARY KEY (branch_id, slot)
);

-- Team events on the calendar. Refills and expiries are worked out, not stored.
CREATE TABLE calendar_event (
  id           TEXT PRIMARY KEY,
  title        TEXT NOT NULL CHECK (trim(title) <> '' AND length(title) <= 120),
  day          TEXT NOT NULL,
  start_time   TEXT, -- HH:MM; NULL: all day
  end_time     TEXT,
  repeat       TEXT NOT NULL DEFAULT 'none' CHECK (repeat IN ('none', 'daily', 'weekly', 'monthly', 'yearly')),
  repeat_until TEXT,
  notes        TEXT NOT NULL DEFAULT '' CHECK (length(notes) <= 1000),
  created_by   TEXT NOT NULL REFERENCES app_user (id),
  deleted      INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  updated_at   INTEGER NOT NULL,
  CHECK (end_time IS NULL OR start_time IS NOT NULL),
  CHECK (repeat_until IS NULL OR repeat_until >= day)
);
CREATE INDEX calendar_event_day ON calendar_event (day);
CREATE TRIGGER calendar_event_no_delete BEFORE DELETE ON calendar_event BEGIN SELECT RAISE(ABORT, 'events are marked deleted, not removed'); END;

-- Notes and SOPs: pages under pages, each a list of blocks kept as JSON.
CREATE TABLE note_page (
  id         TEXT PRIMARY KEY,
  parent_id  TEXT REFERENCES note_page (id),
  title      TEXT NOT NULL DEFAULT '' CHECK (length(title) <= 120),
  icon       TEXT NOT NULL DEFAULT 'page',
  cover      TEXT NOT NULL DEFAULT '',
  blocks     TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(blocks) AND length(blocks) <= 200000),
  position   INTEGER NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL REFERENCES app_user (id),
  deleted    INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  updated_at INTEGER NOT NULL,
  CHECK (parent_id IS NULL OR parent_id <> id)
);
CREATE INDEX note_page_parent ON note_page (parent_id, position);
CREATE TRIGGER note_page_no_delete BEFORE DELETE ON note_page BEGIN SELECT RAISE(ABORT, 'pages are marked deleted, not removed'); END;

-- Drug quiz results, for the team board.
CREATE TABLE quiz_result (
  id      TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES app_user (id),
  score   INTEGER NOT NULL CHECK (score >= 0),
  total   INTEGER NOT NULL CHECK (total > 0 AND score <= total),
  source  TEXT NOT NULL DEFAULT 'offline',
  at      INTEGER NOT NULL,
  day     TEXT NOT NULL
);
CREATE TRIGGER quiz_result_no_update BEFORE UPDATE ON quiz_result BEGIN SELECT RAISE(ABORT, 'quiz results are never changed'); END;
CREATE TRIGGER quiz_result_no_delete BEFORE DELETE ON quiz_result BEGIN SELECT RAISE(ABORT, 'quiz results are never changed'); END;
