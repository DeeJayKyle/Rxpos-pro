-- The name a payment method has at this pharmacy ("MTN MoMo", "Airtel Money", "Bank transfer"), as RxPOS's payment
-- methods by name and type. method stays the type (cash, mobile_money, card, credit); '' means the type's own name.
ALTER TABLE payment ADD COLUMN label TEXT NOT NULL DEFAULT '';
