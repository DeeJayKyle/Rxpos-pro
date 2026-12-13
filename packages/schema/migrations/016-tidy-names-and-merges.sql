-- Tidy names and merge duplicates. A merge moves every batch of the medicines that go into the one that stays, with
-- transfer movements under doc_type 'merge'; the ones that go are kept, switched off and pointed at the one that
-- stays, because past sales, deliveries and counts still name them.

ALTER TABLE product ADD COLUMN merged_into TEXT REFERENCES product (id);

CREATE TABLE product_merge (
  id         TEXT PRIMARY KEY,
  number     TEXT NOT NULL UNIQUE,
  at         INTEGER NOT NULL,
  day        TEXT NOT NULL,
  user_id    TEXT NOT NULL REFERENCES app_user (id),
  kept_id    TEXT NOT NULL REFERENCES product (id),
  gone_id    TEXT NOT NULL REFERENCES product (id),
  gone_name  TEXT NOT NULL,
  units      INTEGER NOT NULL DEFAULT 0, -- units moved across
  CHECK (kept_id <> gone_id)
);
CREATE INDEX product_merge_kept ON product_merge (kept_id);
CREATE TRIGGER product_merge_no_update BEFORE UPDATE ON product_merge BEGIN SELECT RAISE(ABORT, 'merges are never changed'); END;
CREATE TRIGGER product_merge_no_delete BEFORE DELETE ON product_merge BEGIN SELECT RAISE(ABORT, 'merges are never changed'); END;
CREATE TRIGGER product_merge_closed_day BEFORE INSERT ON product_merge
WHEN EXISTS (SELECT 1 FROM day_close WHERE day = new.day) BEGIN
  SELECT RAISE(ABORT, 'day is closed');
END;

-- Names a person turned down in Tidy names, so they are not suggested again (local to this till).
CREATE TABLE name_check_dismissed (
  product_id TEXT NOT NULL,
  name       TEXT NOT NULL,
  PRIMARY KEY (product_id, name)
);
