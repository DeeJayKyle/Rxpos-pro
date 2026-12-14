-- A controlled medicine is not charged until the register details are in: the patient's ID or phone and the
-- number on the prescription join what a prescription already held.
ALTER TABLE prescription ADD COLUMN patient_id TEXT NOT NULL DEFAULT '';
ALTER TABLE prescription ADD COLUMN rx_no TEXT NOT NULL DEFAULT '';
