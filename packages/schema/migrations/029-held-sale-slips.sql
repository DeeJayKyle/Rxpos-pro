-- Sales slips across tills, shared with the RxPOS apps (their held-sale "drafts") through the RxPOS link. A held sale
-- has a slip code (S- and six letters, worked out from its id the way the RxPOS apps do), so a customer can carry the
-- slip to any counter. sent_at is set when the RxPOS cloud has the held sale; a held sale taken back or thrown away
-- the RxPOS cloud had leaves a line in held_sale_gone until the RxPOS cloud has been told.
ALTER TABLE held_sale ADD COLUMN sent_at INTEGER;
ALTER TABLE held_sale ADD COLUMN held_by TEXT NOT NULL DEFAULT '';  -- who held it at an RxPOS till ('' when held here)
CREATE INDEX held_sale_waiting ON held_sale (at) WHERE sent_at IS NULL;

CREATE TABLE held_sale_gone (
  id      TEXT PRIMARY KEY,
  at      INTEGER NOT NULL,
  sent_at INTEGER
);
CREATE TRIGGER held_sale_goes AFTER DELETE ON held_sale WHEN old.sent_at IS NOT NULL BEGIN
  INSERT OR REPLACE INTO held_sale_gone (id, at, sent_at)
  VALUES (old.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER), NULL);
END;
