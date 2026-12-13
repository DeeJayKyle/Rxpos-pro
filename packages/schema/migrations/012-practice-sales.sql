-- Training mode: practice sales stay on this till only. They are never a sale, never move stock or money,
-- never reach the cloud, and only the last 20 are kept.
CREATE TABLE practice_sale (
  n        INTEGER PRIMARY KEY,           -- TRAINING-n
  at       INTEGER NOT NULL,
  user_id  TEXT NOT NULL,
  total    INTEGER NOT NULL CHECK (total >= 0),
  receipt  TEXT NOT NULL                  -- the receipt as shown, in JSON
);
