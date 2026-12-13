ALTER TABLE snap_business_payout_receipt
    ADD COLUMN account_id uuid,
    ADD COLUMN account_owner_id uuid,
    ADD COLUMN account_currency text,
    ADD CONSTRAINT snap_business_payout_receipt_account_fields
        CHECK ((account_id IS NULL) = (account_owner_id IS NULL)
            AND (account_id IS NULL) = (account_currency IS NULL)),
    ADD CONSTRAINT snap_business_payout_receipt_account_fk
        FOREIGN KEY (account_id, account_owner_id, account_currency)
        REFERENCES snap_business_account(id, created_by, currency)
        ON DELETE RESTRICT;

CREATE INDEX snap_business_payout_receipt_account_idx
    ON snap_business_payout_receipt(account_id) WHERE account_id IS NOT NULL;
