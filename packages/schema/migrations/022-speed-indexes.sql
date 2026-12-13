-- Indexes for a pharmacy with years of sales: the cost of each sold line (sales lines, returns), a medicine's
-- history and rate of sale (reorder, weekly, stock pages) and the day-by-day reports (stock sheet, cash book).
-- Only indexes: no table or row changes.
CREATE INDEX stock_movement_line ON stock_movement (line_id) WHERE line_id IS NOT NULL;
CREATE INDEX stock_movement_product_day ON stock_movement (product_id, day);
CREATE INDEX stock_movement_day ON stock_movement (day);
CREATE INDEX sale_line_product ON sale_line (product_id);
CREATE INDEX sale_return_day ON sale_return (day);
CREATE INDEX purchase_day ON purchase (day);
