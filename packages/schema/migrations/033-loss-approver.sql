-- Who approved a stock loss over the limit with their PIN (Reports > Stock losses, "Approved by", as in RxPOS).
-- Before this step it was only written in the audit log.
ALTER TABLE stock_adjust ADD COLUMN approver_id TEXT REFERENCES app_user (id);
ALTER TABLE stock_count ADD COLUMN approver_id TEXT REFERENCES app_user (id);
