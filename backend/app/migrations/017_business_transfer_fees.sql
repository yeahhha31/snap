ALTER TABLE snap_business_transfer
    ADD COLUMN fee_minor bigint NOT NULL DEFAULT 0
        CHECK (fee_minor BETWEEN 0 AND 1000000000000000);

ALTER TABLE snap_business_entry
    ADD COLUMN transfer_fee_id uuid UNIQUE
        REFERENCES snap_business_transfer(id) ON DELETE RESTRICT,
    ADD CONSTRAINT snap_business_transfer_fee_entry_check
        CHECK (transfer_fee_id IS NULL OR (kind = 'expense' AND account_id IS NOT NULL));
