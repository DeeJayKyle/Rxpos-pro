-- People sign in with their RxPOS accounts (email or username and password), as in the RxPOS apps. Accounts are made in
-- RxPOS: staff by the pharmacy's administrator, administrators by the RxPOS owner; they come down with the link.
-- rxpos_role is the role RxPOS gives them. pass_hash and pass_salt are this computer's own check of the password, made
-- when the person signs in online here, so they can sign in again without the internet (the RxPOS cloud never sends a
-- password or its hash). signed_in_at puts the people who sign in here first on the sign-in screen.
ALTER TABLE app_user ADD COLUMN email TEXT NOT NULL DEFAULT '';
ALTER TABLE app_user ADD COLUMN username TEXT NOT NULL DEFAULT '';
ALTER TABLE app_user ADD COLUMN rxpos_role TEXT;
ALTER TABLE app_user ADD COLUMN pass_hash TEXT;
ALTER TABLE app_user ADD COLUMN pass_salt TEXT;
ALTER TABLE app_user ADD COLUMN signed_in_at INTEGER;
