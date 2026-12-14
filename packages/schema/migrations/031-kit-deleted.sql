-- A kit can be deleted, as in RxPOS: it is no longer sold or listed, and its past sales and the stock its medicines
-- used stay as they are (the kit's product row stays for them, switched off).
ALTER TABLE kit ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0;
