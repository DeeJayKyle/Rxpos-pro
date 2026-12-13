-- The client's recorded allergies, for the live safety check at the till ("none known" when asked and there are none).
ALTER TABLE customer ADD COLUMN allergies TEXT NOT NULL DEFAULT '';
