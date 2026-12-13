ALTER TABLE snap_business_account
    ADD CONSTRAINT snap_business_account_owner_currency_key UNIQUE (id, created_by, currency);

ALTER TABLE snap_business_entry
    ADD COLUMN account_id uuid,
    ADD CONSTRAINT snap_business_entry_account_owner_currency_fk
        FOREIGN KEY (account_id, created_by, currency)
        REFERENCES snap_business_account(id, created_by, currency)
        ON DELETE RESTRICT;

CREATE INDEX snap_business_entry_active_account_idx
    ON snap_business_entry(account_id)
    WHERE account_id IS NOT NULL AND voided_at IS NULL;
