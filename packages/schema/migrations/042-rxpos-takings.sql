-- The money taken and paid back by the sales made at the pharmacy's other tills, one row per tender, as the RxPOS
-- apps' cash book counts it (src/finance.ts ledger, src/tenders.ts tendersOf): a sale's takings into the account each
-- tender names, a credit note's money paid back, and a sale refunded whole paid back again. Credit is owed, not paid,
-- so it has no row. Read from rxpos_record, so it is always as the cloud last sent it; this till's own sales and returns
-- are left out where the ledger reads it (lib/data/money.dart).
CREATE VIEW rxpos_takings AS
WITH s AS (
  SELECT id, rec,
    COALESCE(json_extract(rec, '$.number'), '') AS number,
    json_extract(rec, '$.customerName') AS client,
    json_extract(rec, '$.returnOf') AS return_of,
    json_extract(rec, '$.returnOfNumber') AS return_of_number,
    COALESCE(json_extract(rec, '$.status') = 'refunded', 0) AS refunded,
    json_extract(rec, '$.date') AS sold,
    COALESCE(json_extract(rec, '$.refundedAt'), json_extract(rec, '$.date')) AS refunded_at,
    json_extract(rec, '$.bankId') AS bank_id,
    COALESCE(json_type(rec, '$.payments') = 'array' AND json_array_length(rec, '$.payments') > 0, 0) AS split
  FROM rxpos_record
  WHERE t = 'sales' AND deleted = 0 AND COALESCE(json_extract(rec, '$.imported'), 0) = 0 AND json_extract(rec, '$.date') IS NOT NULL
),
tender AS (
  SELECT s.id, s.number, s.client, s.return_of, s.return_of_number, s.refunded, s.sold, s.refunded_at, s.split,
    COALESCE(json_extract(p.value, '$.method'), 'Other') AS method,
    COALESCE(json_extract(p.value, '$.type'), CASE WHEN lower(json_extract(p.value, '$.method')) = 'cash' THEN 'cash' ELSE 'other' END) AS type,
    CAST(ROUND(CAST(json_extract(p.value, '$.amount') AS REAL)) AS INTEGER) AS amount,
    COALESCE(json_extract(p.value, '$.bankId'), s.bank_id) AS bank_id
  FROM s, json_each(s.rec, '$.payments') p
  WHERE s.split AND COALESCE(json_extract(p.value, '$.type'), '') <> 'credit'
  UNION ALL
  SELECT id, number, client, return_of, return_of_number, refunded, sold, refunded_at, split,
    CASE WHEN lower(COALESCE(json_extract(rec, '$.payment'), 'Cash')) = 'credit' THEN 'Cash' ELSE COALESCE(json_extract(rec, '$.payment'), 'Cash') END,
    CASE WHEN lower(COALESCE(json_extract(rec, '$.payment'), 'Cash')) IN ('credit', 'cash') THEN 'cash' ELSE 'other' END,
    CAST(ROUND(COALESCE(CAST(json_extract(rec, '$.paid') AS REAL), CAST(json_extract(rec, '$.total') AS REAL), 0)) AS INTEGER),
    bank_id
  FROM s WHERE NOT s.split
),
entry AS (
  SELECT id, sold AS at_iso, 'Return ' || number || ' of ' || COALESCE(return_of_number, 'a sale') || ' (another till)' AS what,
    'Refunds' AS kind, 0 AS i, -amount AS o, method, type, bank_id
  FROM tender WHERE return_of IS NOT NULL AND amount <> 0
  UNION ALL
  SELECT id, sold, 'Sale ' || number || COALESCE(' · ' || client, '') || ' (another till)', 'Sales', amount, 0, method, type, bank_id
  FROM tender WHERE return_of IS NULL AND amount > 0
  UNION ALL
  SELECT id, refunded_at, 'Refund of sale ' || number || ' (another till)', 'Refunds', 0, amount, method, type, bank_id
  FROM tender WHERE return_of IS NULL AND refunded AND amount > 0
)
SELECT id AS sale_id,
  date(at_iso, 'localtime') AS day,
  CAST(ROUND((julianday(at_iso) - 2440587.5) * 86400000) AS INTEGER) AS at,
  what, kind, i, o,
  CASE
    WHEN bank_id = 'cash-drawer' THEN 'acct-cash'
    WHEN bank_id IS NOT NULL AND EXISTS (SELECT 1 FROM money_account WHERE id = bank_id) THEN bank_id
    WHEN type = 'cash' OR lower(method) = 'cash' THEN 'acct-cash'
    WHEN lower(method) IN ('mobile money', 'momo', 'mtn momo', 'airtel money') OR type = 'momo' THEN 'acct-momo'
    ELSE 'acct-bank'
  END AS account
FROM entry;
