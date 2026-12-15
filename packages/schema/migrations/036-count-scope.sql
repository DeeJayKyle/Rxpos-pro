-- What a stock count covers, as RxPOS's "New stock count" offers: everything in stock, one shelf, one formulation,
-- expiring stock, the highest value items, a random spot check, or scan as you go. The medicines it covers are listed
-- when it starts; a full count lists none and covers all.
ALTER TABLE stock_count ADD COLUMN scope TEXT NOT NULL DEFAULT 'all'
  CHECK (scope IN ('all', 'shelf', 'form', 'expiring', 'value', 'random', 'empty'));
ALTER TABLE stock_count ADD COLUMN scope_label TEXT NOT NULL DEFAULT '';
CREATE TABLE stock_count_item (
  count_id   TEXT NOT NULL REFERENCES stock_count (id),
  product_id TEXT NOT NULL REFERENCES product (id),
  PRIMARY KEY (count_id, product_id)
);
