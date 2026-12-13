CREATE TABLE snap_business_tax (
    id uuid PRIMARY KEY,
    account_id uuid NOT NULL,
    created_by uuid NOT NULL,
    currency text NOT NULL,
    name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 80),
    base_minor bigint NOT NULL CHECK (base_minor BETWEEN 0 AND 1000000000000000),
    rate_bp integer NOT NULL CHECK (rate_bp BETWEEN 0 AND 10000),
    cadence text NOT NULL CHECK (cadence IN ('once', 'monthly', 'quarterly', 'yearly')),
    due_on date NOT NULL,
    reminder_days integer CHECK (reminder_days BETWEEN 0 AND 90),
    reserved_minor bigint NOT NULL DEFAULT 0 CHECK (reserved_minor >= 0),
    FOREIGN KEY (account_id, created_by, currency)
        REFERENCES snap_business_account(id, created_by, currency) ON DELETE RESTRICT
);

CREATE INDEX snap_business_tax_account_idx ON snap_business_tax(account_id)
    WHERE reserved_minor > 0;
CREATE INDEX snap_business_tax_owner_due_idx ON snap_business_tax(created_by, due_on, id);

CREATE TABLE snap_business_tax_payment (
    entry_id uuid PRIMARY KEY REFERENCES snap_business_entry(id) ON DELETE RESTRICT,
    tax_id uuid NOT NULL REFERENCES snap_business_tax(id) ON DELETE RESTRICT,
    consumed_minor bigint NOT NULL CHECK (consumed_minor >= 0)
);
CREATE INDEX snap_business_tax_payment_tax_idx ON snap_business_tax_payment(tax_id);
