-- RxPos Pro and the pharmacy's other tills are one product: nothing here names another app. The person that work from
-- the other tills is put under, a voucher already used elsewhere, slips held at another till and files in the team
-- chat are worded so. Records that are never changed (payments, expenses, stock movements) keep the words they had.
UPDATE app_user SET name = 'Other tills' WHERE id = 'rxpos-link' AND name = 'RxPOS apps';
DROP TRIGGER voucher_use_not_outside;
CREATE TRIGGER voucher_use_not_outside BEFORE INSERT ON voucher_use
WHEN EXISTS (SELECT 1 FROM voucher_outside_use WHERE voucher_id = new.voucher_id) BEGIN
  SELECT RAISE(ABORT, 'that voucher was already used at another till');
END;
UPDATE held_sale SET held_by = replace(held_by, ' at RxPOS', ' at another till') WHERE held_by LIKE '% at RxPOS';
UPDATE team_message SET text = replace(text, ' in RxPOS]', ' at another till]') WHERE text LIKE '% in RxPOS]';
