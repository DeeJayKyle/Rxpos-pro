-- A client's type as RxPOS keeps it (Customers > Type): retail, wholesale, clinic (Clinic / Hospital) or insurance;
-- '' when none is set. The kind (a person, a business, a clinic) stays as it was.
ALTER TABLE customer ADD COLUMN client_type TEXT NOT NULL DEFAULT ''
  CHECK (client_type IN ('', 'retail', 'wholesale', 'clinic', 'insurance'));
