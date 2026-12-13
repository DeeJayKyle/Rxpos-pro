-- Other names a medicine is known by, so the till finds it whatever the client calls it; directions written for a
-- line of a sale, which print on the receipt and on a label; and drug information looked up online, kept on this
-- till so it shows again without the internet.

ALTER TABLE product ADD COLUMN aliases TEXT NOT NULL DEFAULT '' CHECK (length(aliases) <= 400); -- names, one per ';'

DROP TRIGGER product_fts_insert;
DROP TRIGGER product_fts_delete;
DROP TRIGGER product_fts_update;
DROP TABLE product_fts;
CREATE VIRTUAL TABLE product_fts USING fts5 (
  name, generic, barcode, aliases,
  content = 'product', content_rowid = 'rowid',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3'
);
CREATE TRIGGER product_fts_insert AFTER INSERT ON product BEGIN
  INSERT INTO product_fts (rowid, name, generic, barcode, aliases) VALUES (new.rowid, new.name, new.generic, new.barcode, new.aliases);
END;
CREATE TRIGGER product_fts_delete AFTER DELETE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode, aliases)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode, old.aliases);
END;
CREATE TRIGGER product_fts_update AFTER UPDATE ON product BEGIN
  INSERT INTO product_fts (product_fts, rowid, name, generic, barcode, aliases)
  VALUES ('delete', old.rowid, old.name, old.generic, old.barcode, old.aliases);
  INSERT INTO product_fts (rowid, name, generic, barcode, aliases) VALUES (new.rowid, new.name, new.generic, new.barcode, new.aliases);
END;
INSERT INTO product_fts (product_fts) VALUES ('rebuild');

-- Directions for one line of a sale. Written with the sale and never changed, like the line itself.
CREATE TABLE sale_line_directions (
  sale_line_id TEXT PRIMARY KEY REFERENCES sale_line (id),
  dose         TEXT NOT NULL DEFAULT '' CHECK (length(dose) <= 60),
  often        TEXT NOT NULL DEFAULT '' CHECK (length(often) <= 60),
  days         INTEGER CHECK (days IS NULL OR days BETWEEN 1 AND 365),
  patient      TEXT NOT NULL DEFAULT '' CHECK (length(patient) <= 80),
  warnings     TEXT NOT NULL DEFAULT '' CHECK (length(warnings) <= 400), -- warning keys, one per ';'
  note         TEXT NOT NULL DEFAULT '' CHECK (length(note) <= 200)
);
CREATE TRIGGER sale_line_directions_no_update BEFORE UPDATE ON sale_line_directions
BEGIN SELECT RAISE(ABORT, 'directions are kept as they were given'); END;
CREATE TRIGGER sale_line_directions_no_delete BEFORE DELETE ON sale_line_directions
BEGIN SELECT RAISE(ABORT, 'directions are kept as they were given'); END;
CREATE TRIGGER sale_line_directions_closed_day BEFORE INSERT ON sale_line_directions
WHEN EXISTS (SELECT 1 FROM day_close c JOIN sale s ON s.day = c.day JOIN sale_line l ON l.sale_id = s.id
             WHERE l.id = new.sale_line_id)
BEGIN SELECT RAISE(ABORT, 'day is closed'); END;

-- Drug information looked up online. Only this till's copy: it is never sent to the other tills.
CREATE TABLE drug_info_cache (
  term       TEXT PRIMARY KEY,  -- what was looked up, lower case
  found      INTEGER NOT NULL CHECK (found IN (0, 1)),
  body       TEXT NOT NULL DEFAULT '', -- the label sections as JSON when found
  fetched_at INTEGER NOT NULL
);
