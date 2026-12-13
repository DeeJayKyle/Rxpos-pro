-- RxPos Pro runs alongside RxPOS as its own product, so nothing is brought over from RxPOS. The tables that held an
-- import, its opening balances and the archive of RxPOS sales are removed (with their triggers).
DROP TABLE IF EXISTS opening_balance;
DROP TABLE IF EXISTS old_sale;
DROP TABLE IF EXISTS import_run;
