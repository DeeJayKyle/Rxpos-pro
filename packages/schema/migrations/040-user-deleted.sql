-- A user deleted on the Users page, as RxPOS deletes one: they can no longer sign in on any device, and their past
-- sales stay in the records under their name. The row stays so those records keep their name; lists leave it out.
ALTER TABLE app_user ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0;
