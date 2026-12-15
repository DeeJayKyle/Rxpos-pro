-- VAT by category, as in RxPOS (and URA EFRIS): each medicine is standard-rated, zero-rated or exempt, and the
-- pharmacy has one standard rate (Settings). tax_category NULL: not classified yet, so the pharmacy's default for
-- unclassified medicines applies. vat_rate_bp stays as the rate each medicine carries now, worked out from the two.
-- Each sale line keeps the category it was sold under, for VAT by category in the reports and the RxPOS apps.
-- A medicine that had VAT becomes standard-rated and one without becomes exempt, so no price or sale changes.
ALTER TABLE product ADD COLUMN tax_category TEXT CHECK (tax_category IN ('standard', 'zero', 'exempt'));
ALTER TABLE sale_line ADD COLUMN tax_category TEXT;
UPDATE product SET tax_category = CASE WHEN vat_rate_bp > 0 THEN 'standard' ELSE 'exempt' END;
INSERT OR IGNORE INTO setting (key, value, updated_at)
  SELECT 'vat.standard_bp', CAST(vat_rate_bp AS TEXT), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)
  FROM product WHERE vat_rate_bp > 0 GROUP BY vat_rate_bp ORDER BY COUNT(*) DESC LIMIT 1;
UPDATE product SET vat_rate_bp = COALESCE((SELECT CAST(value AS INTEGER) FROM setting WHERE key = 'vat.standard_bp'), 1800)
  WHERE tax_category = 'standard';
