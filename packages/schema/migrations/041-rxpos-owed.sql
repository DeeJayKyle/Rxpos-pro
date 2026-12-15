-- What clients and insurers owe on the sales made at the pharmacy's other tills, as the RxPOS apps count it
-- (src/insurance.ts clientOwes and insurerShare): the total less what was paid less the insurer's share for the client,
-- and the insurer's share for the insurer; nothing for a sale refunded whole. One row per sale kept in rxpos_record, so
-- a client's balance and credit limit here agree with every other till. Kept up to date by lib/sync/rxpos_link.dart.
CREATE TABLE rxpos_owed (
  id          TEXT PRIMARY KEY,
  customer_id TEXT,
  client      INTEGER NOT NULL DEFAULT 0,
  insurer_id  TEXT,
  insurer     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX rxpos_owed_customer ON rxpos_owed (customer_id);
CREATE INDEX rxpos_owed_insurer ON rxpos_owed (insurer_id);
INSERT INTO rxpos_owed (id, customer_id, client, insurer_id, insurer)
SELECT id, customer_id,
  CASE WHEN refunded THEN 0 ELSE CAST(ROUND(total - paid - share) AS INTEGER) END,
  insurer_id,
  CASE WHEN refunded THEN 0 ELSE CAST(ROUND(share) AS INTEGER) END
FROM (
  SELECT id,
    NULLIF(NULLIF(json_extract(rec, '$.customerId'), 'walk-in'), '') AS customer_id,
    COALESCE(json_extract(rec, '$.status') = 'refunded', 0) AS refunded,
    COALESCE(CAST(json_extract(rec, '$.total') AS REAL), 0) AS total,
    COALESCE(CAST(json_extract(rec, '$.paid') AS REAL), CAST(json_extract(rec, '$.total') AS REAL), 0) AS paid,
    CASE WHEN json_type(rec, '$.insurance') = 'object' THEN json_extract(rec, '$.insurance.insurerId') END AS insurer_id,
    CASE WHEN json_type(rec, '$.insurance') <> 'object' OR json_type(rec, '$.insurance') IS NULL THEN 0
      WHEN json_extract(rec, '$.returnOf') IS NOT NULL THEN MIN(0, COALESCE(CAST(json_extract(rec, '$.insurance.share') AS REAL), 0))
      ELSE MAX(0, COALESCE(CAST(json_extract(rec, '$.insurance.share') AS REAL), 0)) END AS share
  FROM rxpos_record WHERE t = 'sales' AND deleted = 0
);

-- A client's debt counts credit sales made at other tills too. Payments the cloud brings are always taken,
-- since the till that took them already checked them.
DROP TRIGGER customer_payment_not_more_than_owed;
CREATE TRIGGER customer_payment_not_more_than_owed BEFORE INSERT ON customer_payment
WHEN new.user_id <> 'rxpos-link' AND new.amount > (
    (SELECT COALESCE(SUM(p.amount), 0) FROM payment p JOIN sale s ON s.id = p.sale_id
      WHERE s.customer_id = new.customer_id AND p.method = 'credit')
  - (SELECT COALESCE(SUM(rp.amount), 0) FROM refund_payment rp JOIN sale_return r ON r.id = rp.return_id
      JOIN sale s ON s.id = r.sale_id WHERE s.customer_id = new.customer_id AND rp.method = 'credit')
  - (SELECT COALESCE(SUM(amount), 0) FROM customer_payment WHERE customer_id = new.customer_id)
  + (SELECT COALESCE(SUM(o.client), 0) FROM rxpos_owed o WHERE o.customer_id = new.customer_id
      AND NOT EXISTS (SELECT 1 FROM sale WHERE id = o.id) AND NOT EXISTS (SELECT 1 FROM sale_return WHERE id = o.id))) BEGIN
  SELECT RAISE(ABORT, 'more than the customer owes');
END;
